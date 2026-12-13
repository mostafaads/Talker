"""Persist explicitly approved receipt allocations without rewriting the expense."""
from contextlib import closing
from pathlib import Path
import re
import sqlite3

from .category_review import validate_assignment_node
from .receipts import check_id


MAX_AMOUNT = 9_007_199_254_740_991
SUBCATEGORY = re.compile(r"[a-z0-9]+(?:_[a-z0-9]+)*")


class SplitError(ValueError):
    def __init__(self, status: int, code: str):
        super().__init__(code)
        self.status = status
        self.code = code


def validate_approval(body: object, categories: set[str], *, category_aware: bool = False) -> dict:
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
    fields = {"category_id", "subcategory_id", "amount_minor"}
    if category_aware:
        fields.add("category_node_id")
    keys = set()
    for allocation in allocations:
        if not isinstance(allocation, dict) or allocation.keys() != fields:
            raise ValueError("Invalid allocation fields")
        category, subcategory, amount = (allocation[key] for key in ("category_id", "subcategory_id", "amount_minor"))
        if not isinstance(category, str) or category not in categories:
            raise ValueError("Invalid allocation category")
        if subcategory is not None and (
            not isinstance(subcategory, str) or len(subcategory) > 64 or not SUBCATEGORY.fullmatch(subcategory)
        ):
            raise ValueError("Invalid allocation subcategory")
        node = allocation.get("category_node_id")
        if node is not None:
            check_id(node)
            if subcategory is not None:
                raise ValueError("A custom node cannot have a legacy subcategory")
        key = node if node is not None else (category, subcategory)
        if type(amount) is not int or not 1 <= amount <= MAX_AMOUNT or key in keys:
            raise ValueError("Invalid amount or duplicate allocation category")
        keys.add(key)
    return body


def stored_split(db: sqlite3.Connection, transaction_id: str) -> tuple[int, dict] | None:
    row = db.execute(
        """SELECT write_version, decision_id, transaction_id, evidence_id, currency, expense_total_minor
           FROM receipt_split_decisions WHERE transaction_id = ?""",
        (transaction_id,),
    ).fetchone()
    if row is None:
        return None
    fields = ("decision_id", "transaction_id", "evidence_id", "currency", "expense_total_minor")
    result = dict(zip(fields, row[1:]))
    result["allocations"] = [
        {"category_id": category, "subcategory_id": subcategory, "amount_minor": amount, "category_node_id": node}
        for category, subcategory, amount, node in db.execute(
            """SELECT category_id, subcategory_id, amount_minor, category_node_id FROM receipt_split_allocations
               WHERE decision_id = ? ORDER BY ordinal""",
            (result["decision_id"],),
        )
    ]
    return row[0], result


def legacy_projection(split: dict) -> dict:
    grouped = {}
    for allocation in split["allocations"]:
        key = allocation["category_id"], allocation["subcategory_id"]
        grouped[key] = grouped.get(key, 0) + allocation["amount_minor"]
    if len(grouped) < 2:
        raise SplitError(409, "receipt_split_requires_category_tree")
    return split | {"allocations": [
        {"category_id": category, "subcategory_id": subcategory, "amount_minor": amount}
        for (category, subcategory), amount in grouped.items()
    ]}


def read_split(db: sqlite3.Connection, transaction_id: str, *, category_aware: bool = False) -> dict | None:
    stored = stored_split(db, transaction_id)
    if stored is None:
        return None
    _, split = stored
    return split if category_aware else legacy_projection(split)


def approved_link(path: Path, transaction_id: str, evidence_id: str) -> bool:
    with closing(sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)) as db:
        return db.execute(
            """SELECT 1 FROM receipt_link AS link
               JOIN receipt_alias AS alias USING (evidence_id)
               JOIN receipt_submission AS submission USING (submitted_id)
               WHERE link.transaction_id = ? AND link.evidence_id = ? LIMIT 1""",
            (transaction_id, evidence_id),
        ).fetchone() is not None


