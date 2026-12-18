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

## 2026-12-02 · Offline recovery snapshot

- Added the create, verify and fresh-directory restore commands. The recovery set contains all three databases and a size and SHA-256 manifest. Staged copies pass SQLite integrity and foreign-key checks before publication.
- All 57 Python tests passed. Six focused tests exercised the CLI round trip, committed WAL recovery, hash and database corruption, incomplete input, existing destination and cleanup after a partial copy. The Windows HTTPS upgrade and rollback smoke passed using the new snapshot workflow on synthetic files.

## 2026-12-02 · Combined candidate recovery

- Integrated the snapshot tooling from PR #46 into the combined S9 and Windows review candidate at 840a718 on the separate branch for issue #47.
- The Windows loopback HTTPS smoke upgraded schema 5 to 8, confirmed and replayed a synthetic income once, approved and linked synthetic receipt evidence, and stored its verified archive. A fresh schema-8 restore returned the same cash-flow page, income-source list and linked export. The archives created before and after migration matched byte for byte.
- All 57 Python tests passed. The schema-5 rollback still passed from its own restore directory. The old backend refused to open the upgraded database. This run covered synthetic desktop data. Physical camera and screenshot intake remain with the primary laptop.

## 2026-12-02 · Offline USB archive import

- Published the folder convention and synthetic fixture for the Android staging handoff in issue #49. The offline CLI validates the manifest and payload and commits the completed transfer and durable receipt to the existing archive.
- All 64 Python tests passed. Seven synthetic Windows tests covered copied-folder import with the service stopped, durable receipt replay, authenticated status and restore, missing and malformed entries, partial and tampered copies, limits, prior wireless checkpoints, and refusal to issue receipts for unverified or corrupt archives. The Windows HTTPS upgrade and rollback smoke passed again.
- The Windows signer produced an offline return receipt with a disposable P-256 identity. Verification with the matching pinned public key passed. A modified manifest and a different public key failed. The Windows CI job now runs the signed receipt smoke.
- The desktop test used a local copy of the synthetic staging folder. End-to-end physical Android USB staging and cleanup verification remain with the laptop. Real pairing requires an owner-approved signing identity.

## 2026-12-02 · USB archive batch

- Published the batch convention in issue #52 before implementing the importer. The phone retains the full expected manifest set. The desktop checks the copied batch against that set and reuses the existing per-transfer receipt format.
- All 68 Python tests passed. The Windows USB smoke rejected a partial copy and a signing failure without publishing a return directory. Retrying preserved the original receipt timestamp and published two receipts together, each verified against a disposable pinned key. The Windows HTTPS upgrade and rollback smoke also passed.
- The test used synthetic copied folders on Windows. Physical Android staging, receipt verification and cleanup remain with the laptop.

## 2026-12-02 · Desktop public identity for USB pairing

- Published the exact identity filename, three JSON fields, fingerprint display, and public-only synthetic fixture in issue #56 before implementing the command.
- All 68 Python tests and both Windows smokes passed. The export smoke checked the compact public file and grouped fingerprint, preserved an existing output, rejected public-only and P-384 certificates, and used the exported SPKI to verify signed single and batch receipts.
- The test used disposable synthetic certificates. Owner-confirmed Android pairing and the physical cable workflow remain with the laptop.

## 2026-12-02 · Older ledger archive bundle

- Published the versioned format and reproducible synthetic fixture in issue #58 before implementing the local verifier. The verifier checks confirmed ledger rows and complete canonical bank and receipt links through read-only database connections.
- Seven tests covered Cairo daylight-time conversion, original currency, canonical links, modified and unconfirmed rows, exact replay and restore, and unchanged live databases. All 75 Python tests passed on rerun after a Windows loopback connection abort. Both Windows smokes passed.
- Issued durable desktop archive receipts using synthetic data. The phone retains its ledger index and protected copy while ledger-specific confirmation and cleanup are developed.

## 2026-12-02 · Signed ledger acknowledgements

- Published the exact ledger return envelope, signature domain and public-only signed fixture in issue #60 before implementing the Windows signer.
- All 78 Python tests and both Windows smokes passed. The signed claims kept the exact durable receipt and complete transaction membership on replay. Tests rejected altered membership, a wrong key, photo-domain proof, unverified receipts and corrupt archive bytes.
- The signer verified the archived payload and canonical records without needing the source staging folder. It used a disposable synthetic desktop identity. Android ledger acknowledgement import and cleanup remain separate.

## 2026-12-03 · Verified ledger archive recovery

- Added a Windows recovery command that checks the durable ledger receipt, current canonical values and evidence links, and the archived receipt payloads before publishing a fresh folder.
- All 81 Python tests and both Windows smoke tests passed. Recovery tests checked byte-identical output, index membership, unchanged source database files, rejection of missing and altered receipt bytes, and refusal of existing destinations and traversal.
- Tests used synthetic ledger and receipt data. The command copies data to local storage and performs no phone cleanup.

## 2026-12-03 · Resumable wireless ledger archive

- Published the route contract and synthetic checkpoint fixture in issue #68. The Windows server opts in through a dedicated ledger archive database and verifies the completed bundle before making its receipt durable.
- All 84 Python tests and both Windows smoke tests passed. Three loopback tests exercised authenticated upload, partial-body interruption, restart, persisted checkpoints, exact replay, changed retries and complete data that failed verification. The photo route stayed independent, and recovery combined a wireless ledger bundle with receipt bytes from the separate photo archive.
- Tests used synthetic data over Windows loopback. Android scheduling, network policy and physical wireless verification remain with the laptop.

## 2026-12-03 · Canonical archive candidates

- Published the candidate wire contract and synthetic fixture before adding the authenticated read-only route in issue #71. Requests accept up to 128 distinct transaction IDs and use the existing bundle verifier's exact record projection.
- The four Windows loopback tests cover combined bank and receipt links, empty evidence, unchanged canonical data, unavailable stores, missing and unconfirmed selections, duplicate IDs and size limits. All 88 Python tests passed on rerun after a Windows socket abort in the existing event-auth test. Both Windows smokes passed.
- Android selection, eligibility, frozen staging and upload scheduling remain with the laptop.

## 2026-12-03 · Local archive status

- Added a read-only Windows command that reports recent receipt and ledger archive checkpoints separately. Output contains transfer IDs, received and total bytes, verification states and timestamps.
- All 91 Python tests and both Windows smokes passed. Synthetic checks covered empty, missing, incomplete and verified stores, bounded ordering and unchanged database files. The interrupted wireless upload test verified CLI status before and after completion across actual server restarts.

## 2026-12-03 · Recovery snapshots with the wireless ledger archive

- Extended offline create, verify and restore with an optional fourth database for issue #78. Three-database snapshots remain readable and restorable.
- All 94 Python tests and both Windows smoke tests passed on this branch. A restored interrupted transfer retained its exact checkpoint and finished successfully. A verified receipt retained its original manifest and timestamp. Missing or altered files and inconsistent archive rows prevented publication.

## 2026-12-03 · Windows loopback archive HTTPS smoke

- Reused the archive rehearsal from PR #79 and the bank smoke's certificate wrapper for issue #81. Authenticated canonical selection, interrupted transfer, restart, resume and receipt lookup passed over HTTPS. Wrong tokens returned 401. A mismatched hostname and an untrusted certificate both failed the handshake.
- The full Windows suite passed 95 test cases. The certificate-dependent case is skipped by default and passed via `./tools/smoke_bank_upgrade_windows.ps1 -ArchiveOnly`. Both standard Windows smoke commands passed. Windows CI runs the dedicated HTTPS smoke.
- The server bound to loopback and the client used temporary certificate material. No Windows trust store or firewall changes were made. Physical network checks remain with the laptop.

