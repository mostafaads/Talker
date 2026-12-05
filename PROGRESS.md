# Progress

## 2026-11-30 · Milestone 1

- The supplied Talker folder contained only the specification and had no Git repository. Created a Git project with a Windows desktop service and an Android-only Flutter app.
- Verified the station has Windows 10 Home 22H2 (build 19045), Git 2.53.0, Python 3.13.0 with SQLite 3.45.3, Flutter 3.41.4 with Dart 3.11.1, Android SDK platform 36 and build tools 36.1.0, Android Studio JDK 21.0.8, and Android Emulator 36.3.10.0. `flutter doctor -v` reports some Android SDK licenses remain unaccepted. Chrome web tooling is outside the current build targets.
- Second desktop receipt handoff. Published the camera, screenshot and Share candidate contract and four fixture checks. All ten desktop tests passed. Live OCR, Gallery permissions and device capture are separate verification.
- Receipt extraction and evidence links. All 14 desktop tests passed with local OCR transcript fixtures, durable exact-byte replay, ambiguous proposals and two approved evidence links to one confirmed expense. Android approval wiring and live OCR remain separate.
- 2026-12-01 receipt HTTP verification. The approved-candidate and decision exchanges passed authorization, conflict, missing target and replay-after-restart checks within 16 desktop tests. No real images were used.
- Implemented the manual cash workflow, native SQLite outbox, foreground retry and sync status, plus desktop health and authenticated idempotent ingestion. Desktop migrations create separate source event and transaction tables.
- Desktop verification: `python -m unittest discover -s tests -v` passed all six tests. Coverage includes concurrent replay, mismatched replay conflict, service restart, atomic rollback, authentication and input validation.
- Desktop spending ledger. Added category-aware cash ingestion, a non-destructive database upgrade, authenticated incremental reads and shared synthetic fixtures. All 13 desktop tests passed, including migration, replay, bounded pagination and ledger checkpoint resets.
- Second-desktop Android 16 emulator. Tested mobile code at `54a1000` with desktop API `4435d23`. Flutter analysis and all nine Flutter tests passed, and the Android 0.2.0 debug APK signature verified. Upgrading from 0.1.0 preserved a queued expense and its event ID, original payload and default category. A new categorized expense also survived force-stop.
- Real ADB sync drained both queued expenses, downloaded 103 unique confirmed records across two ledger pages, and reopened the full cache offline. Replacing the desktop database refreshed desktop-only history and preserved a third unsent expense until acknowledgement. Offline Day, Week and Month all showed the expected synthetic EGP 132.01, and the Groceries filter showed exactly its two entries. The primary laptop recorded the separate physical Galaxy S9 upgrade in PR #6.
- Flutter verification: `flutter analyze --no-pub` reported zero issues and `flutter test --no-pub` passed all five tests. Coverage includes amount parsing, backoff, endpoint policy, cash entry and acknowledgement handling.
- 2026-12-01 second-desktop archive work. The isolated local archive passed 11 Python tests, including restart and resume, concurrent replay, invalid and damaged bytes, durable receipts and verified restore. Android transfer and encrypted deployment remain separate.
- 2026-12-01 archive HTTP verification. The opt-in bearer-authenticated routes passed all 14 desktop tests, covering a real loopback server restart, exact replay, offset conflicts, verified restore and a hash mismatch with no receipt. Android and production storage verification remain separate.
- `flutter build apk --debug --no-pub` produced the debug APK. The README covers installation with ADB and the desktop loopback tunnel.
- The primary checkout tracks `origin/main` on the private `mostafaads/Talker` repository. The coordination files define branch ownership, pull requests and milestone handoffs. The staged-path check and GitHub Actions use the versioned ignore rules.
- 2026-12-01 second-desktop synthetic bank alerts. NBE and valU fixture normalization passed eight desktop tests. Transaction amounts retain their original currency, declines and transfer legs stay separate for reconciliation, and OTP or unknown messages produce no candidate.
- Native Android verification was attempted on an isolated API 36.1 emulator. Its cold boot was slow and ADB reported the emulator as unauthorized. Physical-device testing is pending.

## Next milestone

Add whitelisted Android SMS and notification adapters and screenshot detection/manual share entry using synthetic fixtures. Verify Android 16 permissions and background restrictions against current platform documentation and then validate permissions on a physical test phone when available.

## 2026-11-30 · Android spending ledger

- Added spending and transaction screens with Cairo day, week, month and custom dates, an expense-category picker, and separate confirmed, queued and blocked totals. Added a durable phone ledger and version-1 queue migration.
- Flutter analysis was clean and all nine tracked Flutter tests passed. A separate local integration test against the second desktop's ledger branch at `4435d23` downloaded a legacy expense, ingested a categorized cash expense, and verified its original ID and category on a subsequent pull. The same desktop branch passed all 13 Python tests on this laptop.
- Built and signature-verified the Android 0.2.0 debug APK. Upgraded a physical Galaxy S9 SM-G960U1 on Android 10 in place from 0.1.0 to the APK from `54a1000`. The original synthetic EGP 297.05 event retained its UUID, payload and queued status. Added EGP 23.50 under Groceries and confirmed both queued entries survived force-stop.
- Used the actual desktop ledger API at `4435d23` to sync both entries and download an existing EGP 10.50 expense. The S9 showed three unique confirmed records, an empty outbox and EGP 331.05 total. The same total was visible after relaunch with the backend stopped. The test tunnel was removed and the phone's screen-awake setting was restored.
- Galaxy S22 Ultra verification, Android capture, receipt decisions, learned categories, backups and edits to existing expense categories remain subsequent pipeline work.

## 2026-12-01 · Android preview and manual receipt Share

- Added an offline Review inbox for images explicitly shared from Android. The app validates PNG or JPEG, stages its own private copy, deduplicates by SHA-256 and keeps the receipt ID in SQLite. The source image remains available in its original app.
- Refined Spending, Transactions, Review, Sync and cash entry. Tested the responsive layout at 320 points with larger text and visually checked actual Flutter renders at 390 points. Flutter analysis, 12 tracked tests and a separate preview-rendering test passed.
- Built and signature-verified the Android 0.3.1 debug preview and installed it in place on the Galaxy S9. The redesigned Spending screen still displayed its existing EGP 331.05 synthetic ledger. An Android Share test staged a byte-identical synthetic PNG, kept one inbox row after duplicate and invalid Share requests, and retained it after force-stop. The temporary sender app was removed.
- Camera capture and automatic photo intake remain separate from the manual Share path.

