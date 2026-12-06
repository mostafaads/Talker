CREATE TABLE bank_alert_candidates (
    evidence_id TEXT PRIMARY KEY,
    payload TEXT NOT NULL
) STRICT;

CREATE TABLE bank_alert_decisions (
    decision_id TEXT PRIMARY KEY,
    evidence_id TEXT NOT NULL UNIQUE REFERENCES bank_alert_candidates(evidence_id),
    transaction_id TEXT REFERENCES transactions(transaction_id),
    action TEXT NOT NULL CHECK (action IN ('dismiss', 'link_existing')),
    recorded_at TEXT NOT NULL,
    CHECK ((action = 'link_existing') = (transaction_id IS NOT NULL))
) STRICT;
CREATE INDEX bank_alert_export_links ON bank_alert_decisions(transaction_id, evidence_id)
    WHERE transaction_id IS NOT NULL;