## 2026-12-03 · Local receipt line-item review

- Published the review contract and synthetic English and Arabic/English EGP examples before implementing the explicitly approved local parser for issue #84.
- Tissues and chocolate receive different category suggestions. Quantity math uses half-up rounding. Printed mismatches, unreadable names, unclear adjustments and subtotal-to-total gaps stay visible for review.
- All seven focused parser tests passed. The full Windows suite passed 102 cases with the certificate-dependent case skipped by default. That case passed separately along with the ordinary Windows upgrade and USB smokes. Tests used synthetic text.

## 2026-12-03 · Multi-photo receipt drafts

- Published the ordered session contract and synthetic fixtures before implementing issue #88. The local assembler deduplicates exact segment replay, merges corroborated overlap, preserves distinct wide-view positions and carries forward each row's source references.
- Tests covered three-shot overlap, independent identical scans, ambiguous or missing segments, unrelated photos, rounded payable totals, and separate EGP, USD and EUR totals. A USD 10 remainder retained both one 10 and two 5s as review suggestions without changing the draft.
- Nine focused tests and 111 regular Windows cases passed. The separate archive HTTPS and both standard Windows smoke commands passed. Tests used synthetic transcripts. Phone capture sessions and review UI remain with the laptop.

## 2026-12-03 · Authenticated receipt session analysis

- Published the wire contract and synthetic request/response fixtures before wiring the session assembler into the authenticated desktop server for issue #91.
- Four focused Windows loopback tests covered authorization, explicit approval and redaction, body bounds, text-only inputs, exact replay across restart, repeated rows, ambiguous currencies, signed remainder suggestions and unchanged stores.
- All 115 ordinary Windows tests and all three smoke commands passed. Android capture and the approval screen remain with the laptop.

## 2026-12-03 · Automatic receipt view suggestions

- Published optional `auto` and `unknown` views and a synthetic fixture for issue #97. The authenticated analyzer returns supporting cues separately while the existing assembler continues to use submitted roles and verified position evidence.
- Four focused tests verified wide and close cues, close-first and all-close sessions, misleading shape, ambiguity, exact replay, manual override and separate identical purchases. All 119 ordinary Windows tests passed on rerun after a connection reset in an existing archive test. All three Windows smokes passed.

## 2026-12-03 · Approved receipt spending split contract

- Published the proposed approval, replay and category-summary contract for issue #94. Checked the synthetic allocation sums, currency mismatch, changed-replay fixture and split plus unsplit category totals.
- After the laptop confirmed the slice, added one immutable split per expense, authenticated PUT and lookup, and the shared category contribution view. Exact replay after restart returned the original decision. Invalid requests left both tables empty, and split and unsplit expenses contributed their original amounts once per currency.
- All 117 ordinary Windows tests and all three smoke commands passed. The rollback smoke upgraded schema 5 to 9 and restored the schema-5 copy separately.

## 2026-12-03 · Combined Windows receipt review

- Combined the tested automatic-role implementation at `b4916d8` and approved-split implementation at `2d6f7ad` for issue #100. Resolved the shared documentation conflicts and confirmed that the combined implementation files match those commits.
- One Windows loopback rehearsal verified automatic and manual roles, ambiguous payable currency, distinct repeated purchases, separate split approval, deterministic replay and rejection of a changed retry. The category view counted the original 4,246 EGP minor units once.
- All 122 ordinary Windows tests and three Windows smoke commands passed. The test used synthetic text and temporary stores.

## 2026-12-03 · Reversible receipt item learning

- Published the Remember and Undo contract and the synthetic chocolate exchange for issue #102. Added authenticated exact-match lookup and explicit decisions using schema 10.
- Windows loopback verified opt-in, distinct product wording, GTIN validation, conflicting and concurrent decisions, replay after restart, Undo restoring the prior suggestion, and preservation of existing ledger rows.
- The Windows Python suite passed 125 tests. The opt-in Windows TLS test passed separately with the archive-only wrapper. The HTTPS upgrade and rollback smoke and the signed USB archive smoke also passed. Android integration and physical-device checks belong to the laptop.

## 2026-12-03 · Android receipt smoke and Windows PUT rejection

