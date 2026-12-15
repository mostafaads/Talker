"""Intake for a verified debit lifecycle and confirmation against an existing expense."""
from dataclasses import dataclass
from datetime import date, datetime
import json
import re
import sqlite3
from zoneinfo import ZoneInfo

from . import bank_alert_review as bank
from .bank_alert_review import ReviewError
from .cross_currency_evidence import REFERENCE_PART, encode, expense
from .ledger_export import CAIRO
from .receipts import utc_timestamp


EVIDENCE_FIELDS = bank.SOURCES | {
    "schema_version", "debit_id", "stage", "currency", "amount_minor", "occurred_at",
    "posted_on", "merchant", "reference", "fee",
}
DECISION_FIELDS = {"approved", "action", "debit_id", "posted_evidence_id", "transaction_id", "expected_revision"}


def cairo_day(instant: str | None) -> str | None:
    return datetime.fromisoformat(instant).astimezone(ZoneInfo(CAIRO)).date().isoformat() if instant else None


def projected_bank_evidence(body: dict) -> dict:
    return {key: body[key] for key in bank.SOURCES} | {
        "schema_version": 1, "kind": "purchase", "transfer_direction": None,
        "currency": body["currency"], "amount_minor": body["amount_minor"],
        "merchant": body["merchant"], "occurred_on": cairo_day(body["occurred_at"]),
    }


def validate_evidence(body: object, evidence_id: str) -> dict:
    if (not isinstance(body, dict) or body.keys() != EVIDENCE_FIELDS
            or type(body["schema_version"]) is not int or body["schema_version"] != 2
            or body["stage"] not in ("authorized", "posted")):
        raise ValueError("Invalid card posting evidence")
    bank.validate_id(body["debit_id"])
    if body["occurred_at"] is not None:
        utc_timestamp(body["occurred_at"])
    posted_on = body["posted_on"]
    if posted_on is not None and (not isinstance(posted_on, str) or date.fromisoformat(posted_on).isoformat() != posted_on):
        raise ValueError("Invalid posting date")
    bank.validate_candidate(projected_bank_evidence(body))
    ref, fee = body["reference"], body["fee"]
    if ref is not None and (
        not isinstance(ref, dict) or ref.keys() != {"namespace", "token"}
        or any(not isinstance(part, str) or not REFERENCE_PART.fullmatch(part) for part in ref.values())
    ):
        raise ValueError("Invalid shared reference")
    if body["stage"] == "authorized" and (posted_on is not None or fee is not None):
        raise ValueError("Final posting details require a posted charge")
    if fee is not None:
        fields = {"currency", "amount_minor", "treatment"}
        if (not isinstance(fee, dict) or fee.keys() - {"fee_evidence_id"} != fields
                or fee["currency"] != body["currency"] or type(fee["amount_minor"]) is not int
                or not 0 < fee["amount_minor"] <= 999_999_999):
            raise ValueError("Invalid fee")
        treatment, fee_id = fee["treatment"], fee.get("fee_evidence_id")
        if treatment not in ("included_in_debit", "separate_posting"):
            raise ValueError("Invalid fee treatment")
        if treatment == "included_in_debit" and (fee_id is not None or fee["amount_minor"] >= body["amount_minor"]):
            raise ValueError("Invalid included fee")
        if fee_id is not None:
            if bank.validate_id(fee_id) == evidence_id:
                raise ValueError("Fee evidence must be independent")
    return body


def validate_decision(body: object) -> dict:
    if (not isinstance(body, dict) or body.keys() != DECISION_FIELDS
            or body["approved"] is not True or body["action"] != "confirm_existing"):
        raise ValueError("Expected an explicit posting confirmation")
    for key in DECISION_FIELDS - {"approved", "action"}:
        bank.validate_id(body[key])
    return body


@dataclass(frozen=True)
class Evidence:
    sequence: int
    evidence_id: str
    body: dict


