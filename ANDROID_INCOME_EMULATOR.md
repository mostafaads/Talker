# Android 16 desktop verification for manual income

**Result:** The offline income flow passed on the desktop Android 16 emulator with the address-restoration follow-up. These are emulator results. Physical Galaxy S9 results remain in the laptop's PRs.

| Item | Tested version |
| --- | --- |
| Desktop | [PR #37](https://github.com/mostafaads/Talker/pull/37) at `a867087`, synthetic Windows loopback service |
| Android | [PR #39](https://github.com/mostafaads/Talker/pull/39) at `b0fef49`, debug 0.14.1+17, contains income from [PR #36](https://github.com/mostafaads/Talker/pull/36) at `2d923ec` |
| Virtual device | Android Emulator 37.3.10.0, Android 16 API 36, x86_64, image build 13894323 |
| Build tools | Flutter 3.41.4, Dart 3.11.1, Android Build Tools 36.1.0 |

## Verified

1. In Cash flow, created a synthetic reusable source and saved EGP 1,234.56. The backend returned one source and one canonical income.
2. Removed ADB reverse. Saved USD 78.90 using the same source. The desktop still held only the EGP entry. Confirmed the USD event had committed to the private outbox before force-stopping Talker.
3. Relaunched while disconnected. Cash flow reopened the previously configured origin and showed the cached EGP statement and pending USD entry. The offline event UUID, payload and source ID matched before and after restart.
4. Restored the tunnel and re-entered the disposable token. The app showed separate EGP 1,234.56 and USD 78.90 totals. The server held one source and two incomes. The private scoped queue was empty.
5. Replayed each exact submitted payload against the desktop. Both returned HTTP 200 with their original transaction IDs. The v2 feed still had exactly two income rows and v1 had no expense rows.

## Checks and observations

- `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub`, `flutter test --no-pub` (26 passed), `flutter build apk --debug --no-pub`, and `apksigner verify --min-sdk-version 36` completed on the follow-up. A stalled Kotlin compiler daemon was worked around by selecting in-process compilation in the disposable build copy.
- Earlier harness attempts appended digits to the prefilled desktop URL or force-stopped before the offline insert finished. Replacing and asserting the entire origin and waiting for the durable insert corrected those attempts. Once during the follow-up run, the open Cash flow screen showed the preceding statement after the confirmed EGP row was already cached. Reopening Cash flow showed the row. The complete offline and reconnect scenario then passed.
- The emulator used the app's debug loopback route through ADB reverse. The isolated services and emulator were stopped, and the tunnels and disposable credentials were removed.