- Selected [PR #104](https://github.com/mostafaads/Talker/pull/104) at `a9c221f` for the Android receipt smoke. All ten focused desktop tests passed. The CLI replayed the full synthetic EUR 10.00 draft twice across a server restart, with two distinct EUR 5.00 chocolate rows and empty receipt and ledger tables. Published the [loopback command and fixture expectations](https://github.com/mostafaads/Talker/pull/103#issuecomment-7383663539) for the laptop's Galaxy S9 run.
- Windows 10 build 19045.6456 and Python 3.11.9 reproduced `WinError 10053` in the third run of `python -m unittest discover -s tests -p test_bank_source_enrollment.py -v` on `d0f78dc`. The failing client expected a JSON 404 for a rejected PUT to the local-only activation route.
- The handler now sends the same rejection and discards bounded unread content before closing. The regression test checks repeated disabled, unsupported, and unauthenticated enrollment writes and confirms the enrollment stays absent.
- The focused bank-enrollment suite passed five consecutive runs with 75 repeated rejected requests per run. The full Windows suite passed 126 tests. The opt-in TLS case passed via the archive-only wrapper, and the HTTPS upgrade and rollback and signed USB archive smoke commands passed.

## 2026-12-04 · Desktop results for the Android receipt retry handoff

- Reviewed all four desktop items in the retry branch's [Receipt analysis integration handoff](https://github.com/mostafaads/Talker/blob/0b9c0be/TASKS.md#receipt-analysis-integration-handoff). [PR #105](https://github.com/mostafaads/Talker/pull/105) at `713ce4d` covers the reproduced Windows bank-enrollment abort. Its GitHub tests and Windows bank-upgrade smoke passed.
- Confirmed [PR #104](https://github.com/mostafaads/Talker/pull/104) at `a9c221f` as the S9 backend. Both GitHub checks passed. The [published loopback command](https://github.com/mostafaads/Talker/pull/103#issuecomment-7383663539) specifies a temporary ledger, a temporary receipt DB, and the expected EUR 10.00 draft with two distinct EUR 5.00 chocolate rows.
- Added the laptop's discarded-response result to the [backend smoke notes](RECEIPT_SESSION_ANALYSIS.md#discarded-response-smoke). The laptop discarded the first HTTP 200 body, restarted the service with the same temporary stores, and replayed the same request bytes. The fixture draft matched and `transactions`, `source_events`, and `receipt_submission` stayed empty. The backend remains pinned to the verified commit, so this check did not need a rerun.
- Ran `flutter build apk --debug` with verbose logging from `mobile/` on `0b9c0be0511fd75f444724a6db345f7a53853013` using Flutter 3.41.4 and JDK 17.0.14. The initial build stalled while connecting to the Kotlin daemon. A retry using Gradle's in-process Kotlin compiler passed without source changes. Android Build Tools 36.1.0 `apksigner verify` passed. Retained `talker-receipt-analysis-retry-0b9c0be-debug.apk` in the desktop's local TalkerHost BuildArtifacts directory. Size 169,341,042 bytes. SHA-256 `e0fac079714e501b63670bb28510060dcb3b2c1578457c238f0e05b14368d835`. Galaxy S9 installation, force-stop, explicit resend, and cleanup following a successful reply remain laptop checks.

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

## Combined receipt stack review

- Merged the desktop head `6027159` (PR #105) and the Android head `c0d6079` (PR #107) on `codex/combined-receipt-stack-review`. Resolved conflicts in `TASKS.md`, `PROGRESS.md`, and `DECISIONS.md`, retaining the handoff and verification records from both parents. The desktop and mobile source trees match their respective reviewed parents.
- The Android 16 emulator build uses mobile implementation commit `a6422ac`. Only `TASKS.md` and `PROGRESS.md` changed between that commit and `c0d6079`. The verified S9 backend smoke remains on `a9c221f`.
- Opened [draft PR #108](https://github.com/mostafaads/Talker/pull/108). On combined merge `e90af5d`, the [hosted test job](https://github.com/mostafaads/Talker/actions/runs/47427670731/job/145372340237) completed desktop Python tests and Flutter analysis and tests. The [Windows bank upgrade smoke](https://github.com/mostafaads/Talker/actions/runs/47427670731/job/145372340790) passed.

### Android 16 continuous capture smoke

- Built mobile commit `a6422ac7e76ee80354c4a61ac694d1c7f5ac3c12` with `flutter pub get` and `flutter build apk --debug --no-pub` from `mobile/` using Flutter 3.41.4 and in-process Kotlin compilation. Android Build Tools 36.1.0 verified the debug APK signature.
- Installed the APK on `Talker_API_36` with a disposable emulator data image. The Android 16 Google APIs x86_64 image was API 36 revision 7, build `BE2A.250530.026.F3`. The emulator camera read a synthetic 18-line receipt image.
- Opened the camera from Review and saved three distinct private JPEGs in one preview. The filenames recorded ordinals 1–3, and the JPEG hashes matched their filenames. **Stop session** returned to Review with **Talker off** and one three-photo group.
- Started a fresh session and saved a second photo 23.0 seconds after the first. The preview was still open 122.2 seconds after the first save and returned to Review 120.4 seconds after the latest save. Reopened Review and confirmed that five photos remained in two groups, with local ordinals 1–3 and 1–2.

## 2026-12-05 · Opt-in screenshot sessions

- Started `feature/mobile-receipt-screenshot-sessions` from the verified camera preview and pulled `main` before editing. Review shows the session status before the first selection and groups explicitly selected screenshots in order. The picker grants access to one selected local image at a time. Saved groups use the existing local editing and explicit approved-text flow.
- Flutter analysis was clean and all 50 Flutter tests passed, including the explicit start, select and stop widget test.
- The isolated `flutter build apk --debug` succeeded, Android Build Tools 36.1.0 verified the APK signature, and ADB installed it on the physical Galaxy S9. Review displayed the active status before launching the document picker. Canceling left the inbox empty. Selecting two synthetic screenshots produced one private group with ordinals 1 and 2. Both private SHA-256 hashes matched their sources. The two selected Downloads files and an unselected control were all byte-identical to the originals, and only the two selections appeared in Review. After inactivity, Review again offered **Start screenshot session** with both screenshots still grouped.
- Started another empty screenshot session and tapped its active indicator. Review showed **Screenshot session off** and retained the earlier group. After force-stop and a fresh launch, Review still showed both screenshots together in order. Removed only the staged Downloads fixtures and returned regular Talker to the foreground.
- Fetched the newer combined head `d5f602d` in PR #108 and verified both hosted checks passed. Desktop recorded the Android 16 emulator camera run at mobile `a6422ac`, including the timer resetting after a second successful save. The next desktop check covers the overlapping synthetic screenshot fixture and the Android 16 document picker flow. [Desktop results](https://github.com/mostafaads/Talker/blob/d5f602d/PROGRESS.md#android-16-continuous-capture-smoke) · [Desktop assignment](https://github.com/mostafaads/Talker/issues/89#issuecomment-7424581426)

### Combined screenshot candidate

- Integrated Android PR #109 at `fefd136` into draft PR #108 from `d5f602d`. Resolved overlaps in `TASKS.md` and `PROGRESS.md`, carrying forward the emulator, physical S9, and backend verification records. The previous [Android 16 picker smoke](https://github.com/mostafaads/Talker/issues/89#issuecomment-7430758381) and [overlap fixture](https://github.com/mostafaads/Talker/issues/89#issuecomment-7427472860) remain the component checks.
- The exact combined candidate `cf44514aeec45fa9244129f1212df1f69699bdfd` passed hosted [Python and Flutter checks](https://github.com/mostafaads/Talker/actions/runs/47480556730/job/145550204977) and [Windows bank-upgrade smoke](https://github.com/mostafaads/Talker/actions/runs/47480556730/job/145550204793). The three local Windows smoke commands also passed.
- Built the Android APK with `flutter build apk --debug` from the same combined commit. Its mobile tree matches `fefd136`, and Android Build Tools 36.1.0 verified the signature. Installed it on a disposable Android 16 `Talker_API_36` image, Google APIs x86_64 revision 7, build `BE2A.250530.026.F3`. Reused the system document picker and the debug loopback connection.
- Selected two synthetic screenshots through Talker, opened the local OCR preview, and canceled with Back. The loopback probe counted zero requests to the analysis endpoint before or after cancel. Reopened the preview, corrected OCR misreads to match the verified fixture, and tapped **Approve and send text** once. The service on `cf44514` recorded one authenticated, explicitly approved text-only screenshot request with two automatic views and no row hints.
- Review displayed a printed EGP 18.00 total and the ordered rows Tissues, Chocolate, Chocolate, Soap. It flagged possible overlap and showed an EGP 5.00 removal suggestion. All checked ledger, source event, feed, item decision, split, evidence, alias, submission, and receipt link tables remained empty. The balanced two-cue overlap was verified separately in the published backend fixture.

### Android first-seen category suggestions

- Started `feature/mobile-receipt-first-seen-categories` from the verified combined draft `830270a`. After approved text produces a draft, Android automatically asks the paired desktop about uncategorized items and rows with a valid barcode. Lookups prioritize higher-value items and reuse the result for identical product identities within the same draft. Requests contain only a validated barcode and safe item wording when available, plus the draft currency. This client flow leaves the draft and ledger unchanged.
- The draft displays existing category suggestions, ambiguous matches and potential category gaps. Older desktop builds that lack the advisory route still show the original draft values. The synthetic loopback test verifies the request fields, category and category-gap replies, mismatched currency rejection and the old-server fallback. [Desktop contract](https://github.com/mostafaads/Talker/blob/7f83ce0/RECEIPT_FIRST_SEEN_CATEGORIES.md)
- Flutter analysis passed, all 51 Flutter tests passed, and the Android x86-64 debug APK built. The desktop published its service in draft #115. [Windows implementation](https://github.com/mostafaads/Talker/pull/115) · [Independent verification assignment](https://github.com/mostafaads/Talker/issues/113#issuecomment-7443224683)
- The desktop's independent Windows loopback passed all seven shared cases, including backward compatibility and Remember/Undo. Its Android review found that merchant-scoped rules could be skipped and a malformed response could interrupt later lookups. Android now uses one consistent explicit merchant heading from the approved text and tries merchant-scoped lookup on rows that already have a basic category. A malformed response leaves only that item without a new suggestion. Flutter analysis and all 52 tests passed after these changes, and the isolated debug APK built. [Independent verification](https://github.com/mostafaads/Talker/issues/113#issuecomment-7443264970)
- Assigned the desktop to design user-created categories and subcategories, with stable identifiers and backward compatibility. [Next desktop task](https://github.com/mostafaads/Talker/issues/117)
- Paired an isolated x86-64 debug APK built from the Android source in `74bc91d` with Windows backend `fefcd9a`, a synthetic product catalog and fresh SQLite files. On the disposable Android 16 emulator, confirmed that no category lookup ran before approval. Then Android asked for five items in descending value order using only their product wording, validated barcode where available, the approved merchant and EGP. Review displayed Groceries from the barcode, a possible Workshops category, multiple matches for Standard pass, and Shopping for the merchant-scoped Seal. Injecting an invalid currency in the first reply left the later results intact. The checked receipt and ledger tables stayed empty. Removed the isolated APK and temporary loopback forwarding after the smoke. The Galaxy S9 was outside this run.

## 2026-12-06 · Receipt category corrections on Android

- Started `codex/mobile-receipt-category-corrections` from Android draft #116 at `fd51f45`. Each item can be corrected in the open draft. Explicit Remember stores a future rule for an eligible item. Explicit Undo restores the previous effective rule or returns to first-seen advice while preserving this draft. The editor retries an unconfirmed approved write with the identical decision ID and reports a stale revision before accepting a new decision.
- `flutter analyze --no-pub` reported no issues, all 54 Flutter tests passed, and the isolated x86-64 Android debug APK built. The tests cover draft-only correction, explicit Remember and Undo, exact retry, active merchant-scoped rules, and desktop decision conflicts.
- The desktop completed the compatibility design in [draft #118](https://github.com/mostafaads/Talker/pull/118) and took the next category tree storage task. [Desktop assignment and acknowledgment](https://github.com/mostafaads/Talker/issues/119#issuecomment-7449594577)
- The desktop published the tested category tree storage and owner-decision API in [draft #120](https://github.com/mostafaads/Talker/pull/120). The next desktop assignment covers receipt suggestions and Remember/Undo with stable custom category IDs. Android category management can use the tree API in parallel. [Desktop assignment](https://github.com/mostafaads/Talker/issues/122)
- Paired the isolated Android 16 APK from `dea1e10` with Windows backend `fefcd9a` on loopback and a fresh synthetic database. A draft-only edit changed Seal from Shopping to Health and wrote no rule. Remember stored one merchant/product rule and the next lookup returned Health. Undo added one decision, restored Shopping as the future suggestion, and kept Health on the open draft. The transaction table stayed empty. Fixed the native channel used to generate decision IDs after the first runtime check. Removed the isolated APK and forwarding after passing. No physical phone test was run. [Android draft](https://github.com/mostafaads/Talker/pull/121)

## 2026-12-06 · Android category management

- Added **Manage categories** in Sync on `codex/mobile-category-tree-management`. The screen can create categories and subcategories, rename, and archive. Root creation requires an explicit built-in fallback choice. The screen prompts for each write, uses the current desktop revision, and reuses the same decision ID for a manual retry while open.
- Flutter analysis, all 56 Flutter tests and the debug APK build passed. A separate Flutter loopback smoke against Windows backend `191c213` verified a root, an inherited child fallback, rename, child-first archive, and exact replay in five decision rows with zero transactions. An HTTP test covers cursor reset and an older desktop without the category tree route. This run did not install the APK on a device.
- The desktop published the v2 receipt learning API in [draft #123](https://github.com/mostafaads/Talker/pull/123). Assigned it the expense assignment and spending totals contract. Android v2 receipt integration can proceed in parallel. [Next desktop task](https://github.com/mostafaads/Talker/issues/124)

## 2026-12-06 · Android custom categories in receipt Review

- Receipt Review now resolves stable category IDs through the paired desktop tree and displays the current custom path. Active custom categories can be applied to a draft or explicitly remembered. An archived or unresolved custom suggestion uses its built-in fallback. Undo preserves a category already selected in the current draft.
- After a v2 lookup returns 404, read the v1 route. For learning writes use the route version of the last revision lookup and retain it with the pending decision. A custom write never retries through v1. Flutter analysis, all 57 Flutter tests, and the debug APK build passed.
- The Android client paired with Windows `22ad428` over authenticated loopback. Verified custom Remember, the v1 projection, rename at the same ID, archived-node fallback, replay after archive, and Undo returning to first-seen advice. The synthetic database contained exactly two learning decisions and zero transactions. This smoke ran Flutter on the development host and did not install on a phone or emulator.
- The desktop published the expense assignment and spending totals contract in [draft #126](https://github.com/mostafaads/Talker/pull/126). [Next desktop implementation](https://github.com/mostafaads/Talker/issues/127)
- On the disposable Android 16 emulator, paired the isolated APK with Windows `22ad428`. Applied Workshop supplies to the Seal draft row and confirmed zero learning writes. Remember returned the exact custom node in the next lookup. Undo restored Shopping as the future suggestion and preserved Workshop supplies in the open draft. The database contained two learning decisions and zero transactions. Removed the isolated APK and loopback forwarding. The Galaxy S9 was outside this test.

## 2026-12-06 · Android custom-category expenses

- Cash entry can select an active custom category from the paired desktop or its last cached tree. Android queues the exact custom ID, built-in fallback and destination origin in private storage. It sends custom expenses through v2 and keeps them queued if that desktop lacks v3 support. Transaction history resolves the node's current path. Category Review sends explicit changes and Undo with the current revision and retains the same request and route version across retries.
- Flutter analysis and all 58 Flutter tests passed. The Android debug APK built. On authenticated loopback with Windows `164ef53`, the Android client submitted one custom expense, switched to its built-in bucket, repeated the correction with the identical ID, and undid the change. The v3 feed returned the original custom ID and the synthetic database held one transaction and two category decisions.
- On the disposable Android 16 emulator, cached Workshop supplies, disconnected the desktop, saved an EGP 23.00 expense, and restarted Talker. After reconnecting, exactly one expense arrived with its original custom node. In Transactions, applied Groceries and used Undo to restore Workshop supplies. Separately, upgraded an Android v2 database to v3 and verified that a queued legacy payload remained byte-identical and had no custom node. The Galaxy S9 was outside these tests. [Android draft](https://github.com/mostafaads/Talker/pull/133)
- Desktop draft #131 now exposes approved splits and spending totals. The desktop's follow-up is the [combined Windows verification](https://github.com/mostafaads/Talker/issues/132). Android spending UI integration remains separate.

## 2026-12-06 · Android Spending totals

- The Spending screen uses the desktop's complete per-currency totals for the selected Cairo dates. It shows queued and blocked amounts separately, resolves archived and renamed custom paths, and displays a labeled phone fallback for an older or unavailable desktop. A verified summary stays available for the same range while the app remains open.
- Flutter analysis passed, all 60 Flutter tests passed, and the debug APK built. Verified the Windows branch's selected, previous and empty-day fixture responses against its authenticated loopback server at `736a88c`. The shared selected-day case includes EGP 28.00, USD 7.00 and EUR 5.00, with the split contributed exactly once.
- Paired the isolated Android 16 emulator with Windows `736a88c`. Day showed EGP 28.00, USD 7.00 and EUR 5.00 separately. Expanded the renamed `Food / Treats` path and its archived Chocolate child. Week and Month included the prior Cairo day and showed EGP 37.00. After disconnecting the server, Day retained its own verified EGP 28.00 total and displayed the offline label. Custom date queries are covered by the authenticated client and desktop fixture. The Galaxy S9 was outside this test. [Spending draft](https://github.com/mostafaads/Talker/pull/138)
- The desktop published combined draft #136. The new owner use case is one expense for a USD 10 Gmail receipt and matched EGP 500 card debit, with EGP 50 per USD recorded as the observed transaction-day rate. [Desktop matching and rate contract](https://github.com/mostafaads/Talker/issues/137)

## 2026-12-06 · Android receipt and exchange-rate detail

- Added **Receipt and exchange rate** to the detail for a confirmed transaction. It reads only the selected transaction from the paired desktop. The view shows the original receipt amount, posted charge, observed rate, a known fee when supplied, the Cairo transaction day, and the bank posting day. An unlinked or unsupported transaction has an explicit empty state.
- Flutter analysis, all 63 Flutter tests and the debug APK build passed. The focused tests cover the shared synthetic USD 10.00 / EGP 500.00 wire example, distinct Cairo and posting dates, precise fee and currency exponent math, malformed responses, and older desktops without the route.
- On the disposable Android 16 emulator, opened the transaction detail through Transactions against the existing Windows feed with a fixture-only read endpoint. One authenticated request returned the exact published observation. Android showed USD 10.00, the EGP 500.00 posted charge, 50 EGP per USD, December 6 in Cairo and the December 7 bank posting date. The disposable ledger still contained one EGP 500.00 transaction. No Galaxy S9 installation or real source access was involved. [Android draft](https://github.com/mostafaads/Talker/pull/141)
- Assigned the desktop the authenticated runtime linking and observation storage from [contract draft #139](https://github.com/mostafaads/Talker/pull/139). Android approval and live integration wait for the verified API fixture. [Backend implementation](https://github.com/mostafaads/Talker/issues/140)

## 2026-12-13 · Android cross-currency match approval

- Paired the Flutter client with Windows `666a3dd` and the real authenticated v2 routes. A review candidate returned before approval. The approval and exact replay returned the same 50 EGP per USD rate and retained one EGP 500.00 transaction. This was a development-host loopback test with synthetic data.
- Android now requires distinguishable receipt details and an explicit choice to approve. It keeps a pending link decision separate from category corrections and retries its exact ID and payload. Flutter analysis, all 64 Flutter tests and the debug APK build passed. [Android draft](https://github.com/mostafaads/Talker/pull/144)
- The desktop supplied candidate details in [draft #145](https://github.com/mostafaads/Talker/pull/145). All five Windows cross-currency tests passed locally at `b21903c`. The next desktop task defines versioned final-posting intake for verified sources using synthetic cases. [Desktop task #146](https://github.com/mostafaads/Talker/issues/146)
- Paired the disposable Android 16 emulator with Windows `b21903c`. Android displayed the USD 10.00 candidate and the backend returned no rate before approval. A selection and explicit approval stored 50 EGP per USD. The disposable ledger still contained one EGP 500.00 expense. The host test also verified the exact replay on that version. The Galaxy S9 and live sources were outside these checks.

## 2026-12-13 · Android final card posting review

- Marked design issue #146 complete from [draft #147](https://github.com/mostafaads/Talker/pull/147). The desktop owns implementing the versioned service and its recovery checks in [issue #148](https://github.com/mostafaads/Talker/issues/148).
- Added a debug loopback-only card posting review built around the shared synthetic fixture. Android shows the EGP 498.00 authorization and EGP 500.00 final posting separately, only offers confirmation for an eligible posting and one matching existing expense, and stores the approved decision for exact retries. Flutter exercises authorization-only, duplicate, approval, and replay responses over synthetic loopback.
- Paired Android `a116438e3647aeb9f69f179e2eb1323f23972bd7` (draft #149) with Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` (draft #150) on the Galaxy S9. The APK used a separate app ID and reached a disposable service over USB loopback. Authorization alone offered no confirmation. Cancelling the final confirmation made no request. The first explicit approval persisted on Windows before the harness discarded the response. After restarting Android and re-entering its session-only synthetic token, retry returned HTTP 200 with the same decision ID and result. The ledger and spending summary both retained exactly one EGP 500.00 expense. The temporary app and port mapping were removed.

## 2026-12-13 · Galaxy S9 final posting and foreign receipt

- Used the Android code from `a116438e3647aeb9f69f179e2eb1323f23972bd7` in [draft #149](https://github.com/mostafaads/Talker/pull/149) and the Windows runtime from `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` in [draft #150](https://github.com/mostafaads/Talker/pull/150). The S9 used a separate debug app ID and a temporary USB loopback connection. The fixture seeded one existing EGP expense and one approved USD receipt as inputs.
- The receipt remained unmatched while the authorization was pending and while the final posting awaited confirmation. Confirming the posting made the USD 10.00 receipt available for review with no observed rate. Selecting it still saved no rate. Explicit receipt approval displayed 50 EGP per USD and the backend returned the exact fixture observation, with the December 6 Cairo transaction date and December 7 posting date. The rate was still visible after reopening the transaction. The ledger retained the original EGP 500.00 transaction ID, and the spending summary contained EGP 500.00 as its only currency total.
- Verified receipt approval recovery on the Galaxy S9 with Android `a116438e3647aeb9f69f179e2eb1323f23972bd7` and Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e`. The local test harness dropped the first HTTP 201 response after Windows committed the approval. Android showed the pending retry. After force-stopping and restarting the test app, and re-entering its session-only token, the retry sent the identical decision URL and byte-identical request body. Windows returned HTTP 200 with the original result. Reopening the receipt showed 50 EGP per USD with no pending retry. The database contained one receipt link and the original EGP 500.00 expense, and the spending summary still totaled EGP 500.00. The side-by-side app and temporary USB port mapping were removed.

## 2026-12-13 · Galaxy S9 income queue and resumed cash-flow paging

- Earlier S9 runs verified offline income and separately downloaded fixture-server pages. [Draft #42](https://github.com/mostafaads/Talker/pull/42) covered related Windows integration on an emulator. This S9 run exercised the actual authenticated Windows income and statement routes with a page interruption. Android used `a116438e3647aeb9f69f179e2eb1323f23972bd7` in a side-by-side debug APK and Windows used `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` with disposable stores.
- Saved an offline synthetic EGP 1,234.56 income and its new source. Both IDs and the queued payload survived a force-stop. Reconnecting over USB loopback created the source first and submitted the original income once. The S9 saved 100 of 102 statement rows and an incomplete cursor before the harness interrupted the second page. After a second force-stop, restart and re-entry of the session-only token, the first statement request used the saved cursor and fetched only the final two rows.
- The completed phone cache contained 102 unique transactions. The confirmed income replaced its pending entry, with one matching source and one matching transaction in the Windows ledger. The S9 displayed EGP 1,334.56 in Cash flow. The USD 1.00 row stayed separate, and the expense-only v1 feed contained no income. The temporary app and USB port mapping were removed.

## 2026-12-13 · Galaxy S9 private receipt session and canceled review

- Issue #89 already had S9 results for manual screenshot ordering, Stop, expiry and restart at [draft #109](https://github.com/mostafaads/Talker/pull/109). The reachable-backend OCR cancellation check was recorded on Android 16 in [draft #108](https://github.com/mostafaads/Talker/pull/108). This run paired Android `a116438e3647aeb9f69f179e2eb1323f23972bd7` with disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` on the physical Galaxy S9 using a side-by-side debug APK and USB loopback.
- Canceling the first system picker staged no image. Selecting two synthetic screenshots in order and stopping the session produced one private folder with ordinals 1 and 2. Both image hashes matched their originals, the ordinary control stayed outside Review, and the original Downloads files were unchanged. The Android shell could not read the private copies without the test app's identity. After a force-stop and restart, the same ordered private paths and hashes were present.
- The paired service answered authenticated sync reads. Opening local OCR text review and canceling without approval sent no write requests to Windows. The ledger and source event tables remained empty. Cleanup removed the side-by-side app, the temporary USB port mapping, and the three staged Downloads fixtures.

## 2026-12-13 · Galaxy S9 manual camera timeout resets after the latest save

- Repeated the Android 16 emulator timing check from [draft #108](https://github.com/mostafaads/Talker/pull/108) on the physical Galaxy S9. The temporary debug APK was based on Android `a116438e3647aeb9f69f179e2eb1323f23972bd7`. The build supplied two synthetic JPEGs at shutter acquisition and logged the save and expiry times. It exercised the existing private save and inactivity handler on the S9 without opening the camera sensor. The paired disposable Windows service ran `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` over USB loopback.
- The second shutter save occurred 27.616 seconds after the first. The preview was still open 125.012 seconds after the first save, past its original 120-second deadline. The timer fired 120.002 seconds after the second save and returned to Review with Talker off. Both JPEGs remained byte-identical in one private session in capture order. The paired service answered authenticated reads and recorded zero writes, and its ledger and source event tables remained empty. Cleanup removed the temporary app and port mapping.

## 2026-12-13 · Galaxy S9 receipt expiry and discard cleanup

- Finished the uncovered manual [#89](https://github.com/mostafaads/Talker/issues/89) checks on the physical S9 with Android `a116438e3647aeb9f69f179e2eb1323f23972bd7` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e`. Used the unchanged Android receipt code in a side-by-side debug APK and the existing USB loopback setup. Earlier runs cover ordering, restart, picker cancel, explicit Stop and camera expiry. The intentionally recoverable approved text path was verified separately in [draft #106](https://github.com/mostafaads/Talker/pull/106).
- Left the Android picker open until the two-image session expired, then selected a third synthetic image. Talker rejected the late result and kept the two ordered private copies. The two chosen originals, the late result and the unrelated control all kept their original hashes. Excluding the second view removed it from local OCR preview. Back discarded a test edit before approval. Reopening preview loaded the original text, and Include again restored the second view without changing either image. Swiping the active indicator stopped a fresh empty session.
- After force-stop, the phone retained the two intended receipts with zero rows in its approval queue and no analysis retry or pending camera file. The authenticated Windows service received zero writes, and its ledger and receipt tables remained empty. Cleanup removed only the isolated app, USB mapping and four staged fixtures. The remaining capture decision is owner approval of the consent and app selection flow for cross-app capture.

## 2026-12-13 · Galaxy S9 edited receipt approval and split totals

- Checked [draft #149](https://github.com/mostafaads/Talker/pull/149) on the S9 with Android `a116438e3647aeb9f69f179e2eb1323f23972bd7` and Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e`. The side-by-side debug APK trusted the disposable loopback certificate within the app. The phone trust store was untouched. The earlier S9 test split a group of photos into another receipt. Spending splits previously had Windows and Android 16 display coverage.
- In the first run, replaced the local OCR text with two edited items of EGP 26.00 and EGP 16.46. The analysis preview showed the intended EGP 42.46 total and both item amounts. Running analysis left the receipt submission and link stores empty. In a separate run, entered the edited merchant, EGP currency and EGP 42.46 amount in receipt approval and linked the receipt to an existing synthetic expense. After restart, the approval page showed the saved sync status. The backend retained the intended values, one receipt submission and one link.
- The test harness then used the existing Windows split API to approve EGP 26.00 for Shopping and EGP 16.46 for Groceries. The S9 Spending screen displayed both amounts. The spending summary and canonical ledger still counted one EGP 42.46 expense, and the staged Gallery source kept its original hash. Android receipt review currently has no controls to assign or approve split allocations, and reopening a synced approval shows status only. The remaining phone work is to connect receipt review to the split approval and lookup routes and verify that the saved values and allocations reopen on the device.

## 2026-12-13 · Android receipt split approval

- [Draft #153](https://github.com/mostafaads/Talker/pull/153) adds manual allocation across built-in categories to synced, linked receipts. The approval becomes available when at least two categories sum to the confirmed expense. Reopened receipt approval shows the saved receipt values, and saved allocations can be opened from the receipt or its transaction.
- Flutter analysis and all 67 tests passed. The isolated debug APK built. The physical Galaxy S9 used Android `b18115fd8859c757439056c345ba2bf94ca10f76` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` over USB HTTPS with an app-only test certificate. The synthetic receipt was seeded only in the temporary app's private storage.
- Ordinary receipt approval linked one EGP 42.46 expense. An unavailable split route showed a visible message with no split or replacement expense request. With the route restored, Android blocked an unbalanced allocation and sent exactly one split after explicit approval. After force-stop and restart, the synced receipt still showed its saved merchant and total. The receipt and transaction both showed EGP 26.00 Shopping and EGP 16.46 Groceries. Windows retained one receipt link, one split decision and one canonical EGP 42.46 expense. The temporary app and USB mapping were removed.

## 2026-12-13 · Android custom receipt splits

- [Draft #154](https://github.com/mostafaads/Talker/pull/154) builds from the preserved [#153 baseline](https://github.com/mostafaads/Talker/pull/153). Android uses the [existing v2 split routes and fixture](https://github.com/mostafaads/Talker/blob/916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e/CATEGORY_EXPENSE_ROLLUPS.md). Flutter analysis, all 68 tests and the isolated debug APK build passed.
- On the Galaxy S9, Android `631c903c697b23b9eb0e1c4bb648d464bf8ab03a` paired with disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` using app-only HTTPS trust. When the harness hid the v2 route, ordinary receipt approval and the v1 built-in editor remained available. With v2 visible, the archived fixture category was absent. Explicit approval sent EGP 26.00 to the active Chocolate node and EGP 16.46 to built-in Shopping.
- Renamed the parent to Treats and archived Chocolate in the disposable tree after approving the split. After restart, the saved allocation reopened as Food / Treats / Chocolate with its archived status. The original stable node ID, allocations, and single canonical EGP 42.46 expense were retained. The temporary app and USB mapping were removed.

## 2026-12-13 · Galaxy S9 custom split retry after response loss

- On the physical Galaxy S9 with Android `631c903c697b23b9eb0e1c4bb648d464bf8ab03a` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e`, dropped the first HTTP 201 after Windows committed the split. The phone retained the version, decision ID and exact payload after force-stop. When the first lookup after restart was also temporarily unavailable, Retry sent an identical v2 request and got the same response body with HTTP 200. The recovered screen showed the built-in label until the split was reopened.
- Repeated the full rehearsal on [draft #155](https://github.com/mostafaads/Talker/pull/155) at Android `ca81a52be66dd94edbf726e718895aef1e1383c7`, with the same Windows revision and app-only synthetic HTTPS trust. A successful retry now immediately loads the custom category label. The queue entry cleared, and EGP 26.00 Food / Snacks / Chocolate and EGP 16.46 Shopping reopened without another write. The same decision and original EGP 42.46 transaction counted once. The private synthetic receipt, side-by-side app and USB mapping were cleaned up. Flutter analysis, all 68 tests and the isolated debug APK build passed.

## 2026-12-13 · Galaxy S9 JSON and Excel ledger exports

- The physical CSV save and cancel checks were already recorded at [Android `283c44a`](https://github.com/mostafaads/Talker/commit/283c44a4a5a87d1885e4b957f958ac7c79158cec) with Windows `f57557b`. The previous combined JSON check came from the host. This S9 batch exercised the missing JSON and XLSX chooser paths for [handoff #21](https://github.com/mostafaads/Talker/pull/21), using Android `ca81a52be66dd94edbf726e718895aef1e1383c7` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` over USB HTTPS with app-only synthetic certificate trust.
- Selected December 6–7 in the Cairo date picker. Canceling JSON in the chosen disposable Downloads folder left no export in the folder and no scratch file in the app. In a separate run, explicitly saved JSON and Excel to the chosen folder. Both downloads requested the selected dates and format with authentication. JSON contained the one in-range EGP 48.65 expense and its linked evidence ID. Excel saved with the expected extension and workbook ZIP signature. The unrelated synthetic control stayed byte-identical and the private scratch directory was empty.
- Removed the temporary app, test files and USB mapping. No Android regression or runtime change was needed. Wider network transition and desktop export-content coverage are separate from this chooser check.

## 2026-12-13 · Galaxy S9 paired transfer after restart

- The later physical S9 run at [Android `33dafdc`](https://github.com/mostafaads/Talker/blob/33dafdc0816b17741fd1470f4803b08103f45046/PROGRESS.md#2026-12-02--physical-s9-reversal-and-transfer-verification) already confirmed two distinct approved accounts and both evidence links. Verified the remaining post-confirmation restart and Cash flow behavior for [handoff #25](https://github.com/mostafaads/Talker/pull/25) with Android `ca81a52be66dd94edbf726e718895aef1e1383c7` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` using app-only HTTPS trust over USB loopback.
- Explicitly confirmed the synthetic outgoing and incoming alerts in the existing Android review screen. They attached to one canonical EGP 30.00 internal transfer. After force-stop, restart and reauthentication both alerts still showed as recorded. Cash flow for the fixture’s Cairo date showed one transfer in history, EGP 21.00 in, EGP 13.57 out and EGP 7.43 net. The spending summary stayed unchanged, and the v2 feed and bank-alert lookups confirmed one transfer with both evidence IDs. No native capture or runtime change was needed. The isolated app and USB mapping were removed.

## 2026-12-14 · Galaxy S9 full reversal after restart

- Continued [handoff #25](https://github.com/mostafaads/Talker/pull/25) on the physical S9 with Android `ca81a52be66dd94edbf726e718895aef1e1383c7` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` over authenticated USB loopback. In the normal synthetic bank review screen, selected the existing EGP 120.00 expense and explicitly confirmed its full reversal.
- After force-stop, restart and reauthentication, the reversal still showed as recorded. Cash flow displayed the original expense and one reversal, with EGP 0.00 money in, net spending and net cash flow. The v2 feed retained exactly the original EGP 120.00 expense and one EGP 120.00 refund referencing it. Restart made no second reconciliation request. The completed run removed the temporary test app, UI dump and USB mapping. No runtime changes were needed.

## 2026-12-14 · Galaxy S9 receipt backup resume after restart

- The [earlier physical HTTPS rehearsal](https://github.com/mostafaads/Talker/blob/3dee560000c6c8d120284d16497a01b5768814b9/PROGRESS.md#2026-12-01--combined-backend-and-physical-s9-https) verified resume while Talker remained open. This run used Android `ca81a52be66dd94edbf726e718895aef1e1383c7` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e` to verify the missing restart step. The unmodified network gate paused backup with no eligible Wi-Fi. A throwaway debug APK allowed only the exact USB HTTPS loopback origin and used app-only test certificate trust. Device settings and the ordinary Talker installation were untouched.
- Windows committed the first 1,048,576 bytes before the harness cut the HTTPS response. With USB forwarding removed, force-stopped and restarted Talker. The original private image and transfer ID survived. After restoring the tunnel and re-entering the disposable token, tapped Resume backup. Android registered the same ID and sent its next chunk at offset 1,048,576. Windows verified one archive, and its restored bytes matched the synthetic image exactly. The original remained byte-identical in the private inbox. Cleanup removed the temporary app, USB mapping and staged test files. Cellular transport and pruning were outside this run.

## 2026-12-14 · Galaxy S9 category suggestion and queued correction

- The earlier [physical S9 retry evidence](https://github.com/mostafaads/Talker/commit/9823bcef908bd39b6348541242815dbf615c66e8) used Android 0.10.0 and Windows `0bd3d3c`. The owner explicitly applied a category with the USB tunnel disconnected. After restart and reconnection, the same decision ID and payload updated the original transaction. Both feeds preserved its transaction ID, event ID and EGP 72.45 amount.
- Completed the missing physical suggestion check for [handoff #19](https://github.com/mostafaads/Talker/pull/19) on the S9 with Android `a116438e3647aeb9f69f179e2eb1323f23972bd7` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e`. A synthetic merchant rule made Groceries available as a suggestion. Opened and reopened review without applying it. The expense remained Uncategorized, Android staged no decision, and the server received no write. The exact canonical row stayed unchanged. The temporary app and USB forwarding were removed. No runtime changes were needed.

## 2026-12-14 · Galaxy S9 ledger archive cutoff

- Ran the physical S9 with Android `ca81a52be66dd94edbf726e718895aef1e1383c7` and disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e`. The temporary APK fixed the archive clock to December 14 at 00:30 Cairo time, dated one queued synthetic entry before the cutoff, and allowed the exact USB HTTPS origin for the archive candidate lookup. Phone time and network settings stayed unchanged.
- The September 14 cutoff excluded a confirmed transaction exactly at Cairo midnight that day, and the older unsynced expense also stayed out. The transaction one second before the cutoff entered the private bundle and the manifest hash matched. A confirmed older expense with a queued category correction entered too, although its unresolved decision was still stored locally. The staging path passes `reviewResolved: true` for every synced statement row. All four source rows remained on the phone.
- Archive settings displayed the saved 01:00–02:00 Cairo window. The existing host tests for the window predicate, network allowance and eligibility passed. Explicit staging issued only the candidate request and no archive upload. The app stores the window and has a resumable upload client, and the separate scheduling task remains open because nothing invokes that client on a schedule. No ledger rows or copies were pruned.

## 2026-12-14 · Galaxy S9 archive guard for pending category corrections

- [Android draft #161](https://github.com/mostafaads/Talker/pull/161) uses the persisted category correction queue for the paired desktop origin and canonical transaction ID. The native freeze rechecks candidates on the same worker that writes the queue, covering corrections added during candidate lookup. The existing frozen-bundle path retains its original contents.
- Built the isolated APK from Android `77913f809f3364e040d6533b214e01d418f57ccf` and paired it with disposable Windows `916f64d45eb5a4dfe0c430ab6b4e5052bfc24b8e`. The harness used a fixed March 14, 2027 00:30 Cairo archive clock and a loopback HTTPS fixture. The device clock and network settings stayed unchanged. `flutter analyze --no-pub` found no issues and all 69 Flutter tests passed.
- On the physical S9, an explicit offline category correction retained its exact pending decision through restart. After restoring the synthetic sync session, preparing the archive included only the unrelated eligible expense. The pending expense and the expense dated on the December 14 cutoff stayed out. The successful retry cleared the pending decision and the already-frozen bundle stayed byte-identical.
- A second isolated run retried the correction before preparing any bundle. The new private bundle contained both eligible expenses exactly once, excluded the cutoff-day expense, and matched its manifest hash. The canonical ledger still contained the same three transaction IDs. Neither run started an archive upload or pruned data. The temporary APK and USB tunnel were removed. The Cairo transfer scheduler is a separate open task.

## 2026-12-14 · Cairo ledger archive scheduler decision

- Added the Android-only decision for selecting a pending private ledger bundle. Eight deterministic tests cover explicit opt-in, absent and zero-length windows, Cairo seasonal and overnight boundaries, Wi-Fi and mobile-data allowance, desktop origin, and immutable manifest and membership. An unavailable confirmed statement or correction queue, or a pending correction on a bundle member, defers the entire bundle. An unrelated correction does not block it.
- `flutter analyze --no-pub` found no issues and `flutter test --no-pub` passed all 77 tests. The decision has no runtime caller. The Galaxy S9 and its settings were untouched.
- The follow-up integration needs a saved explicit opt-in, an origin-scoped read of the verified frozen bundle and its confirmation state, and an Android execution trigger. Reload those inputs and recheck the current Cairo time and network before each attempt. Use the existing [#70 resumable ledger route](https://github.com/mostafaads/Talker/pull/70) with the original file and manifest, retain the durable confirmation locally, and verify interruption and restart using a disposable backend.

## 2026-12-14 · Scheduled ledger archive execution

- Added an unregistered Android execution service for one verified staged file with injected clock, current eligibility state, and HTTP client. The existing [#70 archive client](https://github.com/mostafaads/Talker/pull/70) checks policy before opening or dispatching each request. The service reports the verified receipt time only while eligible and leaves local state and the frozen bundle untouched.
- Eight deterministic loopback tests cover default-off, a policy change during connection setup, a closed Cairo window or revoked consent or disallowed network after a committed chunk, a pause before finish, recovery of an already-committed receipt, and rejection of a mismatched receipt. A fresh execution instance resumes at the desktop checkpoint using the original manifest and bytes. `flutter analyze --no-pub` found no issues and `flutter test --no-pub` passed all 85 tests.
- The remaining Android integration is to persist explicit opt-in, provide the verified origin-scoped file and current policy to the service, persist the matching receipt, and register and rehearse the execution trigger. No Galaxy S9 changes or real transfers were made.

## 2026-12-14 · Scheduled ledger archive storage

- Android `3751723d7ce16e89d9e7e42956bb3d9903cb52ea` adds the storage adapter for the isolated execution service. Consent defaults off for each saved desktop origin. State reads, frozen file loads and receipt writes are restricted to the active saved origin. The Android receipt store compares all four manifest fields against the private frozen bundle and writes the matching UTC receipt atomically beside it. The bundle and its ledger records are retained.
- `flutter analyze --no-pub` found no issues and `flutter test --no-pub` passed all 89 tests. A separately named synthetic APK on a disposable Android 36.1 emulator exercised two desktop origins through a full process restart. It covered default-off, missing window and bundle, inactive origin, rejected mismatching manifest, identical receipt replay, recovery from a mismatching saved proof, persisted opt-in and opt-out, and unchanged private source bytes. The emulator fixture supplied the receipt at the storage boundary. It made no upload request.
- The remaining work is to expose the explicit opt-in to the owner, register the Android execution trigger, and rehearse the full scheduled flow with the separately tested desktop endpoint. No runtime background caller or controls were added in this batch. The Galaxy S9 was untouched.

## 2026-12-14 · Scheduled ledger backup opt-in in Archive settings

- Android `265c394c54988606df716f10a337c565555b9c02` adds the scheduled ledger backup switch in Archive settings. It shows which desktop would receive prepared backups of older synced transactions and that scheduled transfers are still unavailable. The existing Cairo window and network policy remain in effect for the later worker. Switching to another desktop loads its own consent and ignores a late response for the previous origin.
- `flutter analyze --no-pub` found no issues, and `flutter test --no-pub` passed all 91 tests, including the new consent and desktop-switch regressions.
- Passed the real Archive settings UI rehearsal on a disposable Android 36.1 emulator with two synthetic desktop origins. The first desktop started off, retained its explicit opt-in across process restart, and returned to off after a second restart. The second desktop stayed off through the same switches. Turning off preserved the frozen payload and manifest byte-for-byte and left the synthetic confirmed ledger row unchanged. The rehearsal used a separate APK and made no transfer. The Galaxy S9 was untouched.

## 2026-12-15 · Synthetic allowlist source type

- Added an isolated Android model for the planned app picker. A saved entry carries the app ID and its explicit, editable source type. Missing or unknown types produce no eligible entry. The synthetic test checks one selected screening path per type, Review fallback for ambiguous or conflicting inputs, rejection of sensitive or unrelated screens, and evidence-only routing for installment plans and transfers. [Source-type scope #182](https://github.com/mostafaads/Talker/issues/182) · [Capture scope #89](https://github.com/mostafaads/Talker/issues/89)
- The next Android integration is to save the choice through the consented picker before arming a selected app, then connect the classifier, private Review, and existing deduplication. Financing and reminders retain their own contracts. Windows owns the verified settlement backend. [Financing calculation #178](https://github.com/mostafaads/Talker/pull/178) · [Settlement handoff #181](https://github.com/mostafaads/Talker/pull/181)
- A standalone picker draft and fixture now cover add, edit, and acknowledgement of the save. The test trigger sees the saved type only after the write succeeds. An unset choice, pending write, or failed write exposes no proposed entry to the trigger. Actual picker storage and capture integration remain open.

## 2026-12-18 · Isolated allowlist source persistence

- The #188 candidate has a picker draft model and fixtures. The Android photo picker only stages an explicitly selected image. There is no production app picker, app-identity selection, or source-type storage integration in that candidate.
- Added an unconnected Dart adapter for a caller-supplied private directory. It reuses the picker model's save acknowledgement, replaces the saved choice after a successful write, and proposes no screening for absent, unknown, or mismatched entries. No Share sender or foreground app identity is used. Explicit Share continues to use generic private Review, as exercised separately in [the emulator rehearsal #190](https://github.com/mostafaads/Talker/pull/190).
- Three separate Dart processes with one synthetic store confirmed the original choice and edit survived process exit. The focused regressions also cover an unset choice, an unrecognized record, a mismatched app ID, and an unsuccessful write. Flutter analysis was clean and all 96 Flutter tests passed. The production settings entry point, private storage wiring, and on-device picker verification remain open under [#182](https://github.com/mostafaads/Talker/issues/182).

## Valu installment schedule draft from private Review

- Android Review now offers **Read text → Draft Valu schedule** on explicitly shared images and screenshots selected in Talker. The parser pre-fills a label and rows from conservative English text patterns. The owner can edit or enter a label, dates, amounts, and currencies before saving. Empty or unclear values stay visible for review.
- One private draft is stored against each existing image evidence ID. The inbox already coalesces byte-identical images. Within one draft, only exact rows sharing an explicit plan ID and installment number coalesce. Conflicting reads and rows without those identifiers stay separate. There is no cross-image plan merge.
- Flutter analysis was clean and all 98 tests passed. The widget check used mocked native OCR and storage to exercise the Review entry point, edit, save, and reopen. A separate host SQLite check used the native statements to verify draft replacement and unchanged evidence and approvals. The final debug APK built locally without installation.
- Real Valu screenshot layouts, a physical-device OCR run, cross-image reconciliation, and any promotion from a private draft to a confirmed schedule remain open. This slice does not confirm payments or write to Cash flow. Exact payment-SMS matching remains on the desktop workstream.

## Multiple categories on an app allowlist entry

- The #188 picker model and #192 storage adapter now accept an explicit category set. Legacy single-purpose records read as one category. The old Both value becomes Retail and Installments, preserving its two existing screening paths. Saving an edit rewrites the existing app record in the set format.
- The isolated routing model uses clear plan evidence to recommend the private schedule draft for an app tagged Installments. A retail receipt still follows retail Review, and uncertain evidence stays in generic private Review. Synthetic fixtures used two app identities with the same #194 schedule model and verified that removing Installments changes future routing without editing an existing result.
- The existing explicit schedule action has a provider-neutral label. The production app picker and verified source association remain unwired, so manual Share and picker staging do not invoke the new routing policy. [Owner scope #182](https://github.com/mostafaads/Talker/issues/182)
- Flutter analysis was clean and all 101 tests passed, including persistence, category removal, and the existing manual Review editor. The category-routing fixtures ran on the host.
