# Resumable wireless ledger archive

The phone uploads the exact bytes from the [ledger bundle contract](LEDGER_ARCHIVE.md). Keep the same four-field manifest, frozen membership and payload bytes across restarts and routes. Use the existing authenticated Talker connection and send its bearer authorization on every request. Development stays on loopback. Non-loopback Talker connections require TLS.

Enable the ledger routes with `--ledger-archive-db` and the current canonical `--receipt-db`. In this mode the server puts ledger uploads in a separate archive database. The photo routes and offline USB staging retain their existing contracts.

| Method and route | Result |
| --- | --- |
| `POST /v1/ledger-archive/transfers` | Register a JSON manifest with `transfer_id`, `evidence_id` (the bundle ID), `byte_count` and `sha256`. Maximum payload is 4 MiB. Return 201 for new registration and 200 for an identical retry. |
| `GET /v1/ledger-archive/transfers/{transfer_id}` | Return the durable status object after reconnecting or restarting. |
| `PATCH /v1/ledger-archive/transfers/{transfer_id}?offset=N` | Upload 1 byte to 1 MiB with `application/octet-stream` and an explicit Content-Length. Return 200 with the saved offset. An identical previously saved chunk is safe to retry. |
| `POST /v1/ledger-archive/transfers/{transfer_id}/finish` | Verify the completed bytes, bundle membership, and current confirmed canonical ledger and evidence links. Return 200 with the durable receipt once verified. Exact retry returns that receipt again. |

Every successful response has `next_offset` and `receipt`. The receipt is null until verification succeeds, after which it carries the original manifest and UTC `verified_at`. A committed offset alone does not confirm archive completion. There is no ledger payload download on this route. The offline USB signed acknowledgement is a separate workflow.

Use the server's authoritative checkpoint after interrupted requests. A missing or incorrect offset, changed retry, or premature finish at a registered offset can return `409 archive_offset_mismatch` with `next_offset`. A conflicting identity returns `409 archive_conflict`. A complete byte stream with a mismatched hash, invalid bundle or canonical mismatch returns `422 archive_verification_failed` with a null receipt. Unknown transfers return 404 and missing or invalid authorization returns 401. A manifest over the limit returns `413 archive_bundle_too_large`. The client retains the source for all incomplete or rejected states.

The [wire fixture](tests/fixtures/ledger_archive_wireless.json) uses the [synthetic ledger bundle](tests/fixtures/ledger_archive_bundle.json). Split its compact UTF-8 bytes at the fixture checkpoint. The second chunk starts there. The timestamp in the successful response is an example. Scheduling, network choice and cleanup stay with the phone.
