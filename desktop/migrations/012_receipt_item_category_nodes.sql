ALTER TABLE receipt_item_decisions ADD COLUMN category_node_id TEXT
    REFERENCES category_tree_nodes(node_id)
    CHECK (category_node_id IS NULL OR action = 'remember');

ALTER TABLE receipt_item_decisions ADD COLUMN acknowledged_node_id TEXT
    REFERENCES category_tree_nodes(node_id);
