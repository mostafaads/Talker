"""Accept minimized bank candidates and explicit evidence-only decisions."""
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
import json
import re
import sqlite3
from unicodedata import category, normalize
from uuid import UUID
from zoneinfo import ZoneInfo

from desktop.bank_alerts import ACCOUNT_LIKE, SENSITIVE


SOURCES = {"source_id", "account_id", "provider", "channel"}
FIELDS = SOURCES | {
    "schema_version", "kind", "currency", "amount_minor", "merchant", "occurred_on", "transfer_direction",
}
KINDS = ("purchase", "declined", "refund", "reversal", "transfer_leg")
RAW_MARKER = re.compile(r"\b(?:available balance|remaining limit|your code|passcode|card ending|account number)\b", re.I)


@dataclass
class ReviewError(Exception):
    status: int
    code: str


def validate_id(value: object) -> str:
    if not isinstance(value, str) or (parsed := UUID(value)).version != 4 or str(parsed) != value:
        raise ValueError("Expected a lowercase UUIDv4")
    return value


def source_binding(value: dict) -> tuple[str, str, str, str]:
    source, account = validate_id(value["source_id"]), validate_id(value["account_id"])
    provider, channel = value["provider"], value["channel"]
    if provider not in ("nbe", "valu") or channel != "sms":
        raise ValueError("Unknown bank provider or capture channel")
    return source, account, provider, channel


def load_bindings(config: object) -> dict:
    if not isinstance(config, dict) or config.keys() != {"sources"} or not isinstance(config["sources"], list):
        raise ValueError("Expected a bank source configuration")
    bindings = {}
    for item in config["sources"]:
        if not isinstance(item, dict) or item.keys() != SOURCES:
            raise ValueError("Invalid source fields")
        source, *binding = source_binding(item)
        if source in bindings:
            raise ValueError("Duplicate bank source ID")
        bindings[source] = tuple(binding)
    return bindings


def canonical_merchant(label: str) -> str:
    return " ".join(normalize("NFKC", label).casefold().split())


def validate_candidate(value: object) -> dict:
    if not isinstance(value, dict) or value.keys() != FIELDS:
        raise ValueError("Expected minimized bank candidate fields")
    source_binding(value)
    if type(value["schema_version"]) is not int or value["schema_version"] != 1 or value["kind"] not in KINDS:
        raise ValueError("Unsupported bank candidate schema or kind")
    if value["currency"] not in ("EGP", "USD") or type(value["amount_minor"]) is not int:
        raise ValueError("Invalid bank candidate currency or amount")
    if not 0 < value["amount_minor"] <= 999_999_999:
        raise ValueError("Out-of-range bank amount")

    merchant = value["merchant"]
    if merchant is not None:
        if not isinstance(merchant, str) or not 1 <= len(merchant) <= 120:
            raise ValueError("Invalid merchant label")
        normalized = canonical_merchant(merchant)
        if (not any(char.isalpha() for char in normalized) or SENSITIVE.search(normalized)
                or RAW_MARKER.search(normalized) or re.search(r"\d{4,}", normalized)
                or ACCOUNT_LIKE.search(normalized)
                or any(category(char).startswith("C") or char in ":;=" for char in normalize("NFKC", merchant))):
            raise ValueError("Merchant label contains disallowed content")
    day = value["occurred_on"]
    if day is not None and (not isinstance(day, str) or date.fromisoformat(day).isoformat() != day):
        raise ValueError("Expected a Cairo date")
    direction = value["transfer_direction"]
    if value["kind"] == "transfer_leg":
        if value["provider"] != "nbe" or direction not in ("in", "out"):
            raise ValueError("Transfer leg requires supported provider and direction")
    elif direction is not None:
        raise ValueError("Only a transfer leg has a direction")
    return value


def validate_decision(value: object) -> dict:
    if not isinstance(value, dict):
        raise ValueError("Expected a bank decision")
    fields = {"action", "evidence_id"}
    if value.get("action") == "link_existing" and value.keys() == fields | {"transaction_id"}:
        validate_id(value["transaction_id"])
    elif value.get("action") != "dismiss" or value.keys() != fields:
        raise ValueError("Invalid bank decision fields")
    validate_id(value["evidence_id"])
    return value


def authorize_binding(bindings: dict, candidate: dict) -> None:
    source, account, provider, channel = source_binding(candidate)
    if bindings.get(source) != (account, provider, channel):
        raise ReviewError(403, "bank_source_not_allowed")


def candidate_row(db: sqlite3.Connection, evidence_id: str, bindings: dict) -> dict:
    row = db.execute("SELECT payload FROM bank_alert_candidates WHERE evidence_id = ?", (evidence_id,)).fetchone()
    if row is None:
        raise ReviewError(404, "bank_alert_not_found")
    candidate = json.loads(row[0])
    authorize_binding(bindings, candidate)
    return candidate


def submit(db: sqlite3.Connection, evidence_id: str, candidate: dict, bindings: dict) -> tuple[dict, bool]:
    authorize_binding(bindings, candidate)
    existing = db.execute("SELECT payload FROM bank_alert_candidates WHERE evidence_id = ?", (evidence_id,)).fetchone()
    if existing is not None:
        previous = json.loads(existing[0])
        authorize_binding(bindings, previous)
        if previous != candidate:
            raise ReviewError(409, "bank_evidence_id_conflict")
    else:
        payload = json.dumps(candidate, ensure_ascii=True, sort_keys=True, separators=(",", ":"))
        db.execute("INSERT INTO bank_alert_candidates VALUES (?, ?)", (evidence_id, payload))
    return {"evidence_id": evidence_id, "status": "pending"}, existing is None


