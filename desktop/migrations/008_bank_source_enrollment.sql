CREATE TABLE bank_source_enrollments (
    enrollment_id TEXT PRIMARY KEY,
    provider TEXT NOT NULL CHECK (provider IN ('nbe','valu')),
    channel TEXT NOT NULL CHECK (channel = 'sms')
) STRICT;

CREATE TABLE bank_source_audit (
    decision_id TEXT PRIMARY KEY,
    enrollment_id TEXT NOT NULL REFERENCES bank_source_enrollments(enrollment_id),
    action TEXT NOT NULL CHECK (action IN ('activate','revoke')),
    requested_account_id TEXT,
    source_id TEXT NOT NULL,
    account_id TEXT NOT NULL,
    recorded_at TEXT NOT NULL,
    UNIQUE(enrollment_id, action)
) STRICT;
CREATE UNIQUE INDEX bank_source_id_unique ON bank_source_audit(source_id) WHERE action = 'activate';
CREATE INDEX bank_source_account_lookup ON bank_source_audit(account_id);
