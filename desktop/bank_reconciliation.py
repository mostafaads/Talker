"""Confirm bank reconciliation only after explicit owner review."""
from datetime import datetime, timezone
import json
import sqlite3
from uuid import uuid4
from zoneinfo import ZoneInfo

from desktop.bank_alert_review import ReviewError, candidate_row, validate_id


ACTIONS = {
    "confirm_refund": {"evidence_id", "original_transaction_id"},
    "confirm_reversal": {"evidence_id", "original_transaction_id"},
    "confirm_transfer": {"debit_evidence_id", "credit_evidence_id"},
}
MISMATCH = "bank_reconciliation_mismatch"
OWNERSHIP = "bank_reconciliation_ownership_unconfirmed"


def validate_body(body: object) -> dict:
    if not isinstance(body, dict) or not isinstance(body.get("action"), str) or body["action"] not in ACTIONS:
        raise ValueError("Unknown bank reconciliation action")
    fields = ACTIONS[body["action"]]
    if body.keys() != fields | {"action", "occurred_at"}:
        raise ValueError("Unexpected bank reconciliation fields")
    for field in fields:
        validate_id(body[field])
    return body


def evidence_ids(body: dict) -> list[str]:
    if body["action"] == "confirm_transfer":
        return [body["debit_evidence_id"], body["credit_evidence_id"]]
    return [body["evidence_id"]]


def original_owned(db: sqlite3.Connection, original: str, account: str, bindings: dict) -> bool:
    rows = db.execute(
        """SELECT c.payload FROM bank_alert_decisions AS d
           JOIN bank_alert_candidates AS c USING(evidence_id)
           WHERE d.transaction_id = ? AND d.action = 'link_existing'""",
        (original,),
    )
    for (payload,) in rows:
        purchase = json.loads(payload)
        expected = (account, purchase["provider"], purchase["channel"])
        if purchase["account_id"] == account and bindings.get(purchase["source_id"]) == expected:
            return True
    return False


def refund_fields(
    db: sqlite3.Connection, body: dict, candidate: dict, occurred: datetime, bindings: dict,
) -> dict:
    action = body["action"]
    original = body["original_transaction_id"]
    if candidate["kind"] != ("refund" if action == "confirm_refund" else "reversal"):
        raise ReviewError(409, MISMATCH)
    purchase = db.execute(
        """SELECT occurred_at, currency, amount_minor FROM transactions
           WHERE transaction_id = ? AND kind = 'expense' AND status = 'confirmed'""",
        (original,),
    ).fetchone()
    if purchase is None or purchase[1] != candidate["currency"] or occurred < datetime.fromisoformat(purchase[0]):
        raise ReviewError(409, MISMATCH)
    if not original_owned(db, original, candidate["account_id"], bindings):
        raise ReviewError(409, OWNERSHIP)
    previous = db.execute(
        "SELECT coalesce(sum(amount_minor), 0) FROM transactions WHERE refund_of_transaction_id = ?",
        (original,),
    ).fetchone()[0]
    amount = candidate["amount_minor"]
    if previous + amount > purchase[2] or (action == "confirm_reversal" and (previous or amount != purchase[2])):
        raise ReviewError(409, MISMATCH)
    return {
        "type": "manual_refund", "refund_of_transaction_id": original,
        "label": "Bank reversal" if action == "confirm_reversal" else "Bank refund",
    }


def transfer_fields(debit: dict, credit: dict) -> dict:
    if (debit["kind"], debit["transfer_direction"], credit["kind"], credit["transfer_direction"]) != (
        "transfer_leg", "out", "transfer_leg", "in",
    ):
        raise ReviewError(409, MISMATCH)
    if (debit["currency"], debit["amount_minor"]) != (credit["currency"], credit["amount_minor"]):
        raise ReviewError(409, MISMATCH)
    if debit["account_id"] == credit["account_id"]:
        raise ReviewError(409, OWNERSHIP)
    return {
        "type": "manual_transfer", "label": "Bank internal transfer", "transfer_id": str(uuid4()),
        "from_account_ref": debit["account_id"], "to_account_ref": credit["account_id"],
    }


def acknowledge(decision_id: str, transaction_id: str, action: str, ids: list[str]) -> dict:
    return {
        "decision_id": decision_id, "transaction_id": transaction_id, "action": action,
        "kind": "transfer" if action == "confirm_transfer" else "refund", "evidence_ids": ids,
    }


def commit(
    db: sqlite3.Connection, decision_id: str, body: dict, occurred: datetime, bindings: dict, record_event,
) -> tuple[dict, bool]:
    saved = db.execute(
        "SELECT transaction_id, payload FROM bank_reconciliation_decisions WHERE decision_id = ?", (decision_id,),
    ).fetchone()
    if saved:
        original_body = json.loads(saved[1])
        ids = evidence_ids(original_body)
        for evidence_id in ids:
            candidate_row(db, evidence_id, bindings)
        if original_body != body:
            raise ReviewError(409, "bank_reconciliation_id_conflict")
        return acknowledge(decision_id, saved[0], body["action"], ids), False

    ids = evidence_ids(body)
    if len(ids) != len(set(ids)):
        raise ReviewError(409, MISMATCH)
    candidates = [candidate_row(db, evidence_id, bindings) for evidence_id in ids]
    try:
        local_day = occurred.astimezone(ZoneInfo("Africa/Cairo")).date().isoformat()
    except OverflowError as error:
        raise ReviewError(409, MISMATCH) from error
    for key, candidate in zip(ids, candidates):
        if db.execute(
            """SELECT 1 FROM bank_alert_decisions WHERE evidence_id = ?
               UNION ALL SELECT 1 FROM bank_reconciliation_evidence WHERE evidence_id = ?""",
            (key, key),
        ).fetchone():
            raise ReviewError(409, "bank_alert_already_reviewed")
        if candidate["occurred_on"] is not None and candidate["occurred_on"] != local_day:
            raise ReviewError(409, MISMATCH)

    action = body["action"]
    if action == "confirm_transfer":
        details = transfer_fields(*candidates)
    else:
        details = refund_fields(db, body, candidates[0], occurred, bindings)
    event = {
        "event_id": str(uuid4()), "occurred_at": body["occurred_at"], "time_zone": "Africa/Cairo",
        "currency": candidates[0]["currency"], "amount_minor": candidates[0]["amount_minor"], **details,
    }
    transaction_id, _ = record_event(db, event)
    db.execute(
        "INSERT INTO bank_reconciliation_decisions VALUES (?, ?, ?, ?)",
        (decision_id, transaction_id, json.dumps(body, sort_keys=True), datetime.now(timezone.utc).isoformat()),
    )
    db.executemany("INSERT INTO bank_reconciliation_evidence VALUES (?, ?)", [(key, decision_id) for key in ids])
    return acknowledge(decision_id, transaction_id, action, ids), True
