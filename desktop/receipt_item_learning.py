"""Keep reversible item category suggestions separate from reviewed ledger entries."""
from hashlib import sha256
import json
import sqlite3
from typing import NamedTuple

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


def validate_decision(body: object, categories: set[str]) -> Decision:
    common = {"action", "approved", "item", "expected_revision"}
    if not isinstance(body, dict) or body.get("approved") is not True:
        raise ValueError("Expected an approved item decision")
    action = body.get("action")
    category = target = None
    if action == "remember" and body.keys() == common | {"learn", "category_id"}:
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
    return Decision(*identify(body["item"]), action, category, revision, target)


def current(db: sqlite3.Connection, item_key: str) -> tuple[str | None, str | None]:
    return db.execute(
        """SELECT decision_id, active_rule_id FROM receipt_item_decisions
           WHERE item_key = ? ORDER BY sequence DESC LIMIT 1""", (item_key,),
    ).fetchone() or (None, None)


def suggestion(db: sqlite3.Connection, rule: str | None) -> dict | None:
    if rule is None:
        return None
    category, match_type = db.execute(
        "SELECT category_id, match_type FROM receipt_item_decisions WHERE decision_id = ?", (rule,),
    ).fetchone()
    return {"category_id": category, "rule_version": rule, "reason": f"remembered_{match_type}"}


def lookup(db: sqlite3.Connection, body: object) -> dict:
    if not isinstance(body, dict) or body.keys() != {"item"}:
        raise ValueError("Expected a single item")
    key, _ = identify(body["item"])
    revision, active = current(db, key)
    return {"revision": revision, "suggestion": suggestion(db, active)}


def store(db: sqlite3.Connection, identifier: str, decision: Decision) -> tuple[dict, bool]:
    """Apply or replay one decision while the caller holds a write transaction."""
    prior = db.execute(
        """SELECT item_key, match_type, action, category_id, expected_revision, target_decision_id, active_rule_id
           FROM receipt_item_decisions WHERE decision_id = ?""", (identifier,),
    ).fetchone()
    if prior is not None:
        if prior[:-1] != decision:
            raise CategoryConflict("receipt_item_decision_conflict")
        active = prior[-1]
    else:
        revision, previous = current(db, decision.item_key)
        if revision != decision.expected_revision:
            raise CategoryConflict("receipt_item_revision_conflict", current_revision=revision)
        active = identifier
        if decision.action == "undo":
            if previous != decision.target_decision_id:
                raise CategoryConflict("receipt_item_undo_unavailable")
            active, = db.execute(
                "SELECT previous_rule_id FROM receipt_item_decisions WHERE decision_id = ?", (previous,),
            ).fetchone()
        db.execute(
            """INSERT INTO receipt_item_decisions (
                   decision_id, item_key, match_type, action, category_id, expected_revision,
                   target_decision_id, previous_rule_id, active_rule_id
               ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""", (identifier, *decision, previous, active),
        )
    return {
        "decision_id": identifier, "action": decision.action, "revision": identifier,
        "suggestion": suggestion(db, active),
    }, prior is None
