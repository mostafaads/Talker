CREATE TABLE card_posting_evidence (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
    evidence_id TEXT NOT NULL UNIQUE,
    debit_id TEXT NOT NULL,
    account_id TEXT NOT NULL,
    provider TEXT NOT NULL,
    stage TEXT NOT NULL CHECK (stage IN ('authorized', 'posted')),
    currency TEXT NOT NULL,
    amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
    merchant_key TEXT,
    cairo_day TEXT,
    reference_namespace TEXT,
    reference_token TEXT,
    payload TEXT NOT NULL,
    CHECK ((reference_namespace IS NULL) = (reference_token IS NULL))
) STRICT;
CREATE INDEX card_posting_lifecycle ON card_posting_evidence(debit_id, sequence);
CREATE INDEX card_posting_duplicate_scope ON card_posting_evidence(account_id, stage);

CREATE TABLE card_posting_confirmation (
    decision_id TEXT PRIMARY KEY,
    debit_id TEXT NOT NULL UNIQUE REFERENCES posted_card_debits(debit_id),
    evidence_id TEXT NOT NULL UNIQUE REFERENCES card_posting_evidence(evidence_id),
    transaction_id TEXT NOT NULL UNIQUE REFERENCES transactions(transaction_id),
    request_json TEXT NOT NULL,
    response_json TEXT NOT NULL
) STRICT;
