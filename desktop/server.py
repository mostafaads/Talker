"""Talker desktop service. Python 3.11+ and SQLite 3.37+."""
from __future__ import annotations

import argparse
from base64 import urlsafe_b64decode, urlsafe_b64encode
from contextlib import closing, nullcontext
from datetime import date, datetime, timezone
import desktop.assets as assets
import desktop.bank_alert_review as bank_review
import desktop.bank_reconciliation as bank_reconciliation
import desktop.bank_source_enrollment as enrollment
import desktop.category_review as categories
import desktop.ledger_export as ledger_export
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import hmac
import ipaddress
import json
import os
from pathlib import Path
import re
import sqlite3
import ssl
from time import monotonic
from urllib.parse import parse_qs
from uuid import UUID, uuid4
from zoneinfo import ZoneInfoNotFoundError

from .archive import EvidenceArchive
from .archive_http import install_archive_routes
from . import category_tree
from . import card_posting
from . import cross_currency_evidence
from .category_review import CATEGORIES, UNCATEGORIZED
from .ledger_archive import CanonicalRecordsMissing, canonical_records
from .ledger_archive_http import install_ledger_archive_routes
from . import receipt_first_seen_categories as first_seen
from . import receipt_item_learning as item_learning
from .receipt_sessions import assemble_receipt
from .receipts import ReceiptConflict, ReceiptStore, ReceiptTargetMissing
from .receipt_spending_splits import SplitError, read_split, store_split, validate_approval as validate_split
from . import spending_summary
from .usb_archive import unique_keys

MIGRATIONS = Path(__file__).with_name("migrations")
MAX_BODY = 8192
REJECTED_PUT_DRAIN_SECONDS = 0.25
MAX_RECEIPT_SESSION_BODY = 128 * 1024
MAX_RECEIPT_SPLIT_BODY = 32 * 1024
MAX_RECEIPT_ITEM_BODY = 8 * 1024
MAX_CATEGORY_TREE_BODY = 8 * 1024
CATEGORY_TREE_CURSOR_SCOPE = 4
MAX_ARCHIVE_CANDIDATES = 128
DEFAULT_PAGE_SIZE = 100
MAX_PAGE_SIZE = 200
EVENT_FIELDS = {"event_id", "type", "occurred_at", "time_zone", "amount_minor", "currency"}
EVENT_KINDS = {
    "manual_cash": ("expense", {"merchant"}),
    "manual_income": ("income", {"label", "income_source_id"}),
    "manual_refund": ("refund", {"label", "refund_of_transaction_id"}),
    "manual_transfer": ("transfer", {"label", "transfer_id", "from_account_ref", "to_account_ref"}),
}
CURRENCIES = {"EGP", "USD"}
MAX_AMOUNT = 999_999_999


class EventConflict(Exception):
    """An existing event ID carries different data."""


class RelationNotReady(Exception):
    """A prerequisite must commit before the client can retry."""


class CursorReset(Exception):
    """The requested checkpoint does not belong to this ledger history."""


def connect(path: Path) -> sqlite3.Connection:
    db = sqlite3.connect(path, timeout=10)
    db.execute("PRAGMA foreign_keys = ON")
    db.execute("PRAGMA synchronous = FULL")
    return db


def migrate(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with closing(connect(path)) as db, db:
        db.execute("PRAGMA journal_mode = WAL")
        db.execute("BEGIN IMMEDIATE")
        version = db.execute("PRAGMA user_version").fetchone()[0]
        migrations = sorted(MIGRATIONS.glob("*.sql"))
        if version > len(migrations):
            raise RuntimeError("Database schema is newer than this Talker server")
        for number, script in enumerate(migrations, 1):
            if number != int(script.name.split("_")[0]):
                raise RuntimeError("Database migrations must be consecutive")
            if number <= version:
                continue
            statement = ""
            for line in script.read_text(encoding="utf-8").splitlines(keepends=True):
                statement += line
                if sqlite3.complete_statement(statement):
                    db.execute(statement)
                    statement = ""
            if statement.strip():
                raise RuntimeError(f"Incomplete SQL in {script.name}")
            db.execute(f"PRAGMA user_version = {number}")


def validate_id(value: object) -> str:
    if not isinstance(value, str):
        raise ValueError("Invalid ID")
    parsed = UUID(value)
    if parsed.version != 4 or str(parsed) != value:
        raise ValueError("Expected a lowercase UUIDv4")
    return value


def validate_label(value: object) -> str:
    if (
        not isinstance(value, str) or not value.strip() or len(value) > 120
        or any(ord(c) < 32 or 0xD800 <= ord(c) <= 0xDFFF for c in value)
    ):
        raise ValueError("Invalid label")
    return value


def parse_utc_timestamp(timestamp: object) -> datetime:
    if not isinstance(timestamp, str) or not re.fullmatch(
        r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,6})?Z",
        timestamp,
    ):
        raise ValueError("Expected a UTC timestamp")
    return datetime.fromisoformat(timestamp)


def validate_event(value: object, *, category_aware: bool = False) -> dict:
    if not isinstance(value, dict):
        raise ValueError("Expected an event object")
    event_type = value.get("type")
    if not isinstance(event_type, str) or event_type not in EVENT_KINDS:
        raise ValueError("Unsupported event type")
    kind, kind_fields = EVENT_KINDS[event_type]
    optional = {"category_id"} if kind == "expense" else set()
    if category_aware:
        expected = EVENT_FIELDS | kind_fields | {"category_id", "category_node_id"}
        if kind != "expense" or value.keys() != expected:
            raise ValueError("Expected a category-aware cash expense")
        if value["category_node_id"] is not None:
            validate_id(value["category_node_id"])
    elif value.keys() - optional != EVENT_FIELDS | kind_fields:
        raise ValueError("Unexpected event fields")
    validate_id(value["event_id"])
    if value["time_zone"] != "Africa/Cairo":
        raise ValueError("Unsupported time zone")
    parse_utc_timestamp(value["occurred_at"])
    if type(value["amount_minor"]) is not int or not 0 < value["amount_minor"] <= MAX_AMOUNT:
        raise ValueError("Invalid amount")
    currency = value["currency"]
    if not isinstance(currency, str) or currency not in CURRENCIES:
        raise ValueError("Invalid currency")
    validate_label(value["merchant"] if kind == "expense" else value["label"])
    if kind == "expense":
        category = value.get("category_id", UNCATEGORIZED)
        if not isinstance(category, str) or category not in CATEGORIES or currency != "EGP":
            raise ValueError("Invalid cash category or currency")
    elif kind == "income":
        validate_id(value["income_source_id"])
    elif kind == "refund":
        validate_id(value["refund_of_transaction_id"])
    else:
        validate_id(value["transfer_id"])
        for alias in (value["from_account_ref"], value["to_account_ref"]):
            if (not isinstance(alias, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]{0,63}", alias)
                    or re.search(r"(?:[0-9][_-]?){8,}", alias)):
                raise ValueError("Invalid account alias")
        if value["from_account_ref"].casefold() == value["to_account_ref"].casefold():
            raise ValueError("Transfer requires distinct accounts")
    return value


