# Combined Talker desktop verification

Use this branch for a disposable synthetic run. It combines the ledger, category corrections, cash flow, Safety net, receipt approvals, archive transfer and exports from the desktop pull requests. The service stays on IPv4 loopback. Keep test certificates, tokens, databases, receipt images and export files in ignored local storage.

## Start the synthetic service

From the checkout root, install the desktop dependencies and run the Python suite. Use a local PEM certificate and key with the IP address `127.0.0.1` in the certificate's subject alternative name. Keep the CA certificate for the smoke client. The example generates a one-day loopback certificate with OpenSSL and uses the same PEM as the trust anchor for this run. Use a fresh run directory each time.

```powershell
python -m pip install -r requirements.txt
python -m unittest discover -s tests -v

$run = Join-Path (Get-Location) ('data/desktop-integration-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $run | Out-Null
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=Talker synthetic loopback' `
  -addext 'subjectAltName=IP:127.0.0.1' -keyout "$run/tls.key" -out "$run/tls.pem"
$env:TALKER_TOKEN = python -c "import secrets; print(secrets.token_hex(32))"
Set-Content -LiteralPath "$run/token.txt" -Value $env:TALKER_TOKEN -Encoding utf8NoBOM -NoNewline
Write-Host "Synthetic run directory is $run"

python -m desktop.server --host 127.0.0.1 --port 8765 `
  --db "$run/ledger.sqlite3" --receipt-db "$run/receipts.sqlite3" --archive-db "$run/archive.sqlite3" `
  --tls-cert "$run/tls.pem" --tls-key "$run/tls.key"
```

If the bundled or installed OpenSSL command is unavailable, supply equivalent locally generated PEM files. Set the run directory in a second terminal and verify the same service:

```powershell
$run = '<synthetic run directory shown above>'
$env:TALKER_TOKEN = Get-Content -LiteralPath "$run/token.txt" -Raw
python -m tools.smoke_desktop --port 8765 --ca-cert "$run/tls.pem"
```

The smoke command loads only repository fixtures and writes to the specified loopback service. It checks a transaction and replay, category correction, the cash-flow and asset routes, receipt approval and linking, archive resume across connections and byte-identical restore, then a filtered JSON export containing the original amount and canonical evidence ID. The export suite separately reads CSV and XLSX. Stop the test server and remove the disposable run directory and token when verification is finished.

## Run the Galaxy S9 check

The primary laptop coordinates the physical phone and the owner-approved test HTTPS route. Use an isolated synthetic app profile or test installation. Give the phone a private HTTPS origin whose hostname matches a certificate trusted by the installed Talker build. Route that origin through the approved test relay to the loopback service. If the relay connects to the loopback service over TLS, configure upstream verification with the local certificate and IP name. Use this same device-reachable origin over Wi-Fi and mobile data for the transition test. The loopback test certificate is only for the local service and smoke client. The [Android trust model](https://developer.android.com/privacy-and-security/security-config) applies to the phone-facing certificate.

1. In Talker, enter the test origin and disposable token. Sync one synthetic cash expense. Confirm it appears once after reconnect, then correct its category and verify the same ID and amount after sync.
2. Import a synthetic receipt image, review it, and link it to that expense. Restart Talker and confirm the queued approval and link finish exactly once when the connection returns.
3. From the receipt, start Backup on Wi-Fi. Interrupt after the desktop accepts a chunk. Retry on mobile data with that preference disabled and confirm it pauses. Enable mobile data for the test, resume from the desktop checkpoint, and check that the source remains available until a verified receipt is acknowledged. Compare restored synthetic bytes with the original.
4. Use Transactions to export the same Cairo date in CSV, JSON and XLSX. Run one cancellation and confirm the temporary file is removed. Verify one matching transaction row at the chosen destination, including the original amount and currency and its canonical evidence ID.
5. Remove test downloads, stop the relay and disposable service, and restore the prior phone test settings. Record the APK version, format outcomes, network transition and any blocked step in `PROGRESS.md`.

The desktop loopback HTTPS result and the S9 HTTPS result are separate acceptance checks. Record the phone result after running the steps on the device.

The physical [export chooser results](PROGRESS.md#2026-12-13--galaxy-s9-json-and-excel-ledger-exports) cover CSV on the earlier Android draft and JSON and XLSX using the current isolated HTTPS pair. The Wi-Fi to mobile-data transition is tracked separately.

The physical [receipt backup restart result](PROGRESS.md#2026-12-14--galaxy-s9-receipt-backup-resume-after-restart) covers forced shutdown between the committed chunk and explicit Resume over USB HTTPS. It used a loopback-only allowance in the isolated APK because the S9 had no eligible Wi-Fi connection.

## Verify the bank backend upgrade

Install the same Python dependencies and locate the temporary loopback certificate and key from the synthetic setup. Run this command from the combined bank branch when the baseline commit is present in Git.

```powershell
python -m tools.smoke_bank_upgrade --baseline 8424c27 --cert "$run/tls.pem" --key "$run/tls.key" --ca-cert "$run/tls.pem"
```

The command starts the original combined backend with a temporary synthetic dataset, copies its three SQLite databases, and starts this branch against the copies. It verifies schema 5 to 8, existing feed checkpoints, linked exports and restored bytes with enrollment off. It then enables enrollment in the test service, requests owner approval, reconciles and retries one refund, revokes the binding and restarts. Each listener binds to a separate loopback port. The command uses its own disposable token and temporary data.

For the S9 integration, use the [enrollment contract](BANK_SOURCE_ENROLLMENT.md) and [reconciliation contract](BANK_RECONCILIATION.md) with the owner-approved synthetic HTTPS test route described above.

### Repeat the Windows CI check locally

From PowerShell 7.2 or later, run `./tools/smoke_bank_upgrade_windows.ps1` after installing the project requirements. The wrapper uses the pinned schema-5 commit and generates a short-lived loopback certificate in a temporary directory. The smoke client trusts that certificate for the run. The wrapper removes the temporary key and certificate when it exits.
