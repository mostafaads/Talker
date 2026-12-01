"""Talker desktop service. Python 3.11+ and SQLite 3.37+."""
from __future__ import annotations

import argparse
from contextlib import closing
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import hmac
import ipaddress
import json
import os
from pathlib import Path
import re
import sqlite3
import ssl
from uuid import UUID, uuid4

from .receipts import ReceiptConflict, ReceiptStore, ReceiptTargetMissing

MIGRATIONS = Path(__file__).with_name("migrations")
MAX_BODY = 8192
EVENT_FIELDS = {
    "event_id", "type", "occurred_at", "time_zone", "merchant",
    "amount_minor", "currency",
}


class EventConflict(Exception):
    """An existing event ID carries different data."""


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


def validate_event(value: object) -> dict:
    if not isinstance(value, dict) or value.keys() != EVENT_FIELDS:
        raise ValueError("Unexpected event fields")
    event_id = value["event_id"]
    if not isinstance(event_id, str):
        raise ValueError("Invalid event ID")
    parsed_id = UUID(event_id)
    if parsed_id.version != 4 or str(parsed_id) != event_id:
        raise ValueError("Expected a lowercase UUIDv4")
    if value["type"] != "manual_cash" or value["time_zone"] != "Africa/Cairo":
        raise ValueError("Unsupported event type or time zone")
    timestamp = value["occurred_at"]
    if not isinstance(timestamp, str) or not re.fullmatch(
        r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,6})?Z",
        timestamp,
    ):
        raise ValueError("Expected a UTC timestamp")
    datetime.fromisoformat(timestamp)
    merchant = value["merchant"]
    if (
        not isinstance(merchant, str) or not merchant.strip() or len(merchant) > 120
        or any(ord(c) < 32 or 0xD800 <= ord(c) <= 0xDFFF for c in merchant)
    ):
        raise ValueError("Invalid merchant")
    if type(value["amount_minor"]) is not int or not 0 < value["amount_minor"] <= 999_999_999:
        raise ValueError("Invalid amount")
    if value["currency"] != "EGP":
        raise ValueError("Manual cash currently supports EGP")
    return value


def ingest(path: Path, event: dict) -> tuple[str, bool]:
    payload = json.dumps(event, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
    event_id = event["event_id"]
    with closing(connect(path)) as db, db:
        db.execute("BEGIN IMMEDIATE")
        existing = db.execute(
            """SELECT source_events.payload, transactions.transaction_id
               FROM source_events JOIN transactions USING (event_id) WHERE event_id = ?""",
            (event_id,),
        ).fetchone()
        if existing:
            if existing[0] != payload:
                raise EventConflict
            return existing[1], False
        transaction_id = str(uuid4())
        db.execute(
            "INSERT INTO source_events VALUES (?, ?, ?)",
            (event_id, payload, datetime.now(timezone.utc).isoformat()),
        )
        db.execute(
            """INSERT INTO transactions VALUES (?, ?, ?, ?, ?, ?, ?, 'manual_cash', 'confirmed')""",
            (transaction_id, event_id, event["occurred_at"], event["time_zone"],
             event["merchant"], event["amount_minor"], event["currency"]),
        )
    return transaction_id, True


def create_server(
    host: str, port: int, database: Path, token: str,
    tls: ssl.SSLContext | None = None, *, receipt_database: Path | None = None,
) -> ThreadingHTTPServer:
    if not ipaddress.ip_address(host).is_loopback and tls is None:
        raise ValueError("A non-loopback bind requires TLS")
    if not token.isascii() or len(token) < 32 or any(not 33 <= ord(c) <= 126 for c in token):
        raise ValueError("Set TALKER_TOKEN to a random token of at least 32 characters")
    migrate(database)
    expected_auth = f"Bearer {token}".encode("ascii")
    receipts = ReceiptStore(receipt_database) if receipt_database is not None else None

    def verify_target(transaction_id: str) -> None:
        with closing(connect(database)) as db:
            if db.execute(
                """SELECT 1 FROM transactions
                   WHERE transaction_id = ? AND status = 'confirmed' AND source = 'manual_cash'""",
                (transaction_id,),
            ).fetchone() is None:
                raise ReceiptTargetMissing("Unknown confirmed expense")

    class Handler(BaseHTTPRequestHandler):
        def setup(self) -> None:
            self.request.settimeout(10)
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

        def do_GET(self) -> None:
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
                    created = receipts.link_existing(
                        payload["decision_id"], payload["evidence_id"], payload["transaction_id"],
                        payload["decided_at"], require_approval=True, verify_target=verify_target,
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
            if self.path in ("/v1/receipt-candidates", "/v1/receipt-decisions"):
                self.post_receipt(self.path)
                return
            if self.path != "/v1/events":
                self.respond(404, {"error": "not_found"})
                return
            auth = self.headers.get("Authorization", "").encode("latin-1")
            if not hmac.compare_digest(auth, expected_auth):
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
                body = self.rfile.read(int(length))
                if len(body) != int(length):
                    raise ValueError("Incomplete request")
                event = validate_event(json.loads(body.decode("utf-8")))
                transaction_id, created = ingest(database, event)
            except (ValueError, TimeoutError):
                self.respond(400, {"error": "invalid_event"})
                return
            except EventConflict:
                self.respond(409, {"error": "event_id_conflict"})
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
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--db", type=Path, default=Path("data/talker.sqlite3"))
    parser.add_argument("--receipt-db", type=Path)
    parser.add_argument("--tls-cert")
    parser.add_argument("--tls-key")
    args = parser.parse_args()
    if bool(args.tls_cert) != bool(args.tls_key):
        parser.error("Provide both --tls-cert and --tls-key")
    tls = None
    if args.tls_cert:
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.minimum_version = ssl.TLSVersion.TLSv1_2
        tls.load_cert_chain(args.tls_cert, args.tls_key)
    try:
        server = create_server(
            args.host, args.port, args.db, os.environ.get("TALKER_TOKEN", ""), tls,
            receipt_database=args.receipt_db,
        )
    except ValueError as error:
        parser.error(str(error))
    with server:
        print(f"Talker listening on {args.host}:{server.server_port}", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
