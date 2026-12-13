ALTER TABLE transactions ADD COLUMN category_node_id TEXT REFERENCES category_tree_nodes(node_id)
    CHECK (category_node_id IS NULL OR kind = 'expense');
ALTER TABLE category_decisions ADD COLUMN previous_category_node_id TEXT REFERENCES category_tree_nodes(node_id);
ALTER TABLE category_decisions ADD COLUMN category_node_id TEXT REFERENCES category_tree_nodes(node_id);

CREATE TABLE transaction_feed_v3 (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
    transaction_id TEXT NOT NULL REFERENCES transactions(transaction_id),
    entry_id TEXT NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(16))))
) STRICT;
CREATE INDEX transaction_feed_v3_history ON transaction_feed_v3(transaction_id, sequence DESC);

INSERT INTO transaction_feed_v3 (transaction_id)
    SELECT transaction_id FROM transaction_feed ORDER BY sequence;

CREATE TRIGGER append_v3_transaction_change AFTER INSERT ON transaction_feed
BEGIN
    INSERT INTO transaction_feed_v3 (transaction_id) VALUES (NEW.transaction_id);
END;

CREATE TRIGGER append_v3_category_revision AFTER UPDATE OF category_revision ON transactions
WHEN OLD.category_revision IS NOT NEW.category_revision AND OLD.category_id IS NEW.category_id
BEGIN
    INSERT INTO transaction_feed_v3 (transaction_id) VALUES (NEW.transaction_id);
END;

CREATE TRIGGER append_v3_receipt_split AFTER INSERT ON receipt_split_decisions
BEGIN
    INSERT INTO transaction_feed_v3 (transaction_id) VALUES (NEW.transaction_id);
END;
