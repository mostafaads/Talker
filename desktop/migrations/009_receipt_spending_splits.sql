CREATE TABLE receipt_split_decisions (
    decision_id TEXT PRIMARY KEY,
    transaction_id TEXT NOT NULL UNIQUE REFERENCES transactions(transaction_id),
    evidence_id TEXT NOT NULL,
    currency TEXT NOT NULL,
    expense_total_minor INTEGER NOT NULL CHECK (expense_total_minor > 0)
) STRICT;

CREATE TABLE receipt_split_allocations (
    decision_id TEXT NOT NULL REFERENCES receipt_split_decisions(decision_id),
    ordinal INTEGER NOT NULL CHECK (ordinal >= 0),
    category_id TEXT NOT NULL,
    subcategory_id TEXT,
    amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
    PRIMARY KEY (decision_id, ordinal)
) STRICT;

CREATE VIEW expense_category_contributions AS
    SELECT t.transaction_id, t.occurred_at, t.currency, t.category_id, NULL AS subcategory_id, t.amount_minor
    FROM transactions AS t
    WHERE t.status = 'confirmed' AND t.kind = 'expense'
        AND NOT EXISTS (SELECT 1 FROM receipt_split_decisions AS d WHERE d.transaction_id = t.transaction_id)
    UNION ALL
    SELECT t.transaction_id, t.occurred_at, d.currency, a.category_id, a.subcategory_id, a.amount_minor
    FROM transactions AS t
    JOIN receipt_split_decisions AS d USING (transaction_id)
    JOIN receipt_split_allocations AS a USING (decision_id)
    WHERE t.status = 'confirmed' AND t.kind = 'expense';
