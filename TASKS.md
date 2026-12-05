# Talker tasks

## Current laptop assignment

- [ ] **Primary laptop**: [Build private receipt capture sessions](https://github.com/mostafaads/Talker/issues/89). Follow the Android capture acceptance checks.
- [x] Save regular camera captures in a private session folder, preserve their order, and show an active or stopped indicator in Review.
- [x] Label wide and close views, exclude and restore photos, and split a second receipt within the local session review.
- [x] Add the Android home-screen widget with separate Talker and Camera buttons. Keep the in-app camera button.
- [x] Preview and explicitly approve redacted local receipt text before running [desktop analysis](https://github.com/mostafaads/Talker/pull/99). Show the draft and uncertain view suggestions without posting a purchase.
- [x] Verify that privately stored approved receipt text can be resent explicitly after an outage or restart. @mostafaads · `feature/mobile-receipt-analysis-retry`
- [x] **Primary laptop** (@mostafaads) · `feature/mobile-receipt-camera-preview`. Verified ordered shots, explicit stop, inactivity timeout and completed-photo retry with synthetic images on the Galaxy S9. [Camera preview PR #107](https://github.com/mostafaads/Talker/pull/107)
- [x] **Second desktop** (@mostafaads) · Reviewed the receipt stack and published its proposed merge order, individual CI results and combined documentation conflicts. [Receipt stack review](https://github.com/mostafaads/Talker/issues/89#issuecomment-7424099449)
- [x] **Second desktop** (@mostafaads) · Verified continuous capture, Stop and timer reset on the Android 16 emulator, and ran combined CI at `d5f602d`. [Combined-stack PR #108](https://github.com/mostafaads/Talker/pull/108)
- [x] **Primary laptop** (@mostafaads) · `feature/mobile-receipt-screenshot-sessions`. Verified explicit screenshot sessions, ordered picker imports, Stop, inactivity expiry and restart persistence on the Galaxy S9.
- [x] **Second desktop** (@mostafaads) · Verified the overlapping screenshot fixture on backend `d5f602d` and the Android 16 picker on mobile `fefd136`. [Backend fixture](https://github.com/mostafaads/Talker/issues/89#issuecomment-7427472860) · [Emulator result](https://github.com/mostafaads/Talker/issues/89#issuecomment-7430758381)
- [x] **Second desktop** (@mostafaads) · Integrated PR #109 into draft combined PR #108. At `cf44514`, hosted CI and the Android 16 picker-to-approved-draft smoke passed. [Combined results](https://github.com/mostafaads/Talker/issues/89#issuecomment-7432237698)
- [x] **Primary laptop** (@mostafaads) · `docs/android-screenshot-consent`. Review Android's screenshot and window capture APIs against the app allowlist and consent requirements.
- [x] **Primary laptop** (@mostafaads) · Owner approved a synthetic-only Android 16 window capture prototype with Accessibility access. The Galaxy S9 uses the picker.
- [x] **Primary laptop** (@mostafaads) · `prototype/mobile-allowlisted-window-capture`. Verified explicit captures of the signed synthetic app, denial for protected and unlisted windows, explicit Stop and ordered private staging on a disposable Android 16 emulator.
- [x] **Primary laptop** (@mostafaads) · `test/mobile-window-capture-interruption`. Verified that Stop and screen lock discard a new held screenshot and that unlocking leaves capture off. The uninterrupted control saved its screenshot.
- [x] **Primary laptop** (@mostafaads) · `fix/mobile-window-capture-memory`. Recheck session, screen and window eligibility after inbox preparation. Verified Stop, screen-off, process termination and reconnect on the disposable emulator. The normal save preserved the exact tested image.
- [ ] **Second desktop** (@mostafaads) · [Suggest categories for first-seen receipt items](https://github.com/mostafaads/Talker/issues/113). Fall back to product identification when no remembered rule applies.
- [ ] **Primary laptop** (@mostafaads) · Integrate first-time category suggestions into Android Review once issue #113 publishes its response contract. Verify how Android displays suggested categories and rows that still need input, using synthetic receipt drafts. Keep older backend responses readable.
- [x] **Second desktop** (@mostafaads) · Reviewed draft #108 for release readiness and inspected prototype #111's build, consent and app allowlist boundaries. [Release review](https://github.com/mostafaads/Talker/issues/89#issuecomment-7442905333) · [Prototype review](https://github.com/mostafaads/Talker/pull/111#issuecomment-7442905069)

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
- [x] Normalize synthetic NBE and valU alerts for fixture-based desktop reconciliation. @mostafaads · `feature/desktop-synthetic-bank-alerts`
- [ ] Detect new screenshots locally and add explicit manual share intake. Keep ordinary screenshots untouched.
- [ ] Test with synthetic input first. Use redacted actual templates only with the owner's approval and outside Git.

## Milestone 3 · Receipt review and ledger

- [x] Implement the initial desktop ledger read API, category migration and shared wire fixtures. @mostafaads · `feature/desktop-ledger-api`
- [x] Verify the spending upgrade, offline ledger and live sync on the second desktop Android 16 emulator. @mostafaads · `feature/desktop-ledger-api`
- [ ] Add receipt parsing, inbox decisions, evidence matching, safe Gallery moves and explicit WTF saves.
- [ ] Add CSV, JSON and XLSX exports with stable evidence links.
- [x] Publish the shared receipt-candidate contract and synthetic OCR examples. @mostafaads · `feature/desktop-receipt-pipeline`
- [x] Normalize synthetic OCR, persist exact-image replay and publish confirmed evidence link decisions. @mostafaads · `feature/desktop-receipt-pipeline`
- [x] Show a local receipt screening result when the owner chooses Read text. `feature/mobile-receipt-local-triage`
- [ ] Add opt-in screenshot and camera capture screening, local corrections and an explicit desktop analysis request. [Desktop item analysis](https://github.com/mostafaads/Talker/issues/84)

## Milestone 4 · Reconciliation and archival

- [ ] Agree the proposed cash-flow and safety-net API and synthetic contract fixtures with the primary laptop. @mostafaads · `feature/desktop-cashflow-assets`
- [ ] Add refunds, transfers, reversals, instalments and anomaly rules.
- [ ] Add append-only review decisions, reversible learning rules and optional targeted Gmail ingestion.
- [x] Implement the local resumable evidence archive and verified restore with synthetic manifests. @mostafaads · `feature/desktop-verified-archive`
- [x] Implement and verify the authenticated archive start, resume, receipt and restore routes. @mostafaads · `feature/desktop-verified-archive`
- [ ] Add protected retention, archive manifests, resumable transfer and verified cleanup.
- [x] Support the dedicated ledger archive upload route in the Android transfer client. [Desktop wire contract](https://github.com/mostafaads/Talker/blob/8556949/LEDGER_ARCHIVE_WIRELESS.md)
- [x] Prepare older confirmed ledger rows with complete desktop evidence, preserve a protected bundle and make a copy in a user-selected USB folder. `feature/mobile-ledger-archive-staging`
- [ ] Run resumable ledger transfers during the configured Cairo window on an allowed network. [Desktop endpoint](https://github.com/mostafaads/Talker/pull/70)
- [x] Verify and retain the returned ledger-specific signature on the phone. [Desktop signing contract](https://github.com/mostafaads/Talker/pull/65)
- [ ] Define which protected ledger copies may be cleared after confirmation. Keep ledger history and evidence references readable on the phone.

## Desktop cash-flow handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-cashflow-assets`. Serve the authenticated v2 feed and reusable income sources. Desktop loopback tests verified expense-only v1, independent checkpoint reset, and the published EGP and USD totals.
- [ ] **Primary laptop** · Integrate the Android reader and income-source queue against the live desktop routes, then verify restart and resumed paging on the S9.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-cashflow-assets`. Serve asset metadata and immutable valuation snapshots with replay, revision checks and paged history. The live desktop routes are ready for the Android Safety net integration.

## Desktop category correction handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-category-correction`. Publish the authenticated [category review and correction contract](CATEGORY_CORRECTION.md) with synthetic responses for correction, undo, replay and review-only suggestions.
- [x] **Second desktop** (@mostafaads) · Implement and verify the category review routes, append-only decisions and checkpoint updates. This branch builds on PR #7.
- [ ] **Primary laptop** · Review the [category correction handoff](https://github.com/mostafaads/Talker/pull/19) and validate queued decisions and transaction upserts against the desktop routes. Keep category suggestions in the review flow until the owner applies one.

## Desktop ledger exports handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-ledger-exports`. Publish the shared [ledger export schema](LEDGER_EXPORT.md) and synthetic output.
- [x] **Second desktop** (@mostafaads) · Implement authenticated exports and read back all three formats.
- [ ] **Primary laptop** · Use the [authenticated ledger export handoff](https://github.com/mostafaads/Talker/pull/21) for the Android range, format and explicit save or share workflow.

## Combined desktop verification handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-integration`. Publish the combined service, run the complete desktop suite and smoke-test the synthetic flow over HTTPS with both sidecars.
- [ ] **Primary laptop** · Follow the [combined verification runbook](DESKTOP_INTEGRATION.md) for the joint S9 HTTPS verification. Record receipt replay, Wi-Fi to mobile-data resume, and each export format separately.

## Synthetic bank alert review handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-bank-alert-review`. Publish the [bank review contract](BANK_ALERT_REVIEW.md) and synthetic wire exchanges.
- [x] **Second desktop** (@mostafaads) · Implement authenticated review, explicit links and replay without automatic ledger writes.
- [ ] **Primary laptop** · Integrate the [synthetic Android bank review flow](https://github.com/mostafaads/Talker/pull/24) with the source-binding fixture and the live desktop contract. Coordinate with the owner before any native capture permissions or real-source tests.

## Desktop bank reconciliation handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-bank-reconciliation`. Publish the [bank reconciliation contract](BANK_RECONCILIATION.md) and synthetic wire examples.
- [x] **Second desktop** (@mostafaads) · Verify explicit reconciliation, exact retry, ownership and amount constraints, and ledger contributions.
- [ ] **Primary laptop** · Integrate the [bank reconciliation contract](https://github.com/mostafaads/Talker/pull/25) after the synthetic alert review flow. Verify pending candidates, reviewed refunds and paired transfers with the shared fixture.

## Synthetic source enrollment handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-bank-source-enrollment`. Implement and verify the [source enrollment contract](BANK_SOURCE_ENROLLMENT.md) for issue #27.
- [ ] **Primary laptop** · Integrate synthetic enrollment requests and status checks using the published contract. Keep capture gated on explicit approval and treat a revoked binding as unavailable.

## Combined bank backend handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-bank-integration`. Verify the bank stack over a copy of the original combined service database and publish results in [issue #29](https://github.com/mostafaads/Talker/issues/29).
- [ ] **Primary laptop** · Verify the synthetic Android enrollment and reconciliation flow against the combined backend and record the physical S9 results.

## Windows bank upgrade CI handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-bank-ci`. Add and validate the Windows bank upgrade smoke job for [issue #31](https://github.com/mostafaads/Talker/issues/31).

## Desktop backend release review

- [x] **Second desktop** (@mostafaads) · `docs/desktop-release-review`. Compare the stacked PRs with main, verify the synthetic upgrade and backup restore, and publish the [release review](DESKTOP_RELEASE_REVIEW.md) in issue #33.

## Receipt analysis integration handoff

- [x] **Primary laptop** (@mostafaads) · `feature/mobile-receipt-analysis`. Verify redaction and draft decoding against the combined Windows receipt review service with synthetic input.
- [x] **Primary laptop** (@mostafaads) · `feature/mobile-receipt-analysis-retry`. Verified the full approved-text flow on the isolated Galaxy S9 against desktop commit `a9c221f`.
- [x] **Primary laptop** (@mostafaads) · `feature/mobile-receipt-analysis-retry`. Built and installed the isolated APK. Verified that approved text survives force-stop, waits for an explicit resend and clears after the draft arrives.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-review-integration` (`d0f78dc`, PR #101). Combine automatic receipt views and approved spending splits. See `RECEIPT_SPENDING_SPLITS.md` and the branch's `PROGRESS.md`.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-item-learning` (`a9c221f`, issue #102). Implement reversible learning. See `RECEIPT_ITEM_LEARNING.md`, `tests/fixtures/receipt_item_learning.json`, and the branch's `PROGRESS.md`.
- [x] **Second desktop** (@mostafaads) · `codex/windows-bank-enrollment-socket-fix`. Reproduced the Windows bank-enrollment socket abort and published the fix and passing checks in [PR #105](https://github.com/mostafaads/Talker/pull/105). Review and merge are pending.
- [x] **Second desktop** (@mostafaads) · Confirmed [PR #104](https://github.com/mostafaads/Talker/pull/104) at `a9c221f` for the S9 smoke and published the [synthetic loopback launch and expected fixture draft](https://github.com/mostafaads/Talker/pull/103#issuecomment-7383663539).
- [x] **Primary laptop** (@mostafaads) · Verified backend restart replay on `a9c221f`. The client discarded the first response body after HTTP 200, then resent the exact approved fixture after restarting the service. The expected draft returned and all receipt and ledger tables under test stayed empty.
- [x] **Second desktop** (@mostafaads) · Published the existing `repeated_purchases` discarded-response result in the [backend smoke notes](https://github.com/mostafaads/Talker/blob/6027159/RECEIPT_SESSION_ANALYSIS.md#discarded-response-smoke). The S9 backend remains pinned to `a9c221f`.
- [x] **Second desktop** (@mostafaads) · Built and retained a fallback debug APK from `0b9c0be`. The primary laptop also built the isolated APK and owns installation and physical testing. [Desktop build results](https://github.com/mostafaads/Talker/blob/6027159/PROGRESS.md#2026-12-04--desktop-results-for-the-android-receipt-retry-handoff)
