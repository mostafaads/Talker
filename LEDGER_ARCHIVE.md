# Older ledger archive bundle

Stage a sibling folder alongside receipt staging. The ledger folder contains exactly two ordinary files, `manifest.json` and `ledger-bundle.json`. The receipt folder convention stays separate. Freeze the bundle on the phone after selecting already-synced, eligible rows. Retain the phone's local index and protected copy.

Before freezing a bundle, the phone can obtain complete [canonical candidate rows](LEDGER_ARCHIVE_CANDIDATES.md) for its selection over the authenticated desktop connection.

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

## Signed ledger acknowledgement returned by USB

After importing, sign with the same desktop certificate used for [paired USB receipts](USB_ARCHIVE.md#signed-receipt-returned-by-usb).

```powershell
$transferId = "c9053222-2e2d-4b38-9a97-b949a29c6b56"
$ack = ./tools/sign_usb_ledger_acknowledgement.ps1 -LedgerDb data/ledger.sqlite3 -ReceiptDb data/receipts.sqlite3 -ArchiveDb data/archive.sqlite3 -TransferId $transferId -SigningCertificate $signingCertificate
$ack | Set-Content -LiteralPath C:/TalkerReturn/ledger-acknowledgement.json -Encoding utf8NoBOM
```

The signer looks up the durable receipt, checks the archived payload and rechecks the confirmed rows and evidence links before signing. It reads the archived bytes directly and does not require the copied folder. A lookup for a photo receipt, incomplete transfer, corrupted archive or bundle that no longer matches the canonical stores fails.

Return a separate file named `ledger-acknowledgement.json`. The outer JSON object contains exactly `payload_b64` and `signature_b64`, both standard padded Base64 without whitespace. The decoded payload is UTF-8 JSON containing exactly these fields.

| Field | Value |
| --- | --- |
| `type` | `talker.usb.ledger.ack.v1` |
| `key_id` | SHA-256 lowercase hex fingerprint of the previously paired desktop P-256 SPKI |
| `bundle_id` | The phone's archived ledger bundle ID, equal to the receipt manifest's `evidence_id` |
| `transaction_ids` | Every transaction ID in the bundle, sorted and unique |
| `receipt` | The durable archive receipt with its original manifest and UTC `verified_at` |

Sign the ASCII text `Talker USB ledger acknowledgement v1` followed by one LF and the exact decoded payload bytes. Use P-256 with SHA-256 and the ASN.1 DER encoding of the ECDSA signature. The phone verifies these exact bytes using its previously paired public key and this ledger-specific domain. It checks the type, signer, bundle ID, complete expected membership and all four fields of its frozen manifest. The manifest hash commits to the original bundle, including all record and evidence fields. An existing photo receipt uses a different type and signature domain and is invalid for confirming a ledger bundle.

The [public-only synthetic acknowledgement fixture](tests/fixtures/ledger_archive_acknowledgement.json) contains `desktop_identity` and `acknowledgement` for test setup. Only the acknowledgement envelope goes into the return file. Its manifest matches the synthetic ledger bundle fixture. Replay preserves the signed claims and original archive verification time. ECDSA may produce a different valid signature for the same claims. Retain the phone's ledger index and protected source until its ledger-specific confirmation and cleanup flow is implemented and verified.

## Recover a verified ledger bundle on Windows

Choose a new destination under an existing local directory.

```powershell
python -m desktop.ledger_archive_restore --transfer-id c9053222-2e2d-4b38-9a97-b949a29c6b56 --ledger-db data/ledger.sqlite3 --receipt-db data/receipts.sqlite3 --archive-db data/archive.sqlite3 --destination C:/TalkerReturn/recovered-ledger
```

The command reads all three source databases in read-only mode. It verifies the stored ledger bytes and their durable receipt, compares the records and evidence links with the current canonical stores, and copies each linked archived receipt using its verified size and SHA-256. A linked receipt with no complete archive payload stops the recovery. Bank-only evidence remains an ID reference in the restored bundle.

The new directory contains the original `ledger-bundle.json`, its `manifest.json`, and `index.json` with the ledger receipt, ordered transaction IDs and receipt evidence manifests. The `evidence` subdirectory contains each linked receipt as `<evidence_id>.bin`. All staged files are verified before the directory is published. An unsafe destination, existing destination, missing file or changed payload leaves no new recovery output.

The recovered folder can contain private ledger data and receipt bytes. Keep it in approved local storage outside Git, PRs and logs.

For a [wireless ledger bundle](LEDGER_ARCHIVE_WIRELESS.md), pass the wireless ledger database as `--archive-db` and the separate photo archive as `--evidence-archive-db` to find linked receipt files.