def check_relations(db: sqlite3.Connection, event: dict, kind: str) -> None:
    if kind == "income":
        if db.execute("SELECT 1 FROM income_sources WHERE source_id = ?",
                      (event["income_source_id"],)).fetchone() is None:
            raise RelationNotReady
    elif kind == "refund":
        target_id = event["refund_of_transaction_id"]
        target = db.execute(
            "SELECT kind, currency, amount_minor FROM transactions WHERE transaction_id = ?",
            (target_id,),
        ).fetchone()
        if target is None:
            raise RelationNotReady
        if target[0] != "expense" or target[1] != event["currency"]:
            raise ValueError("Refund requires an expense in the same currency")
        refunded = db.execute(
            "SELECT coalesce(sum(amount_minor), 0) FROM transactions WHERE refund_of_transaction_id = ?",
            (target_id,),
        ).fetchone()[0]
        if refunded + event["amount_minor"] > target[2]:
            raise ValueError("Refund exceeds the original amount")
    elif kind == "transfer":
        if db.execute("SELECT 1 FROM transactions WHERE transfer_id = ?",
                      (event["transfer_id"],)).fetchone() is not None:
            raise EventConflict


def ingest(path: Path, event: dict) -> tuple[str, bool]:
    with closing(connect(path)) as db, db:
        db.execute("BEGIN IMMEDIATE")
        return ingest_in_transaction(db, event)


def ingest_in_transaction(db: sqlite3.Connection, event: dict) -> tuple[str, bool]:
    payload = json.dumps(event, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
    event_id = event["event_id"]
    kind, _ = EVENT_KINDS[event["type"]]
    existing = db.execute(
        """SELECT source_events.payload, transactions.transaction_id
           FROM source_events JOIN transactions USING (event_id) WHERE event_id = ?""",
        (event_id,),
    ).fetchone()
    if existing:
        if existing[0] != payload:
            original = json.loads(existing[0])
            if kind != "expense" or {"category_id": UNCATEGORIZED, **original} != {
                "category_id": UNCATEGORIZED, **event,
            }:
                raise EventConflict
        return existing[1], False
    check_relations(db, event, kind)
    node_id = event.get("category_node_id")
    if node_id is not None:
        categories.validate_assignment_node(db, event["category_id"], node_id)
    transaction_id = str(uuid4())
    db.execute(
        "INSERT INTO source_events VALUES (?, ?, ?)",
        (event_id, payload, datetime.now(timezone.utc).isoformat()),
    )
    db.execute(
        """INSERT INTO transactions (transaction_id, event_id, occurred_at, time_zone,
                   label, amount_minor, currency, category_id, source, status, kind,
                   income_source_id, refund_of_transaction_id, transfer_id, from_account_ref, to_account_ref)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'confirmed', ?, ?, ?, ?, ?, ?)""",
        (transaction_id, event_id, event["occurred_at"], event["time_zone"],
         event.get("merchant", event.get("label")), event["amount_minor"], event["currency"],
         event.get("category_id", UNCATEGORIZED) if kind == "expense" else None,
         event["type"], kind, event.get("income_source_id"), event.get("refund_of_transaction_id"),
         event.get("transfer_id"), event.get("from_account_ref"), event.get("to_account_ref")),
    )
    if node_id is not None:
        db.execute("UPDATE transactions SET category_node_id = ? WHERE transaction_id = ?",
                   (node_id, transaction_id))
    return transaction_id, True


def encode_cursor(database_id: str, sequence: int, anchor: str, version: int = 1) -> str:
    data = f"{version}.{database_id}.{sequence}.{anchor}".encode("ascii")
    return urlsafe_b64encode(data).decode("ascii").rstrip("=")


def decode_cursor(cursor: str, version: int = 1) -> tuple[str, int, str]:
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,124}", cursor):
        raise ValueError("Invalid ledger cursor")
    data = urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4)).decode("ascii")
    match = re.fullmatch(r"([1-4])\.([0-9a-f]{32})\.(0|[1-9][0-9]{0,18})\.([0-9a-f-]{32,36}|-)", data)
    if not match:
        raise ValueError("Invalid ledger cursor")
    scope, database_id, position, anchor = match.groups()
    sequence = int(position)
    if sequence > 2**63 - 1 or (sequence == 0) != (anchor == "-"):
        raise ValueError("Invalid ledger cursor")
    if anchor != "-":
        canonical = re.fullmatch(r"[0-9a-f]{32}", anchor) if scope == "3" else str(UUID(anchor)) == anchor
        if not canonical:
            raise ValueError("Invalid ledger cursor")
    if encode_cursor(database_id, sequence, anchor, int(scope)) != cursor:
        raise ValueError("Invalid ledger cursor")
    if int(scope) != version:
        raise CursorReset
    return database_id, sequence, anchor


def ledger_page(
    path: Path, after: tuple[str, int, str] | None, limit: int, version: int = 1,
) -> dict:
    category_aware = version == 3
    feed_table = "transaction_feed_v3" if category_aware else "transaction_feed"
    anchor_column = "feed.entry_id" if category_aware else "feed.transaction_id"
    category_fields = """
        , t.category_node_id, t.category_revision,
        (SELECT d.decision_id FROM receipt_split_decisions AS d WHERE d.transaction_id = t.transaction_id)
            AS receipt_split_decision_id
    """ if category_aware else ""
    with closing(connect(path)) as db:
        db.row_factory = sqlite3.Row
        db.execute("BEGIN")
        identity = db.execute("SELECT database_id FROM ledger_identity WHERE singleton = 1").fetchone()
        if identity is None:
            raise sqlite3.DatabaseError("Ledger identity is missing")
        database_id = identity["database_id"]
        sequence, anchor = 0, "-"
        if after is not None:
            cursor_id, sequence, anchor = after
            if cursor_id != database_id:
                raise CursorReset
            if sequence:
                checkpoint = db.execute(
                    f"""SELECT {anchor_column} FROM {feed_table} AS feed
                       JOIN transactions AS t USING (transaction_id)
                       WHERE feed.sequence = ? AND (? OR t.kind = 'expense')""",
                    (sequence, version != 1),
                ).fetchone()
                if checkpoint is None or checkpoint[0] != anchor:
                    raise CursorReset
        rows = db.execute(
            f"""SELECT feed.sequence, {anchor_column} AS cursor_anchor,
                      t.transaction_id, t.event_id, t.occurred_at, t.time_zone,
                      t.label, t.amount_minor, t.currency, t.category_id, t.source, t.status,
                      t.kind, t.income_source_id, t.refund_of_transaction_id, t.transfer_id,
                      t.from_account_ref, t.to_account_ref {category_fields}
               FROM {feed_table} AS feed JOIN transactions AS t USING (transaction_id)
               WHERE feed.sequence > ? AND (? OR t.kind = 'expense')
                 AND NOT EXISTS (
                     SELECT 1 FROM {feed_table} AS newer
                     WHERE newer.transaction_id = feed.transaction_id AND newer.sequence > feed.sequence
                 )
               ORDER BY feed.sequence LIMIT ?""",
            (sequence, version != 1, limit + 1),
        ).fetchall()

    records = []
    for row in rows[:limit]:
        record = dict(row)
        sequence = record.pop("sequence")
        anchor = record.pop("cursor_anchor")
        assignment = {}
        if category_aware:
            assignment = {key: record.pop(key) for key in (
                "category_node_id", "category_revision", "receipt_split_decision_id",
            )}
        record = {key: value for key, value in record.items() if value is not None}
        if record["kind"] == "expense":
            record["merchant"] = record["label"]
            record.update(assignment)
        if version == 1:
            del record["kind"], record["label"]
        records.append(record)
    page = {
        "records": records,
        "next_cursor": encode_cursor(database_id, sequence, anchor, version),
        "has_more": len(rows) > limit,
    }
    if category_aware:
        page["database_id"] = database_id
    return page


