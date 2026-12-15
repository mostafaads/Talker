"""Owner-approved category taxonomy, independent of expense and receipt decisions."""
import json
import sqlite3
from unicodedata import category

from .category_review import CATEGORIES, CategoryConflict, merchant_key
from .receipts import check_id


MAX_DEPTH = 8


class NodeMissing(Exception):
    """An explicitly referenced category node does not exist."""


def canonical_label(value: object) -> str:
    if not isinstance(value, str) or any(category(char) in ("Cc", "Cf", "Cs") for char in value):
        raise ValueError("Invalid category label")
    label = " ".join(value.split())
    key = merchant_key(label)
    if not 1 <= len(label) <= 80 or not key or "/" in key or "\\" in key:
        raise ValueError("Invalid category label")
    return label


def validate_decision(body: object) -> dict:
    common = {"approved", "action", "node_id", "expected_revision"}
    if not isinstance(body, dict) or not common <= body.keys() or body["approved"] is not True:
        raise ValueError("An explicit category tree approval is required")
    check_id(body["node_id"])
    action = body["action"]
    revision = body["expected_revision"]
    if action == "create":
        fields = common | {"label", "parent_id"}
        if "parent_id" not in body or revision is not None:
            raise ValueError("Invalid category creation")
        parent = body["parent_id"]
        if parent is None:
            fields.add("legacy_category_id")
            fallback = body.get("legacy_category_id")
            if not isinstance(fallback, str) or fallback not in CATEGORIES:
                raise ValueError("Invalid root category projection")
        else:
            check_id(parent)
    elif action in ("rename", "archive"):
        check_id(revision)
        fields = common | {"label"} if action == "rename" else common
    else:
        raise ValueError("Invalid category action")
    if body.keys() != fields:
        raise ValueError("Unexpected category tree fields")
    if "label" in fields:
        return body | {"label": canonical_label(body["label"])}
    return body


def node_row(db: sqlite3.Connection, node_id: str) -> sqlite3.Row:
    row = db.execute(
        """SELECT node_id, parent_id, label, legacy_category_id, depth, archived, revision
           FROM category_tree_nodes WHERE node_id = ?""", (node_id,),
    ).fetchone()
    if row is None:
        raise NodeMissing
    return row


def check_sibling(db: sqlite3.Connection, node: str, parent: str | None, label: str) -> None:
    if db.execute(
        """SELECT 1 FROM category_tree_nodes
           WHERE COALESCE(parent_id, '') = COALESCE(?, '') AND label_key = ? AND node_id <> ?""",
        (parent, merchant_key(label), node),
    ).fetchone():
        raise CategoryConflict("category_tree_label_conflict")


def create_node(db: sqlite3.Connection, identifier: str, body: dict) -> None:
    node, parent, label = body["node_id"], body["parent_id"], body["label"]
    if db.execute("SELECT 1 FROM category_tree_nodes WHERE node_id = ?", (node,)).fetchone():
        raise CategoryConflict("category_tree_node_exists")
    if parent is None:
        depth, fallback = 1, body["legacy_category_id"]
    else:
        parent_row = node_row(db, parent)
        if parent_row["archived"]:
            raise CategoryConflict("category_tree_parent_archived")
        depth, fallback = parent_row["depth"] + 1, parent_row["legacy_category_id"]
        if depth > MAX_DEPTH:
            raise ValueError("Category tree is too deep")
    check_sibling(db, node, parent, label)
    db.execute(
        """INSERT INTO category_tree_nodes
           (node_id, parent_id, label, label_key, legacy_category_id, depth, archived, revision)
           VALUES (?, ?, ?, ?, ?, ?, 0, ?)""",
        (node, parent, label, merchant_key(label), fallback, depth, identifier),
    )


def update_node(db: sqlite3.Connection, identifier: str, body: dict) -> None:
    node = body["node_id"]
    row = node_row(db, node)
    if row["revision"] != body["expected_revision"]:
        raise CategoryConflict("category_tree_revision_conflict", current_revision=row["revision"])
    if row["archived"]:
        raise CategoryConflict("category_tree_node_archived")
    if body["action"] == "rename":
        label = body["label"]
        if label == row["label"]:
            raise ValueError("Category label is unchanged")
        check_sibling(db, node, row["parent_id"], label)
        db.execute("UPDATE category_tree_nodes SET label = ?, label_key = ?, revision = ? WHERE node_id = ?",
                   (label, merchant_key(label), identifier, node))
    else:
        if db.execute(
            "SELECT 1 FROM category_tree_nodes WHERE parent_id = ? AND archived = 0", (node,),
        ).fetchone():
            raise CategoryConflict("category_tree_active_children")
        db.execute("UPDATE category_tree_nodes SET archived = 1, revision = ? WHERE node_id = ?", (identifier, node))


def commit(db: sqlite3.Connection, identifier: str, body: dict) -> tuple[dict, bool]:
    """Apply one approved decision while the caller holds a write transaction."""
    db.row_factory = sqlite3.Row
    payload = json.dumps(body, sort_keys=True)
    existing = db.execute(
        "SELECT request_json, response_json FROM category_tree_decisions WHERE decision_id = ?", (identifier,),
    ).fetchone()
    if existing is not None:
        if existing["request_json"] != payload:
            raise CategoryConflict("category_tree_decision_conflict")
        return json.loads(existing["response_json"]), False
    action, node_id = body["action"], body["node_id"]
    if action == "create":
        create_node(db, identifier, body)
    else:
        update_node(db, identifier, body)
    row = node_row(db, node_id)
    node = {
        "id": node_id, "parent_id": row["parent_id"], "label": row["label"],
        "legacy_category_id": row["legacy_category_id"], "archived": bool(row["archived"]),
    }
    result = {"decision_id": identifier, "action": action, "node": node, "revision": identifier}
    db.execute(
        "INSERT INTO category_tree_decisions (decision_id, node_id, request_json, response_json) VALUES (?, ?, ?, ?)",
        (identifier, node_id, payload, json.dumps(result)),
    )
    return result, True


def verify(db: sqlite3.Connection) -> None:
    """Validate the added taxonomy in staged snapshots that contain schema 11."""
    if db.execute("PRAGMA user_version").fetchone()[0] < 11:
        return
    rows = db.execute(
        """SELECT n.label, n.label_key, n.legacy_category_id, n.depth, n.archived,
                  n.parent_id, p.legacy_category_id, p.depth, p.archived,
                  d.node_id, n.node_id
           FROM category_tree_nodes AS n
           LEFT JOIN category_tree_nodes AS p ON p.node_id = n.parent_id
           JOIN category_tree_decisions AS d ON d.decision_id = n.revision
           WHERE NOT EXISTS (
               SELECT 1 FROM category_tree_decisions AS newer
               WHERE newer.node_id = n.node_id AND newer.sequence > d.sequence
           )""",
    ).fetchall()
    if len(rows) != db.execute("SELECT count(*) FROM category_tree_nodes").fetchone()[0]:
        raise ValueError("Invalid category tree revision")
    for label, key, fallback, depth, archived, parent, parent_fallback, parent_depth, parent_archived, owner, node in rows:
        check_id(node)
        if canonical_label(label) != label or merchant_key(label) != key or fallback not in CATEGORIES or owner != node:
            raise ValueError("Invalid category tree node")
        if parent is None:
            valid_parent = depth == 1
        else:
            valid_parent = (parent_depth is not None and depth == parent_depth + 1
                            and fallback == parent_fallback and (archived or not parent_archived))
        if not valid_parent:
            raise ValueError("Invalid category tree parent or projection")