## 2026-12-01 · Private receipt camera capture

- Added Take receipt photo to Review. Android requests a full-size image and sends it through the shared-image validation and deduplication path. Camera photos and manually shared images carry separate source labels. A failed import keeps the local copy available for retry.
- Flutter analysis and all 12 tracked tests passed. Built and signature-verified the Android 0.4.0 debug APK.
- Upgraded the Galaxy S9 in place. After restart, verified the Review camera action, version 2 inbox migration, the existing synthetic Share receipt and EGP 331.05 ledger. Verified the display stays awake over USB.
- On the S9, a temporary Android instrumentation app intercepted the camera request, wrote a synthetic full-size JPEG through its private output URI and returned a successful capture. A second request returned cancellation and created no row. After restart the existing Shared image and new Camera photo were both visible, and the temporary app was removed. The test substituted synthetic bytes for the camera sensor. Automatic intake from the stock Camera app remains a separate opt-in task.

## 2026-12-01 · Android Safety net

- Added an offline Safety net page for reserves, investments, property and other assets. Each asset can have a history of dated valuations. The latest dated snapshot contributes to its availability group, and EGP and USD remain separate. A genuine zero value is distinct from an asset without a valuation.
- Android stores assets and valuations in a dedicated private SQLite database. This increment leaves expense totals and the desktop outbox independent of changes to asset values.
- Flutter analysis and all 15 tracked tests passed. The tests cover immediate refresh after save, EGP and USD totals, unvalued assets, zero valuations and exact minor units for larger values. Built and signature-verified the Android 0.5.0 debug APK.

## 2026-12-01 · On-device receipt text

- Added a local text preview for camera and shared images. The debug APK includes pinned English and Arabic Tesseract models. The preview reads only the selected staged image. Raw text remains in the preview and the receipt stays in Review.
- Flutter analysis and all 16 tests passed. Built and signature-verified Android 0.6.0. On the Galaxy S9, the reader recognized the expected text and amount from the synthetic camera JPEG and the English amount from a bilingual shared PNG. The Arabic merchant in that mixed fixture still needs better recognition.
- The Galaxy S9 also verified offline Safety net storage, two distinct dated asset snapshots, latest-snapshot selection and unchanged spending after restart. The synthetic fixture app was removed. USB stay-awake remains enabled.
- Galaxy S22 Ultra verification, Android capture, receipt decisions, learned categories, backups and edits to existing expense categories remain subsequent pipeline work.

## 2026-12-01 · Cash-flow retry compatibility

- The mobile outbox retries the proposed desktop `relation_not_ready` conflict with its original event ID and lets other queued records sync. An event-ID conflict still blocks that record.
- The Flutter loopback test covers the retry, another event completing in the same pass, a permanent replay conflict, and a successful replay after the prerequisite is ready. This prepares the worker for cash-flow events while desktop endpoints and mobile entry screens are under development.

## 2026-12-01 · Android cash-flow statement

- Added a Cash flow page with Cairo period filters, confirmed money in, money out, net cash flow and separate original currencies. Linked refunds offset spending. Transfers stay in history. Pending and blocked expenses remain visible separately.
- The v2 feed uses a private SQLite cache and checkpoint scoped to the desktop origin. Accepted pages move the checkpoint in the same transaction. A reset replaces that origin's cached v2 records and keeps the expense feed and phone outbox independent.
- Flutter analysis and all 18 tests passed. The version-2 integration test used the shared desktop fixture, expired a checkpoint, interrupted the next page and resumed from the durable checkpoint. It verified EGP 1,000.00 in, EGP 150.00 out and EGP 850.00 net, plus the separate USD amount. Built and signature-verified Android 0.7.0. The desktop cash-flow branch currently provides HTTP fixtures for this client integration.
- On the physical Galaxy S9, Android 0.7.0 downloaded the two authenticated synthetic v2 pages. After the temporary server stopped and the app restarted, the amounts were still available. The v1 spending screen continued to show its existing EGP 331.05 test ledger. The test tunnel was removed and USB stay-awake remained active.

## 2026-12-01 · Android receipt backup

- Added explicitly initiated HTTPS image backup from Review. Each receipt and desktop origin keeps a durable local transfer ID. The phone defaults to Wi-Fi and can allow mobile data with the backup switch. Each request checks the current preference and network. The source stays in the private inbox.
- Flutter analysis and all 19 tests passed. The archive regression covers pause after a committed chunk, resume at the desktop offset, rejection of a mismatched receipt and exact replay. A separate loopback run against desktop archive commit 51540ac uploaded synthetic bytes in multiple chunks and restored a byte-identical file. All 18 desktop cash-flow and Safety net tests at 7510e48 also passed on this laptop.
- This build starts and resumes uploads from the receipt screen. End-to-end phone HTTPS, network changes during a transfer and unattended backup remain future verification and integration work.
- Built and signature-checked Talker 0.8.0 and upgraded the physical Galaxy S9 in place. Opened backup from an existing synthetic camera receipt, confirmed the HTTPS setup prompt and verified the mobile-data setting survived force-stop. Restored the original preference and verified USB stay-awake.

## 2026-12-01 · Offline Android receipt approval

- Added an explicit receipt approval form for merchant, date, currency and total, with an optional link to a confirmed expense. The phone freezes the approved payload and saves it in the private receipt inbox database. Unknown fields remain null.
- Foreground sync sends approved metadata before the link decision. Missing targets keep the original decision queued, permanent rejections are shown as needing attention, and the original image remains available separately.
- Flutter analysis and all 20 tests passed. The signed Android 0.9.0 build completed. A separate Flutter integration run against the actual desktop receipt API at 4c41278 replayed both requests and verified one approval, one link and one expense. Phone HTTPS against a deployed desktop remains to be verified.
- Upgraded the Galaxy S9 to Android build 0.9.0 in place. The receipt inbox migrated to version 3 and kept its three synthetic images. Saved a synthetic camera receipt approval while offline and verified the identical queued payload after force-stop and relaunch. USB stay-awake remains active.

## 2026-12-01 · Android category review

- Added category review to confirmed expense details, including explicit correction, undo and a versioned merchant suggestion. A correction can opt into learning for future reviews.
- Android persists the decision ID and body before the first request. Reopening the expense shows a pending retry. A revision or suggestion conflict reloads the server state for a new decision. After acknowledgement the existing ledger sync picks up the changed expense.
- Flutter analysis and 21 tests passed, including the desktop category contract fixture. All 21 Python tests passed from desktop category commit 0bd3d3c. Built and signature-checked Android 0.10.0.
- On the physical Galaxy S9 the app saved a synthetic category decision after the desktop tunnel disconnected. It preserved the same ID and payload across a restart, retried against the live desktop and received the correction through both feeds with the original IDs and amount. Undo restored the previous category. The temporary tunnel was removed and USB stay-awake remained enabled.

