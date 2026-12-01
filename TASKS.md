# Talker tasks

Take a task by adding your GitHub handle and branch beside it in the same change that starts the work. Check open pull requests before starting to avoid overlapping work across machines.

## Two-way handoff

1. The machine that finishes posts its commit or pull request, verification results and remaining blockers in the shared repo, then points the other machine to the update.
2. The receiving machine checks the latest branches and open pull requests, picks the next ready task for the machine that finished, and records its owner, branch and acceptance check here.
3. If the first task depends on unfinished work, assign the next independent task. Record the dependency when every ready task is blocked.

## Current assignments

- **Second desktop** · [@mostafaads](https://github.com/mostafaads), `feature/desktop-integration`. Publish a combined backend branch and PR with ledger, category correction, cash flow, assets, receipts, archive and exports. Document a single synthetic startup and HTTPS verification workflow for the S9, including both sidecars. Run the complete suite and smoke-test one valid transaction, receipt link, resumed archive upload and filtered export on the same server. Keep test credentials and all generated data out of Git.
- **Primary laptop** · [@mostafaads](https://github.com/mostafaads), `feature/mobile-ledger-exports`. Add the Cairo range and CSV, JSON or XLSX picker and save via Android's document picker. The [Android export PR](https://github.com/mostafaads/Talker/pull/22) passed the live S9 CSV save and cancellation checks. The [desktop export API](https://github.com/mostafaads/Talker/pull/21) passed CSV, JSON and XLSX read-back tests. The primary laptop can start joint phone verification once the combined backend branch is available.
- [Android category review](https://github.com/mostafaads/Talker/pull/20) passed live correction, restart, retry and undo on the S9. Both desktop feeds kept the original IDs and amount. [Android backup](https://github.com/mostafaads/Talker/pull/17) and [offline receipt approval](https://github.com/mostafaads/Talker/pull/18) passed desktop loopback tests. Phone HTTPS and Wi-Fi to cellular transitions remain joint verification work.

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
