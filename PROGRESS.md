# Progress

## 2026-11-30 · Milestone 1

- The supplied Talker folder contained only the specification and had no Git repository. Created a Git project with a Windows desktop service and an Android-only Flutter app.
- Verified the station has Windows 10 Home 22H2 (build 19045), Git 2.53.0, Python 3.13.0 with SQLite 3.45.3, Flutter 3.41.4 with Dart 3.11.1, Android SDK platform 36 and build tools 36.1.0, Android Studio JDK 21.0.8, and Android Emulator 36.3.10.0. `flutter doctor -v` reports some Android SDK licenses remain unaccepted. Chrome web tooling is outside the current build targets.
- Implemented the manual cash workflow, native SQLite outbox, foreground retry and sync status, plus desktop health and authenticated idempotent ingestion. Desktop migrations create separate source event and transaction tables.
- Desktop verification: `python -m unittest discover -s tests -v` passed all six tests. Coverage includes concurrent replay, mismatched replay conflict, service restart, atomic rollback, authentication and input validation.
- Flutter verification: `flutter analyze --no-pub` reported zero issues and `flutter test --no-pub` passed all five tests. Coverage includes amount parsing, backoff, endpoint policy, cash entry and acknowledgement handling.
- `flutter build apk --debug --no-pub` produced the debug APK. The README covers installation with ADB and the desktop loopback tunnel.
- The primary checkout tracks `origin/main` on the private `mostafaads/Talker` repository. The coordination files define branch ownership, pull requests and milestone handoffs. The staged-path check and GitHub Actions use the versioned ignore rules.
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

## 2026-12-02 · Physical S9 reversal and transfer verification

- The physical Galaxy S9 recorded a full synthetic reversal once against the original approved purchase.
- The transfer run exposed an unsupported valU option in the debug app. Android now offers synthetic transfer legs only for approved NBE sources, follows the backend's provider rule, and allows an invalid saved pair to be reviewed again.
- Flutter analysis and all 27 tests passed. On Android 0.14.3, the S9 recovered the old queued pair, excluded the same-account incoming candidate, and combined two distinct approved accounts into one transfer with two canonical evidence links.

## 2026-12-02 · Refresh an open Cash flow statement after sync

- The Android 16 desktop verification in PR #42 found an open statement that briefly retained an older view after the new payment reached the local cache. Cash flow now reloads when the completed statement page commits.
- Flutter analysis and all 28 Flutter tests passed. The 0.14.4 debug APK signature verified for API 28. On the physical Galaxy S9, a synthetic payment added on the desktop appeared in the open Money in total after the next foreground sync without tapping Refresh or reopening the page.
