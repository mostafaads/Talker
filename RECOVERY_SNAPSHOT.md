# Offline recovery snapshots

Stop the desktop service and any other writers before creating a snapshot so the databases represent the same offline state. The snapshot uses SQLite's backup API and includes committed WAL data in self-contained database files. Include the separate ledger archive when the wireless ledger routes are enabled.

Choose an existing parent directory and a new name for each output. The commands below use ignored local paths. Use the database paths from the stopped server's launch command.

```powershell
python -m desktop.recovery_snapshot create --ledger data/ledger.sqlite3 --receipts data/receipts.sqlite3 --archive data/archive.sqlite3 --ledger-archive data/ledger-archive.sqlite3 --destination data/recovery-2026-12-03
python -m desktop.recovery_snapshot verify data/recovery-2026-12-03
python -m desktop.recovery_snapshot restore data/recovery-2026-12-03 --destination data/restored-2026-12-03
```

With `--ledger-archive`, the published directory contains `ledger.sqlite3`, `receipts.sqlite3`, `archive.sqlite3`, `ledger-archive.sqlite3` and a format-2 manifest. Omit that option for a three-database format-1 snapshot. Both formats are supported by verify and restore.

The manifest lists exact byte sizes and SHA-256 hashes. Create and restore stage all files in a temporary sibling directory and publish only after validation. Verification checks the manifest, SQLite integrity and foreign keys. For the separate ledger archive it also checks interrupted chunk layout against the stored checkpoint and hashes each verified payload. Keep the snapshot as a complete set.

Start the service against the restored copies using `--db`, `--receipt-db` and `--archive-db`. For a four-database restore, also point `--ledger-archive-db` to the restored `ledger-archive.sqlite3` to resume uploads and look up existing receipts. Leave the original databases and snapshot in place until the restored service has been checked. Use a compatible executable for the snapshot's ledger schema. See the [release review and rollback rehearsal](DESKTOP_RELEASE_REVIEW.md) for the tested schema 5-to-8 recovery path.

The recovery set contains database contents and needs private local storage. The manifest detects corruption. Store tokens, TLS material, and any external source configuration separately through their existing local processes. Keep databases, snapshots, credentials, and logs outside Git and CI artifacts.

## Verification

The Windows smoke creates and restores the verified snapshot before it starts the upgrade and again for rollback.

```powershell
python -m unittest discover -s tests -p test_recovery_snapshot.py -v
python -m unittest discover -s tests -v
./tools/smoke_bank_upgrade_windows.ps1
```
