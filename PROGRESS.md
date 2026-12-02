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

## 2026-12-02 · Offline recovery snapshot

- Added the create, verify and fresh-directory restore commands. The recovery set contains all three databases and a size and SHA-256 manifest. Staged copies pass SQLite integrity and foreign-key checks before publication.
- All 57 Python tests passed. Six focused tests exercised the CLI round trip, committed WAL recovery, hash and database corruption, incomplete input, existing destination and cleanup after a partial copy. The Windows HTTPS upgrade and rollback smoke passed using the new snapshot workflow on synthetic files.