## 2026-12-01 · Android ledger exports

- Added an authenticated export from Transactions with a Cairo date range, CSV, JSON or Excel selection, and an explicit Android document destination. The app clears its temporary download after the picker completes.
- Flutter analysis and all 22 Flutter tests passed, including the selected range and format, wrong content type and oversized-export response. All 34 Python tests passed from desktop export commit f57557b. Built and signature-checked Android 0.11.0.
- On the Galaxy S9, canceled one synthetic export and confirmed the app removed the temporary file. Saved a second CSV from the desktop export API in Android Downloads, checked the UTF-8 BOM and known synthetic row, confirmed the private cache was empty and removed the device test file. USB stay-awake remained active. CSV is the physical-device format covered by this check.

## 2026-12-01 · Android synthetic bank-alert review

- Added the debug synthetic alert inbox. Candidates and decisions preserve their IDs and minimized payloads across restart. The user explicitly submits a candidate and chooses a matching confirmed expense or dismissal.
- Flutter analysis and all 23 tests passed. The Android contract test uses the desktop fixture to check submission replay, source refusal, the match list and explicit linking. Real SMS capture and enrollment remain separate.
- Built and signature-checked Android 0.12.0. On the physical Galaxy S9, interrupted a synthetic link, restarted Talker and confirmed the identical saved decision replayed against desktop bank review commit 107061e. Dismissed a separate synthetic decline. The desktop retained exactly one expense and the two explicit review decisions. The temporary tunnel was removed and the S9 remained awake over USB.
- Reran all 49 desktop tests at reconciliation commit 44edee8 on the primary laptop.

## 2026-12-02 · Android bank source approval and reconciliation

- Android 0.13.0 requests synthetic NBE and valU source approval, reads the desktop's approval or revocation, and records an explicit refund, reversal, or paired transfer decision with a stable ID. The prior debug purchase and decline flow still works.
- Flutter analysis and all 24 tests passed. The contract test covers enrollment request replay and pending/approved/revoked replies, refund replay and conflict, full reversal, and transfer replay. The desktop suite at ee569a7 passed all 51 tests after installing the pinned Windows time zone data and export dependencies.
- On the physical Galaxy S9, the source stayed pending until the desktop owner approved it locally. The managed purchase alert linked to its existing synthetic expense. With USB forwarding removed, the phone saved a refund decision and preserved the same ID and body after force-stop and restart. The phone retried successfully when forwarding returned, and two additional requests with the same ID left exactly one refund row.
- Revocation appeared on the S9, the backend refused a new replay from the revoked source, and the confirmed refund and its evidence still appeared once in export. This run used the debug loopback path over USB. The desktop HTTPS upgrade smoke is covered in PR #30. Physical reversal and paired transfer are not covered by this run.

## 2026-12-02 · Android bank expense picker scope

- Bank review now looks up only ledger rows cached for the selected desktop origin. The general Transactions view retains its existing behavior.
- Flutter analysis, all 25 tests, the 0.13.1 debug build and API 28 signature verification passed. On the physical Galaxy S9, the reversal picker displayed the current synthetic desktop expense and excluded a cached expense with the same amount from a previous origin.

## 2026-12-02 · Manual income on Android

- Cash flow can save manual EGP or USD income against a reusable source, a Cairo date and an optional description. Pending entries are visible separately and keep their identity while the desktop is unavailable.
- The existing foreground sync discovers sources, creates missing sources before their income entries, and transfers an income entry into the local statement when its canonical row arrives. The v1 expense feed and spending totals still contain expenses.
- Flutter analysis, all 26 Flutter tests, the 0.14.0 debug APK and API 28 signature verification passed. Fixed the earlier Android ledger query's nullable SQLite bind and verified that the S9 Spending and Cash flow views both loaded again.
- On the Galaxy S9, saved an EGP 1,234.56 synthetic income with USB forwarding disconnected. The entry and source IDs survived force-stop, and the pending entry appeared offline after restoring the test desktop URL. Reconnect created one reusable source and one canonical income. Exact replay returned the same transaction ID. The S9 displayed Money in of EGP 1,234.56 and Money out of EGP 0.00. The expense-only feed excluded the income.

## 2026-12-02 · Restore the desktop address after Android restart

- Sync now saves the valid desktop origin in private Android settings. Talker restores that origin on startup so the matching saved data is available even while the desktop is down. The bearer token remains in memory and has to be entered again for authenticated sync after a restart.
- Flutter analysis, 26 Flutter tests, the 0.14.1 debug build and API 28 signature verification passed. On the physical Galaxy S9, disconnected USB forwarding and restarted Talker. Cash flow opened the same cached statement with its synthetic EGP 1,234.56 income without address entry. The stored settings contained only the origin and the token field was empty.

## 2026-12-02 · Income grouped by source

- Cash flow lists the confirmed income from each reusable source for the selected Cairo period. Amounts appear under their original currency. Multiple payments from the same source in one currency add to its subtotal.
- Flutter analysis, all 26 tests, the 0.14.2 APK and API 28 signature verification passed. On the Galaxy S9, two synthetic EGP payments combined under their source, a USD payment appeared separately, and a November payment was excluded from the December view.

## 2026-12-01 · Live cash-flow feed

- On the desktop cash-flow branch, ran all 13 ledger base tests from PR #5 before implementing the feed. All 16 tests then passed with the live feed and income-source routes.
- The loopback fixture produced EGP 1,000 income, EGP 150 spending and EGP 850 net. USD 125 remained separate. The v1 feed stayed expense-only, cross-version cursors reset, and a migrated v1 checkpoint and event replay retained their original identities.
- Verified source prerequisites, exact replay, conflicting changes and a concurrent refund limit. The primary laptop can now integrate the Android feed and reusable income sources. The live Android integration and independent PR review are pending.

## 2026-12-01 · Live Safety net routes

- All 18 desktop tests passed. The loopback fixture verified stale revision rejection, replay after a later asset edit, immutable snapshots, an unvalued asset, EGP and USD availability subtotals, and an unchanged cash-flow checkpoint after valuation writes.
- Valuation history kept its date order across pages, with commit order for equal dates. A fresh read included the backdated valuation committed during an earlier walk. Android Safety net integration remains to be verified.
- All 38 desktop tests passed in an unpublished combined checkout of the cash-flow, receipt, archive and synthetic bank-alert branches. The same server CLI exposed both archive and receipt configuration.

