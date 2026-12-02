# Cash-flow and safety-net API

The desktop implements the transaction feed, event relations, income sources and Safety net routes. [Synthetic contract fixtures](tests/fixtures/cashflow_contract.json) cover the legacy path, lost acknowledgements, linked refunds, transfers and mixed currencies.

## Compatibility and transaction kinds

Retain bearer authorization, the existing `POST /v1/events` acknowledgement and event UUID replay behavior. Requests from existing and offline clients with `type: manual_cash` stay valid. An existing row becomes an `expense` without changing its IDs, amount, date, original currency, category or source payload.

Use `GET /v2/transactions` for cash-flow clients. Keep `GET /v1/transactions` as the existing expense-only feed so a spending-only app cannot interpret income, refunds or transfers as expenses. The v2 response keeps `records`, `next_cursor` and `has_more`. Use a distinct cursor scope for each version, ordered by durable changes. Every v2 record has the existing stable transaction and event IDs, UTC occurrence time, Cairo time zone, integer amount, original currency, source and status, plus `kind` and a display `label`. Keep the category ID on expenses. Include the relation attributes described below when applicable.

| Event type | Ledger kind | Additional fields and behavior |
| --- | --- | --- |
| `manual_cash` | `expense` | Retain the existing merchant and optional category. Use the merchant as the v2 label. |
| `manual_income` | `income` | Require a stable `income_source_id` and a display `label`. The referenced source determines the grouping. |
| `manual_refund` | `refund` | Require `refund_of_transaction_id` and a display `label`. The reference must be a confirmed expense in the same currency. Multiple partial refunds may offset up to the original amount. Verify the limit inside the same transaction as the insert. |
| `manual_transfer` | `transfer` | Require a stable `transfer_id`, distinct `from_account_ref` and `to_account_ref` values for owner-confirmed accounts, and a display `label`. Keep the paired account movements under the same transfer ID as one canonical history row. Use local aliases without full account numbers. Support same-currency transfers in the first increment. |

All events carry the existing `event_id`, `type`, `occurred_at`, `time_zone`, `amount_minor` and `currency` fields. Amounts are positive integer minor units. Record the original date and currency. Keep refunds positive on the wire and apply their sign in the spending calculation. Use the refund's recorded date for period reports. Preserve unknown relationships for review. Only a confirmed linked refund contributes an offset.

Commit the event, transaction and feed position together. Return 201 on first commit, 200 with the original acknowledgement on an identical replay, and the existing 409 conflict for the same event UUID with changed data. Resolve a known replay before checking relation balances again. On a missing prerequisite such as an unsynced income source or original expense, return a distinct `409 relation_not_ready` so the new client can retain the event and retry once its prerequisite is confirmed. Treat invalid relationships and amounts as validation errors.

## Income sources and totals

Each reusable income source has a device-generated UUID and a display label. Use authenticated `PUT /v1/income-sources/{source_id}` for the initial record and `GET /v1/income-sources` for discovery. Their IDs, rather than label strings, link income records. Identical creates replay safely. Queue a newly created source ahead of events that reference it. Source renaming can use a separate revision-aware operation.

Compute totals over the same inclusive Cairo range and separately for each original currency.

- Money in is confirmed income.
- Money out is confirmed expenses less confirmed linked refunds recorded in the range.
- Net cash flow is money in less money out.
- Transfers remain in history and contribute to neither total. Pending and blocked values are shown separately from confirmed totals.

## Safety net

Maintain assets and valuation snapshots separately from the transaction ledger. Asset metadata has a stable `asset_id`, `label`, `asset_type` and optional `availability`, initially `readily_available` or `less_liquid`. Keep a metadata revision for conflict detection. An asset without a valuation still appears.

- Use authenticated `PUT /v1/assets/{asset_id}` to create or update metadata with an `expected_revision` and stable mutation UUID. Check an already committed mutation before comparing revisions so lost acknowledgements replay safely.
- Use `PUT /v1/assets/{asset_id}/valuations/{snapshot_id}` for an immutable dated valuation. Require `valuation_date` as a Cairo calendar date, `amount_minor` as a nonnegative integer and `currency`. An exact retry returns the original acknowledgement and a different payload under the same ID conflicts. Keep old snapshots, including when a newly added valuation is backdated.
- `GET /v1/assets` returns `records` with metadata, `revision` and `latest_valuation`. The valuation is a snapshot record or null. `GET /v1/assets/{asset_id}/valuations` returns paged snapshot history. The response has records, next_cursor and has_more. Pages are newest date first and newest commit first for equal dates. The checkpoint binds the walk to the asset and database and fixes the latest included commit. Start a fresh walk for valuations added since the first page. Apply staged pages with their checkpoints in one local transaction.

Display readily available reserves separately from less liquid assets, and keep subtotals in the original currencies. Values stay dated snapshots. Asset creation and valuation changes never write income, expense or transfer events. Queue asset metadata and snapshots offline in dependency order, and protect unacknowledged edits when an endpoint changes.

## HTTP fixtures for Android integration

The fixture's `http_exchanges` includes method, path, JSON request where applicable, status and JSON response. Use those pairs to test client handling, then repeat the flow against the live routes.

- Treat the v1 and v2 feed checkpoints as independent. A v1 checkpoint sent to v2 receives `409 cursor_reset_required`. Start that feed again without `after`, and preserve queued or blocked local entries and any independent v1 checkpoint.
- Keep an event queued on `409 relation_not_ready` and retry its identical UUID and payload after the dependency commits. `409 event_id_conflict` means the UUID was reused for a changed payload and requires review.
- Income-source creation returns 201 with the ID and label, and an identical retry returns 200. Discovery returns those records in a `records` array.
- Asset creation uses `expected_revision: 0` and `mutation_id`. A new asset returns 201 with its ID, mutation ID and revision 1. Metadata updates use the expected current revision. A metadata update returns 200 with the new revision. A replay returns the original acknowledgement with 200. A stale revision with a new mutation ID returns `409 asset_revision_conflict` and `current_revision`.
- Valuation creation returns 201 with its asset ID, snapshot ID, valuation date, amount and currency. An identical retry returns that same record with 200. It leaves the ledger feed unchanged.

## Joint acceptance

- A legacy cash entry survives migration, retains its identity and replays with the same acknowledgement.
- The PR #4 acceptance example records EGP 1,000 income, an EGP 200 expense, an EGP 50 linked refund and an EGP 300 transfer. It yields EGP 1,000 money in, EGP 150 net spending and EGP 850 net cash flow. The transfer remains visible in history and the asset revaluation affects only Safety net.
- Losing acknowledgement after commit and restarting the phone produces one row per stable ID for income events, linked refunds and valuations.
- An unvalued asset remains visible. Historical snapshots remain available after revaluation. USD amounts and totals stay separate from EGP.
