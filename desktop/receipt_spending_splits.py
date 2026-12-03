"""Persist explicitly approved receipt allocations without rewriting the expense."""
from contextlib import closing
from pathlib import Path
import re
import sqlite3

from .receipts import check_id


MAX_AMOUNT = 9_007_199_254_740_991
SUBCATEGORY = re.compile(r"[a-z0-9]+(?:_[a-z0-9]+)*")


class SplitError(ValueError):
    def __init__(self, status: int, code: str):
        super().__init__(code)
        self.status = status
        self.code = code


def validate_approval(body: object, categories: set[str]) -> dict:
    if (not isinstance(body, dict) or body.keys() != {
        "approved", "transaction_id", "evidence_id", "currency", "allocations",
    } or body["approved"] is not True):
        raise ValueError("Expected explicit split approval")
    check_id(body["transaction_id"])
    check_id(body["evidence_id"])
    currency = body["currency"]
    if not isinstance(currency, str) or not re.fullmatch(r"[A-Z]{3}", currency):
        raise ValueError("Invalid split currency")
    allocations = body["allocations"]
    if not isinstance(allocations, list) or not 2 <= len(allocations) <= 100:
        raise ValueError("Invalid number of allocations")
    keys = set()
    for allocation in allocations:
        if not isinstance(allocation, dict) or allocation.keys() != {"category_id", "subcategory_id", "amount_minor"}:
            raise ValueError("Invalid allocation fields")
        category, subcategory, amount = (allocation[key] for key in ("category_id", "subcategory_id", "amount_minor"))
        if not isinstance(category, str) or category not in categories:
            raise ValueError("Invalid allocation category")
        if subcategory is not None and (
            not isinstance(subcategory, str) or len(subcategory) > 64 or not SUBCATEGORY.fullmatch(subcategory)
        ):
            raise ValueError("Invalid allocation subcategory")
        if type(amount) is not int or not 1 <= amount <= MAX_AMOUNT or (category, subcategory) in keys:
            raise ValueError("Invalid amount or duplicate allocation category")
        keys.add((category, subcategory))
    return body


def read_split(db: sqlite3.Connection, transaction_id: str) -> dict | None:
    row = db.execute(
        """SELECT decision_id, transaction_id, evidence_id, currency, expense_total_minor
           FROM receipt_split_decisions WHERE transaction_id = ?""",
        (transaction_id,),
    ).fetchone()
    if row is None:
        return None
    result = dict(zip(("decision_id", "transaction_id", "evidence_id", "currency", "expense_total_minor"), row))
    result["allocations"] = [
        {"category_id": category, "subcategory_id": subcategory, "amount_minor": amount}
        for category, subcategory, amount in db.execute(
            """SELECT category_id, subcategory_id, amount_minor FROM receipt_split_allocations
               WHERE decision_id = ? ORDER BY ordinal""",
            (result["decision_id"],),
        )
    ]
    return result


def approved_link(path: Path, transaction_id: str, evidence_id: str) -> bool:
    with closing(sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)) as db:
        return db.execute(
            """SELECT 1 FROM receipt_link AS link
               JOIN receipt_alias AS alias USING (evidence_id)
               JOIN receipt_submission AS submission USING (submitted_id)
               WHERE link.transaction_id = ? AND link.evidence_id = ? LIMIT 1""",
            (transaction_id, evidence_id),
        ).fetchone() is not None


def store_split(db: sqlite3.Connection, receipt_db: Path, decision_id: str, body: dict) -> tuple[dict, bool]:
    """Validate and persist inside the caller's immediate transaction."""
    transaction_id, evidence_id, currency = (body[key] for key in ("transaction_id", "evidence_id", "currency"))
    prior_id = db.execute("SELECT transaction_id FROM receipt_split_decisions WHERE decision_id = ?",
                          (decision_id,)).fetchone()
    prior = read_split(db, transaction_id)
    if prior_id is not None or prior is not None:
        if prior is not None and prior["decision_id"] == decision_id and all(
            prior[key] == body[key] for key in ("evidence_id", "currency", "allocations")
        ):
            return prior, False
        raise SplitError(409, "receipt_split_conflict")
    expense = db.execute(
        """SELECT amount_minor, currency FROM transactions
           WHERE transaction_id = ? AND kind = 'expense' AND status = 'confirmed'""",
        (transaction_id,),
    ).fetchone()
    if expense is None or not approved_link(receipt_db, transaction_id, evidence_id):
        raise SplitError(404, "receipt_split_target_missing")
    if currency != expense[1]:
        raise SplitError(422, "receipt_split_currency_mismatch")
    if sum(allocation["amount_minor"] for allocation in body["allocations"]) != expense[0]:
        raise SplitError(422, "receipt_split_sum_mismatch")
    db.execute("INSERT INTO receipt_split_decisions VALUES (?, ?, ?, ?, ?)",
               (decision_id, transaction_id, evidence_id, currency, expense[0]))
    db.executemany("INSERT INTO receipt_split_allocations VALUES (?, ?, ?, ?, ?)", (
        (decision_id, ordinal, allocation["category_id"], allocation["subcategory_id"], allocation["amount_minor"])
        for ordinal, allocation in enumerate(body["allocations"])
    ))
    return read_split(db, transaction_id), True