def store_split(db: sqlite3.Connection, receipt_db: Path, decision_id: str, body: dict,
                *, category_aware: bool = False) -> tuple[dict, bool]:
    """Validate and persist inside the caller's immediate transaction."""
    transaction_id, evidence_id, currency = (body[key] for key in ("transaction_id", "evidence_id", "currency"))
    prior_id = db.execute("SELECT transaction_id FROM receipt_split_decisions WHERE decision_id = ?",
                          (decision_id,)).fetchone()
    version = 2 if category_aware else 1
    saved = stored_split(db, transaction_id)
    if saved is not None:
        saved_version, prior = saved
        if saved_version == version and prior["decision_id"] == decision_id:
            if not category_aware:
                prior = legacy_projection(prior)
            if all(prior[key] == body[key] for key in ("evidence_id", "currency", "allocations")):
                return prior, False
        raise SplitError(409, "receipt_split_conflict")
    if prior_id is not None:
        raise SplitError(409, "receipt_split_conflict")
    expense = db.execute(
        """SELECT amount_minor, currency FROM transactions
           WHERE transaction_id = ? AND kind = 'expense' AND status = 'confirmed'""",
        (transaction_id,),
    ).fetchone()
    cross_currency_link = db.execute(
        "SELECT 1 FROM cross_currency_links WHERE transaction_id = ? AND evidence_id = ?",
        (transaction_id, evidence_id),
    ).fetchone()
    if expense is None or (cross_currency_link is None and not approved_link(receipt_db, transaction_id, evidence_id)):
        raise SplitError(404, "receipt_split_target_missing")
    if currency != expense[1]:
        raise SplitError(422, "receipt_split_currency_mismatch")
    if sum(allocation["amount_minor"] for allocation in body["allocations"]) != expense[0]:
        raise SplitError(422, "receipt_split_sum_mismatch")
    for allocation in body["allocations"]:
        validate_assignment_node(db, allocation["category_id"], allocation.get("category_node_id"))
    db.execute("""INSERT INTO receipt_split_decisions
                  (decision_id, transaction_id, evidence_id, currency, expense_total_minor, write_version)
                  VALUES (?, ?, ?, ?, ?, ?)""",
               (decision_id, transaction_id, evidence_id, currency, expense[0], version))
    db.executemany("""INSERT INTO receipt_split_allocations
                      (decision_id, ordinal, category_id, subcategory_id, amount_minor, category_node_id)
                      VALUES (?, ?, ?, ?, ?, ?)""", (
        (decision_id, ordinal, allocation["category_id"], allocation["subcategory_id"],
         allocation["amount_minor"], allocation.get("category_node_id"))
        for ordinal, allocation in enumerate(body["allocations"])
    ))
    return read_split(db, transaction_id, category_aware=category_aware), True


def verify_splits(db: sqlite3.Connection) -> None:
    if db.execute("PRAGMA user_version").fetchone()[0] < 14:
        return
    invalid_totals = db.execute(
        """SELECT 1 FROM receipt_split_decisions AS d
           JOIN transactions AS t USING (transaction_id)
           LEFT JOIN receipt_split_allocations AS a USING (decision_id)
           GROUP BY d.decision_id
           HAVING t.kind != 'expense' OR t.status != 'confirmed' OR d.currency != t.currency
               OR d.expense_total_minor != t.amount_minor OR sum(a.amount_minor) IS NOT d.expense_total_minor
               OR count(a.ordinal) NOT BETWEEN 2 AND 100 OR min(a.ordinal) != 0
               OR max(a.ordinal) != count(a.ordinal) - 1
           LIMIT 1"""
    ).fetchone()
    invalid_nodes = db.execute(
        """SELECT 1 FROM receipt_split_allocations AS a
           JOIN receipt_split_decisions AS d USING (decision_id)
           JOIN category_tree_nodes AS n ON n.node_id = a.category_node_id
           WHERE d.write_version != 2 OR a.category_id != n.legacy_category_id
           LIMIT 1"""
    ).fetchone()
    duplicates = db.execute(
        """SELECT 1 FROM receipt_split_allocations
           GROUP BY decision_id, category_id, subcategory_id, category_node_id HAVING count(*) > 1
           LIMIT 1"""
    ).fetchone()
    if invalid_totals or invalid_nodes or duplicates:
        raise ValueError("Invalid receipt split allocation history")