def category_tree_page(path: Path, after: tuple[str, int, str] | None, limit: int) -> dict:
    with closing(connect(path)) as db:
        db.execute("BEGIN")
        identity = db.execute("SELECT database_id FROM ledger_identity WHERE singleton = 1").fetchone()
        if identity is None:
            raise sqlite3.DatabaseError("Ledger identity is missing")
        database_id, = identity
        sequence, anchor = 0, "-"
        if after is not None:
            cursor_id, sequence, anchor = after
            if cursor_id != database_id:
                raise CursorReset
            if sequence and db.execute(
                "SELECT decision_id FROM category_tree_decisions WHERE sequence = ?", (sequence,),
            ).fetchone() != (anchor,):
                raise CursorReset
        rows = db.execute(
            """SELECT sequence, decision_id, response_json FROM category_tree_decisions
               WHERE sequence > ? ORDER BY sequence LIMIT ?""", (sequence, limit + 1),
        ).fetchall()
    changes = []
    for sequence, anchor, response in rows[:limit]:
        decision = json.loads(response)
        changes.append({"node": decision["node"], "revision": decision["revision"]})
    return {
        "database_id": database_id, "changes": changes, "has_more": len(rows) > limit,
        "next_cursor": encode_cursor(database_id, sequence, anchor, CATEGORY_TREE_CURSOR_SCOPE),
    }


def validate_category_decision(body: object, *, category_aware: bool = False) -> dict:
    if not isinstance(body, dict):
        raise ValueError("Expected a decision object")
    fields = {"transaction_id", "action", "expected_revision"}
    if category_aware:
        if body.get("approved") is not True:
            raise ValueError("Explicit category approval is required")
        fields.add("approved")
    action = body.get("action")
    if action == "correct":
        required = fields | {"category_id"}
        optional = {"learn", "suggestion_rule_version"}
        if category_aware:
            required.add("category_node_id")
            optional.clear()
        if body.keys() - optional != required:
            raise ValueError("Unexpected correction fields")
        category_id = body["category_id"]
        if not isinstance(category_id, str) or category_id not in CATEGORIES:
            raise ValueError("Unknown category")
        if type(body.get("learn", False)) is not bool:
            raise ValueError("Invalid learning choice")
        if "suggestion_rule_version" in body:
            validate_id(body["suggestion_rule_version"])
        if category_aware:
            if body["category_node_id"] is not None:
                validate_id(body["category_node_id"])
        else:
            body = {**body, "learn": body.get("learn", False)}
    elif action == "undo":
        if body.keys() != fields | {"undo_decision_id"}:
            raise ValueError("Unexpected undo fields")
        validate_id(body["undo_decision_id"])
    else:
        raise ValueError("Unknown decision action")
    validate_id(body["transaction_id"])
    if body["expected_revision"] is not None:
        validate_id(body["expected_revision"])
    return body


def validate_asset(body: object) -> dict:
    fields = {"label", "asset_type", "expected_revision", "mutation_id"}
    if not isinstance(body, dict) or body.keys() - {"availability"} != fields:
        raise ValueError("Unexpected asset fields")
    validate_label(body["label"])
    validate_id(body["mutation_id"])
    asset_type = body["asset_type"]
    if not isinstance(asset_type, str) or not re.fullmatch(r"[a-z][a-z0-9_]{0,63}", asset_type):
        raise ValueError("Invalid asset type")
    if body.get("availability") not in (None, "readily_available", "less_liquid"):
        raise ValueError("Invalid availability")
    revision = body["expected_revision"]
    if type(revision) is not int or not 0 <= revision < 2**63 - 1:
        raise ValueError("Invalid asset revision")
    return {**body, "availability": body.get("availability")}


def validate_valuation(body: object) -> dict:
    if not isinstance(body, dict) or body.keys() != {"valuation_date", "amount_minor", "currency"}:
        raise ValueError("Unexpected valuation fields")
    day = body["valuation_date"]
    if not isinstance(day, str) or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", day):
        raise ValueError("Expected a Cairo calendar date")
    date.fromisoformat(day)
    amount, currency = body["amount_minor"], body["currency"]
    if type(amount) is not int or not 0 <= amount <= MAX_AMOUNT:
        raise ValueError("Invalid valuation amount")
    if not isinstance(currency, str) or currency not in CURRENCIES:
        raise ValueError("Invalid valuation currency")
    return body


def pagination(query: str) -> tuple[str | None, int]:
    try:
        params = parse_qs(query, keep_blank_values=True, strict_parsing=True, max_num_fields=2)
    except ValueError as error:
        raise ValueError("invalid_query") from error
    if params.keys() - {"after", "limit"} or any(len(values) != 1 for values in params.values()):
        raise ValueError("invalid_query")
    limit = DEFAULT_PAGE_SIZE
    if "limit" in params:
        raw_limit = params["limit"][0]
        if not re.fullmatch(r"[1-9][0-9]{0,2}", raw_limit) or int(raw_limit) > MAX_PAGE_SIZE:
            raise ValueError("invalid_limit")
        limit = int(raw_limit)
    return params.get("after", [None])[0], limit


