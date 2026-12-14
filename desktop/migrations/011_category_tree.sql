CREATE TABLE category_tree_nodes (
    node_id TEXT PRIMARY KEY NOT NULL,
    parent_id TEXT REFERENCES category_tree_nodes(node_id),
    label TEXT NOT NULL CHECK (length(label) BETWEEN 1 AND 80),
    label_key TEXT NOT NULL,
    legacy_category_id TEXT NOT NULL,
    depth INTEGER NOT NULL CHECK (depth BETWEEN 1 AND 8),
    archived INTEGER NOT NULL CHECK (archived IN (0, 1)),
    revision TEXT NOT NULL REFERENCES category_tree_decisions(decision_id) DEFERRABLE INITIALLY DEFERRED,
    CHECK (parent_id IS NULL OR parent_id <> node_id)
) STRICT;

CREATE UNIQUE INDEX category_tree_sibling_names ON category_tree_nodes(COALESCE(parent_id, ''), label_key);
CREATE INDEX category_tree_active_children ON category_tree_nodes(parent_id, archived);

CREATE TABLE category_tree_decisions (
    sequence INTEGER PRIMARY KEY,
    decision_id TEXT NOT NULL UNIQUE,
    node_id TEXT NOT NULL REFERENCES category_tree_nodes(node_id),
    request_json TEXT NOT NULL,
    response_json TEXT NOT NULL
) STRICT;

CREATE INDEX category_tree_node_history ON category_tree_decisions(node_id, sequence DESC);
