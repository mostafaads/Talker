# Progress

## 2026-11-30 · Milestone 1

- The supplied Talker folder contained only the specification and had no Git repository. Created a Git project with a Windows desktop service and an Android-only Flutter app.
- Verified the station has Windows 10 Home 22H2 (build 19045), Git 2.53.0, Python 3.13.0 with SQLite 3.45.3, Flutter 3.41.4 with Dart 3.11.1, Android SDK platform 36 and build tools 36.1.0, Android Studio JDK 21.0.8, and Android Emulator 36.3.10.0. `flutter doctor -v` reports some Android SDK licenses remain unaccepted. Chrome web tooling is outside the current build targets.
- Implemented the manual cash workflow, native SQLite outbox, foreground retry and sync status, plus desktop health and authenticated idempotent ingestion. Desktop migrations create separate source event and transaction tables.
- Desktop verification: `python -m unittest discover -s tests -v` passed all six tests. Coverage includes concurrent replay, mismatched replay conflict, service restart, atomic rollback, authentication and input validation.
- Flutter verification: `flutter analyze --no-pub` reported zero issues and `flutter test --no-pub` passed all five tests. Coverage includes amount parsing, backoff, endpoint policy, cash entry and acknowledgement handling.
- 2026-12-01 second-desktop archive work. The isolated local archive passed 11 Python tests, including restart and resume, concurrent replay, invalid and damaged bytes, durable receipts and verified restore. Android transfer and encrypted deployment remain separate.
- 2026-12-01 archive HTTP verification. The opt-in bearer-authenticated routes passed all 14 desktop tests, covering a real loopback server restart, exact replay, offset conflicts, verified restore and a hash mismatch with no receipt. Android and production storage verification remain separate.
- `flutter build apk --debug --no-pub` produced the debug APK. The README covers installation with ADB and the desktop loopback tunnel.
- The primary checkout tracks `origin/main` on the private `mostafaads/Talker` repository. The coordination files define branch ownership, pull requests and milestone handoffs. The staged-path check and GitHub Actions use the versioned ignore rules.
- Native Android verification was attempted on an isolated API 36.1 emulator. Its cold boot was slow and ADB reported the emulator as unauthorized. Physical-device testing is pending.

## Next milestone

Add whitelisted Android SMS and notification adapters and screenshot detection/manual share entry using synthetic fixtures. Verify Android 16 permissions and background restrictions against current platform documentation and then validate permissions on a physical test phone when available.
