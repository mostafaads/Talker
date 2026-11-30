CREATE TABLE source_events (
    event_id TEXT PRIMARY KEY,
    payload TEXT NOT NULL,
    received_at TEXT NOT NULL
) STRICT;
CREATE TABLE transactions (
    transaction_id TEXT PRIMARY KEY,
    event_id TEXT NOT NULL UNIQUE REFERENCES source_events(event_id),
    occurred_at TEXT NOT NULL,
    time_zone TEXT NOT NULL,
    merchant TEXT NOT NULL,
    amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
    currency TEXT NOT NULL,
    source TEXT NOT NULL CHECK (source = 'manual_cash'),
    status TEXT NOT NULL CHECK (status = 'confirmed')
) STRICT;
