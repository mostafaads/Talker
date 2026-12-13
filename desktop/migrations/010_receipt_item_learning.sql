CREATE TABLE receipt_item_decisions (
    sequence INTEGER PRIMARY KEY,
    decision_id TEXT NOT NULL UNIQUE,
    item_key TEXT NOT NULL,
    match_type TEXT NOT NULL CHECK (match_type IN ('barcode', 'merchant_product')),
    action TEXT NOT NULL CHECK (action IN ('remember', 'undo')),
    category_id TEXT,
    expected_revision TEXT REFERENCES receipt_item_decisions(decision_id),
    target_decision_id TEXT REFERENCES receipt_item_decisions(decision_id),
    previous_rule_id TEXT REFERENCES receipt_item_decisions(decision_id),
    active_rule_id TEXT REFERENCES receipt_item_decisions(decision_id),
    CHECK ((action = 'remember' AND category_id IS NOT NULL AND target_decision_id IS NULL)
        OR (action = 'undo' AND category_id IS NULL AND target_decision_id IS NOT NULL))
) STRICT;

CREATE INDEX receipt_item_decisions_by_item ON receipt_item_decisions(item_key, sequence DESC);
