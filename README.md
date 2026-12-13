# Talker

Talker is a local-first expense tracker for Android and a Windows desktop. Milestone 1 supports manual cash expenses in EGP. The Android app saves them in SQLite while offline, and the desktop service records the source event and expense in its own SQLite database. A replay returns the original transaction ID.

See [the task list](TASKS.md), [progress](PROGRESS.md) and [implementation decisions](DECISIONS.md). Keep the original handoff and any real records in local, ignored storage.

## Two-machine workflow

Use the existing checkout on the primary station. On a second machine, clone the shared repository once GitHub access is available. Enable the staged-path check once in each checkout.

```powershell
git clone https://github.com/mostafaads/Talker.git
Set-Location Talker
git config --local core.hooksPath .githooks
git switch main
git pull --ff-only
git switch -c feature/short-task-name
```

Skip the clone and directory change when running these commands from an existing checkout.

Coordinate the task in [TASKS.md](TASKS.md) and follow [AGENTS.md](AGENTS.md). Review `git status --short` and `git diff --cached` before committing. Push the branch and open a pull request into `main`. GitHub Actions runs Python tests, Flutter analysis and Flutter tests on pull requests and on `main`. Use the check results and a review before merging. Keep real financial records, credentials and personal files out of all branches and GitHub discussions.

## Development setup

- Windows with Git, Python 3.11 or newer, and SQLite 3.37 or newer in Python. The desktop service needs no Python packages.
- Flutter 3.41.4 with Dart 3.11.1, Android Studio or Android command-line tools, and ADB. Use `flutter doctor -v` to check the station.
- Run the commands below from the repository root in PowerShell. Use a dedicated emulator or a development phone with USB debugging authorized. The USB test sends synthetic data over an ADB reverse tunnel to a loopback-only service.

## Run the desktop service

Generate a fresh development token for each server session. The token stays in the PowerShell environment and clipboard until cleared. Paste it into Talker's sync token field.

```powershell
$talkerToken = python -c "import secrets; print(secrets.token_urlsafe(32))"
$env:TALKER_TOKEN = $talkerToken
Set-Clipboard -Value $talkerToken
python -m desktop.server --db data/talker.sqlite3
```

The server binds to `127.0.0.1:8765` by default. From another terminal, run `Invoke-RestMethod http://127.0.0.1:8765/health`. Stop the server with Ctrl+C. After pasting the token, clear the clipboard and remove the PowerShell variables when finished.

```powershell
Set-Clipboard -Value ''
Remove-Item Env:TALKER_TOKEN
Remove-Variable talkerToken
```

Android profile and release builds require HTTPS. To use a private network later, bind the desktop service to its specific private IPv4 address with `--host` and provide `--tls-cert` and `--tls-key`. Android must trust the certificate chain and the URL hostname must match the certificate. Enter the HTTPS origin and current token in Talker. The repository does not configure a LAN listener, firewall rules, Tailscale, or release signing.

## Build and install the Android debug APK

```powershell
Push-Location mobile
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
Pop-Location
adb devices
adb -s DEVICE_SERIAL reverse tcp:8765 tcp:8765
adb -s DEVICE_SERIAL install -r mobile/build/app/outputs/flutter-apk/app-debug.apk
```

Replace `DEVICE_SERIAL` with the intended test device. Open Talker, keep the debug URL `http://127.0.0.1:8765`, paste the token, and select **Sync now**. Enter a synthetic merchant and amount such as `297.05`. With the server stopped, you can save the expense, force-stop Talker, reopen it, and see that the queue survived. Start the server again, enter its token, and select **Sync now**. A successful acknowledgement updates **Last sync** and removes the item from the outbox. Android settings and the ADB tunnel may need to be reestablished after a device restart. Delete only the test tunnel with `adb -s DEVICE_SERIAL reverse --remove tcp:8765`.

Inspect the desktop ledger locally.

```powershell
python -c "import sqlite3; c = sqlite3.connect('data/talker.sqlite3'); print(c.execute('SELECT merchant, amount_minor, currency, status FROM transactions').fetchall())"
```

## Automated checks

```powershell
python -m unittest discover -s tests -v
Push-Location mobile
flutter analyze
flutter test
Pop-Location
```

The ingestion contract uses `POST /v1/events` with a bearer token and JSON. See [the synthetic fixture](tests/fixtures/manual_cash.json) for the current event shape. Amounts use integer piastres. Response `201` means a durable new commit, `200` means an identical replay, and `409` means the same UUID was submitted with different data. The outbox retains rejected records and shows them as blocked.

Sync runs while Talker is open and on resume. Reenter the token after an app process restart. Use synthetic data for this milestone. Bank captures, screenshot review, exports, scheduled transfers and physical-device validation are subsequent work.

## Desktop ledger API

Manual cash accepts an optional `category_id`. Stable IDs are `groceries`, `dining`, `transport`, `bills`, `shopping`, `health`, `entertainment`, `other` and `uncategorized`. Omitting the field is equivalent to sending `uncategorized`. The ingestion acknowledgement stays the same. Version-1 transactions acquire the default category on upgrade, with their identifiers, amounts, timestamps and original source payloads preserved. Category corrections require a separate write contract.

Call `GET /v1/transactions` with the same bearer authorization as ingestion. It accepts an optional opaque `after` cursor and optional `limit` (default 100, range 1–200). Omit `after` to start at the beginning of the current ledger.

- The response contains `records`, `next_cursor` and `has_more`. Each record contains `transaction_id`, `event_id`, the original UTC `occurred_at`, `time_zone`, `merchant`, integer `amount_minor`, `currency`, `category_id`, `source` and `status`.
- Pages follow durable insertion order, including expenses with backdated capture times. Apply each page and persist its opaque `next_cursor` in one local transaction. Use `transaction_id` to upsert ledger records and `event_id` to reconcile records with the phone outbox.
- Continue immediately while `has_more` is true. Keep the last `next_cursor` for the next poll when caught up. An empty page returns a checkpoint too, and repeats the supplied checkpoint when one was sent.
- After `409` with `cursor_reset_required`, reset the downloaded desktop ledger and checkpoint, then start without `after`. Keep unsent phone events and other local state. Malformed cursors or query options return `400`. Transient storage errors return `503`.

See the [synthetic request and response fixtures](tests/fixtures/ledger_api.json) for legacy and categorized ingestion, replay, two pages and a caught-up poll.
