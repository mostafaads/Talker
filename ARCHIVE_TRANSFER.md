# Verified evidence archive

This is the local desktop archive core for approved evidence. It is separate from receipt detection, OCR and transaction sync. Use the [synthetic manifest and chunks](tests/fixtures/archive_transfer.json) to exercise the contract.

Use the [offline USB folder handoff](USB_ARCHIVE.md) to import a copied payload into the same archive without a network connection.

## Manifest and resumable writes

A manifest contains one stable `transfer_id`, one `evidence_id`, the positive `byte_count` and lowercase SHA-256 of the original bytes. Both IDs are lowercase UUIDv4. Keep the manifest fixed through retries and bind its evidence ID to the logical location in the phone's own index. A manifest carries no local path, filename, OCR transcript or credentials.

- `start` registers the manifest or returns the existing checkpoint and optional receipt. A transfer ID or evidence ID already bound to a different manifest is a conflict.
- `append` accepts the next byte offset and a nonempty chunk up to 1 MiB. The archive commits the bytes and new offset together. After a timeout or restart, read the checkpoint and resume there. Retrying an identical chunk at its previously accepted offset returns the current checkpoint. A gap or changed retry returns the authoritative offset.
- `finish` verifies contiguous bytes, complete size and SHA-256 before persisting a receipt with the original manifest and UTC verification time. An exact retry returns the same receipt. A bad hash yields no receipt. Resetting the failed transfer discards only its unverified staging data and retains the manifest.
- Retain the source until delivery has a verified durable receipt. The desktop archive core performs no Gallery move or phone cleanup.

The SQLite archive uses WAL and full synchronous commits. It keeps the manifest, bounded chunks, checkpoint and receipt in a single store. Archive data is separate from the expense ledger and from receipt analysis.

## Inspect local archive progress on Windows

Use the configured photo and wireless ledger archive database paths.

```powershell
python -m desktop.archive_status --receipt-archive-db data/archive.sqlite3 --ledger-archive-db data/ledger-archive.sqlite3 --limit 20
```

The command opens both archives read-only and lists the latest registrations first, up to the limit per store. The default is 20 and the maximum is 100. Each transfer reports its ID, persisted bytes received and total, `incomplete` or `verified` state, and the UTC verification time when present. A transfer with all bytes uploaded stays incomplete until it has a durable receipt.

An empty archive reports `available: true` with no transfers. A missing or unreadable archive reports `available: false` and the command does not create it. Output contains checkpoint metadata only. The command reports persisted state without reading or rehashing payloads.

## Rehearse wireless and cable recovery on Windows

With Python 3.11 or later, PowerShell 7.2 or later on PATH, and the dependencies from `requirements.txt`, run from the checkout root.

```powershell
python -m unittest discover -s tests -p test_ledger_archive_wireless.py -k windows_archive_rehearsal -v
```

The rehearsal selects canonical synthetic records, interrupts and resumes a loopback upload across service restarts, and checks the status command and durable receipt. It imports a separate copy of the bundle through the local cable workflow, verifies signed return claims with a disposable identity, and compares the recovered bundle and linked evidence across both paths. A partial upload and an altered copied bundle receive no ledger confirmation. The rehearsal uses temporary stores and a disposable signing certificate outside the checkout.

For the same wireless rehearsal over HTTPS, run the existing Windows certificate wrapper in archive mode.

```powershell
./tools/smoke_bank_upgrade_windows.ps1 -ArchiveOnly
```

The server binds to IPv4 loopback and presents a disposable certificate for that address. The positive test client trusts that certificate through its own SSL context. The smoke checks successful authenticated candidate lookup and resume across restarts, then verifies that a wrong token gets HTTP 401 and the wrong hostname or an untrusted certificate fails the TLS handshake. It uses temporary files and does not install the certificate.

## Restore

`restore` reads validated chunks from the archive, verifies the count and hash again, and atomically publishes a new file alongside its temporary staging file on a local filesystem with hard-link support. The caller chooses a new destination in its authorized restore directory. A corrupt archive or an existing destination leaves the destination alone. The source archive and evidence ID remain intact.

The routes were verified with synthetic bytes on loopback. A non-loopback bind requires TLS. User-approved encrypted storage for real images, Android network policy and cleanup integration remain separate.

## Authenticated HTTP exchanges

Enable the archive with `python -m desktop.server --archive-db data/archive.sqlite3` and the existing bearer token. The [wire fixture](tests/fixtures/archive_transfer.json) shows the status and JSON shape for each operation plus synthetic binary examples. All routes use the shared bearer authorization and a transport approved by the owner. Production receipt delivery requires authenticated TLS. Only synthetic fixtures use loopback cleartext in development.

| Method and route | Result |
| --- | --- |
| `POST /v1/archive/transfers` | Send the JSON manifest. Return 201 for a newly staged manifest or 200 for an identical replay, both with `next_offset` and `receipt`. A conflicting manifest returns 409. |
| `GET /v1/archive/transfers/{transfer_id}` | Return the last durable `next_offset` and `receipt` or null. Use this after a reconnect. |
| `PATCH /v1/archive/transfers/{transfer_id}?offset=N` | Send 1 byte to 1 MiB with `application/octet-stream`. Return the current status after committing bytes or replaying an identical chunk. A gap or changed replay returns `409 archive_offset_mismatch` and the authoritative `next_offset`. |
| `POST /v1/archive/transfers/{transfer_id}/finish` | Verify the complete byte count and checksum. Return 200 with the durable receipt and final offset, also on an exact retry. An incomplete upload returns the authoritative offset. A failed verification returns `422 archive_verification_failed` and a null receipt. |
| `GET /v1/archive/transfers/{transfer_id}/restore` | Verify the archived bytes before returning 200 with `application/octet-stream`. Unknown IDs return 404. Unverified archives return `409 archive_unverified` and corrupt archives return `422 archive_verification_failed`. Neither returns an image stream. |

A receipt contains the manifest and UTC `verified_at`. Keep original evidence through offset conflicts, outages and verification failure. The `synthetic_utf8` key in the fixture is only a JSON representation of example bytes. Actual binary requests and responses carry bytes directly. The hash mismatch fixture is an alternative to a successful finish, not a step preceding it.
