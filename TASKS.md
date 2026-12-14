# Talker tasks

## Current desktop assignment

- [x] **Second desktop** (@mostafaads) · Verified the first-seen category backend and independently reviewed Android requests. [Results](https://github.com/mostafaads/Talker/issues/113#issuecomment-7443264970)
- [x] **Second desktop** (@mostafaads) · Published the user-defined category and subcategory compatibility contract and synthetic cases in [draft #118](https://github.com/mostafaads/Talker/pull/118).
- [x] **Second desktop** (@mostafaads) · `codex/desktop-category-tree-storage`. Published category tree storage, explicit decisions, migration and Windows verification in [draft #120](https://github.com/mostafaads/Talker/pull/120).
- [x] **Second desktop** (@mostafaads) · Published category-aware receipt suggestions and Remember/Undo in [draft #123](https://github.com/mostafaads/Talker/pull/123), keeping the v1 routes compatible.
- [x] **Second desktop** (@mostafaads) · Published the custom-category expense assignment and spending rollup contract and synthetic cases in [draft #126](https://github.com/mostafaads/Talker/pull/126).
- [x] **Second desktop** (@mostafaads) · Published custom-category expense assignments and transaction sync in [draft #129](https://github.com/mostafaads/Talker/pull/129).
- [x] **Second desktop** (@mostafaads) · Published approved custom-category receipt splits and Cairo spending totals in [draft #131](https://github.com/mostafaads/Talker/pull/131).
- [x] **Second desktop** (@mostafaads) · Published the verified Windows candidate and Android spending fixtures in [draft #134](https://github.com/mostafaads/Talker/pull/134).
- [x] **Second desktop** (@mostafaads) · Combined the tested Android expense and Windows categories stack in [draft #136](https://github.com/mostafaads/Talker/pull/136).
- [x] **Second desktop** (@mostafaads) · Published the cross-currency matching contract and synthetic cases in [draft #139](https://github.com/mostafaads/Talker/pull/139).
- [x] **Second desktop** (@mostafaads) · Published confirmed-debit matching and observed rate storage with exact wire fixtures in [draft #142](https://github.com/mostafaads/Talker/pull/142).
- [x] **Second desktop** (@mostafaads) · Published reviewable receipt details and repeat-subscription fixtures in [draft #145](https://github.com/mostafaads/Talker/pull/145).
- [x] **Second desktop** (@mostafaads) · Published the final card posting intake contract and synthetic cases for [issue #146](https://github.com/mostafaads/Talker/issues/146) in [draft #147](https://github.com/mostafaads/Talker/pull/147).
- [x] **Second desktop** (@mostafaads) · Published verified card-posting intake, confirmation, exact replay and recovery checks for [issue #148](https://github.com/mostafaads/Talker/issues/148) in [draft #150](https://github.com/mostafaads/Talker/pull/150).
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

## Current laptop assignment

- [x] **Primary laptop** (@mostafaads) · `feature/mobile-receipt-first-seen-categories`. Connect Android Review to the [first-seen category contract](https://github.com/mostafaads/Talker/blob/7f83ce0/RECEIPT_FIRST_SEEN_CATEGORIES.md), keeping older desktop responses usable.
- [x] **Primary laptop** (@mostafaads) · Verified automatic draft suggestions on a disposable Android 16 emulator with the Windows implementation of [issue #113](https://github.com/mostafaads/Talker/issues/113) and the shared synthetic cases.
- [x] **Primary laptop** (@mostafaads) · `codex/mobile-receipt-category-corrections`. Verified ordinary receipt draft edits and explicit Remember/Undo against the Windows service on the disposable Android 16 emulator. [Draft #121](https://github.com/mostafaads/Talker/pull/121)
- [x] **Primary laptop** (@mostafaads) · `codex/mobile-category-tree-management`. Added Android category management against desktop draft #120 and verified its loopback contract and missing-route behavior.
- [x] **Primary laptop** (@mostafaads) · `codex/mobile-category-aware-receipt-learning`. Use custom category IDs in Android receipt suggestions and Remember/Undo. Verified the v2 Windows service on synthetic loopback and the older-route fallback in Flutter.
- [x] **Primary laptop** (@mostafaads) · `codex/mobile-custom-expense-assignments`. Connect Android cash entry, category correction, Undo and ledger sync to desktop draft #129. Verify queued custom expenses and the exact paired expense API.
- [x] **Primary laptop** (@mostafaads) · `codex/mobile-custom-spending-totals`. Connect the Android Spending screen to draft #131 and verify period requests, split rollups, category paths and currency separation.
- [x] **Primary laptop** (@mostafaads) · `codex/mobile-cross-currency-evidence`. Add Android transaction details for the receipt amount, posted charge, observed rate, and dates, using the [published fixture](https://github.com/mostafaads/Talker/pull/139).
- [x] **Primary laptop** (@mostafaads) · `codex/mobile-cross-currency-approval`. Paired Android's read and approval client with Windows #142. Added candidate selection and explicit approval with exact local retry.
- [x] **Primary laptop** (@mostafaads) · Verified Android review and explicit approval on the disposable Android 16 emulator against Windows [draft #145](https://github.com/mostafaads/Talker/pull/145). The synthetic link stored the rate and left one canonical expense.
- [x] **Primary laptop** (@mostafaads) · Verified debug-only Android review from [draft #149](https://github.com/mostafaads/Talker/pull/149) on the Galaxy S9 against the Windows runtime in [draft #150](https://github.com/mostafaads/Talker/pull/150). Replayed a saved approval after restart and confirmed one canonical expense.
- [x] **Primary laptop** (@mostafaads) · Verified the combined synthetic final posting and foreign receipt approval on the Galaxy S9. Explicit approval stored 50 EGP per USD and preserved one EGP 500.00 expense. [Android draft #149](https://github.com/mostafaads/Talker/pull/149)
- [x] **Primary laptop** (@mostafaads) · Verified that a foreign receipt approval survives a dropped response and app restart on the Galaxy S9. Retrying sent the same decision and request body, preserving one receipt link, the observed rate and one canonical expense. [Android draft #149](https://github.com/mostafaads/Talker/pull/149)
- [ ] **Primary laptop**: [Build private receipt capture sessions](https://github.com/mostafaads/Talker/issues/89). Follow the Android capture acceptance checks.
- [x] Save regular camera captures in a private session folder, preserve their order, and show an active or stopped indicator in Review.
- [x] Label wide and close views, exclude and restore photos, and split a second receipt within the local session review.
- [x] Add the Android home-screen widget with separate Talker and Camera buttons. Keep the in-app camera button.
- [x] Preview and explicitly approve redacted local receipt text before running [desktop analysis](https://github.com/mostafaads/Talker/pull/99). Show the draft and uncertain view suggestions without posting a purchase.
- [x] Verify that privately stored approved receipt text can be resent explicitly after an outage or restart. @mostafaads · `feature/mobile-receipt-analysis-retry`
- [x] **Primary laptop** (@mostafaads) · `feature/mobile-receipt-camera-preview`. Verified ordered shots, explicit stop, inactivity timeout and completed-photo retry with synthetic images on the Galaxy S9. [Camera preview PR #107](https://github.com/mostafaads/Talker/pull/107)
- [x] **Second desktop** (@mostafaads) · Reviewed the receipt stack and published its proposed merge order, individual CI results and combined documentation conflicts. [Receipt stack review](https://github.com/mostafaads/Talker/issues/89#issuecomment-7424099449)
- [x] **Second desktop** (@mostafaads) · `codex/combined-receipt-stack-review`. Verified continuous capture from PR #107 on the [Android 16 emulator](PROGRESS.md#android-16-continuous-capture-smoke), preserved both handoffs, and ran CI at `d5f602d` in [draft PR #108](https://github.com/mostafaads/Talker/pull/108).
- [x] **Primary laptop** (@mostafaads) · `feature/mobile-receipt-screenshot-sessions`. Verified explicit screenshot sessions, ordered picker imports, Stop, inactivity expiry and restart persistence on the Galaxy S9.
- [x] **Primary laptop** (@mostafaads) · Verified the physical S9 manual screenshot session with Windows reachable. Picker cancel staged nothing, two ordered private copies survived restart, and opening and canceling local text review sent no write requests. [Issue #89](https://github.com/mostafaads/Talker/issues/89)
- [x] **Primary laptop** (@mostafaads) · Verified the physical S9 camera timer reset with two synthetic JPEG inputs. The session outlasted the first deadline, expired 120.002 seconds after the second save, and kept both private photos without a Windows write. [Issue #89](https://github.com/mostafaads/Talker/issues/89)
- [x] **Primary laptop** (@mostafaads) · Completed the remaining manual receipt checks on the S9. A late picker result expired safely, an unapproved text edit was discarded, exclusion was reversible, and swiping off created no queued approval or upload retry. [Issue #89](https://github.com/mostafaads/Talker/issues/89)
- [x] **Primary laptop** (@mostafaads) · Verified edited OCR, separate receipt approval and linking, and the Spending display of a backend-approved split on the Galaxy S9. [Draft #149](https://github.com/mostafaads/Talker/pull/149)
- [x] **Primary laptop** · Connected Android receipt review to the existing [split approval and lookup contract](RECEIPT_SPENDING_SPLITS.md). On the S9, approved a balanced synthetic split and reopened the saved values and allocations after restart, with one canonical expense. [Android draft #153](https://github.com/mostafaads/Talker/pull/153)
- [x] **Primary laptop** · Verified active custom receipt allocations, older desktop fallback and reopening a renamed and archived category on the Galaxy S9. [Android draft #154](https://github.com/mostafaads/Talker/pull/154)
- [x] **Primary laptop** · Verified interrupted v2 split approval on the Galaxy S9. The restarted app retried the exact decision, displayed the custom label immediately, and retained one canonical expense. [Android draft #155](https://github.com/mostafaads/Talker/pull/155)
- [x] **Second desktop** (@mostafaads) · Published the [overlapping screenshot fixture and backend result](https://github.com/mostafaads/Talker/issues/89#issuecomment-7427472860) and passed the [Android 16 picker smoke](https://github.com/mostafaads/Talker/issues/89#issuecomment-7430758381).
- [x] **Second desktop** (@mostafaads) · `codex/combined-receipt-stack-review`. Integrated PR #109 into draft PR #108 and verified Android 16 screenshot selection, cancel, and approved text analysis against the [combined candidate](PROGRESS.md#combined-screenshot-candidate).
- [ ] Confirm the owner-approved consent and app selection flow for automatic capture of allowlisted apps.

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
- [x] Exclude older confirmed expenses with pending local category corrections from new ledger archives. The physical S9 verified exclusion after restart and eligibility after a successful retry. [Android draft #161](https://github.com/mostafaads/Talker/pull/161)
- [x] Implement and verify the Android decision for an opted-in Cairo window, an allowed network, and an eligible frozen ledger bundle. [Policy verification](PROGRESS.md#2026-12-14--cairo-ledger-archive-scheduler-decision)
- [x] Verify one scheduled ledger backup attempt and resume with the existing upload client and a disposable loopback transport. [Execution verification](PROGRESS.md#2026-12-14--scheduled-ledger-archive-execution)
- [x] Persist per-desktop automatic ledger backup consent and the matching wireless receipt. Verify origin-scoped private storage through Android process restart. [Storage verification](PROGRESS.md#2026-12-14--scheduled-ledger-archive-storage)
- [x] Expose per-desktop scheduled ledger backup consent in Archive settings. Verify default-off, switching, restart, and source preservation on a disposable emulator. [Settings verification](PROGRESS.md#2026-12-14--scheduled-ledger-backup-opt-in-in-archive-settings)
- [x] Rehearse the Android background callback in a separate emulator-only APK against a synthetic endpoint. [Callback verification](PROGRESS.md#2026-12-14--isolated-android-ledger-backup-job)
- [x] Observe Android dispatch the isolated ledger backup job without forcing its callback. Verify pairing revocation and pending cancellation preserve private data. [OS dispatch verification](PROGRESS.md#2026-12-14--os-dispatched-android-ledger-backup-job)
- [ ] Run resumable ledger transfers during the configured Cairo window on an allowed network. [Desktop endpoint](https://github.com/mostafaads/Talker/pull/70)
- [x] Verify and retain the returned ledger-specific signature on the phone. [Desktop signing contract](https://github.com/mostafaads/Talker/pull/65)
- [ ] Define which protected ledger copies may be cleared after confirmation. Keep ledger history and evidence references readable on the phone.

## Desktop cash-flow handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-cashflow-assets`. Serve the authenticated v2 feed and reusable income sources. Desktop loopback tests verified expense-only v1, independent checkpoint reset, and the published EGP and USD totals.
- [x] **Primary laptop** · Verified the Android income-source queue and resumed paging on the Galaxy S9 against the authenticated Windows service using disposable synthetic data. The offline entry and new source survived restart, synced once, and the statement resumed from the saved 100-row checkpoint. [Android draft #149](https://github.com/mostafaads/Talker/pull/149)
- [x] **Second desktop** (@mostafaads) · `feature/desktop-cashflow-assets`. Serve asset metadata and immutable valuation snapshots with replay, revision checks and paged history. The live desktop routes are ready for the Android Safety net integration.

## Desktop category correction handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-category-correction`. Publish the authenticated [category review and correction contract](CATEGORY_CORRECTION.md) with synthetic responses for correction, undo, replay and review-only suggestions.
- [x] **Second desktop** (@mostafaads) · Implement and verify the category review routes, append-only decisions and checkpoint updates. This branch builds on PR #7.
- [x] **Primary laptop** · Verified the [category correction handoff](https://github.com/mostafaads/Talker/pull/19) on the S9. The suggestion alone staged no change, and the earlier physical retry preserved the decision and canonical expense across restart. [Results](PROGRESS.md#2026-12-14--galaxy-s9-category-suggestion-and-queued-correction)

## Desktop ledger exports handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-ledger-exports`. Publish the shared [ledger export schema](LEDGER_EXPORT.md) and synthetic output.
- [x] **Second desktop** (@mostafaads) · Implement authenticated exports and read back all three formats.
- [x] **Primary laptop** · Verified the [authenticated ledger export handoff](https://github.com/mostafaads/Talker/pull/21) on the Galaxy S9. Combined the earlier CSV evidence with selected Cairo dates, JSON and XLSX saves, and cancellation cleanup. [Results](PROGRESS.md#2026-12-13--galaxy-s9-json-and-excel-ledger-exports)

## Combined desktop verification handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-integration`. Publish the combined service, run the complete desktop suite and smoke-test the synthetic flow over HTTPS with both sidecars.
- [ ] **Primary laptop** · Follow the [combined verification runbook](DESKTOP_INTEGRATION.md) for the joint S9 HTTPS verification. Record receipt replay, Wi-Fi to mobile-data resume, and each export format separately.
- [x] **Primary laptop** · Verified the missing physical S9 photo backup restart path over USB HTTPS. Resume kept the transfer ID and committed byte offset, verified one identical backup, and retained the private original. [Results](PROGRESS.md#2026-12-14--galaxy-s9-receipt-backup-resume-after-restart)

## Synthetic bank alert review handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-bank-alert-review`. Publish the [bank review contract](BANK_ALERT_REVIEW.md) and synthetic wire exchanges.
- [x] **Second desktop** (@mostafaads) · Implement authenticated review, explicit links and replay without automatic ledger writes.
- [ ] **Primary laptop** · Integrate the [synthetic Android bank review flow](https://github.com/mostafaads/Talker/pull/24) with the source-binding fixture and the live desktop contract. Coordinate with the owner before any native capture permissions or real-source tests.

## Desktop bank reconciliation handoff

- [x] **Second desktop** (@mostafaads) · `feature/desktop-bank-reconciliation`. Publish the [bank reconciliation contract](BANK_RECONCILIATION.md) and synthetic wire examples.
- [x] **Second desktop** (@mostafaads) · Verify explicit reconciliation, exact retry, ownership and amount constraints, and ledger contributions.
- [x] **Primary laptop** · Verified the [bank reconciliation contract](https://github.com/mostafaads/Talker/pull/25) with synthetic candidates, reviewed refunds and paired transfers. The physical S9 reopened one confirmed transfer after restart with unchanged income and spending. [Results](PROGRESS.md#2026-12-13--galaxy-s9-paired-transfer-after-restart)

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
