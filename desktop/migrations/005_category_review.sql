CREATE TABLE category_decisions (
    decision_id TEXT PRIMARY KEY,
    transaction_id TEXT NOT NULL REFERENCES transactions(transaction_id),
    action TEXT NOT NULL CHECK (action IN ('correct', 'undo')),
    payload TEXT NOT NULL,
    previous_category_id TEXT NOT NULL,
    category_id TEXT NOT NULL,
    previous_active_decision_id TEXT REFERENCES category_decisions(decision_id),
    merchant_key TEXT,
    recorded_at TEXT NOT NULL
) STRICT;
CREATE INDEX learned_merchant ON category_decisions(merchant_key) WHERE merchant_key IS NOT NULL;

ALTER TABLE transactions ADD COLUMN category_revision TEXT REFERENCES category_decisions(decision_id);
ALTER TABLE transactions ADD COLUMN active_category_decision_id TEXT REFERENCES category_decisions(decision_id);

DROP TRIGGER append_transaction_feed;
ALTER TABLE transaction_feed RENAME TO previous_transaction_feed;
CREATE TABLE transaction_feed (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
    transaction_id TEXT NOT NULL REFERENCES transactions(transaction_id)
) STRICT;
INSERT INTO transaction_feed SELECT sequence, transaction_id FROM previous_transaction_feed;
INSERT INTO sqlite_sequence (name, seq)
    SELECT 'transaction_feed', 0 WHERE NOT EXISTS (
        SELECT 1 FROM sqlite_sequence WHERE name = 'transaction_feed'
    );
UPDATE sqlite_sequence SET seq = max(seq, coalesce(
    (SELECT seq FROM sqlite_sequence WHERE name = 'previous_transaction_feed'), 0
)) WHERE name = 'transaction_feed';
DROP TABLE previous_transaction_feed;
CREATE INDEX transaction_feed_history ON transaction_feed(transaction_id, sequence DESC);

CREATE TRIGGER append_transaction_feed AFTER INSERT ON transactions
BEGIN
    INSERT INTO transaction_feed (transaction_id) VALUES (NEW.transaction_id);
END;

CREATE TRIGGER append_category_change AFTER UPDATE OF category_id ON transactions
WHEN OLD.category_id IS NOT NEW.category_id
BEGIN
    INSERT INTO transaction_feed (transaction_id) VALUES (NEW.transaction_id);
END;
