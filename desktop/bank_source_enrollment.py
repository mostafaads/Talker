"""Synthetic bank sources approved by a local desktop owner."""
from datetime import datetime, timezone
import sqlite3
from uuid import uuid4

from desktop.bank_alert_review import ReviewError


def validate_request(body: object) -> dict:
    if (not isinstance(body, dict) or body.keys() != {"provider", "channel"}
            or body["provider"] not in ("nbe", "valu") or body["channel"] != "sms"):
        raise ValueError("Expected a supported synthetic provider and channel")
    return body


def submitted(db: sqlite3.Connection, enrollment_id: str) -> tuple:
    row = db.execute(
        "SELECT provider, channel FROM bank_source_enrollments WHERE enrollment_id = ?", (enrollment_id,),
    ).fetchone()
    if row is None:
        raise ReviewError(404, "bank_enrollment_not_found")
    return row


def request(db: sqlite3.Connection, enrollment_id: str, body: dict) -> tuple[dict, bool]:
    pair = (body["provider"], body["channel"])
    existing = db.execute(
        "SELECT provider, channel FROM bank_source_enrollments WHERE enrollment_id = ?", (enrollment_id,),
    ).fetchone()
    if existing is None:
        db.execute("INSERT INTO bank_source_enrollments VALUES (?, ?, ?)", (enrollment_id, *pair))
    elif existing != pair:
        raise ReviewError(409, "bank_enrollment_id_conflict")
    return {"enrollment_id": enrollment_id, "status": "pending"}, existing is None


def describe(db: sqlite3.Connection, enrollment_id: str) -> dict:
    provider, channel = submitted(db, enrollment_id)
    audit = db.execute(
        """SELECT action, source_id, account_id FROM bank_source_audit
           WHERE enrollment_id = ? ORDER BY rowid DESC LIMIT 1""",
        (enrollment_id,),
    ).fetchone()
    status = "pending" if audit is None else ("active" if audit[0] == "activate" else "revoked")
    binding = {"source_id": audit[1], "account_id": audit[2]} if status == "active" else None
    return {"enrollment_id": enrollment_id, "provider": provider, "channel": channel,
            "status": status, "binding": binding}


def active_bindings(db: sqlite3.Connection) -> dict:
    rows = db.execute(
        """SELECT a.source_id, a.account_id, e.provider, e.channel
           FROM bank_source_audit AS a JOIN bank_source_enrollments AS e USING (enrollment_id)
           WHERE a.action = 'activate' AND NOT EXISTS (
               SELECT 1 FROM bank_source_audit AS r WHERE r.enrollment_id = a.enrollment_id AND r.action = 'revoke'
           )""",
    )
    return {source: (account, provider, channel) for source, account, provider, channel in rows}


def owner_decision(
    db: sqlite3.Connection, enrollment_id: str, decision_id: str, action: str, requested_account: str | None,
) -> tuple[dict, bool]:
    prior = db.execute(
        """SELECT enrollment_id, action, requested_account_id, source_id, account_id
           FROM bank_source_audit WHERE decision_id = ?""",
        (decision_id,),
    ).fetchone()
    requested = (enrollment_id, action, requested_account)
    if prior is not None:
        if prior[:3] != requested:
            raise ReviewError(409, "bank_enrollment_decision_conflict")
        source_id, account_id = prior[3:]
    else:
        current = describe(db, enrollment_id)
        if action == "activate" and current["status"] == "pending":
            if requested_account is not None and db.execute(
                "SELECT 1 FROM bank_source_audit WHERE action = 'activate' AND account_id = ?", (requested_account,),
            ).fetchone() is None:
                raise ReviewError(409, "bank_enrollment_account_unknown")
            source_id, account_id = str(uuid4()), requested_account or str(uuid4())
        elif action == "revoke" and current["status"] == "active":
            source_id, account_id = current["binding"]["source_id"], current["binding"]["account_id"]
        else:
            raise ReviewError(409, "bank_enrollment_state_conflict")
        db.execute(
            "INSERT INTO bank_source_audit VALUES (?, ?, ?, ?, ?, ?, ?)",
            (decision_id, *requested, source_id, account_id, datetime.now(timezone.utc).isoformat()),
        )
    status = "active" if action == "activate" else "revoked"
    binding = {"source_id": source_id, "account_id": account_id} if status == "active" else None
    return {"decision_id": decision_id, "enrollment_id": enrollment_id, "status": status, "binding": binding}, prior is None
