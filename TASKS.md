# Talker tasks

Take a task by adding your GitHub handle and branch beside it in the same change that starts the work. Check open pull requests before starting to avoid overlapping work across machines.

## Milestone 1 · Manual cash and offline sync

- [x] Bootstrap Flutter Android and the Windows desktop service.
- [x] Add desktop SQLite migrations, health, bearer auth and idempotent ingestion.
- [x] Add offline cash entry, persistent Android outbox and a sync dashboard.
- [x] Add synthetic test fixtures and automated tests.
- [ ] Validate capture, permissions and installation on a physical test phone when available.

## Milestone 2 · Android capture

- [ ] Verify Android 16 SMS, notification, screenshot and background restrictions against current platform documentation.
- [ ] Build explicitly enabled, source-whitelisted SMS and notification adapters. Exclude OTPs and unrelated content.
- [ ] Detect new screenshots locally and add explicit manual share intake. Keep ordinary screenshots untouched.
- [ ] Test with synthetic input first. Use redacted actual templates only with the owner's approval and outside Git.

## Milestone 3 · Receipt review and ledger

- [ ] Add receipt parsing, inbox decisions, evidence matching, safe Gallery moves and explicit WTF saves.
- [ ] Add CSV, JSON and XLSX exports with stable evidence links.

## Milestone 4 · Reconciliation and archival

- [ ] Add refunds, transfers, reversals, instalments and anomaly rules.
- [ ] Add append-only review decisions, reversible learning rules and optional targeted Gmail ingestion.
- [ ] Add protected retention, archive manifests, resumable transfer and verified cleanup.

## Independent Android 16 income verification

- [x] **Second desktop** (@mostafaads) · `test/desktop-android-income`. Verify mixed currencies, shared source, offline restart and replay. See [issue #38](https://github.com/mostafaads/Talker/issues/38) and the [emulator report](ANDROID_INCOME_EMULATOR.md).
