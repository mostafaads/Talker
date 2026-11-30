# Talker tasks

Take a task by adding your GitHub handle and branch beside it in the same change that starts the work. Check open pull requests before starting to avoid overlapping work across machines.

## Parallel verification handoff

- **Primary laptop · Galaxy S9.** Once the dedicated test phone is available, verify installation, offline capture, queue persistence after force-stop, and sync to a local desktop database using a synthetic expense. Record the S9 model, Android version and tested commit. Keep the Galaxy S22 Ultra for a later device pass.
- **Second desktop · start now.** Update `main`, then create a working branch such as `test/desktop-verification`. Record the commit, OS, Python version, Flutter version and Android SDK or emulator version. Run `python -m unittest discover -s tests -v` from the repository root, then `flutter analyze` and `flutter test` from `mobile/`.
- If an Android 16 emulator is available, use the [debug setup in the README](README.md#build-and-install-the-android-debug-apk) with a temporary loopback database and synthetic data. With the service stopped, save a manual EGP expense, force-stop Talker, reopen it and confirm the item is still queued. Start the service, reconnect using ADB reverse, and confirm the queue clears and the ledger contains one row. If the emulator cannot run, continue with the automated tests and record the exact emulator blocker.
- Add verified results to `PROGRESS.md` and open a pull request into `main`. Mark emulator coverage separately from physical-device coverage and keep test databases, auth tokens and personal data local.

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
