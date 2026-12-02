# Older ledger archive bundle

Stage a sibling folder alongside receipt staging. The ledger folder contains exactly two ordinary files, `manifest.json` and `ledger-bundle.json`. The receipt folder convention stays separate. Freeze the bundle on the phone after selecting already-synced, eligible rows. Retain the phone's local index and protected copy.

`manifest.json` uses the existing four-field archive [manifest](ARCHIVE_TRANSFER.md). Set `evidence_id` to the ledger bundle's `bundle_id` and allocate a separate stable `transfer_id`. Compute `byte_count` and `sha256` from the exact UTF-8 bytes of `ledger-bundle.json`. Keep the manifest and bytes stable across retries.

`ledger-bundle.json` is a UTF-8 JSON object with exactly `type` (`talker.ledger.archive.v1`), `bundle_id` (a lowercase UUIDv4), and `records` (a list of 1–1024 rows, ordered by ascending `transaction_id`). The bundle is limited to 4 MiB. Each row has exactly these fields.

| Field | Value |
| --- | --- |
| `transaction_id`, `event_id` | The confirmed canonical IDs, both lowercase UUIDv4. Each appears once per bundle. |
| `kind` | `expense`, `income`, `refund` or `transfer`. |
| `amount_minor`, `currency` | Original positive integer minor units and original three-letter uppercase currency. |
| `cairo_date` | Calendar day in `Africa/Cairo`, formatted as YYYY-MM-DD. |
| `evidence_ids` | All canonical receipt and bank evidence UUIDs linked to the transaction, sorted and unique. Use an empty list when there are no links. Up to 50,000 references per bundle. |

These files contain private ledger data when real records are used. Keep bundles outside Git, PRs and logs. The bundle carries no raw provider message, receipt bytes, account or source label, transaction label, credential, or local path. Receipt bytes belong to their separate archive transfers. The [synthetic fixture](tests/fixtures/ledger_archive_bundle.json) shows both files. Encode its `bundle` object as compact UTF-8 JSON in field order without a trailing newline or BOM to reproduce the fixture's checksum.

## Verify and archive a copied ledger folder

Pass the current canonical ledger and receipt databases and the archive database to the local importer.

```powershell
python -m desktop.ledger_archive --folder C:/TalkerStaging/example-ledger --ledger-db data/ledger.sqlite3 --receipt-db data/receipts.sqlite3 --archive-db data/archive.sqlite3
```

The command checks the bundle hash and opens the canonical stores read-only. Every listed row must have a synced source event and confirmed transaction. The fields and all links must match the current stores. The command archives the original bytes and prints the durable receipt. A retry with identical bytes and the same matching canonical records returns the existing receipt. Invalid bundles produce no receipt and leave the copied source and live rows in place.

The receipt confirms durable storage of those bytes. The phone keeps its local index and protected ledger data while the ledger-specific confirmation and cleanup workflow is developed.
