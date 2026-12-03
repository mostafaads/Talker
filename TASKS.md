# Talker tasks

Take a task by adding your GitHub handle and branch beside it in the same change that starts the work. Check open pull requests before starting to avoid overlapping work across machines.

## Two-way handoff

1. The machine that finishes posts its commit or pull request, verification results and remaining blockers in the shared repo, then points the other machine to the update.
2. The receiving machine checks the latest branches and open pull requests, picks the next ready task for the machine that finished, and records its owner, branch and acceptance check here.
3. If the first task depends on unfinished work, assign the next independent task. Record the dependency when every ready task is blocked.

## Current assignments

[Desktop pickup and completion thread](https://github.com/mostafaads/Talker/issues/60) is visible from the repository Issues tab.

- **Second desktop** · `feature/desktop-receipt-segment-overlap`. [Assemble overlapping receipt photos](https://github.com/mostafaads/Talker/issues/88) using synthetic approved OCR transcripts. [Line-item parser](https://github.com/mostafaads/Talker/pull/87) passed.
- **Primary laptop** · [Local receipt screening in Read text](https://github.com/mostafaads/Talker/pull/86) passed. Next, add opt-in capture screening, feedback and the approved desktop request and item review. The [foreground archive schedule](https://github.com/mostafaads/Talker/pull/85) passed on the isolated S9 settings screen. Background execution and physical wireless transfers stay open.
- The S9 passed synthetic HTTPS receipt approval, linking, archive resume and restore. A real Wi-Fi to cellular transition still needs working cellular service and a phone-facing test route.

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

## Active parallel work · Spending history and summaries

Use [the updated product scope](SCOPE.md) as the handoff. This work comes before expanding native capture so the next APK gives the owner access to spending information.

- [ ] **Primary laptop** · `feature/mobile-spending-ledger`. Build the Flutter spending overview, day/week/month/custom totals, transaction history and category selection. Add native local persistence and upgrade coverage for existing queued data. Use synthetic ledger data while the desktop endpoint is under development.
- [ ] **Second desktop** · `feature/desktop-ledger-api`. Start with the backward-compatible category migration and authenticated transaction history endpoint in `desktop/`. Add shared wire fixtures and test legacy ingestion, replay, pagination, authorization, and preservation of existing transactions. Upload no test databases or personal data. Report the API contract and results in the PR and `PROGRESS.md`. The desktop can start this task immediately.
- [ ] **Integration** · The primary laptop connects the Flutter ledger to the reviewed API and verifies scoped cache updates, offline restart, totals, and duplicate-safe sync on the S9. The second desktop verifies the same contract on its Android 16 emulator and runs backend regressions.
- [ ] **Category correction** · Agree the write contract and change cursor behavior before integrating edits to existing categories. The desktop owns the backend path and the primary laptop owns the mobile flow.
- [ ] **S22 Ultra** · Confirm its installed Android version and test the integrated APK on that device.
- [ ] **Budgeting decisions** · Confirm whether the owner wants overall or per-category limits, the budget period, remaining-budget indicators and alerts. Record confirmed decisions before implementation.

## Cash-flow and safety-net work

- [ ] **Second desktop** · `feature/desktop-cashflow-assets`. Finish the existing ledger API review in [PR #5](https://github.com/mostafaads/Talker/pull/5), then use the reviewed backend as the base. Publish the cash-flow and asset contract and the synthetic acceptance fixture from [SCOPE.md](SCOPE.md#desktop-contract-handoff) first so Android can implement against it. Preserve the expense-only v1 projection. Add Python migrations and tests for transaction kinds, income-source IDs, linked refunds, internal transfers, asset snapshots and replay.
- [ ] **Primary laptop** · `feature/mobile-cashflow-assets`. Add manual income and source selection, money-in/money-out/net views using the same period filter, and an offline Safety net screen for asset availability and dated snapshots. The [desktop HTTP fixture and proposed contract](https://github.com/mostafaads/Talker/blob/feature/desktop-cashflow-assets/CASHFLOW_CONTRACT.md) cover v2 pages, retryable conflicts and asset acknowledgements. The [offline Safety net](https://github.com/mostafaads/Talker/pull/13) passed on the S9. The Android Cash flow page and v2 read cache pass the shared fixture. Next add manual income and source selection after the live income-source routes are ready.
- [ ] **Both machines** · Verify that a transfer, refund and change in asset value reach their intended views without inflating income or spending. Verify that records survive offline restart and reconcile after sync. Use the [physical S9 baseline in PR #6](https://github.com/mostafaads/Talker/pull/6) to distinguish verified spending behavior from work on the new record types.

## Pipeline work after the ledger contract

Use [the pipeline acceptance cases](PIPELINE.md#acceptance-cases-for-both-machines) as the integration checklist. Keep each module on its own PR.

- [ ] **Intake and receipt review** · Primary laptop implements Android permissions, screenshot triage and Share, the review inbox, offline decisions and verified Gallery moves. In parallel the second desktop implements synthetic bank parsers and evidence IDs, deduplication and matching. Integrate using shared synthetic events and receipt fixtures.
- [ ] **Receipt photos, primary laptop** · `feature/mobile-receipt-camera`. The [Android camera PR](https://github.com/mostafaads/Talker/pull/10) adds the explicit Review action and private staging. The S9 passed the in-place upgrade. Synthetic capture and cancellation passed on the S9. The [offline text preview](https://github.com/mostafaads/Talker/pull/14) reads staged images. Verify the actual camera app and improve Arabic recognition, map existing IDs and hashes into the receipt contract, then build separately enabled Camera photo detection for eligible new images on Android 10 and Android 16.
- [ ] **Receipt photos, second desktop** · `feature/desktop-receipt-pipeline`. Publish a capture-neutral receipt-candidate contract and synthetic OCR fixtures for `camera_photo`, `screenshot` and `manual_share`. Specify the stable evidence ID and hash, original capture time where available, merchant, date, total, line items, tax, discounts, fees, optional payment hints and confidence. Test unknown fields, blurry and rotated photos, ordinary non-receipt photos, and evidence from two sources linking to one purchase. Keep raw images and provider templates local. The [candidate contract and synthetic fixtures](https://github.com/mostafaads/Talker/blob/feature/desktop-receipt-pipeline/RECEIPT_CONTRACT.md) are available. The desktop implemented parsing, evidence replay, confirmed links and the authorized HTTP routes with request and response fixtures. The primary laptop can now wire an offline approval and link queue against those routes.
- [ ] **Learning and reconciliation** · Primary laptop implements category suggestions, correction and evidence UI, version display, and offline decision capture. Second desktop owns canonical matching, refund and transfer rules, anomaly detection and auditable, reversible category rules. Agree the decision and rule-version payloads before wiring live sync.
- [ ] **Backup and outage recovery** · Primary laptop owns transfer settings, local queue and manifest staging, Wi-Fi/cellular policy, USB handoff and retention UI. Second desktop owns resumable verified ingestion, archive and restore, durable receipts and exports. The [desktop archive core and fixture](https://github.com/mostafaads/Talker/blob/feature/desktop-verified-archive/ARCHIVE_TRANSFER.md) are available. The authenticated start, status, append, finish and restore exchanges now have fixtures. The desktop can implement those routes against the archive core. Android can implement the transfer policy against those fixtures. Both test disconnected capture, broken transfer, restart, replay and hash mismatch.

## Receipt capture and multi-photo review

- **Laptop** · The [two-button home-screen widget](https://github.com/mostafaads/Talker/pull/98) passed both one-tap launch paths on the S9. The continuous capture screen and session-analysis approval flow are next.
- **Desktop** · After [the approved split server slice](https://github.com/mostafaads/Talker/issues/94), [suggest wide and close views automatically](https://github.com/mostafaads/Talker/issues/97) and flag ambiguity. Phone labels are optional overrides.


- **Current laptop work** · Implement local redaction preview and the optional approved text request in `feature/mobile-receipt-analysis`. Use the [Windows analyzer](https://github.com/mostafaads/Talker/pull/99) and retain the [private photo edits](https://github.com/mostafaads/Talker/pull/95).
- **Current desktop work** · [Verify automatic receipt review and splits together](https://github.com/mostafaads/Talker/issues/100). [Spending splits](https://github.com/mostafaads/Talker/pull/96) and [automatic photo suggestions](https://github.com/mostafaads/Talker/pull/99) passed separately.


- **Primary laptop** · Create a private subfolder and stable session ID when receipt capture starts. Write images with stable IDs and capture order. Start the expiry after the first successfully saved photo and reset it after each subsequent saved photo. Tap or swipe off to end immediately. Let the owner remove a stray image or split a second receipt before any desktop request.
- **Primary laptop** · Entering a user-selected app shows the active indicator before any screenshot. Keep capture off for that visit after stop or swipe. Put recent high-value ambiguities near the top of manual review and keep unknown values visible.
- **Second desktop** · [Assemble approved overlapping segments](https://github.com/mostafaads/Talker/issues/88). Reconcile the amount once per receipt, keep genuine repeated purchases, and ask for review when the overlap is ambiguous. [Single-receipt parser](https://github.com/mostafaads/Talker/pull/87) passed.

## Wide views, close-ups and currency

- Apply this to camera and screenshot sessions. Treat a wide view as a guide to printed row positions and count where legible. Use overlapping close-ups to read product names, barcodes, quantities and amounts. Keep a separate row for every distinct printed purchase, including identical items scanned individually. Preserve source references and flag uncertain alignment.
- Reconcile the draft against the printed payable total after accounting for tax, discounts, fees and clearly marked rounding. When the draft is short, look for flagged rows that could have been dropped. When it is high, look for rows counted twice. Return plausible single-row and multi-row explanations as suggestions with their evidence. An exact arithmetic match alone does not change the draft.
- Search amounts in integer minor units within the receipt currency. Exclude a candidate larger than the magnitude of the difference only for a same-direction search with no offsetting adjustments. Keep multiple possible explanations and unresolved differences available for review.
- Preserve the original ISO currency per receipt and posted amount. Keep EGP, USD and EUR separate in totals. Treat a bare dollar sign or conflicting OCR currency as unresolved. A secondary currency display on a receipt must not create a second expense.
- Add synthetic cases for distinct identical scans, one row seen in two shots, wide/close pairing, a USD 10 remainder explained by one 10 or two 5s, a larger rejected candidate, and separate EGP/USD/EUR receipts.
