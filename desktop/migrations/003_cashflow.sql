DROP TRIGGER append_transaction_feed;
ALTER TABLE transaction_feed RENAME TO previous_transaction_feed;
ALTER TABLE transactions RENAME TO previous_transactions;

CREATE TABLE income_sources (
    source_id TEXT PRIMARY KEY,
    label TEXT NOT NULL
) STRICT;

CREATE TABLE transactions (
    transaction_id TEXT PRIMARY KEY,
    event_id TEXT NOT NULL UNIQUE REFERENCES source_events(event_id),
    occurred_at TEXT NOT NULL,
    time_zone TEXT NOT NULL,
    label TEXT NOT NULL,
    amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
    currency TEXT NOT NULL,
    category_id TEXT CHECK (category_id IN ('groceries', 'dining', 'transport', 'bills',
                                  'shopping', 'health', 'entertainment', 'other', 'uncategorized')),
    source TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status = 'confirmed'),
    kind TEXT NOT NULL,
    income_source_id TEXT REFERENCES income_sources(source_id),
    refund_of_transaction_id TEXT REFERENCES transactions(transaction_id),
    transfer_id TEXT UNIQUE,
    from_account_ref TEXT,
    to_account_ref TEXT,
    CHECK (
        (kind = 'expense' AND source = 'manual_cash' AND category_id IS NOT NULL
            AND income_source_id IS NULL AND refund_of_transaction_id IS NULL AND transfer_id IS NULL)
        OR (kind = 'income' AND source = 'manual_income' AND category_id IS NULL
            AND income_source_id IS NOT NULL AND refund_of_transaction_id IS NULL AND transfer_id IS NULL)
        OR (kind = 'refund' AND source = 'manual_refund' AND category_id IS NULL
            AND income_source_id IS NULL AND refund_of_transaction_id IS NOT NULL AND transfer_id IS NULL)
        OR (kind = 'transfer' AND source = 'manual_transfer' AND category_id IS NULL
            AND income_source_id IS NULL AND refund_of_transaction_id IS NULL AND transfer_id IS NOT NULL)
    ),
    CHECK (
        (kind = 'transfer' AND from_account_ref IS NOT NULL AND to_account_ref IS NOT NULL
            AND from_account_ref <> to_account_ref)
        OR (kind <> 'transfer' AND from_account_ref IS NULL AND to_account_ref IS NULL)
    )
) STRICT;

INSERT INTO transactions (transaction_id, event_id, occurred_at, time_zone, label,
                          amount_minor, currency, category_id, source, status, kind)
    SELECT transaction_id, event_id, occurred_at, time_zone, merchant,
           amount_minor, currency, category_id, source, status, 'expense'
    FROM previous_transactions;

CREATE INDEX transaction_refunds ON transactions(refund_of_transaction_id)
    WHERE refund_of_transaction_id IS NOT NULL;

CREATE TABLE transaction_feed (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
    transaction_id TEXT NOT NULL UNIQUE REFERENCES transactions(transaction_id)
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
DROP TABLE previous_transactions;

CREATE TRIGGER append_transaction_feed AFTER INSERT ON transactions
BEGIN
    INSERT INTO transaction_feed (transaction_id) VALUES (NEW.transaction_id);
END;
