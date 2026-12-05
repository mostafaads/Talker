# Talker product scope

Talker is a local-first personal finance app for Android and Windows in Egypt. It should help the owner see money coming in and going out, understand which assets form a safety net, correct the record, and trace transactions to their evidence. The Android app is the daily interface. The Windows service owns the canonical ledger, reconciliation and exports.

Read [the data pipeline](PIPELINE.md) for the end-to-end behavior of capture, screenshots, evidence, learning, offline recovery and backup. Spending views are the first user-visible increment of that pipeline.

## Requirements and current baseline

TALKER_SPEC.md calls for transaction history, categories, evidence and review, native capture, and reliable sync. The owner added explicit spending views by day, week, month and selected date range. The shared conversation available for this update covers implementation and testing. The original design conversation is still needed to establish any additional requirements.

The current APK supports manual EGP capture, a persistent outbox and authenticated desktop sync. Offline restart and duplicate-safe ingestion were verified on the Galaxy S9. The second desktop recorded Android 16 emulator verification separately. The current screen exposes sync and cash entry. Spending history, category totals and period views are the next product milestone.

## First usable spending release

- Open the app to a spending overview. Offer day, week, month and custom date range with visible start and end dates. Show totals and category breakdowns for the same range and let the user open the matching transactions.
- Show merchant, date, amount, currency, category and sync state in the ledger. Keep manual cash entry accessible with a category picker. Give older records an explicit Uncategorized category and preserve their dates, amounts and IDs. Category correction for existing records is part of the spending release and can follow the initial read-only ledger contract.
- Keep newly entered expenses and previously downloaded history readable when the desktop is offline. Load existing confirmed desktop expenses after authenticated reconnect. Show queued or blocked entries separately from the confirmed total and reconcile acknowledgements and downloaded records using the same event ID.
- Use integer minor units, original currency and the Africa/Cairo calendar for filters and totals. Test dates around midnight and month boundaries. Display the week range and document the first day used. Keep future expenses without a verified EGP conversion in their original currency.
- Keep sync status, review count and storage health within reach. Use English UI first and preserve Arabic and RTL evidence throughout the data and UI.
- Budget targets, remaining-budget indicators, rollover and alerts need explicit product decisions. Track them as open requirements while spending visibility work proceeds.

## Incoming money, cash flow and the safety net

The owner confirmed incoming money and asset visibility as product requirements. Build the next cash-flow increment on top of the verified spending ledger.

- Let the owner record money received and assign a reusable source label, such as salary, business or other income. Preserve the date, original amount and currency. Show income by source, outgoing spending and net cash flow for the same Cairo date range. Keep queued values visible apart from confirmed values.
- Link refunds to their original expenses so they reduce spending. Recognize transfers between the owner's accounts as movements of existing funds. Keep them visible in history and out of income and spending totals. Carry the same distinction through exports and the reconciliation pipeline.
- Add a separate Safety net view with manually maintained assets and reserves, such as savings, investments and other assets. Keep a label, asset type, optional reported value and currency, the valuation date, and an optional availability label. Values and balances are snapshots. A value change does not create income or an expense. Keep unvalued assets visible, separate readily available reserves from less liquid assets, and avoid summing currencies without verified conversion.
- Start with manual entries and local offline access. Automatic valuation, balance feeds and the list of account integrations can be decided separately. Use synthetic amounts in development and exports used for testing.

Acceptance covers a salary deposit, a purchase, a refund, movement between two owned accounts, and an asset valuation update. Verify that only the applicable entries affect each total, that the same date range reconciles to its detail rows, and that offline restart and sync preserve the records exactly once.

### Desktop contract handoff

Keep `GET /v1/transactions` expense-only for existing APKs. They treat confirmed EGP rows from v1 as spending. Publish an additive or versioned cash-flow contract before exposing other kinds to Android. The new contract should carry an explicit kind for expense, income, linked refund or internal transfer. Preserve existing event and transaction IDs. Keep reusable income-source IDs distinct from capture sources such as SMS or manual entry. Link refunds and transfer pairs using stable references. Treat asset values as a separate snapshot collection with their own IDs and valuation dates.

