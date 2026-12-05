CREATE TABLE assets (
    asset_id TEXT PRIMARY KEY,
    label TEXT NOT NULL,
    asset_type TEXT NOT NULL,
    availability TEXT CHECK (availability IN ('readily_available', 'less_liquid')),
    revision INTEGER NOT NULL CHECK (revision > 0)
) STRICT;

CREATE TABLE asset_mutations (
    mutation_id TEXT PRIMARY KEY,
    asset_id TEXT NOT NULL REFERENCES assets(asset_id),
    payload TEXT NOT NULL,
    revision INTEGER NOT NULL CHECK (revision > 0)
) STRICT;

CREATE TABLE asset_valuations (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
    snapshot_id TEXT NOT NULL UNIQUE,
    asset_id TEXT NOT NULL REFERENCES assets(asset_id),
    valuation_date TEXT NOT NULL,
    amount_minor INTEGER NOT NULL CHECK (amount_minor >= 0),
    currency TEXT NOT NULL
) STRICT;
CREATE INDEX asset_valuation_history ON asset_valuations(asset_id, valuation_date DESC, sequence DESC);