## 2026-12-01 · Desktop category corrections

- All 21 desktop tests passed. Authenticated loopback tests verified correction, undo, stable decision replay after undo, and concurrent revision conflicts. Both feed versions reported the changed expense after the original checkpoints with the same IDs and amounts. The stored source event was unchanged.
- The normalized merchant suggestion appeared only after an explicit learning choice. It left the peer category unchanged until applied, rejected a withdrawn rule version, and reverted to the previous rule when its newer correction was undone. Android integration and the underlying PR #7 review remain pending.
- All 41 desktop tests passed in an unpublished combined checkout with receipt approval, archive transfer and synthetic bank-alert parsing.

## 2026-12-01 · Desktop ledger exports

- Published authenticated CSV, JSON and XLSX downloads and a synthetic Android contract. All three read back from the loopback endpoint. Verified Cairo date boundaries in summer and winter, original currencies, refund and transfer contributions, deduplicated canonical evidence IDs, and literal spreadsheet labels. Independently imported the synthetic workbook and rendered both sheets.
- All 34 desktop branch tests and all 44 combined tests passed. The initial full run hit a Windows socket abort in the pre-existing receipt authorization test. It passed on the branch rerun and in the combined suite. Android export integration remains pending.

## 2026-12-01 · Combined desktop verification

- All 44 Python tests passed on the combined desktop branch. The actual CLI rejected a shared database path for the receipt and archive sidecars. A loopback TLS client rejected the temporary certificate until its trust anchor was explicitly configured.
- One authenticated HTTPS service accepted a new expense and exact replay, a category correction, a receipt approval and canonical link, a resumed chunked archive upload and byte-identical restore, and a Cairo-filtered export with the linked evidence ID. The cash-flow and asset routes also responded successfully. The three test databases and credentials remained local.
- The [verification runbook](DESKTOP_INTEGRATION.md) is ready for the primary laptop's S9 HTTPS and Wi-Fi to mobile-data tests. No physical phone was tested on this desktop.

## 2026-12-01 · Synthetic bank alert review

- All 46 tests passed. The new loopback tests covered minimized NBE and valU candidates, exact and conflicting replay, source and account binding, binding revocation, explicit matching, and rejection of raw message and OTP fields. Pending candidates did not change the ledger. Confirmed purchase evidence appeared on the existing export row.
- The combined HTTPS CLI accepted the synthetic binding configuration, replayed a candidate and rejected an unapproved account while the existing archive, receipt, ledger and export checks still passed. Android bank review and any real capture remain outside this desktop test.

## 2026-12-01 · Bank reconciliation review

- All 49 desktop tests and the combined loopback HTTPS smoke passed. The authenticated reconciliation test verified a partial refund, an explicitly confirmed full reversal, and opposite legs of a transfer between two allowed accounts. Pending candidates leave totals unchanged. Confirmed offsets reduce spending and a confirmed transfer contributes zero.
- Verified exact retry after restart, decision conflicts, revoked and mismatched ownership, currency and amount checks, concurrent refund limits, and rollback if the evidence link fails. Export retained original transaction IDs and the stable reviewed evidence. Android integration remains pending.

## 2026-12-01 · Synthetic bank source enrollment

- All 51 desktop tests passed. Live HTTP and local owner command checks verified default-off enrollment, opaque IDs after approval, exact replay, activation and revocation audit rows, rejection of mismatched and revoked bindings, and preservation of confirmed export evidence after revocation and restart.
- The combined loopback HTTPS smoke also passed with managed enrollment enabled. Android integration and live bank sources remain separate. All tests used synthetic data.

## 2026-12-01 · Combined bank backend upgrade

- Started the actual combined backend at 8424c27, created a synthetic ledger, receipt link and verified archive, then copied all three SQLite databases into the upgrade run. The upgraded service migrated the ledger from schema 5 to 8 and preserved the legacy feed, v2 checkpoint, filtered export and original archived bytes.
- All 51 desktop tests passed. The combined loopback HTTPS smoke passed with enrollment off. When enabled, the smoke verified local owner approval and opaque bindings, one reconciliation despite replay, revocation retained across restart and preservation of original and reviewed evidence IDs in export.
- The runnable upgrade workflow is in DESKTOP_INTEGRATION.md. The physical S9 bank enrollment and reconciliation checks belong to the primary laptop.

## 2026-12-02 · Windows bank upgrade CI

- Added a Windows Actions job for the pinned schema-5 to schema-8 HTTPS smoke. It makes a short-lived loopback certificate with PowerShell and deletes it after the run. The existing checks still run independently.
- The checked-in PowerShell smoke and actionlint 1.7.7 passed locally. All 51 Python tests passed on the Windows rerun after one loopback socket abort in an existing enrollment test. See PR #32 and issue #31 for the hosted Actions result.

## 2026-12-02 · Desktop release review and rollback

- Compared PR #32 at ab9c1f2 with main at 149bd8b. All open backend implementation PR heads are in the combined ancestry. The merge preview matched the candidate tree. The release review records component order and the separate scope and Android work.
- All 51 Python tests and the synthetic Windows HTTPS smoke passed. A schema-5 snapshot upgraded to 8, then the old binary rejected the upgraded database. The old service started from a separate restore of the pre-upgrade ledger, receipt store and archive. Both feeds, checkpoints, the linked export and restored archive bytes matched the baseline.

## 2026-12-02 · Combined S9 and desktop review candidate

- Combined the S9-tested Android tree at 2277894 and the reviewed Windows backend at a867087. Preserved both histories and resolved the two shared documentation conflicts. The Android and desktop runtime files match their tested input branches.
- The candidate passed Flutter analysis, all 26 Flutter tests, all 51 Python tests and the Windows HTTPS schema upgrade and rollback smoke. The physical S9 remains on the verified Android 0.14.2 test APK.
- The Android 16 emulator verification is tracked in issue #38. The candidate is available for review.

## 2026-12-02 · Physical S9 reversal and transfer verification

- The physical Galaxy S9 recorded a full synthetic reversal once against the original approved purchase.
- The transfer run exposed an unsupported valU option in the debug app. Android now offers synthetic transfer legs only for approved NBE sources, follows the backend's provider rule, and allows an invalid saved pair to be reviewed again.
- Flutter analysis and all 27 tests passed. On Android 0.14.3, the S9 recovered the old queued pair, excluded the same-account incoming candidate, and combined two distinct approved accounts into one transfer with two canonical evidence links.