def is_match(row, candidate: dict, cairo: ZoneInfo | None) -> bool:
    _, label, occurred_at, currency, amount_minor = row
    if (currency, amount_minor) != (candidate["currency"], candidate["amount_minor"]):
        return False
    merchant = candidate["merchant"]
    if merchant is not None and canonical_merchant(label) != canonical_merchant(merchant):
        return False
    day = candidate["occurred_on"]
    if day is None:
        return True
    try:
        return datetime.fromisoformat(occurred_at).astimezone(cairo).date().isoformat() == day
    except OverflowError:
        return False


def review(db: sqlite3.Connection, evidence_id: str, bindings: dict) -> dict:
    candidate = candidate_row(db, evidence_id, bindings)
    decision = db.execute(
        """SELECT action, transaction_id FROM bank_alert_decisions WHERE evidence_id = ?
           UNION ALL SELECT 'link_existing', transaction_id FROM bank_reconciliation_links WHERE evidence_id = ?""",
        (evidence_id, evidence_id),
    ).fetchone()
    status = "pending" if decision is None else ("linked" if decision[0] == "link_existing" else "dismissed")
    matches = []
    if status == "pending" and candidate["kind"] == "purchase" and candidate["merchant"] and candidate["occurred_on"]:
        cairo = ZoneInfo("Africa/Cairo")
        local = date.fromisoformat(candidate["occurred_on"])
        lower = date.fromordinal(max(date.min.toordinal(), local.toordinal() - 1)).isoformat()
        upper = date.fromordinal(min(date.max.toordinal(), local.toordinal() + 2)).isoformat()
        if local.toordinal() + 2 > date.max.toordinal():
            upper = "9999-12-32"
        rows = db.execute(
            """SELECT transaction_id, label, occurred_at, currency, amount_minor FROM transactions
               WHERE kind = 'expense' AND status = 'confirmed' AND currency = ? AND amount_minor = ?
                 AND occurred_at >= ? AND occurred_at < ?
               ORDER BY occurred_at, transaction_id""",
            (candidate["currency"], candidate["amount_minor"], lower, upper),
        )
        for row in rows:
            if is_match(row, candidate, cairo):
                matches.append(row[0])
                if len(matches) == 20:
                    break
    return {"evidence_id": evidence_id, "candidate": candidate, "status": status,
            "transaction_id": decision[1] if decision else None, "matches": matches}


def decide(db: sqlite3.Connection, decision_id: str, body: dict, bindings: dict) -> tuple[dict, bool]:
    evidence_id, action, transaction_id = body["evidence_id"], body["action"], body.get("transaction_id")
    expected = (evidence_id, action, transaction_id)
    existing = db.execute(
        "SELECT evidence_id, action, transaction_id FROM bank_alert_decisions WHERE decision_id = ?", (decision_id,),
    ).fetchone()
    if existing is not None:
        candidate_row(db, existing[0], bindings)
        if existing != expected:
            raise ReviewError(409, "bank_decision_id_conflict")
    else:
        candidate = candidate_row(db, evidence_id, bindings)
        if db.execute(
            """SELECT 1 FROM bank_alert_decisions WHERE evidence_id = ?
               UNION ALL SELECT 1 FROM bank_reconciliation_evidence WHERE evidence_id = ?""",
            (evidence_id, evidence_id),
        ).fetchone():
            raise ReviewError(409, "bank_alert_already_reviewed")
        if action == "link_existing":
            if candidate["kind"] != "purchase":
                raise ReviewError(409, "bank_reconciliation_required")
            row = db.execute(
                """SELECT transaction_id, label, occurred_at, currency, amount_minor FROM transactions
                   WHERE transaction_id = ? AND kind = 'expense' AND status = 'confirmed'""",
                (transaction_id,),
            ).fetchone()
            cairo = ZoneInfo("Africa/Cairo") if candidate["occurred_on"] is not None else None
            if row is None or not is_match(row, candidate, cairo):
                raise ReviewError(409, "bank_match_not_confirmed")
            if db.execute("PRAGMA user_version").fetchone()[0] >= 16:
                posted = db.execute(
                    """SELECT c.payload FROM posted_card_debits AS p
                       JOIN bank_alert_candidates AS c USING (evidence_id) WHERE p.transaction_id = ?""",
                    (transaction_id,),
                ).fetchone()
                if posted is not None and json.loads(posted[0])["account_id"] != candidate["account_id"]:
                    raise ReviewError(409, "bank_match_not_confirmed")
        db.execute(
            """INSERT INTO bank_alert_decisions (decision_id, evidence_id, action, transaction_id, recorded_at)
               VALUES (?, ?, ?, ?, ?)""",
            (decision_id, *expected, datetime.now(timezone.utc).isoformat()),
        )
    return {"decision_id": decision_id, "evidence_id": evidence_id,
            "status": "linked" if action == "link_existing" else "dismissed",
            "transaction_id": transaction_id}, existing is None
