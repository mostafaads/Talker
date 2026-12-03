ALTER TABLE transactions ADD COLUMN category_id TEXT NOT NULL DEFAULT 'uncategorized'
    CHECK (category_id IN ('groceries', 'dining', 'transport', 'bills', 'shopping',
                          'health', 'entertainment', 'other', 'uncategorized'));

CREATE TABLE ledger_identity (
    singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
    database_id TEXT NOT NULL
) STRICT;
INSERT INTO ledger_identity VALUES (1, lower(hex(randomblob(16))));

CREATE TABLE transaction_feed (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
    transaction_id TEXT NOT NULL UNIQUE REFERENCES transactions(transaction_id)
) STRICT;
INSERT INTO transaction_feed (transaction_id)
    SELECT transaction_id FROM transactions ORDER BY rowid;

CREATE TRIGGER append_transaction_feed AFTER INSERT ON transactions
BEGIN
    INSERT INTO transaction_feed (transaction_id) VALUES (NEW.transaction_id);
END;
