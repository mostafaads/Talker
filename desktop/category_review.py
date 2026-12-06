"""Record explicit and reversible category review decisions."""
from datetime import datetime, timezone
import json
import sqlite3
from unicodedata import normalize


UNCATEGORIZED = "uncategorized"
CATEGORIES = {
    "groceries", "dining", "transport", "bills", "shopping", "health",
    "entertainment", "other", UNCATEGORIZED,
}


class TransactionMissing(Exception):
    """The requested transaction is not in the ledger."""


class AssignmentNodeMissing(Exception):
    """The selected category node is absent from the ledger."""


class CategoryConflict(Exception):
    def __init__(self, error: str, **detail: str | None):
        self.body = {"error": error, **detail}


def expense(db: sqlite3.Connection, transaction_id: str) -> sqlite3.Row:
    db.row_factory = sqlite3.Row
    row = db.execute(
        """SELECT category_id, category_node_id, label, kind, category_revision, active_category_decision_id
           FROM transactions WHERE transaction_id = ?""",
        (transaction_id,),
    ).fetchone()
    if row is None:
        raise TransactionMissing
    if row["kind"] != "expense":
        raise ValueError("Only expenses have reviewable categories")
    return row


def validate_assignment_node(db: sqlite3.Connection, category_id: str, node_id: str | None) -> None:
    if node_id is None:
        return
    node = db.execute(
        "SELECT legacy_category_id, archived FROM category_tree_nodes WHERE node_id = ?", (node_id,),
    ).fetchone()
    if node is None:
        raise AssignmentNodeMissing
    fallback, archived = node
    if archived:
        raise CategoryConflict("category_node_archived")
    if fallback != category_id:
        raise CategoryConflict("category_node_fallback_mismatch")


def merchant_key(label: str) -> str:
    return " ".join(normalize("NFKC", label).casefold().split())


def suggestion(db: sqlite3.Connection, transaction_id: str, current: sqlite3.Row) -> dict | None:
    rule = db.execute(
        """SELECT d.decision_id, d.category_id
           FROM category_decisions AS d JOIN transactions AS t
                ON t.active_category_decision_id = d.decision_id AND t.transaction_id = d.transaction_id
           WHERE d.merchant_key = ? AND d.transaction_id <> ?
           ORDER BY d.rowid DESC LIMIT 1""",
        (merchant_key(current["label"]), transaction_id),
    ).fetchone()
    if rule is None or rule["category_id"] == current["category_id"]:
        return None
    return {"category_id": rule["category_id"], "rule_version": rule["decision_id"],
            "reason": "confirmed_merchant_correction"}


def review(db: sqlite3.Connection, transaction_id: str, *, category_aware: bool = False) -> dict:
    current = expense(db, transaction_id)
    result = {
        "transaction_id": transaction_id,
        "category_id": current["category_id"],
        "revision": current["category_revision"],
        "undo_decision_id": current["active_category_decision_id"],
        "suggestion": suggestion(db, transaction_id, current),
    }
    if category_aware:
        result["category_node_id"] = current["category_node_id"]
    return result


def acknowledge(row: sqlite3.Row, *, category_aware: bool) -> dict:
    result = {
        "decision_id": row["decision_id"],
        "transaction_id": row["transaction_id"],
        "action": row["action"],
        "previous_category_id": row["previous_category_id"],
        "category_id": row["category_id"],
        "revision": row["decision_id"],
    }
    if category_aware:
        result.update(previous_category_node_id=row["previous_category_node_id"],
                      category_node_id=row["category_node_id"])
    return result


def commit(db: sqlite3.Connection, decision_id: str, request: dict) -> tuple[dict, bool]:
    db.row_factory = sqlite3.Row
    category_aware = "approved" in request
    payload = json.dumps(request, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
    prior = db.execute("SELECT * FROM category_decisions WHERE decision_id = ?", (decision_id,)).fetchone()
    if prior is not None:
        if prior["payload"] != payload:
            raise CategoryConflict("category_decision_id_conflict")
        return acknowledge(prior, category_aware=category_aware), False

    transaction_id = request["transaction_id"]
    current = expense(db, transaction_id)
    if current["category_revision"] != request["expected_revision"]:
        raise CategoryConflict("category_revision_conflict", current_revision=current["category_revision"])
    action = request["action"]
    previous_active = current["active_category_decision_id"]
    learned_merchant = None
    if action == "correct":
        category_id = request["category_id"]
        node_id = request.get("category_node_id")
        validate_assignment_node(db, category_id, node_id)
        if category_id == current["category_id"] and (
            not category_aware or node_id == current["category_node_id"]
        ):
            raise ValueError("No category change")
        rule_version = request.get("suggestion_rule_version")
        if rule_version is not None:
            candidate = suggestion(db, transaction_id, current)
            if candidate is None or (candidate["rule_version"], candidate["category_id"]) != (rule_version, category_id):
                raise CategoryConflict("category_suggestion_changed")
        active = decision_id
        if request.get("learn", False):
            learned_merchant = merchant_key(current["label"])
    else:
        if previous_active is None or request["undo_decision_id"] != previous_active:
            raise CategoryConflict("category_undo_unavailable")
        target = db.execute(
            """SELECT previous_category_id, previous_category_node_id, previous_active_decision_id
               FROM category_decisions WHERE decision_id = ?""",
            (previous_active,),
        ).fetchone()
        category_id, node_id, active = target

    saved = db.execute(
        """INSERT INTO category_decisions (decision_id, transaction_id, action, payload,
               previous_category_id, category_id, previous_active_decision_id, merchant_key, recorded_at,
               previous_category_node_id, category_node_id)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING *""",
        (decision_id, transaction_id, action, payload, current["category_id"], category_id,
         previous_active, learned_merchant, datetime.now(timezone.utc).isoformat(),
         current["category_node_id"], node_id),
    ).fetchone()
    db.execute(
        """UPDATE transactions
           SET category_id = ?, category_node_id = ?, category_revision = ?, active_category_decision_id = ?
           WHERE transaction_id = ?""",
        (category_id, node_id, decision_id, active, transaction_id),
    )
    return acknowledge(saved, category_aware=category_aware), True


def verify_assignments(db: sqlite3.Connection) -> None:
    if db.execute("PRAGMA user_version").fetchone()[0] < 13:
        return
    invalid = db.execute(
        """SELECT 1 FROM (
               SELECT category_node_id AS node_id, category_id FROM transactions
               UNION ALL SELECT category_node_id, category_id FROM category_decisions
               UNION ALL SELECT previous_category_node_id, previous_category_id FROM category_decisions
           ) AS assignment LEFT JOIN category_tree_nodes AS n USING (node_id)
           WHERE assignment.node_id IS NOT NULL AND assignment.category_id IS NOT n.legacy_category_id
           LIMIT 1"""
    ).fetchone()
    if invalid:
        raise ValueError("Invalid expense category assignment")
