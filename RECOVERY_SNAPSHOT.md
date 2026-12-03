# Offline recovery snapshots

The recovery set contains the three initialized Talker SQLite databases. Stop the desktop service and any other writers before creating a snapshot so all three files represent the same offline state. The snapshot uses SQLite's backup API and includes committed WAL data in self-contained database files.

Choose an existing parent directory and a new name for each output. The commands below use ignored local paths. Use the database paths from the stopped server's launch command.

```powershell
python -m desktop.recovery_snapshot create --ledger data/ledger.sqlite3 --receipts data/receipts.sqlite3 --archive data/archive.sqlite3 --destination data/recovery-2026-12-02
python -m desktop.recovery_snapshot verify data/recovery-2026-12-02
python -m desktop.recovery_snapshot restore data/recovery-2026-12-02 --destination data/restored-2026-12-02
```

The published directory contains `ledger.sqlite3`, `receipts.sqlite3`, `archive.sqlite3`, and `manifest.json`. The manifest lists the format version, exact byte sizes, and SHA-256 hashes. Create and restore work in temporary sibling directories. They publish only after the complete set passes validation. Missing, extra, corrupt, or wrongly assigned files and existing destinations cause the command to exit with an error. Verification checks the manifest, SQLite integrity, and foreign keys. Keep the snapshot as a complete set.

Start the service against the restored copies using its usual `--db`, `--receipt-db`, and `--archive-db` options. Leave the original databases and the snapshot in place until the restored service has been checked. Use a compatible executable for the snapshot's ledger schema. See the [release review and rollback rehearsal](DESKTOP_RELEASE_REVIEW.md) for the tested schema 5-to-8 recovery path.

The recovery set contains database contents and needs private local storage. The manifest detects corruption. Store tokens, TLS material, and any external source configuration separately through their existing local processes. Keep databases, snapshots, credentials, and logs outside Git and CI artifacts.

## Verification

The Windows smoke creates and restores the verified snapshot before it starts the upgrade and again for rollback.

```powershell
python -m unittest discover -s tests -p test_recovery_snapshot.py -v
python -m unittest discover -s tests -v
./tools/smoke_bank_upgrade_windows.ps1
```