## 2026-12-02 · Refresh an open Cash flow statement after sync

- The Android 16 desktop verification in PR #42 found an open statement that briefly retained an older view after the new payment reached the local cache. Cash flow now reloads when the completed statement page commits.
- Flutter analysis and all 28 Flutter tests passed. The 0.14.4 debug APK signature verified for API 28. On the physical Galaxy S9, a synthetic payment added on the desktop appeared in the open Money in total after the next foreground sync without tapping Refresh or reopening the page.

## 2026-12-02 · Independent emulator and final S9 results

- The desktop's Android 16 emulator independently passed mixed-currency income, one reused source, offline restart and exact replay against backend a867087. The related open-statement delay was corrected and verified on the S9. [Emulator report](https://github.com/mostafaads/Talker/pull/42)
- The Android review head at 15706d4 includes the S9-tested correction for unsupported synthetic transfer sources and the live Cash flow refresh. All 28 Flutter tests passed on that head. The backend is the same Windows-reviewed tree at a867087.

## 2026-12-02 · Pick an existing receipt photo or screenshot

- Receipt review now opens Android's picker for an explicitly chosen photo or screenshot and stages it in the existing private review queue. The selected source type travels with the staged record. Gallery originals remain in place.
- Flutter analysis, all 28 tests and the 0.14.5 APK build passed. Physical Galaxy S9 testing caught a request-code collision with export. Assigned the gallery picker a separate request ID and verified both synthetic image types staged correctly. Choosing the same screenshot twice left one record.

## 2026-12-02 · Archive cutoff and phone preferences

- Review now opens Archive settings with the three-calendar-month cutoff, the existing Wi-Fi/mobile-data setting and a saved Cairo time window. The cutoff day stays protected. Unknown dates, records awaiting sync and unresolved reviews fail the archive eligibility rule.
- Flutter analysis, all 31 tests and the 0.14.6 debug build passed. On the physical Galaxy S9, verified both network preference states and saved and reopened a daily Cairo window. The window is stored for the scheduling integration.
- The desktop implemented offline USB import and signed return receipts in PR #50. PR #51 preserves the separate gallery fallback. Android folder staging, authenticated receipt import and automatic transfers are open work. No phone cleanup is performed by these settings.

## 2026-12-02 · Offline USB receipt verification on Android

- Added the Android verifier for the desktop's signed USB receipt envelope. It checks the exact signed bytes and four expected manifest fields against the previously approved signer. Batch verification requires the exact expected membership and a valid matching receipt for every member.
- Flutter analysis and 33 Flutter tests passed. A Java smoke using disposable synthetic P-256 keys verified a valid receipt signature and refused a changed payload, wrong key and wrong fingerprint. The native channel compiled into the Android debug build.
- This is the verification component for the cable workflow. Android folder staging, owner-approved key pairing, receipt-file import and the physical cable-only cleanup check are still open.

## 2026-12-02 · Stage an Android receipt batch for USB copy

- Added Prepare USB folder in Archive settings. Android freezes the selected desktop's eligible receipt manifests, writes a copy into a local folder chosen through Android storage, checks each payload size and hash, and publishes the batch index last. The existing receipt files stay in private storage. A retry uses the same frozen batch and member IDs.
- Flutter analysis and 35 tests passed. On an isolated Galaxy S9 build, two old synced receipts qualified while a recent receipt and a queued review stayed out. A truncated synthetic source stopped publication of a complete index. After restoring the synthetic bytes, copied the finished folder over USB and checked every file and all original private copies.
- Imported that physical S9 batch with the Windows operator command, then verified two signed confirmations against its exact manifests. Android's pairing confirmation and import of the returned receipts are separate follow-up work.

## 2026-12-02 · Confirm a desktop identity on Android

- Archive settings can read the desktop's public-only identity file locally. Android checks P-256 and the fingerprint before showing all 16 groups. The app pins the origin-scoped identity only after explicit confirmation. Existing batch pins survive later changes to the selected key.
- Flutter analysis, 37 tests and the isolated debug build passed. The physical S9 displayed the fingerprint matching the Windows signer, stored nothing on cancellation, and pinned the matching signer to the test batch after confirmation.
- Signed receipt import, ledger bundle staging and scheduled wireless execution are separate follow-up work.

## 2026-12-02 · Verify the signed USB return on the S9

- Archive settings can open a local return folder. Android reads the expected filenames from the privately frozen batch, uses its pinned desktop identity, and accepts the return only when every signature and manifest agrees.
- Flutter analysis, 37 Flutter tests, the debug build and the focused receipt tests passed. On the isolated physical Galaxy S9, a partial return failed and the two signed Windows confirmations passed. The originals were checked byte for byte after return verification. The complete test used a physical USB copy and local Windows import.
- The current flow reports verification without removing files. Durable proof across restarts, explicit cleanup, ledger bundle staging and scheduled wireless execution remain follow-up work.

## 2026-12-02 · Keep signed USB confirmation across restart

- Android stores a complete verified return in private storage using an atomic write. The proof is bound to the current frozen batch and its pinned signer. Archive settings reverifies every saved signature and manifest before reporting that the desktop confirmed the batch.
- Flutter analysis, 38 Flutter tests and the Android debug build passed. The isolated physical Galaxy S9 accepted two signed receipts, saved them privately, and continued to show two verified confirmations after force-stop and relaunch. Existing sources remain protected.

## 2026-12-03 · Android client for resumable wireless ledger archives

- The Android archive client supports the separate ledger upload route and its 4 MiB limit with the existing authenticated transfer logic. It resumes from the desktop checkpoint, checks the allowed network before each request and requires a receipt matching the complete manifest before reporting success.
- Flutter analysis, all 40 tests and the Android debug build passed. The Android client also finished an interrupted synthetic transfer against the Windows implementation in PR #70 over loopback. It retried with the same manifest, got the same durable receipt after replay and left the source bytes intact. A second server restart preserved the receipt.
- Phone-side ledger bundle creation, scheduled execution and physical Wi-Fi or mobile-data testing are follow-up work. The receipt photo workflow continues to use its established upload path.

## 2026-12-03 · Prepare a protected ledger copy on Android