Start with a synthetic fixture containing EGP 1,000 income, an EGP 200 purchase, an EGP 50 linked refund, an EGP 300 internal transfer and an asset valuation update. Expect EGP 1,000 income, EGP 150 net spending and EGP 850 net cash flow. The transfer stays visible in history. The asset update changes only the safety-net view. Add a foreign-currency fixture with the original currency preserved.

## Remaining product modules

| Module | Primary laptop | Second desktop |
| --- | --- | --- |
| Spending release | Flutter overview and ledger, category entry and correction UI, Kotlin/SQLite cache and migration, offline states, and physical upgrade tests | Python/SQLite read and category APIs, migration compatibility, shared synthetic contract fixtures, and duplicate, auth and pagination tests |
| Cash flow and safety net | Income entry and sources, income/spending/net views, and an offline assets list with dated values and availability | Backward-compatible transaction kinds and income-source records, separate asset snapshots and history, validation and exports |
| Android intake | Explicit opt-in, provider-whitelisted SMS and Bybit notification access, screenshot detection, in-app receipt photos, opt-in Camera photo detection, share entry, local OCR and grouped review notifications | Synthetic NBE and valU parser fixtures and normalization. Own the shared screenshot, photo and Share candidate contract and receipt fixtures. Add other provider rules after approved redacted templates are available |
| Receipt and evidence review | Review inbox and evidence detail, approve/reject/edit, split categories, and explicit WTF save. Verify the MediaStore destination before removing the original after approval. Keep irrelevant or rejected originals in place | Evidence hashes and immutable IDs, matching and deduplication, confidence and decision history, and XLSX, CSV, JSON/JSONL and readable evidence mappings |
| Reconciliation and learning | Show uncertain matches, conflicts, refunds and anomalies for review. Surface decision history and rule controls | Distinguish declines, refunds, transfers, card funding, instalments and possible reversals. Add rate/burst anomaly rules and versioned, reversible learning from confirmed corrections |
| Storage and archival | Show storage status, staged transfer and cleanup controls. Keep recent, unresolved and unsynced evidence protected. Support USB transfer and explicit network/schedule settings | Implement resumable authenticated encrypted receive, hashes, manifests and durable receipts. Verify the 5 GB decimal threshold and rolling three-month protection before offering cleanup |
| Release and validation | Maintain the Galaxy S9 as a dedicated test device. Check the S22 Ultra's OS and behavior separately before preparing its APK | Run backend regressions, cross-machine checks and Android 16 emulator acceptance. Keep emulator findings distinct from physical-device results |

Use synthetic fixtures in Git. Keep financial records, credentials, screenshots and other personal material in ignored local storage. Keep the development listener on loopback. Apply explicit user consent to real source permissions, sensitive integrations and external processing.

## First integration boundary

The second desktop owns the backend and shared wire fixtures under `desktop/` and `tests/`. The primary laptop owns `mobile/` and may work against a synthetic ledger adapter until the endpoint is ready. Integrate from reviewed PRs in the same private GitHub repository.

- Retain authenticated `POST /v1/events` and durable idempotent acknowledgements. Accept optional `category_id` for manual cash, with `uncategorized` as the legacy default. Keep existing payloads valid. Keep category corrections separate from ingestion and preserve the original event.
- Add authenticated `GET /v1/transactions` with an optional opaque `after` cursor. The response uses `records`, `next_cursor` and `has_more`. Each record includes `transaction_id`, `event_id`, `occurred_at` in UTC, `time_zone`, `merchant`, `amount_minor`, `currency`, `category_id`, `source` and `status`. Bound page size. A successful page advances the local checkpoint only after its rows commit. Handle retries and reset of the desktop data source without clearing unsent expenses.
- Start with these stable category IDs for the manual cash picker and synthetic tests. Use `groceries`, `dining`, `transport`, `bills`, `shopping`, `health`, `entertainment`, `other` and `uncategorized`. Confirm labels and future customization before expanding the taxonomy.
- The backend PR should publish request and response fixtures for legacy, categorized, replay and multi-page cases. Agree the category correction write contract and how it appears in incremental reads before integrating edits.

The spending release is ready for acceptance when an existing desktop expense can appear on the phone, a new offline expense survives restart, and the matching transaction appears exactly once after sync. Verify period and category totals against synthetic data and test UI states without a desktop connection. Test Galaxy S9 and Android 16 separately. Check the S22 Ultra on its installed Android version before release.