def create_server(
    host: str, port: int, database: Path, token: str,
    tls: ssl.SSLContext | None = None, *, receipt_database: Path | None = None,
    bank_sources: dict | None = None, enable_bank_enrollment: bool = False,
    receipt_product_catalog: tuple[first_seen.CatalogEntry, ...] = (),
    public_product_lookup: first_seen.PublicProductLookup | None = None,
) -> ThreadingHTTPServer:
    if not ipaddress.ip_address(host).is_loopback and tls is None:
        raise ValueError("A non-loopback bind requires TLS")
    if not token.isascii() or len(token) < 32 or any(not 33 <= ord(c) <= 126 for c in token):
        raise ValueError("Set TALKER_TOKEN to a random token of at least 32 characters")
    if enable_bank_enrollment and bank_sources is not None:
        raise ValueError("Select either managed enrollment or a static bank source configuration")
    migrate(database)
    expected_auth = f"Bearer {token}".encode("ascii")
    receipts = ReceiptStore(receipt_database) if receipt_database is not None else None

    def verify_target(db: sqlite3.Connection, transaction_id: str, evidence_id: str) -> None:
        if db.execute(
            """SELECT 1 FROM transactions
               WHERE transaction_id = ? AND status = 'confirmed' AND source = 'manual_cash'""",
            (transaction_id,),
        ).fetchone() is None:
            raise ReceiptTargetMissing("Unknown confirmed expense")
        if db.execute("PRAGMA user_version").fetchone()[0] >= 15 and db.execute(
            "SELECT 1 FROM cross_currency_links WHERE evidence_id = ? AND transaction_id <> ?",
            (evidence_id, transaction_id),
        ).fetchone():
            raise ReceiptConflict("Evidence already linked to a different debit")

    class Handler(BaseHTTPRequestHandler):
        def setup(self) -> None:
            self.request.settimeout(10)
            self.body_read_started = False
            super().setup()

        def log_message(self, *_args) -> None:
            # Request paths and headers can contain sensitive user input.
            return

        def respond(self, status: int, body: dict) -> None:
            data = json.dumps(body).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)
            if self.command == "PUT" and status >= 400 and not self.body_read_started:
                self.discard_rejected_put_body()

        def discard_rejected_put_body(self) -> None:
            # Closing with unread request bytes can reset the response on Windows.
            lengths = self.headers.get_all("Content-Length", [])
            if (self.headers.get_all("Transfer-Encoding") or len(lengths) != 1
                    or not re.fullmatch(r"[1-9][0-9]{0,4}", lengths[0])
                    or int(lengths[0]) > MAX_BODY):
                return
            remaining = int(lengths[0])
            deadline = monotonic() + REJECTED_PUT_DRAIN_SECONDS
            try:
                while remaining and (time_left := deadline - monotonic()) > 0:
                    self.request.settimeout(time_left)
                    chunk = self.rfile.read1(remaining)
                    if not chunk:
                        break
                    remaining -= len(chunk)
            except OSError:
                # The response is already sent. The client may have closed instead of sending the body.
                pass

        def read_request_body(self, size: int) -> bytes:
            self.body_read_started = True
            return self.rfile.read(size)

        def authorized(self) -> bool:
            auth = self.headers.get("Authorization", "").encode("latin-1")
            if hmac.compare_digest(auth, expected_auth):
                return True
            self.respond(401, {"error": "unauthorized"})
            return False

        def income_sources(self) -> None:
            if not self.authorized():
                return
            try:
                with closing(connect(database)) as db:
                    rows = db.execute("SELECT source_id, label FROM income_sources ORDER BY rowid").fetchall()
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(200, {"records": [{"source_id": key, "label": label} for key, label in rows]})

        def read_json(self, *, reject_duplicate_keys: bool = False) -> object:
            body = self.read_request_body(int(self.headers["Content-Length"]))
            if len(body) != int(self.headers["Content-Length"]):
                raise ValueError("Incomplete request")
            return json.loads(body.decode("utf-8"), object_pairs_hook=unique_keys if reject_duplicate_keys else None)

        def json_request(self) -> bool:
            if self.headers.get_content_type() != "application/json":
                self.respond(415, {"error": "expected_json"})
                return False
            length = self.headers.get("Content-Length", "")
            if not re.fullmatch(r"[0-9]{1,5}", length) or not 0 < int(length) <= MAX_BODY:
                self.respond(400, {"error": "invalid_body_length"})
                return False
            return True

        def archive_candidates(self) -> None:
            if not self.authorized() or not self.json_request():
                return
            try:
                body = self.read_json(reject_duplicate_keys=True)
                if not isinstance(body, dict) or body.keys() != {"transaction_ids"}:
                    raise ValueError("Invalid archive selection")
                ids = body["transaction_ids"]
                if not isinstance(ids, list) or not ids:
                    raise ValueError("Expected a nonempty transaction list")
                if len(ids) > MAX_ARCHIVE_CANDIDATES:
                    self.respond(413, {"error": "archive_candidates_too_large"})
                    return
                ids = [validate_id(value) for value in ids]
                if len(ids) != len(set(ids)):
                    raise ValueError("Duplicate transaction IDs")
            except (ValueError, TimeoutError, RecursionError):
                self.respond(400, {"error": "archive_candidates_invalid"})
                return
            if receipt_database is None:
                self.respond(503, {"error": "archive_candidates_unavailable"})
                return
            try:
                records, _ = canonical_records(ids, database, receipt_database)
            except CanonicalRecordsMissing:
                self.respond(404, {"error": "archive_candidates_missing"})
                return
            except ledger_export.ExportTooLarge:
                self.respond(413, {"error": "archive_candidates_too_large"})
                return
            except (OSError, sqlite3.Error, ValueError, OverflowError, ZoneInfoNotFoundError):
                self.respond(503, {"error": "archive_candidates_unavailable"})
                return
            self.respond(200, {"records": records})

        def read_bounded_json(self, maximum: int, too_large: str, invalid: str) -> tuple[bool, object]:
            if self.headers.get_content_type() != "application/json":
                self.respond(415, {"error": "expected_json"})
                return False, None
            lengths = self.headers.get_all("Content-Length", [])
            if (self.headers.get_all("Transfer-Encoding") or len(lengths) != 1
                    or not re.fullmatch(r"[1-9][0-9]{0,9}", lengths[0])):
                self.respond(400, {"error": "invalid_body_length"})
                return False, None
            size = int(lengths[0])
            if size > maximum:
                self.respond(413, {"error": too_large})
                return False, None
            try:
                raw = self.read_request_body(size)
            except TimeoutError:
                self.respond(400, {"error": "invalid_body_length"})
                return False, None
            if len(raw) != size:
                self.respond(400, {"error": "invalid_body_length"})
                return False, None
            try:
                return True, json.loads(raw.decode("utf-8"), object_pairs_hook=unique_keys)
            except (ValueError, RecursionError):
                self.respond(400, {"error": invalid})
                return False, None

        def analyze_receipt_session(self) -> None:
            if not self.authorized():
                return
            accepted, body = self.read_bounded_json(
                MAX_RECEIPT_SESSION_BODY, "receipt_session_too_large", "receipt_session_invalid",
            )
            if not accepted:
                return
            try:
                if not isinstance(body, dict) or body.keys() != {"redacted", "session"} or body["redacted"] is not True:
                    raise ValueError("Expected a redacted session")
                draft = assemble_receipt(body["session"])
            except (ValueError, RecursionError):
                self.respond(400, {"error": "receipt_session_invalid"})
                return
            self.respond(200, draft)

        def write_category_tree(self, identifier: str) -> None:
            if not self.authorized():
                return
            accepted, body = self.read_bounded_json(
                MAX_CATEGORY_TREE_BODY, "category_tree_too_large", "category_tree_invalid",
            )
            if not accepted:
                return
            try:
                decision = category_tree.validate_decision(body)
                key = validate_id(identifier)
                with closing(connect(database)) as db, db:
                    db.execute("BEGIN IMMEDIATE")
                    result, created = category_tree.commit(db, key, decision)
            except category_tree.NodeMissing:
                self.respond(404, {"error": "category_tree_node_not_found"})
                return
            except categories.CategoryConflict as error:
                self.respond(409, error.body)
                return
            except ValueError:
                self.respond(400, {"error": "category_tree_invalid"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def receipt_item_category(self, *, category_aware: bool = False) -> None:
            if not self.authorized():
                return
            accepted, body = self.read_bounded_json(
                MAX_RECEIPT_ITEM_BODY, "receipt_item_too_large", "receipt_item_invalid",
            )
            if not accepted:
                return
            try:
                item, currency = first_seen.validate_request(body)
                with closing(connect(database)) as db:
                    db.execute("BEGIN")
                    learned = first_seen.remembered(db, item, category_aware=category_aware)
            except ValueError:
                self.respond(400, {"error": "receipt_item_invalid"})
                return
            except (sqlite3.Error, OSError):
                self.respond(503, {"error": "receipt_item_unavailable"})
                return
            result = first_seen.assess(
                item, currency, learned, receipt_product_catalog, public_product_lookup, CATEGORIES,
            )
            if category_aware and result["suggestion"] is not None:
                result["suggestion"].setdefault("category_node_id", None)
            self.respond(200, result)

        def receipt_item(self, identifier: str | None = None, *, category_aware: bool = False) -> None:
            if not self.authorized():
                return
            accepted, body = self.read_bounded_json(
                MAX_RECEIPT_ITEM_BODY, "receipt_item_too_large", "receipt_item_invalid",
            )
            if not accepted:
                return
            created = False
            try:
                if identifier is None:
                    with closing(connect(database)) as db:
                        db.execute("BEGIN")
                        result = item_learning.lookup(db, body, category_aware=category_aware)
                else:
                    key = validate_id(identifier)
                    decision = item_learning.validate_decision(body, CATEGORIES, category_aware=category_aware)
                    with closing(connect(database)) as db, db:
                        db.execute("BEGIN IMMEDIATE")
                        result, created = item_learning.store(db, key, decision, category_aware=category_aware)
            except item_learning.OptInRequired:
                self.respond(400, {"error": "receipt_item_opt_in_required"})
                return
            except category_tree.NodeMissing:
                self.respond(404, {"error": "receipt_item_category_not_found"})
                return
            except categories.CategoryConflict as exc:
                self.respond(409, exc.body)
                return
            except ValueError:
                self.respond(400, {"error": "receipt_item_invalid"})
                return
            except (sqlite3.Error, OSError):
                self.respond(503, {"error": "receipt_item_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def receipt_split(self, identifier: str, *, write: bool = False, category_aware: bool = False) -> None:
            if not self.authorized():
                return
            try:
                key = validate_id(identifier)
                if write:
                    accepted, submitted = self.read_bounded_json(
                        MAX_RECEIPT_SPLIT_BODY, "receipt_split_too_large", "receipt_split_invalid",
                    )
                    if not accepted:
                        return
                    body = validate_split(submitted, CATEGORIES, category_aware=category_aware)
                    if receipt_database is None:
                        raise SplitError(503, "receipt_split_unavailable")
                    with closing(connect(database)) as db, db:
                        db.execute("BEGIN IMMEDIATE")
                        result, created = store_split(db, receipt_database, key, body,
                                                      category_aware=category_aware)
                else:
                    with closing(connect(database)) as db:
                        db.execute("BEGIN")
                        result = read_split(db, key, category_aware=category_aware)
                    if result is None:
                        raise SplitError(404, "receipt_split_not_found")
                    created = False
            except SplitError as exc:
                self.respond(exc.status, {"error": exc.code})
                return
            except categories.AssignmentNodeMissing:
                self.respond(404, {"error": "category_node_not_found"})
                return
            except categories.CategoryConflict as error:
                self.respond(409, error.body)
                return
            except ValueError:
                self.respond(400, {"error": "receipt_split_invalid"})
                return
            except (sqlite3.Error, OSError):
                self.respond(503, {"error": "receipt_split_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def read_spending_summary(self, query: str) -> None:
            if not self.authorized():
                return
            try:
                start, end = spending_summary.options(query)
            except ValueError:
                self.respond(400, {"error": "invalid_spending_summary_query"})
                return
            try:
                with closing(connect(database)) as db:
                    db.execute("BEGIN")
                    result = spending_summary.summarize(db, start, end)
            except (sqlite3.Error, ValueError, ZoneInfoNotFoundError):
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(200, result)

        def read_asset_routes(self, asset_id: str | None, query: str) -> None:
            if not self.authorized():
                return
            if asset_id is not None:
                try:
                    validate_id(asset_id)
                except ValueError:
                    self.respond(400, {"error": "invalid_asset"})
                    return
                try:
                    after, limit = pagination(query)
                except ValueError as error:
                    self.respond(400, {"error": str(error)})
                    return
            try:
                with closing(connect(database)) as db:
                    db.execute("BEGIN")
                    result = assets.read_assets(db) if asset_id is None else assets.read_history(db, asset_id, after, limit)
            except assets.AssetMissing:
                self.respond(404, {"error": "asset_not_found"})
                return
            except assets.AssetConflict as error:
                self.respond(409, error.body)
                return
            except ValueError:
                self.respond(400, {"error": "invalid_cursor"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(200, result)

        def write_asset(self, asset_id: str, snapshot_id: str | None) -> None:
            if not self.authorized() or not self.json_request():
                return
            try:
                validate_id(asset_id)
                if snapshot_id is not None:
                    validate_id(snapshot_id)
                body = self.read_json()
                with closing(connect(database)) as db, db:
                    db.execute("BEGIN IMMEDIATE")
                    if snapshot_id is None:
                        result, created = assets.put_asset(db, asset_id, validate_asset(body))
                    else:
                        result, created = assets.put_valuation(db, asset_id, snapshot_id, validate_valuation(body))
            except assets.AssetMissing:
                self.respond(409, {"error": "relation_not_ready"})
                return
            except assets.AssetConflict as error:
                self.respond(409, error.body)
                return
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_asset" if snapshot_id is None else "invalid_valuation"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def category_review(self, target: str, *, write: bool = False, category_aware: bool = False) -> None:
            if not self.authorized() or (write and not self.json_request()):
                return
            try:
                target = validate_id(target)
                if write:
                    decision = validate_category_decision(self.read_json(reject_duplicate_keys=category_aware),
                                                          category_aware=category_aware)
                    with closing(connect(database)) as db, db:
                        db.execute("BEGIN IMMEDIATE")
                        result, created = categories.commit(db, target, decision)
                else:
                    with closing(connect(database)) as db:
                        db.execute("BEGIN")
                        result = categories.review(db, target, category_aware=category_aware)
                    created = False
            except categories.TransactionMissing:
                self.respond(404, {"error": "transaction_not_found"})
                return
            except categories.AssignmentNodeMissing:
                self.respond(404, {"error": "category_node_not_found"})
                return
            except categories.CategoryConflict as error:
                self.respond(409, error.body)
                return
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_category_decision"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def bank_bindings(self, db: sqlite3.Connection) -> dict:
            return enrollment.active_bindings(db) if enable_bank_enrollment else (bank_sources or {})

        def bank_enrollment(self, enrollment_id: str, *, write: bool = False) -> None:
            if not enable_bank_enrollment:
                self.respond(404, {"error": "not_found"})
                return
            if not self.authorized() or (write and not self.json_request()):
                return
            created = False
            try:
                bank_review.validate_id(enrollment_id)
                if write:
                    body = enrollment.validate_request(self.read_json())
                    with closing(connect(database)) as db, db:
                        db.execute("BEGIN IMMEDIATE")
                        result, created = enrollment.request(db, enrollment_id, body)
                else:
                    with closing(connect(database)) as db:
                        db.execute("BEGIN")
                        result = enrollment.describe(db, enrollment_id)
            except bank_review.ReviewError as error:
                self.respond(error.status, {"error": error.code})
                return
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_bank_enrollment"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def handle_bank_review(self, route: str, target: str, *, write: bool = False) -> None:
            if bank_sources is None and not enable_bank_enrollment:
                self.respond(404, {"error": "not_found"})
                return
            if not self.authorized() or (write and not self.json_request()):
                return
            created = False
            try:
                target = bank_review.validate_id(target)
                if write:
                    body = self.read_json()
                    if route == "bank-alerts":
                        candidate = bank_review.validate_candidate(body)
                    else:
                        decision = bank_review.validate_decision(body)
                    with closing(connect(database)) as db, db:
                        db.execute("BEGIN IMMEDIATE")
                        if route == "bank-alerts":
                            result, created = bank_review.submit(db, target, candidate, self.bank_bindings(db))
                        else:
                            result, created = bank_review.decide(db, target, decision, self.bank_bindings(db))
                else:
                    with closing(connect(database)) as db:
                        db.execute("BEGIN")
                        result = bank_review.review(db, target, self.bank_bindings(db))
            except bank_review.ReviewError as error:
                self.respond(error.status, {"error": error.code})
                return
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_bank_alert" if route == "bank-alerts" else "invalid_bank_decision"})
                return
            except (sqlite3.Error, ZoneInfoNotFoundError):
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def reconcile_bank_alert(self, decision_id: str) -> None:
            if bank_sources is None and not enable_bank_enrollment:
                self.respond(404, {"error": "not_found"})
                return
            if not self.authorized() or not self.json_request():
                return
            try:
                bank_review.validate_id(decision_id)
                body = bank_reconciliation.validate_body(self.read_json())
                occurred = parse_utc_timestamp(body["occurred_at"])
                with closing(connect(database)) as db, db:
                    db.execute("BEGIN IMMEDIATE")
                    result, created = bank_reconciliation.commit(
                        db, decision_id, body, occurred, self.bank_bindings(db), ingest_in_transaction,
                    )
            except bank_review.ReviewError as error:
                self.respond(error.status, {"error": error.code})
                return
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_bank_reconciliation"})
                return
            except (sqlite3.Error, ZoneInfoNotFoundError):
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def cross_currency(self, identifier: str, *, write: bool = False) -> None:
            if not self.authorized():
                return
            if write:
                accepted, body = self.read_bounded_json(MAX_BODY, "cross_currency_too_large",
                                                        "cross_currency_invalid")
                if not accepted:
                    return
            try:
                key = validate_id(identifier)
                if write:
                    cross_currency_evidence.validate_link(body)
            except ValueError:
                self.respond(400, {"error": "cross_currency_invalid"})
                return
            try:
                with closing(connect(database)) as db, db:
                    db.execute("BEGIN IMMEDIATE" if write else "BEGIN")
                    bindings = self.bank_bindings(db)
                    receipt_connection = closing(receipts.connect()) if receipts is not None else nullcontext()
                    with receipt_connection as evidence:
                        if evidence is not None:
                            evidence.execute("BEGIN")
                        if write:
                            result, created = cross_currency_evidence.commit(db, evidence, key, body, bindings)
                        else:
                            result = cross_currency_evidence.read(db, evidence, key, bindings)
                            created = False
            except bank_review.ReviewError as error:
                self.respond(error.status, {"error": error.code})
                return
            except (sqlite3.Error, OSError, ValueError, ZoneInfoNotFoundError, OverflowError):
                self.respond(503, {"error": "cross_currency_storage_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def handle_card_posting(self, route: str, identifier: str) -> None:
            if bank_sources is None and not enable_bank_enrollment:
                self.respond(404, {"error": "not_found"})
                return
            if not self.authorized():
                return
            write = route != "card-postings"
            invalid = "invalid_card_posting_evidence" if route == "card-posting-evidence" else "invalid_card_posting_decision"
            if write:
                accepted, body = self.read_bounded_json(MAX_BODY, "card_posting_too_large", invalid)
                if not accepted:
                    return
            try:
                key = validate_id(identifier)
                if route == "card-posting-evidence":
                    card_posting.validate_evidence(body, key)
                elif write:
                    card_posting.validate_decision(body)
                with closing(connect(database)) as db, db:
                    db.execute("BEGIN IMMEDIATE" if write else "BEGIN")
                    bindings = self.bank_bindings(db)
                    if route == "card-posting-evidence":
                        result, created = card_posting.intake(db, key, body, bindings)
                    elif write:
                        result, created = card_posting.confirm(db, key, body, bindings)
                    else:
                        result, created = card_posting.review(db, key, bindings), False
            except bank_review.ReviewError as error:
                self.respond(error.status, {"error": error.code})
                return
            except ValueError:
                self.respond(400, {"error": invalid if write else "invalid_card_posting_id"})
                return
            except (sqlite3.Error, ZoneInfoNotFoundError, OverflowError):
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, result)

        def do_PUT(self) -> None:
            posting = re.fullmatch(r"/v2/(card-posting-evidence|card-posting-decisions)/([^/?]+)", self.path)
            if posting:
                self.handle_card_posting(posting[1], posting[2])
                return
            cross = re.fullmatch(r"/v2/cross-currency-link-decisions/([^/?]+)", self.path)
            if cross:
                self.cross_currency(cross[1], write=True)
                return
            tree = re.fullmatch(r"/v1/category-tree-decisions/([^/?]+)", self.path)
            if tree:
                self.write_category_tree(tree[1])
                return
            item = re.fullmatch(r"/v([12])/receipt-item-decisions/([^/?]+)", self.path)
            if item:
                self.receipt_item(item[2], category_aware=item[1] == "2")
                return
            split = re.fullmatch(r"/v([12])/receipt-split-decisions/([^/?]+)", self.path)
            if split:
                self.receipt_split(split[2], write=True, category_aware=split[1] == "2")
                return
            request_id = re.fullmatch(r"/v1/bank-source-enrollments/([^/?]+)", self.path)
            if request_id:
                self.bank_enrollment(request_id[1], write=True)
                return
            reconciliation = re.fullmatch(r"/v1/bank-reconciliation/([^/?]+)", self.path)
            if reconciliation:
                self.reconcile_bank_alert(reconciliation[1])
                return
            bank = re.fullmatch(r"/v1/(bank-alerts|bank-alert-decisions)/([^/?]+)", self.path)
            if bank:
                self.handle_bank_review(bank[1], bank[2], write=True)
                return
            decision = re.fullmatch(r"/v([12])/category-decisions/([^/?]+)", self.path)
            if decision:
                self.category_review(decision[2], write=True, category_aware=decision[1] == "2")
                return
            asset = re.fullmatch(r"/v1/assets/([^/?]+)(?:/valuations/([^/?]+))?", self.path)
            if asset:
                self.write_asset(asset[1], asset[2])
                return
            match = re.fullmatch(r"/v1/income-sources/([^/?]+)", self.path)
            if match is None:
                self.respond(404, {"error": "not_found"})
                return
            if not self.authorized() or not self.json_request():
                return
            try:
                key = validate_id(match[1])
                body = self.read_json()
                if not isinstance(body, dict) or body.keys() != {"label"}:
                    raise ValueError("Unexpected income-source fields")
                label = validate_label(body["label"])
                with closing(connect(database)) as db, db:
                    db.execute("BEGIN IMMEDIATE")
                    row = db.execute("SELECT label FROM income_sources WHERE source_id = ?", (key,)).fetchone()
                    if row is None:
                        db.execute("INSERT INTO income_sources VALUES (?, ?)", (key, label))
                if row is not None and row[0] != label:
                    self.respond(409, {"error": "income_source_id_conflict"})
                    return
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_income_source"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if row is None else 200, {"source_id": key, "label": label})

        def export_ledger(self, query: str) -> None:
            if not self.authorized():
                return
            try:
                file_format, start, end = ledger_export.export_options(query)
            except ValueError:
                self.respond(400, {"error": "invalid_export_query"})
                return
            try:
                with closing(connect(database)) as db:
                    db.execute("BEGIN")
                    records = ledger_export.ledger_records(db, start, end)
                    ledger_export.add_evidence_links(db, records, "bank_alert_decisions")
                    ledger_export.add_evidence_links(db, records, "bank_reconciliation_links")
                    ledger_export.add_evidence_links(db, records, "cross_currency_links")
                if receipts is not None and records:
                    with closing(receipts.connect()) as db:
                        db.execute("BEGIN")
                        ledger_export.add_evidence_links(db, records, "receipt_link")
                data = ledger_export.encode_export(file_format, start, end, records)
            except ledger_export.ExportTooLarge:
                self.respond(413, {"error": "export_too_large"})
                return
            except (ZoneInfoNotFoundError, ModuleNotFoundError):
                self.respond(503, {"error": "export_dependencies_unavailable"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.send_response(200)
            self.send_header("Content-Type", ledger_export.FORMATS[file_format])
            self.send_header("Content-Disposition", f'attachment; filename="talker-ledger-{start}-{end}.{file_format}"')
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(data)

        def sync_page(self, query: str, scope: int) -> None:
            if not self.authorized():
                return
            try:
                cursor, limit = pagination(query)
            except ValueError as error:
                self.respond(400, {"error": str(error)})
                return
            try:
                after = decode_cursor(cursor, scope) if cursor is not None else None
                page = (category_tree_page(database, after, limit) if scope == CATEGORY_TREE_CURSOR_SCOPE
                        else ledger_page(database, after, limit, scope))
            except ValueError:
                self.respond(400, {"error": "invalid_cursor"})
                return
            except CursorReset:
                self.respond(409, {"error": "cursor_reset_required"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(200, page)

        def do_GET(self) -> None:
            path, _, query = self.path.partition("?")
            posting = re.fullmatch(r"/v2/card-postings/([^/?]+)", path)
            if posting:
                self.handle_card_posting("card-postings", posting[1])
                return
            cross = re.fullmatch(r"/v2/transactions/([^/?]+)/cross-currency-evidence", self.path)
            if cross:
                self.cross_currency(cross[1])
                return
            split = re.fullmatch(r"/v([12])/receipt-spending-splits/([^/?]+)", self.path)
            if split:
                self.receipt_split(split[2], category_aware=split[1] == "2")
                return
            request_id = re.fullmatch(r"/v1/bank-source-enrollments/([^/?]+)", self.path)
            if request_id:
                self.bank_enrollment(request_id[1])
                return
            bank = re.fullmatch(r"/v1/bank-alerts/([^/?]+)", self.path)
            if bank:
                self.handle_bank_review("bank-alerts", bank[1])
                return
            if path == "/v1/ledger/export":
                self.export_ledger(query)
                return
            if path == "/v2/spending-summary":
                self.read_spending_summary(query)
                return
            if path == "/v1/category-tree":
                self.sync_page(query, CATEGORY_TREE_CURSOR_SCOPE)
                return
            if path in ("/v1/transactions", "/v2/transactions", "/v3/transactions"):
                self.sync_page(query, int(path[2]))
                return
            category = re.fullmatch(r"/v([12])/transactions/([^/?]+)/category-review", self.path)
            if category:
                self.category_review(category[2], category_aware=category[1] == "2")
                return
            if self.path == "/v1/income-sources":
                self.income_sources()
                return
            history = re.fullmatch(r"/v1/assets/([^/]+)/valuations", path)
            if self.path == "/v1/assets" or history:
                self.read_asset_routes(history[1] if history else None, query)
                return
            if self.path != "/health":
                self.respond(404, {"error": "not_found"})
                return
            try:
                with closing(connect(database)) as db:
                    db.execute("SELECT event_id FROM source_events LIMIT 1").fetchone()
            except sqlite3.Error:
                self.respond(503, {"status": "unavailable"})
                return
            self.respond(200, {"status": "ok"})

        def post_receipt(self, path: str) -> None:
            if receipts is None:
                self.respond(404, {"error": "not_found"})
                return
            if not hmac.compare_digest(self.headers.get("Authorization", "").encode("latin-1"), expected_auth):
                self.respond(401, {"error": "unauthorized"})
                return
            if self.headers.get_content_type() != "application/json":
                self.respond(415, {"error": "expected_json"})
                return
            length = self.headers.get("Content-Length", "")
            if not re.fullmatch(r"[0-9]{1,5}", length) or not 0 < int(length) <= MAX_BODY:
                self.respond(400, {"error": "invalid_body_length"})
                return
            try:
                raw = self.rfile.read(int(length))
                if len(raw) != int(length):
                    raise ValueError("Incomplete receipt request")
                payload = json.loads(raw.decode("utf-8"))
                if path == "/v1/receipt-candidates":
                    evidence_id, created = receipts.approve(payload)
                    response = {"evidence_id": evidence_id}
                else:
                    if not isinstance(payload, dict) or payload.keys() != {
                        "action", "decision_id", "evidence_id", "transaction_id", "decided_at",
                    } or payload["action"] != "link_existing":
                        raise ValueError("Invalid receipt decision")
                    with closing(connect(database)) as db, db:
                        db.execute("BEGIN IMMEDIATE")
                        created = receipts.link_existing(
                            payload["decision_id"], payload["evidence_id"], payload["transaction_id"],
                            payload["decided_at"], require_approval=True,
                            verify_target=lambda tx, evidence: verify_target(db, tx, evidence),
                        )
                    response = {
                        "decision_id": payload["decision_id"], "transaction_id": payload["transaction_id"],
                    }
            except ReceiptConflict:
                self.respond(409, {"error": "receipt_conflict"})
                return
            except ReceiptTargetMissing:
                self.respond(404, {"error": "receipt_target_missing"})
                return
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_receipt"})
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, response)

        def do_POST(self) -> None:
            item = re.fullmatch(r"/v([12])/receipt-item-category-suggestions", self.path)
            if item:
                self.receipt_item_category(category_aware=item[1] == "2")
                return
            item = re.fullmatch(r"/v([12])/receipt-item-suggestions", self.path)
            if item:
                self.receipt_item(category_aware=item[1] == "2")
                return
            if self.path == "/v1/receipt-sessions/analyze":
                self.analyze_receipt_session()
                return
            if self.path == "/v1/ledger-archive/candidates":
                self.archive_candidates()
                return
            if self.path in ("/v1/receipt-candidates", "/v1/receipt-decisions"):
                self.post_receipt(self.path)
                return
            if self.path not in ("/v1/events", "/v2/events"):
                self.respond(404, {"error": "not_found"})
                return
            if not self.authorized() or not self.json_request():
                return
            category_aware = self.path == "/v2/events"
            try:
                event = validate_event(self.read_json(reject_duplicate_keys=category_aware),
                                       category_aware=category_aware)
                transaction_id, created = ingest(database, event)
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_event"})
                return
            except RelationNotReady:
                self.respond(409, {"error": "relation_not_ready"})
                return
            except EventConflict:
                self.respond(409, {"error": "event_id_conflict"})
                return
            except categories.AssignmentNodeMissing:
                self.respond(404, {"error": "category_node_not_found"})
                return
            except categories.CategoryConflict as error:
                self.respond(409, error.body)
                return
            except sqlite3.Error:
                self.respond(503, {"error": "storage_unavailable"})
                return
            self.respond(201 if created else 200, {
                "event_id": event["event_id"], "transaction_id": transaction_id,
            })

    server = ThreadingHTTPServer((host, port), Handler)
    if tls is not None:
        try:
            server.socket = tls.wrap_socket(
                server.socket, server_side=True, do_handshake_on_connect=False
            )
        except Exception:
            server.server_close()
            raise
    return server


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1", help="IPv4 bind address")
    parser.add_argument("--archive-db", type=Path)
    parser.add_argument("--ledger-archive-db", type=Path)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--db", type=Path, default=Path("data/talker.sqlite3"))
    parser.add_argument("--receipt-db", type=Path)
    parser.add_argument("--receipt-product-catalog", type=Path)
    source_mode = parser.add_mutually_exclusive_group()
    source_mode.add_argument("--bank-source-config", type=Path)
    source_mode.add_argument("--enable-bank-enrollment", action="store_true")
    parser.add_argument("--tls-cert")
    parser.add_argument("--tls-key")
    args = parser.parse_args()
    databases = [path.resolve() for path in (args.db, args.receipt_db, args.archive_db, args.ledger_archive_db)
                 if path is not None]
    if len(databases) != len(set(databases)) or any(
        left.exists() and right.exists() and left.samefile(right)
        for position, left in enumerate(databases) for right in databases[position + 1:]
    ):
        parser.error("Use separate database files for the ledger, receipts and archives")
    if args.ledger_archive_db is not None and args.receipt_db is None:
        parser.error("--ledger-archive-db requires --receipt-db")
    if bool(args.tls_cert) != bool(args.tls_key):
        parser.error("Provide both --tls-cert and --tls-key")
    tls = None
    if args.tls_cert:
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.minimum_version = ssl.TLSVersion.TLSv1_2
        tls.load_cert_chain(args.tls_cert, args.tls_key)
    bank_sources = None
    if args.bank_source_config is not None:
        try:
            bank_sources = bank_review.load_bindings(json.loads(args.bank_source_config.read_text(encoding="utf-8")))
        except (OSError, ValueError):
            parser.error("Supply a readable, valid bank source configuration")
    receipt_product_catalog = ()
    if args.receipt_product_catalog is not None:
        try:
            data = json.loads(args.receipt_product_catalog.read_text(encoding="utf-8"),
                              object_pairs_hook=unique_keys)
            receipt_product_catalog = first_seen.load_catalog(data, CATEGORIES)
        except (OSError, ValueError, RecursionError):
            parser.error("Supply a readable, valid receipt product catalog")
    try:
        server = create_server(
            args.host, args.port, args.db, os.environ.get("TALKER_TOKEN", ""), tls,
            receipt_database=args.receipt_db, bank_sources=bank_sources,
            enable_bank_enrollment=args.enable_bank_enrollment,
            receipt_product_catalog=receipt_product_catalog,
        )
    except ValueError as error:
        parser.error(str(error))
    with server:
        if args.archive_db is not None:
            install_archive_routes(
                server, EvidenceArchive(args.archive_db), os.environ.get("TALKER_TOKEN", ""),
            )
        if args.ledger_archive_db is not None:
            install_ledger_archive_routes(
                server, EvidenceArchive(args.ledger_archive_db), args.db, args.receipt_db,
                os.environ.get("TALKER_TOKEN", ""),
            )
        print(f"Talker listening on {args.host}:{server.server_port}", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
