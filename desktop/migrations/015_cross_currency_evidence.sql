CREATE TABLE posted_card_debits (
    debit_id TEXT PRIMARY KEY,
    evidence_id TEXT NOT NULL UNIQUE REFERENCES bank_alert_candidates(evidence_id),
    transaction_id TEXT NOT NULL UNIQUE REFERENCES transactions(transaction_id),
    posted_on TEXT,
    fee_minor INTEGER CHECK (fee_minor > 0),
    fee_treatment TEXT CHECK (fee_treatment IN ('included_in_debit', 'separate_posting')),
    reference_namespace TEXT,
    reference_token TEXT,
    CHECK ((fee_minor IS NULL) = (fee_treatment IS NULL)),
    CHECK ((reference_namespace IS NULL) = (reference_token IS NULL))
) STRICT;
CREATE INDEX posted_card_debits_reference ON posted_card_debits(reference_namespace, reference_token);

CREATE TABLE cross_currency_receipt_references (
    evidence_id TEXT PRIMARY KEY,
    reference_namespace TEXT NOT NULL,
    reference_token TEXT NOT NULL
) STRICT;

CREATE TABLE cross_currency_links (
    decision_id TEXT PRIMARY KEY,
    transaction_id TEXT NOT NULL UNIQUE REFERENCES transactions(transaction_id),
    evidence_id TEXT NOT NULL UNIQUE,
    debit_evidence_id TEXT NOT NULL UNIQUE REFERENCES posted_card_debits(evidence_id),
    account_id TEXT NOT NULL,
    request_json TEXT NOT NULL,
    response_json TEXT NOT NULL
) STRICT;
