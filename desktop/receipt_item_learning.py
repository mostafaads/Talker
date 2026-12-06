"""Keep reversible item category suggestions separate from reviewed ledger entries."""
from hashlib import sha256
import json
import sqlite3
from typing import NamedTuple

from . import category_tree
from .category_review import CategoryConflict, merchant_key
from .receipt_line_items import PRIVATE_TEXT
from .receipts import check_id, safe_label, valid_gtin


class OptInRequired(ValueError):
    """Remember requires an explicit opt-in."""


class Decision(NamedTuple):
    item_key: str
    match_type: str
    action: str
    category_id: str | None
    expected_revision: str | None
    target_decision_id: str | None
    category_node_id: str | None


def normalized_label(value: object) -> str:
    if not isinstance(value, str) or safe_label(value) is None:
        raise ValueError("Invalid item label")
    label = merchant_key(value)
    if safe_label(label) is None or PRIVATE_TEXT.search(label):
        raise ValueError("Invalid item label")
    return label


def identify(item: object) -> tuple[str, str]:
    if not isinstance(item, dict):
        raise ValueError("Expected an item object")
    if item.keys() == {"barcode"} and valid_gtin(item["barcode"]):
        parts = ("barcode", item["barcode"])
    elif item.keys() == {"merchant", "product"}:
        parts = ("merchant_product", normalized_label(item["merchant"]), normalized_label(item["product"]))
    else:
        raise ValueError("Invalid item identity")
    key = sha256(b"talker.receipt-item.v1\x00" + json.dumps(parts).encode("ascii")).hexdigest()
    return key, parts[0]


def validate_decision(body: object, categories: set[str], *, category_aware: bool = False) -> Decision:
    common = {"action", "approved", "item", "expected_revision"}
    if not isinstance(body, dict) or body.get("approved") is not True:
        raise ValueError("Expected an approved item decision")
    action = body.get("action")
    category = target = node = None
    if action == "remember":
        fields = common | {"learn", "category_id"}
        if category_aware and "category_node_id" in body:
            fields.add("category_node_id")
            node = body["category_node_id"]
            if node is not None:
                check_id(node)
        if body.keys() != fields:
            raise ValueError("Invalid remember fields")
        if body["learn"] is False:
            raise OptInRequired
        category = body["category_id"]
        if body["learn"] is not True or not isinstance(category, str) or category not in categories:
            raise ValueError("Invalid remember decision")
    elif action == "undo" and body.keys() == common | {"undo_decision_id"}:
        target = body["undo_decision_id"]
        check_id(target)
    else:
        raise ValueError("Invalid item decision")
    revision = body["expected_revision"]
    if revision is not None or action == "undo":
        check_id(revision)
    return Decision(*identify(body["item"]), action, category, revision, target, node)


def current(db: sqlite3.Connection, item_key: str) -> tuple[str | None, str | None]:
    return db.execute(
        """SELECT decision_id, active_rule_id FROM receipt_item_decisions
           WHERE item_key = ? ORDER BY sequence DESC LIMIT 1""", (item_key,),
    ).fetchone() or (None, None)


def suggestion(db: sqlite3.Connection, rule: str | None, *, category_aware: bool = False) -> dict | None:
    if rule is None:
        return None
    category, match_type, node = db.execute(
        """SELECT d.category_id, d.match_type, n.node_id
           FROM receipt_item_decisions AS d
           LEFT JOIN category_tree_nodes AS n ON n.node_id = d.category_node_id AND n.archived = 0
           WHERE d.decision_id = ?""", (rule,),
    ).fetchone()
    result = {"category_id": category, "rule_version": rule, "reason": f"remembered_{match_type}"}
    if category_aware:
        result["category_node_id"] = node
    return result


def lookup(db: sqlite3.Connection, body: object, *, category_aware: bool = False) -> dict:
    if not isinstance(body, dict) or body.keys() != {"item"}:
        raise ValueError("Expected a single item")
    key, _ = identify(body["item"])
    revision, active = current(db, key)
    return {"revision": revision, "suggestion": suggestion(db, active, category_aware=category_aware)}


def store(db: sqlite3.Connection, identifier: str, decision: Decision,
          *, category_aware: bool = False) -> tuple[dict, bool]:
    """Apply or replay one decision while the caller holds a write transaction."""
    prior = db.execute(
        """SELECT item_key, match_type, action, category_id, expected_revision, target_decision_id,
                  category_node_id, active_rule_id, acknowledged_node_id
           FROM receipt_item_decisions WHERE decision_id = ?""", (identifier,),
    ).fetchone()
    if prior is not None:
        if prior[:-2] != decision:
            raise CategoryConflict("receipt_item_decision_conflict")
        active, acknowledged_node = prior[-2:]
    else:
        revision, previous = current(db, decision.item_key)
        if revision != decision.expected_revision:
            raise CategoryConflict("receipt_item_revision_conflict", current_revision=revision)
        if decision.category_node_id is not None:
            _, _, _, fallback, _, archived, _ = category_tree.node_row(db, decision.category_node_id)
            if archived:
                raise CategoryConflict("receipt_item_category_archived")
            if fallback != decision.category_id:
                raise CategoryConflict("receipt_item_category_mismatch")
        active = identifier
        acknowledged_node = decision.category_node_id
        if decision.action == "undo":
            if previous != decision.target_decision_id:
                raise CategoryConflict("receipt_item_undo_unavailable")
            active, = db.execute(
                "SELECT previous_rule_id FROM receipt_item_decisions WHERE decision_id = ?", (previous,),
            ).fetchone()
            effective = suggestion(db, active, category_aware=True)
            acknowledged_node = effective["category_node_id"] if effective else None
        db.execute(
            """INSERT INTO receipt_item_decisions (
                   decision_id, item_key, match_type, action, category_id, expected_revision,
                   target_decision_id, category_node_id, previous_rule_id, active_rule_id, acknowledged_node_id
               ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
            (identifier, *decision, previous, active, acknowledged_node),
        )
    effective = suggestion(db, active)
    if category_aware and effective is not None:
        effective["category_node_id"] = acknowledged_node
    return {
        "decision_id": identifier, "action": decision.action, "revision": identifier,
        "suggestion": effective,
    }, prior is None


def verify_category_references(db: sqlite3.Connection) -> None:
    if db.execute("PRAGMA user_version").fetchone()[0] < 12:
        return
    invalid = db.execute(
        """SELECT 1 FROM receipt_item_decisions AS d
           LEFT JOIN category_tree_nodes AS n ON n.node_id = d.category_node_id
           LEFT JOIN receipt_item_decisions AS active ON active.decision_id = d.active_rule_id
           WHERE (d.category_node_id IS NOT NULL AND d.category_id IS NOT n.legacy_category_id)
              OR (d.action = 'remember' AND d.acknowledged_node_id IS NOT d.category_node_id)
              OR (d.acknowledged_node_id IS NOT NULL AND d.acknowledged_node_id IS NOT active.category_node_id)
           LIMIT 1"""
    ).fetchone()
    if invalid:
        raise ValueError("Invalid remembered category reference")
