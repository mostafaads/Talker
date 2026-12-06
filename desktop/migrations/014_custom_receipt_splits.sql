ALTER TABLE receipt_split_decisions ADD COLUMN write_version INTEGER NOT NULL DEFAULT 1
    CHECK (write_version IN (1, 2));
ALTER TABLE receipt_split_allocations ADD COLUMN category_node_id TEXT REFERENCES category_tree_nodes(node_id)
    CHECK (category_node_id IS NULL OR subcategory_id IS NULL);

DROP VIEW expense_category_contributions;
CREATE VIEW expense_category_contributions AS
    SELECT t.transaction_id, t.occurred_at, t.currency, t.category_id, NULL AS subcategory_id,
           t.amount_minor, t.category_node_id
    FROM transactions AS t
    WHERE t.status = 'confirmed' AND t.kind = 'expense'
        AND NOT EXISTS (SELECT 1 FROM receipt_split_decisions AS d WHERE d.transaction_id = t.transaction_id)
    UNION ALL
    SELECT t.transaction_id, t.occurred_at, d.currency, a.category_id, a.subcategory_id,
           a.amount_minor, a.category_node_id
    FROM transactions AS t
    JOIN receipt_split_decisions AS d USING (transaction_id)
    JOIN receipt_split_allocations AS a USING (decision_id)
    WHERE t.status = 'confirmed' AND t.kind = 'expense';