def intake(db: sqlite3.Connection, evidence_id: str, body: dict, bindings: dict) -> tuple[dict, bool]:
    bank.authorize_binding(bindings, body)
    payload = encode(body)
    saved = db.execute("SELECT payload FROM card_posting_evidence WHERE evidence_id = ?", (evidence_id,)).fetchone()
    if saved is not None and payload != saved[0]:
        raise ReviewError(409, "card_posting_evidence_conflict")
    if saved is None:
        scope = db.execute("SELECT account_id, provider FROM card_posting_evidence WHERE debit_id = ? LIMIT 1",
                           (body["debit_id"],)).fetchone()
        if scope is not None and scope != (body["account_id"], body["provider"]):
            raise ReviewError(403, "bank_source_not_allowed")
        prior = db.execute("SELECT payload FROM bank_alert_candidates WHERE evidence_id = ?", (evidence_id,)).fetchone()
        if prior is not None:
            bank.authorize_binding(bindings, json.loads(prior[0]))
            if json.loads(prior[0]) != projected_bank_evidence(body):
                raise ReviewError(409, "card_posting_evidence_conflict")
        merchant = body["merchant"]
        ref = body["reference"] or {}
        db.execute(
            """INSERT INTO card_posting_evidence
               (evidence_id, debit_id, account_id, provider, stage, currency, amount_minor, merchant_key,
                cairo_day, reference_namespace, reference_token, payload)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
            (evidence_id, body["debit_id"], body["account_id"], body["provider"], body["stage"], body["currency"],
             body["amount_minor"], bank.canonical_merchant(merchant) if merchant else None,
             cairo_day(body["occurred_at"]), ref.get("namespace"), ref.get("token"), payload),
        )
    return {"evidence_id": evidence_id, "debit_id": body["debit_id"],
            "stage": body["stage"], "status": "received"}, saved is None


def lifecycle(db: sqlite3.Connection, debit_id: str) -> list[Evidence]:
    rows = [Evidence(seq, evidence, json.loads(payload)) for seq, evidence, payload in db.execute(
        "SELECT sequence, evidence_id, payload FROM card_posting_evidence WHERE debit_id = ? ORDER BY sequence",
        (debit_id,),
    )]
    if not rows:
        raise ReviewError(404, "card_posting_not_found")
    return rows


def duplicates(db: sqlite3.Connection, posted: list[Evidence]) -> tuple[list[str], tuple[int, str] | None]:
    ids = set()
    latest = None
    for evidence in posted:
        item = evidence.body
        ref = item["reference"] or {}
        merchant = item["merchant"]
        for seq, identifier, debit in db.execute(
            """SELECT sequence, evidence_id, debit_id FROM card_posting_evidence
               WHERE account_id = ? AND stage = 'posted' AND debit_id <> ? AND (
                   (reference_namespace = ? AND reference_token = ?) OR
                   (merchant_key = ? AND cairo_day = ? AND currency = ? AND amount_minor = ?)
               )""",
            (item["account_id"], item["debit_id"], ref.get("namespace"), ref.get("token"),
             bank.canonical_merchant(merchant) if merchant else None, cairo_day(item["occurred_at"]),
             item["currency"], item["amount_minor"]),
        ):
            ids.add(debit)
            latest = max(latest or (seq, identifier), (seq, identifier))
    return sorted(ids), latest


def posting_terms(body: dict) -> tuple:
    return body["currency"], body["amount_minor"], body["fee"]


def state(db: sqlite3.Connection, debit_id: str, rows: list[Evidence]) -> dict:
    posted = [row for row in rows if row.body["stage"] == "posted"]
    duplicate_ids, latest_duplicate = duplicates(db, posted)
    saved = db.execute(
        """SELECT p.transaction_id, c.decision_id FROM posted_card_debits AS p
           LEFT JOIN card_posting_confirmation AS c USING (debit_id) WHERE p.debit_id = ?""", (debit_id,),
    ).fetchone()
    revision = max([(row.sequence, row.evidence_id) for row in posted]
                   + ([latest_duplicate] if latest_duplicate else []), default=(0, None))[1]
    if saved is not None:
        status, revision = "confirmed", saved[1] or revision
    elif not posted:
        status = "authorization_only"
    elif duplicate_ids or any(posting_terms(row.body) != posting_terms(posted[0].body) for row in posted[1:]):
        status = "conflict"
    else:
        status = "ready_for_review"
    return {
        "debit_id": debit_id, "status": status, "revision": revision,
        "authorization_evidence_ids": [row.evidence_id for row in rows if row.body["stage"] == "authorized"],
        "posted_evidence_ids": [row.evidence_id for row in posted],
        "duplicate_debit_ids": duplicate_ids, "transaction_id": saved[0] if saved else None,
    }


def review(db: sqlite3.Connection, debit_id: str, bindings: dict) -> dict:
    rows = lifecycle(db, debit_id)
    if not any(bindings.get(row.body["source_id"]) == tuple(row.body[key] for key in ("account_id", "provider", "channel"))
               for row in rows):
        raise ReviewError(403, "bank_source_not_allowed")
    return state(db, debit_id, rows)


def match_transaction(db: sqlite3.Connection, transaction_id: str, posted: dict) -> None:
    instant, currency, amount, merchant = expense(db, transaction_id)
    if ((currency, amount) != (posted["currency"], posted["amount_minor"])
            or (posted["merchant"] and bank.canonical_merchant(merchant) != bank.canonical_merchant(posted["merchant"]))
            or (posted["occurred_at"] and datetime.fromisoformat(instant) != datetime.fromisoformat(posted["occurred_at"]))):
        raise ReviewError(409, "card_posting_transaction_mismatch")
    linked = db.execute(
        """SELECT c.payload FROM bank_alert_decisions AS d
           JOIN bank_alert_candidates AS c USING (evidence_id)
           WHERE d.transaction_id = ? AND d.action = 'link_existing'""", (transaction_id,),
    )
    if any(json.loads(payload)["account_id"] != posted["account_id"] for (payload,) in linked):
        raise ReviewError(409, "card_posting_account_mismatch")


def reject_ambiguous_expense(db: sqlite3.Connection, transaction_id: str, posted: dict) -> None:
    instant = datetime.fromisoformat(posted["occurred_at"]) if posted["occurred_at"] else None
    merchant = bank.canonical_merchant(posted["merchant"]) if posted["merchant"] else None
    alternatives = db.execute(
        """SELECT occurred_at, label FROM transactions
           WHERE kind = 'expense' AND status = 'confirmed' AND currency = ?
             AND amount_minor = ? AND transaction_id <> ?""",
        (posted["currency"], posted["amount_minor"], transaction_id),
    )
    if any((instant is None or datetime.fromisoformat(when) == instant)
           and (merchant is None or bank.canonical_merchant(label) == merchant)
           for when, label in alternatives):
        raise ReviewError(409, "card_posting_expense_ambiguous")


def confirm(db: sqlite3.Connection, decision_id: str, body: dict, bindings: dict) -> tuple[dict, bool]:
    debit_id, evidence_id, transaction_id = (body[key] for key in ("debit_id", "posted_evidence_id", "transaction_id"))
    payload = encode(body)
    prior = db.execute(
        """SELECT e.payload, c.request_json, c.response_json FROM card_posting_confirmation AS c
           JOIN card_posting_evidence AS e USING (evidence_id) WHERE c.decision_id = ?""", (decision_id,),
    ).fetchone()
    if prior is not None:
        bank.authorize_binding(bindings, json.loads(prior[0]))
        if prior[1] != payload:
            raise ReviewError(409, "card_posting_decision_conflict")
        return json.loads(prior[2]), False
    rows = lifecycle(db, debit_id)
    selected = next((row.body for row in rows if row.evidence_id == evidence_id), None)
    if selected is None:
        raise ReviewError(404, "card_posting_evidence_not_found")
    bank.authorize_binding(bindings, selected)
    current = state(db, debit_id, rows)
    if selected["stage"] != "posted" or current["status"] != "ready_for_review":
        raise ReviewError(409, "card_posting_not_confirmable")
    if current["revision"] != body["expected_revision"]:
        raise ReviewError(409, "card_posting_revision_conflict")
    match_transaction(db, transaction_id, selected)
    if db.execute("SELECT 1 FROM posted_card_debits WHERE transaction_id = ? OR evidence_id = ?",
                  (transaction_id, evidence_id)).fetchone():
        raise ReviewError(409, "card_posting_already_confirmed")
    bank.submit(db, evidence_id, projected_bank_evidence(selected), bindings)
    link = db.execute("SELECT action, transaction_id FROM bank_alert_decisions WHERE evidence_id = ?",
                      (evidence_id,)).fetchone()
    if link is None:
        reject_ambiguous_expense(db, transaction_id, selected)
        bank.decide(db, decision_id, {"action": "link_existing", "evidence_id": evidence_id,
                                     "transaction_id": transaction_id}, bindings)
    elif link != ("link_existing", transaction_id):
        raise ReviewError(409, "card_posting_evidence_already_reviewed")
    ref, fee = selected["reference"] or {}, selected["fee"] or {}
    db.execute(
        """INSERT INTO posted_card_debits
           (debit_id, evidence_id, transaction_id, posted_on, fee_minor, fee_treatment, reference_namespace, reference_token)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
        (debit_id, evidence_id, transaction_id, selected["posted_on"], fee.get("amount_minor"),
         fee.get("treatment"), ref.get("namespace"), ref.get("token")),
    )
    response = {"decision_id": decision_id, "revision": decision_id, "status": "confirmed", "debit_id": debit_id,
                "posted_evidence_id": evidence_id, "transaction_id": transaction_id}
    db.execute(
        """INSERT INTO card_posting_confirmation
           (decision_id, debit_id, evidence_id, transaction_id, request_json, response_json) VALUES (?, ?, ?, ?, ?, ?)""",
        (decision_id, debit_id, evidence_id, transaction_id, payload, encode(response)),
    )
    return response, True