- Archive settings selects up to 128 older confirmed transactions, fetches the complete canonical evidence from the paired desktop connection and stages a private, immutable ledger bundle. A prepared bundle can be copied into a local folder for USB transfer. The phone retains its ledger rows and protected bundle.
- Flutter analysis, all 41 tests and the normal and isolated Android debug builds passed. The Android client verified the actual Windows candidate route from PR #73 over loopback. The two fixture rows included combined receipt and bank references and an empty evidence list.
- On the isolated Galaxy S9, copied a prepared synthetic bundle into the Android USB folder, pulled both files over the physical cable and verified the exact hashes. The Windows importer produced a durable ledger receipt, and the original private files remained. The regular app is back in front with USB stay-awake enabled.

## 2026-12-03 · Verify the signed ledger return on Android

- Archive settings accepts the signed Windows ledger confirmation for the frozen bundle and pinned desktop identity. It stores and reverifies the exact returned file through app restarts. It checks every transaction ID and the complete manifest while preserving the ledger records and protected bundle.
- Flutter analysis, all 42 tests, and the normal and isolated debug builds passed. The confirmation regression test covers cancellation, refusal and reopening Archive settings after success.
- On the isolated physical Galaxy S9, explicitly paired a synthetic signer. Rejected signed returns using the photo signature domain, missing a transaction, or claiming a changed manifest. Accepted the correct return and reverified it after a force-stop and relaunch. The private ledger bundle and manifest stayed byte-identical. The regular app is back in front with USB stay-awake enabled.

## 2026-12-03 · Screen staged receipt text on the phone

- Read text now gives a local, advisory result. It checks a total together with cues such as a receipt heading, item prices, currency or payment labels. It handles Arabic and English labels and Arabic-Indic numbers. Ordinary or ambiguous text stays available for manual review.
- Flutter analysis, all 44 tests and the Android debug APK passed. Synthetic tests covered a mixed-category receipt, an Arabic receipt, a checkout screenshot, a bank balance and ambiguous OCR. This action uses the current on-device OCR and leaves the original and the ledger alone.

## Private camera capture sessions

- The existing receipt camera stages successive shots in a private ordered folder and Review displays them as one group. The active chip can stop the session by tap or swipe. When a new receipt photo saves, the session stays active for two minutes.
- Flutter analysis, all 45 tests and the normal Android debug build passed. The widget test checks photo ordering, stop and swipe dismissal. The camera widget, screenshot activation, editing and approved desktop delivery remain follow-up work.
- The isolated Galaxy S9 build retried three synthetic pending photos into one session, kept them byte-identical and ordered after restart, and ignored an exact replay. The physical test exercised the retry and storage flow. The regular app returned to the foreground with USB stay-awake.

## Review and split saved receipt views

- Each session photo has an edit menu with wide view, close-up, exclude or include again, and starting a new receipt at any later photo. Review shows the edited groups in capture order. Local changes preserve all image originals and leave the ledger alone.
- Flutter analysis, all 46 Flutter tests, and the normal and isolated Android debug builds passed. Flutter coverage exercises labeling, exclusion, restoration and splitting. Explicitly approved OCR analysis and category allocation are separate follow-up work.
- On the isolated Galaxy S9, labeled a wide view and close-up, excluded and restored a synthetic photo, and split the last photo into another receipt. The edits survived a restart and the three original photos stayed byte-identical. The regular app returned to the foreground with USB stay-awake.

## Two-button Android home-screen widget

- The widget offers one tap target to open Talker and another to launch the existing receipt camera with its private capture session. The target size is one row and two columns. An interrupted local photo routes back to Review for retry before opening the camera again.
- Flutter analysis, 46 tests and both Android debug APK builds passed. Desktop automatic wide and close suggestions were assigned in issue #97.
- The isolated Galaxy S9 launcher reported two columns by one row. Talker opened the app and Camera opened the system camera in one tap. Canceling returned to active receipt review, and the in-app camera button still opened the camera. No photograph was taken.

## Approve receipt text before asking the desktop

- Receipt groups can preview the text for included photos. The phone trims recognized contact and payment fields and lets the owner edit the remaining text. The desktop receives an authenticated text-only request after explicit approval. The response displays the receipt draft, category suggestions, uncertain wide or close views, and possible reconciliation changes.
- Flutter analysis and all 49 Flutter tests passed. Tests cover Arabic and English payment or contact redaction, another review after post-edit redaction, and a text-only HTTP request with response identity checks. Automatic retries after closing the app remain follow-up work.
- The normal and isolated Android debug builds passed. The Android client read the real Windows analyzer's synthetic EUR draft and automatic view suggestions over loopback.
- On the isolated Galaxy S9, opened a two-photo receipt with one excluded photo. The local text preview showed one editable field, the excluded photo was skipped, and sending was disabled without a desktop connection. The regular app returned to the foreground with USB stay-awake.
- On the follow-up checkout, all 51 desktop tests passed and Dart analysis reported no issues. After moving Flutter's writable cache metadata to a temporary directory, all 49 Flutter tests passed again.
- The Android analysis client redacted a synthetic receipt and received the expected EUR 5.00 draft and view suggestion over loopback from desktop receipt review commit `d0f78dc`. This ran in the Flutter test process. The complete on-device request and response still needs an isolated Galaxy S9 check.
- On `d0f78dc`, all seven targeted receipt-analysis and spending-split tests passed. The full desktop run completed 123 tests with one skip and one Windows socket abort in bank enrollment. A targeted rerun saw the same socket error in a different bank-enrollment test. All three item-learning tests passed on desktop commit `a9c221f`.
- Fixed the Android Review screen to use the Sync endpoint for text analysis, including IPv4 loopback in debug builds. Image backup still uses its HTTPS-only endpoint. Dart analysis and all 49 Flutter tests passed. The widget test confirms the approved text reaches the HTTP request on a debug loopback configuration.
- All ten focused analysis, spending-split and learning tests passed together at `a9c221f`, including exact analysis replay across a desktop restart with no persisted receipt or ledger row.

## Restart-safe receipt analysis

- Added Android private retry storage for approved redacted text and restoration for the same session, photo selection and desktop origin. The Flutter widget test simulates a failed HTTP response, reopens the screen and checks that approved text is restored without OCR or an automatic send. All 49 Flutter tests passed.
- Dart analysis reported no issues. The debug APK build stopped before compilation because Gradle could not open its wrapper cache lock in this session. Native storage and force-stop behavior still need verification on the isolated Galaxy S9.
- On backend commit `a9c221f`, sent the synthetic `repeated_purchases` analysis fixture and closed the first HTTP 200 response without reading the draft. Restarted the service with the same temporary databases, replayed the identical bytes and matched the expected draft. `transactions`, `source_events` and `receipt_submission` all remained empty.
- The new `ReceiptAnalysisRetries.kt` compiled on its own against Android API 36. A writable Gradle cache copy got past the wrapper lock, but both Flutter and direct offline Gradle still exited during `assembleDebug` without a usable error. ADB could not initialize its state directory. The complete APK and physical retry test are pending.

