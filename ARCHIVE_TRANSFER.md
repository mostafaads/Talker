# Verified evidence archive

This is the local desktop archive core for approved evidence. It is separate from receipt detection, OCR and transaction sync. Use the [synthetic manifest and chunks](tests/fixtures/archive_transfer.json) to exercise the contract.

## Manifest and resumable writes

A manifest contains one stable `transfer_id`, one `evidence_id`, the positive `byte_count` and lowercase SHA-256 of the original bytes. Both IDs are lowercase UUIDv4. Keep the manifest fixed through retries and bind its evidence ID to the logical location in the phone's own index. A manifest carries no local path, filename, OCR transcript or credentials.

- `start` registers the manifest or returns the existing checkpoint and optional receipt. A transfer ID or evidence ID already bound to a different manifest is a conflict.
- `append` accepts the next byte offset and a nonempty chunk up to 1 MiB. The archive commits the bytes and new offset together. After a timeout or restart, read the checkpoint and resume there. Retrying an identical chunk at its previously accepted offset returns the current checkpoint. A gap or changed retry returns the authoritative offset.
- `finish` verifies contiguous bytes, complete size and SHA-256 before persisting a receipt with the original manifest and UTC verification time. An exact retry returns the same receipt. A bad hash yields no receipt. Resetting the failed transfer discards only its unverified staging data and retains the manifest.
- Retain the source until delivery has a verified durable receipt. The desktop archive core performs no Gallery move or phone cleanup.

The SQLite archive uses WAL and full synchronous commits. It keeps the manifest, bounded chunks, checkpoint and receipt in a single store. Archive data is separate from the expense ledger and from receipt analysis.

## Restore

`restore` reads validated chunks from the archive, verifies the count and hash again, and atomically publishes a new file alongside its temporary staging file on a local filesystem with hard-link support. The caller chooses a new destination in its authorized restore directory. A corrupt archive or an existing destination leaves the destination alone. The source archive and evidence ID remain intact.

This local core uses synthetic bytes during verification. Authenticated encrypted transport, user-approved encrypted storage for real images, Android network policy and cleanup integration are separate from this implementation.