def verify(db: sqlite3.Connection) -> None:
    if db.execute("PRAGMA user_version").fetchone()[0] < 16:
        return
    for evidence_id, debit_id, account, provider, stage, currency, amount, merchant, day, namespace, token, payload in db.execute(
        """SELECT evidence_id, debit_id, account_id, provider, stage, currency, amount_minor, merchant_key,
                  cairo_day, reference_namespace, reference_token, payload FROM card_posting_evidence"""
    ):
        body = validate_evidence(json.loads(payload), bank.validate_id(evidence_id))
        ref = body["reference"] or {}
        if (tuple(body[key] for key in ("debit_id", "account_id", "provider", "stage", "currency", "amount_minor"))
                != (debit_id, account, provider, stage, currency, amount)
                or (bank.canonical_merchant(body["merchant"]) if body["merchant"] else None) != merchant
                or cairo_day(body["occurred_at"]) != day or (ref.get("namespace"), ref.get("token")) != (namespace, token)):
            raise ValueError("Inconsistent posting evidence")
    if db.execute("""SELECT 1 FROM card_posting_evidence GROUP BY debit_id
                     HAVING count(DISTINCT account_id) > 1 OR count(DISTINCT provider) > 1 LIMIT 1""").fetchone():
        raise ValueError("Inconsistent debit ownership")
    for decision, debit, evidence, transaction, request, response, payload, posting_evidence, posting_tx, posted_on, fee_minor, treatment, namespace, token in db.execute(
        """SELECT c.decision_id, c.debit_id, c.evidence_id, c.transaction_id, c.request_json, c.response_json,
                  e.payload, p.evidence_id, p.transaction_id, p.posted_on, p.fee_minor, p.fee_treatment,
                  p.reference_namespace, p.reference_token FROM card_posting_confirmation AS c
           JOIN card_posting_evidence AS e ON e.evidence_id = c.evidence_id
           JOIN posted_card_debits AS p ON p.debit_id = c.debit_id"""
    ):
        bank.validate_id(decision)
        body, selected = validate_decision(json.loads(request)), json.loads(payload)
        if (body["debit_id"], body["posted_evidence_id"], body["transaction_id"]) != (debit, evidence, transaction):
            raise ValueError("Inconsistent posting decision")
        if db.execute("""SELECT 1 FROM card_posting_evidence
                         WHERE evidence_id = ? AND debit_id = ? AND stage = 'posted'""",
                      (body["expected_revision"], debit)).fetchone() is None:
            raise ValueError("Invalid recorded posting revision")
        if (posting_evidence, posting_tx, selected["debit_id"], selected["stage"]) != (evidence, transaction, debit, "posted"):
            raise ValueError("Missing confirmed posting")
        fee, ref = selected["fee"] or {}, selected["reference"] or {}
        if (posted_on, fee_minor, treatment, namespace, token) != (
            selected["posted_on"], fee.get("amount_minor"), fee.get("treatment"), ref.get("namespace"), ref.get("token"),
        ):
            raise ValueError("Inconsistent confirmed posting metadata")
        expected = {"decision_id": decision, "revision": decision, "status": "confirmed", "debit_id": debit,
                    "posted_evidence_id": evidence, "transaction_id": transaction}
        bank_row = db.execute(
            """SELECT c.payload FROM bank_alert_candidates AS c JOIN bank_alert_decisions AS d USING (evidence_id)
               WHERE c.evidence_id = ? AND d.transaction_id = ? AND d.action = 'link_existing'""",
            (evidence, transaction),
        ).fetchone()
        if json.loads(response) != expected or bank_row is None or json.loads(bank_row[0]) != projected_bank_evidence(selected):
            raise ValueError("Invalid posting acknowledgement or bank evidence")
        match_transaction(db, transaction, selected)