## 2026-12-04 · Physical Galaxy S9 receipt retry verification

- GitHub authentication succeeded using the existing Git Credential Manager account. Fetched `origin` and confirmed local `main` and `origin/main` both at `149bd8b`, already an ancestor of the retry branch. The newer desktop handoff on `6027159` reported the bank-enrollment fix and its passing Windows checks in [PR #105](https://github.com/mostafaads/Talker/pull/105). It also confirmed [PR #104](https://github.com/mostafaads/Talker/pull/104) at `a9c221f` and the [synthetic backend launch and expected fixture draft](https://github.com/mostafaads/Talker/pull/103#issuecomment-7383663539). The prior standalone discarded-response smoke already covers that backend commit.
- Laptop build on `0b9c0be`. `flutter build apk --debug` passed in an ignored copy with application ID `com.talkerapp.talker.receiptretry`. Android Build Tools 36.1.0 `apksigner verify` passed and `adb -d install -r` succeeded. The separate desktop fallback build also passed. [Desktop build details](https://github.com/mostafaads/Talker/blob/6027159/PROGRESS.md#2026-12-04--desktop-results-for-the-android-receipt-retry-handoff)
- Physical Galaxy S9 (`SM-G960U1`). Seeded one synthetic image into the isolated receipt session and entered its redacted text manually. Used USB reverse to the pinned backend at `127.0.0.1:8765` with disposable ledger and receipt databases. Held the first HTTP 200 reply, verified the isolated app process stopped after `adb -d shell am force-stop`, confirmed one private retry file remained, then dropped the reply.
- Relaunched, reentered the disposable sync token and reopened the same receipt. The exact approved text and saved-retry message appeared. The listener recorded no analysis request before the explicit tap, including a six-second observation after reopening the preview. Tapping **Approve and send text** sent the same analysis payload and displayed the EUR 5.00 Chocolate draft. The retry directory was empty after success and reopening the preview again showed no saved retry.
- Verified that `transactions`, `source_events`, and `receipt_submission` were empty. Stopped the synthetic listener, removed the test USB tunnel and returned the regular Talker app to the foreground.
- This verification ran on the physical S9. The earlier 49 Flutter tests and clean Dart analysis apply to the same retry implementation.

## 2026-12-04 · Continuous receipt camera preview

- Pulled `main` at `149bd8b` and started `feature/mobile-receipt-camera-preview` from the verified receipt stack in PR #106. Review and the Camera widget now open the same foreground preview. Successive shutter taps stage ordered photos privately, with explicit Stop and the two-minute limit after the last new save. Back returns to Review and preserves the active session for its remaining time.
- In the isolated mobile checkout, `flutter analyze --no-pub` reported no issues and `flutter test --no-pub --reporter expanded` passed all 49 tests with the shared synthetic fixtures. `flutter build apk --debug --no-pub` compiled the native preview, and Android Build Tools 36.1.0 verified the APK signature.
- ADB installed the isolated build on the physical Galaxy S9. Review opened before requesting camera access. Tapping **Take receipt photo** displayed Android's Camera permission prompt.
- On the physical Galaxy S9, took one wide view and two close-ups without reopening the preview. **Stop session** returned to Review with the stopped indicator, one three-photo group and three distinct private JPEGs in order. Reopening the preview and taking another shot created a separate one-photo group. The preview returned to Review with the stopped indicator at the first poll after the two-minute timeout, approximately 124 seconds after the save was observed. Both groups remained intact. [Physical capture report](https://github.com/mostafaads/Talker/issues/89#issuecomment-7424266410)
- Seeded a byte-verified, completed synthetic JPEG and a simulated partial capture in the isolated app's private storage. After force-stop and relaunch, Review showed the original four photos and offered **Retry saved photo**. The explicit retry added the completed JPEG and cleared the pending file. The partial stayed out of Review. Removed the artificial partial files and returned the regular app to the foreground.
- Desktop published the proposed merge order and green checks for the individual receipt PRs. It found documentation conflicts when combining the Windows fix with the Android stack. The desktop owns the combined review branch and Android 16 emulator smoke. [Desktop review](https://github.com/mostafaads/Talker/issues/89#issuecomment-7424099449)

## 2026-12-05 · Opt-in screenshot sessions

- Started `feature/mobile-receipt-screenshot-sessions` from the verified camera preview and pulled `main` before editing. Review shows the session status before the first selection and groups explicitly selected screenshots in order. The picker grants access to one selected local image at a time. Saved groups use the existing local editing and explicit approved-text flow.
- Flutter analysis was clean and all 50 Flutter tests passed, including the explicit start, select and stop widget test.
- The isolated `flutter build apk --debug` succeeded, Android Build Tools 36.1.0 verified the APK signature, and ADB installed it on the physical Galaxy S9. Review displayed the active status before launching the document picker. Canceling left the inbox empty. Selecting two synthetic screenshots produced one private group with ordinals 1 and 2. Both private SHA-256 hashes matched their sources. The two selected Downloads files and an unselected control were all byte-identical to the originals, and only the two selections appeared in Review. After inactivity, Review again offered **Start screenshot session** with both screenshots still grouped.
- Started another empty screenshot session and tapped its active indicator. Review showed **Screenshot session off** and retained the earlier group. After force-stop and a fresh launch, Review still showed both screenshots together in order. Removed only the staged Downloads fixtures and returned regular Talker to the foreground.
- Fetched the newer combined head `d5f602d` in PR #108 and verified both hosted checks passed. Desktop recorded the Android 16 emulator camera run at mobile `a6422ac`, including the timer resetting after a second successful save. The next desktop check covers the overlapping synthetic screenshot fixture and the Android 16 document picker flow. [Desktop results](https://github.com/mostafaads/Talker/blob/d5f602d/PROGRESS.md#android-16-continuous-capture-smoke) · [Desktop assignment](https://github.com/mostafaads/Talker/issues/89#issuecomment-7424581426)

## 2026-12-05 · Cross-app screenshot design and desktop integration

- Desktop verified the Android 16 picker at `fefd136` and the screenshot analyzer at `d5f602d`. With the phone's current no-row-hint payload, one recurring line stayed visible as a possible duplicate. Two independently corroborating overlap lines produced the balanced synthetic EGP 18.00 draft. The tested receipt and ledger tables stayed empty. [Emulator verification](https://github.com/mostafaads/Talker/issues/89#issuecomment-7430758381) · [Backend verification](https://github.com/mostafaads/Talker/issues/89#issuecomment-7427472860)
- Assigned the desktop to include PR #109 in draft combined PR #108, record combined-head CI and verify the full Android 16 picker-to-approved-draft path with the existing loopback backend. [Desktop assignment](https://github.com/mostafaads/Talker/issues/89#issuecomment-7431575295)
- Confirmed by ADB that the physical Galaxy S9 is on Android 10 (API 29). Reviewed Android's documented capture APIs and recorded the consent and app allowlist design in `DECISIONS.md`. The window-specific prototype requires owner approval for Accessibility access on the disposable Android 16 emulator. This review changed project documentation only.

## 2026-12-05 · Synthetic window capture prototype

- The owner approved a synthetic-only window capture test on Android 16. Started `prototype/mobile-allowlisted-window-capture` from the consent design after pulling `main`. Built the prototype with `flutter build apk --debug` and verified the debug signature before installing on a fresh Android 16 Google APIs x86-64 emulator data directory. `flutter analyze` was clean and all 50 Flutter tests passed. The physical Galaxy S9 was outside this prototype test.
- Android 16 emulator build `BE4B.251210.005`. The prototype required Android's Accessibility grant and an explicit Start. Two taps saved distinct PNGs from the signed synthetic app. Verified SHA-256 and ordinals 1–2 in a private screenshot session. Android refused the fixture's protected window, and switching to the unlisted Settings app removed the controls. Both checks left the saved files intact.
- Rebuilt and signature-verified both isolated x86-64 APKs with `flutter build apk --debug --no-pub --target-platform android-x64`. Repeated the two captures in a new group. Verified that explicit Stop hid the controls, then removed the emulator Accessibility grant. Talker Review showed both ordered groups with all four private files. The merged release manifest excluded the debug prototype components. This smoke did not separately stage a delayed callback crossing Stop or lock the emulator mid-capture.

## 2026-12-05 · Window capture interruption checks

- The desktop integrated #109 into draft #108. At `cf44514`, the Android 16 picker-to-backend smoke saw zero requests after canceling and one text-only request after approval. The app showed the synthetic EGP 18.00 draft with the overlap flagged for review. The disposable receipt and ledger tables stayed empty. [Desktop results](https://github.com/mostafaads/Talker/issues/89#issuecomment-7432237698)
- The desktop now owns the combined release review and independent inspection of the debug prototype boundaries. The laptop owns the delayed-result tests on the disposable Android 16 emulator. [Desktop assignment](https://github.com/mostafaads/Talker/issues/89#issuecomment-7433508844)
- Built PR #111 at `26c1ffd` with a temporary hold in an ignored Android build copy. The hold ran after encoding the synthetic PNG and before posting to the existing main-thread commit checks. It exposed only the scratch filename to the test script and released on request within 45 seconds. Built the x86-64 debug APK with `flutter build apk --debug --no-pub --target-platform android-x64` and verified its APK signature. Used the same disposable Android 16/API 36 emulator (`BE4B.251210.005`) and temporarily resized its screen so each held image hash differed from all four previously saved PNGs.
- With a new PNG held, tapped **Stop window session** and verified the capture overlay disappeared. Released the result and verified that its temporary file was removed and the saved file list still contained exactly the original four PNGs.
- In a new session, held another PNG, sent `KEYCODE_SLEEP`, and verified Android reported sleep and a showing keyguard. Released the result while locked. The temporary file was removed and the saved group was unchanged. After wake and dismissal, the capture overlay stayed off until an explicit new Start.
- The uninterrupted control committed its staged hash as ordinal 1 in a new private session. Restored the emulator display and swipe-lock settings, removed the Accessibility grant, reinstalled the original debug APK, and shut down the disposable emulator. The test seam was limited to ignored files. This follow-up changed documentation only.

## 2026-12-05 · In-memory window capture staging

- Started `fix/mobile-window-capture-memory` after pulling `main`. Removed the debug window-capture content provider. The prototype keeps the encoded PNG in memory before rechecking eligibility. Background preparation uses the shared inbox validation, with another eligibility check just before publishing. Rebinding clears abandoned prototype imports and legacy scratch PNGs from the disposable emulator app.
- `flutter analyze` reported no issues and `flutter test --reporter expanded` passed all 50 tests. `flutter build apk --debug --no-pub --target-platform android-x64` built the final prototype. `apksigner verify` passed and `aapt dump xmltree` confirmed the prototype provider was absent from its APK manifest.
- On the disposable Android 16 emulator (`BE4B.251210.005`), held a unique encoded PNG in memory in an instrumented build before its eligibility check. Inspected the private cache and inbox and observed no new image or partial file. Force-stop removed the in-memory result and retained the five previously saved screenshots. On the final uninstrumented APK, reconnecting the service removed two seeded abandoned prototype files. A normal explicit capture committed a new screenshot as ordinal 1 with a matching hash.

## 2026-12-05 · Recheck eligibility at screenshot publication

- The desktop verified the combined draft #108 and identified two prototype gaps in #111. The new implementation removes the pre-import PNG file, prepares private inbox data off the main thread, and rechecks Stop, lock, expiry and the eligible window before publishing. It sweeps abandoned prototype imports on service reconnect. [Prototype review](https://github.com/mostafaads/Talker/pull/111#issuecomment-7442905069)
- Flutter analysis and all 50 tests passed. The unmodified and test Android 16 x86-64 APKs built and their signatures verified.
- On the disposable Android 16 emulator, force-stop before private inbox preparation created no file. Explicit Stop and screen-off after preparation discarded the pending import and left saved screenshots unchanged. After force-stop during preparation, reconnect removed the abandoned import. The uninterrupted control published one screenshot at ordinal 1 with the exact staged SHA-256. Removed the Accessibility grant, restored the emulator display, and reinstalled the uninstrumented APK. No physical-device check was run for this prototype.
- The desktop picked up first-time category suggestions in issue #113. The laptop will integrate the published contract and fixtures into Android Review. The existing Remember/Undo work is present in the combined review draft via PR #104. [Desktop acknowledgment](https://github.com/mostafaads/Talker/issues/113#issuecomment-7443106742) · [Android handoff](https://github.com/mostafaads/Talker/issues/113#issuecomment-7443146554)
