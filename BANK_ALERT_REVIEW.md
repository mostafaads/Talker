# Synthetic bank alert review

This desktop increment accepts minimized synthetic NBE and valU SMS candidates. Android verifies the sender with its explicitly enabled local allowlist before parsing. The desktop checks that the structured source is one of the owner's configured bindings. A source binding is a local owner authorization, with an opaque source UUID, an opaque account UUID, provider and capture channel. The shared bearer token grants access to this single owner's desktop. A caller-provided sender label is never treated as authentication.

Start the development server with `--bank-source-config` pointing to a local JSON file. Extract the top-level config object from [the synthetic fixture](tests/fixtures/bank_alert_review.json) into an ignored local file. Its sources array contains the configured source bindings. The bank review routes are disabled when the option is omitted. Remove a binding or change its account UUID to block further reads and decisions for its old submissions. Previously confirmed ledger evidence stays in the export. Real sources and device pairing require a separate owner decision.

## Submit a candidate

`PUT /v1/bank-alerts/{evidence_id}` accepts a lowercase UUIDv4 that the capture adapter persists once per permitted capture. Retries use that same ID and body. Two otherwise identical purchases with different capture IDs remain separate review items.

The request contains exactly:

- `schema_version` (1), `source_id`, `account_id`, `provider` (`nbe` or `valu`) and `channel` (`sms`).
- `kind` (`purchase`, `declined`, `refund`, `reversal` or `transfer_leg`), `currency` (`EGP` or `USD`) and positive integer `amount_minor`.
- `merchant` (a short normalized merchant label or null), `occurred_on` (ISO Cairo date or null), and `transfer_direction` (`in` or `out` only for NBE transfer legs, null otherwise).

Do the parsing before submission. Omit raw or truncated messages, sender strings, account/card numbers, balances, limits, references and one-time codes. Unexpected fields, OTP terms, account-like digits and raw-message markers in retained labels are rejected. A valid submit returns 201 with `evidence_id` and initial `status: pending`. Exact replay returns that original acknowledgement with 200. An altered valid payload under the same ID returns `409 bank_evidence_id_conflict`.

## Review and link

`GET /v1/bank-alerts/{evidence_id}` returns `evidence_id`, `candidate`, `status`, `transaction_id` (null until linked), and `matches`. A pending purchase with a known date and merchant can offer confirmed expenses with the same normalized merchant, Cairo date, original amount and currency. A match only suggests a transaction. The client saves evidence IDs with its local inbox entries and can request those entries individually.

`PUT /v1/bank-alert-decisions/{decision_id}` records an append-only owner decision. Supply exactly `evidence_id`, `action`, and, for `link_existing`, `transaction_id`. Use `dismiss` to dismiss any candidate. Linking is available for a purchase with a confirmed existing expense that agrees with its known fields. The response contains `decision_id`, `evidence_id`, `status` and `transaction_id` (null for dismissal). First commit returns 201. Exact decision replay returns the original acknowledgement with 200. A new decision for an already reviewed item returns `409 bank_alert_already_reviewed`. Reusing a decision ID with a changed body returns `409 bank_decision_id_conflict`.

Neither submission nor review creates or changes transactions. A confirmed purchase link adds the bank evidence UUID to the existing expense's export evidence IDs. Declines can be dismissed. Transfer legs, reversal candidates and refunds remain pending unless explicitly dismissed. Use the [bank reconciliation review](BANK_RECONCILIATION.md) to confirm the paired accounts and legs, an original expense, or a reversal relationship.

Malformed input returns `400 invalid_bank_alert` or `400 invalid_bank_decision`. A valid candidate that does not match its configured source binding returns `403 bank_source_not_allowed`. Missing evidence returns `404 bank_alert_not_found`. A nonexistent or inconsistent link target returns `409 bank_match_not_confirmed`. A non-purchase cannot be linked through this endpoint and returns `409 bank_reconciliation_required`.

[Wire fixtures](tests/fixtures/bank_alert_review.json) include synthetic configurations and request/response pairs for submission, replay, source rejection, match suggestion and explicit linkage. The [synthetic bank parser fixtures](tests/fixtures/synthetic_bank_alerts.json) are for local normalization.

The proposed [v2 final card posting intake](CARD_POSTING_INTAKE.md) covers authorization and final evidence, verified account binding and explicit confirmation against an existing expense.
