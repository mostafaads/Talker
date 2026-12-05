CREATE TABLE bank_reconciliation_decisions (
    decision_id TEXT PRIMARY KEY,
    transaction_id TEXT NOT NULL UNIQUE REFERENCES transactions(transaction_id),
    payload TEXT NOT NULL,
    recorded_at TEXT NOT NULL
) STRICT;

CREATE TABLE bank_reconciliation_evidence (
    evidence_id TEXT PRIMARY KEY REFERENCES bank_alert_candidates(evidence_id),
    decision_id TEXT NOT NULL REFERENCES bank_reconciliation_decisions(decision_id)
) STRICT;
CREATE INDEX bank_reconciliation_evidence_decision ON bank_reconciliation_evidence(decision_id);

CREATE VIEW bank_reconciliation_links AS
    SELECT d.transaction_id, e.evidence_id
    FROM bank_reconciliation_decisions AS d JOIN bank_reconciliation_evidence AS e USING (decision_id);
