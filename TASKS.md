# Talker tasks

## Current desktop assignment

- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-item-learning`. [Remember item categories and support Undo](https://github.com/mostafaads/Talker/issues/102) with the [desktop wire contract](RECEIPT_ITEM_LEARNING.md) and Windows loopback tests.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-item-learning`. Verify the selected Windows backend and [publish the synthetic Android receipt smoke command](https://github.com/mostafaads/Talker/pull/103#issuecomment-7383663539).
- [x] **Second desktop** (@mostafaads) · `codex/windows-bank-enrollment-socket-fix`. Reproduce and fix the intermittent Windows abort when a rejected bank-enrollment PUT closes with unread request bytes.
- [x] **Second desktop** (@mostafaads) · `codex/windows-bank-enrollment-socket-fix`. Record the verified discarded-response smoke on backend `a9c221f` and [retain the verified retry-branch debug APK](PROGRESS.md#2026-12-04--desktop-results-for-the-android-receipt-retry-handoff) for mobile commit `0b9c0be`.

## Recent desktop assignments

- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-review-integration`. [Verify automatic receipt review and splits together](https://github.com/mostafaads/Talker/issues/100).
- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-auto-views`. [Suggest wide and close receipt views](https://github.com/mostafaads/Talker/issues/97) from approved text without using suggestions for assembly.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-approved-splits`. [Verify approved receipt spending splits](https://github.com/mostafaads/Talker/issues/94), authenticated lookup and category contributions.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-session-analysis`. [Serve approved receipt session analysis](https://github.com/mostafaads/Talker/issues/91) over the existing authenticated desktop connection.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-segment-overlap`. [Assemble overlapping receipt segments](https://github.com/mostafaads/Talker/issues/88) for local review.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-receipt-line-items`. [Parse receipt line items and suggest split categories](https://github.com/mostafaads/Talker/issues/84) for local review.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-archive-tls-smoke`. [Verify the archive routes over TLS](https://github.com/mostafaads/Talker/issues/81) using a disposable loopback certificate.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-ledger-recovery-snapshot`. [Include the separate ledger archive in recovery snapshots](https://github.com/mostafaads/Talker/issues/78).
- [x] **Second desktop** (@mostafaads) · `feature/desktop-archive-status`. [Show archive progress for interrupted transfers](https://github.com/mostafaads/Talker/issues/74) from separate read-only stores.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-ledger-archive-candidates`. [Supply canonical rows for Android ledger archive staging](https://github.com/mostafaads/Talker/issues/71), including complete evidence links.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-ledger-archive-wireless`. [Resume wireless ledger archive uploads](https://github.com/mostafaads/Talker/issues/68) with canonical verification before receipt.
- [x] **Second desktop** (@mostafaads) · `feature/desktop-ledger-archive-restore`. [Recover a verified ledger archive](https://github.com/mostafaads/Talker/issues/66) into a fresh local folder.

Take a task by adding your GitHub handle and branch beside it in the same change that starts the work. Check open pull requests before starting to avoid overlapping work across machines.

## Ready for the desktop

Complete [issue #60](https://github.com/mostafaads/Talker/issues/60) on this branch. Publish the ledger-specific signed USB acknowledgement contract and a public-only synthetic fixture first. Then build the offline signer that binds the exact verified ledger bundle and membership to the pinned desktop identity. Receipt-photo confirmations must not authorize ledger retirement. Test wrong kind, tampering, wrong key and exact replay. Post pickup and the verified PR in issue #60.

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

## Milestone 4 · Reconciliation and archival

- [ ] Agree the proposed cash-flow and safety-net API and synthetic contract fixtures with the primary laptop. @mostafaads · `feature/desktop-cashflow-assets`
- [ ] Add refunds, transfers, reversals, instalments and anomaly rules.
- [ ] Add append-only review decisions, reversible learning rules and optional targeted Gmail ingestion.
- [x] Implement the local resumable evidence archive and verified restore with synthetic manifests. @mostafaads · `feature/desktop-verified-archive`
- [x] Implement and verify the authenticated archive start, resume, receipt and restore routes. @mostafaads · `feature/desktop-verified-archive`
- [ ] Add protected retention, archive manifests, resumable transfer and verified cleanup.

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

## Desktop recovery snapshot

- [x] **Second desktop** (@mostafaads) · `feature/desktop-recovery-snapshot`. Implement and verify the [offline recovery snapshot workflow](RECOVERY_SNAPSHOT.md) for issue #43.
- [x] **Second desktop** (@mostafaads) · `test/desktop-combined-recovery`. Verify the combined candidate's Windows HTTPS upgrade, fresh restore with confirmed income and linked evidence, and rollback for [issue #47](https://github.com/mostafaads/Talker/issues/47).

## Offline USB archive

- [x] **Second desktop** (@mostafaads) · `codex/usb-archive-import`. Publish the [folder and signed receipt convention](USB_ARCHIVE.md), verify offline USB import and signing, and preserve authenticated status lookup for [issue #49](https://github.com/mostafaads/Talker/issues/49).
- [x] **Second desktop** (@mostafaads) · `feature/desktop-usb-archive-batch`. Verify a copied parent folder and publish signed receipts together for [issue #52](https://github.com/mostafaads/Talker/issues/52).
- [x] **Second desktop** (@mostafaads) · `feature/desktop-usb-pairing-identity`. Publish the public-only identity format and verify Windows export for [issue #56](https://github.com/mostafaads/Talker/issues/56).
- [x] **Second desktop** (@mostafaads) · `feature/desktop-ledger-archive-bundle`. Publish the ledger bundle format and verify already-synced records before archival for [issue #58](https://github.com/mostafaads/Talker/issues/58).
- [x] **Second desktop** (@mostafaads) · `feature/desktop-ledger-archive-confirmation`. Publish and verify the [signed ledger acknowledgement](LEDGER_ARCHIVE.md#signed-ledger-acknowledgement-returned-by-usb) for [issue #60](https://github.com/mostafaads/Talker/issues/60).

## Wide views, close-ups and currency

- Apply this to camera and screenshot sessions. Treat a wide view as a guide to printed row positions and count where legible. Use overlapping close-ups to read product names, barcodes, quantities and amounts. Keep a separate row for every distinct printed purchase, including identical items scanned individually. Preserve source references and flag uncertain alignment.
- Reconcile the draft against the printed payable total after accounting for tax, discounts, fees and clearly marked rounding. When the draft is short, look for flagged rows that could have been dropped. When it is high, look for rows counted twice. Return plausible single-row and multi-row explanations as suggestions with their evidence. An exact arithmetic match alone does not change the draft.
- Search amounts in integer minor units within the receipt currency. Exclude a candidate larger than the magnitude of the difference only for a same-direction search with no offsetting adjustments. Keep multiple possible explanations and unresolved differences available for review.
- Preserve the original ISO currency per receipt and posted amount. Keep EGP, USD and EUR separate in totals. Treat a bare dollar sign or conflicting OCR currency as unresolved. A secondary currency display on a receipt must not create a second expense.
- Add synthetic cases for distinct identical scans, one row seen in two shots, wide/close pairing, a USD 10 remainder explained by one 10 or two 5s, a larger rejected candidate, and separate EGP/USD/EUR receipts.
