# Bank reconciliation review

`PUT /v1/bank-reconciliation/{decision_id}` records an explicit owner decision. Requires the bank-source configuration and the desktop bearer token. Send the exact same UUID and payload after an interrupted request. Use the existing synthetic bank-review intake first. Candidates, including complete pairs, contribute nothing until review commits.

| Action | Required body fields in addition to action and occurred_at |
| --- | --- |
| confirm_refund | evidence_id, original_transaction_id |
| confirm_reversal | evidence_id, original_transaction_id |
| confirm_transfer | debit_evidence_id, credit_evidence_id |

Every ID is a lowercase UUIDv4. `occurred_at` is the owner's confirmed UTC instant. Its Cairo date must agree with the date of each candidate that has one. When the alert date is unknown, keep it unknown in the candidate and use the separately confirmed time for the canonical record.

- A refund or reversal must target a confirmed expense, in the same currency and with a prior explicit purchase-evidence link from the same configured owner account. The refund or reversal time cannot precede the expense. A partial refund can offset only the remaining expense amount. A full reversal requires the original amount and no prior refund or reversal.
- A transfer requires an outgoing and an incoming leg with the same positive amount and original currency. Both sources must still be enabled and bind to two distinct, owner-confirmed account IDs. An unpaired leg or a same-account pair stays pending.
- A successful review appends one canonical refund or transfer and links its evidence in the same transaction. A reversal is an explicitly identified review action and uses the existing v2 refund projection. It leaves the original expense intact. Transfers appear once in history and contribute zero to income and spending. The legacy v1 feed continues to return expenses only.
- The API reuses Talker's existing owner-entered refund and transfer ledger shapes. The reconciliation entry records the action and evidence IDs. Exports expose those stable IDs on the new canonical row. The bank review read route reports the consumed alert as linked.

First commit returns 201. An exact replay returns the original acknowledgement with 200. The body includes `decision_id`, `transaction_id`, `action`, `kind`, and `evidence_ids`. Reusing a decision ID with changed validated input gives `409 bank_reconciliation_id_conflict`. Already linked or dismissed candidates give `409 bank_alert_already_reviewed`. Missing evidence returns `404 bank_alert_not_found`. Revoked or mismatched source bindings return `403 bank_source_not_allowed`. Missing same-account purchase evidence, or accounts that cannot form an owned pair, return `409 bank_reconciliation_ownership_unconfirmed`. Invalid dates, currency, amount, direction or relationships return `409 bank_reconciliation_mismatch`. Malformed requests return `400 invalid_bank_reconciliation`.

[The synthetic wire fixture](tests/fixtures/bank_reconciliation.json) describes the success, replay and conflict payloads. Treat a permanent conflict as a new review decision with a new ID after the owner resolves it.

The proposed [cross-currency receipt contract](CROSS_CURRENCY_RECEIPT_MATCHING.md) uses the posted debit as the canonical purchase and applies the existing settlement-currency refund reconciliation.
