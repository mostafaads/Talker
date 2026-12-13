# Offline USB archive handoff

For a separate folder of older transaction records, use the [ledger bundle verifier](LEDGER_ARCHIVE.md).

Stage one folder per transfer. Each folder contains exactly two ordinary files at its top level.

| File | Contents |
| --- | --- |
| `manifest.json` | UTF-8 JSON object with exactly `transfer_id`, `evidence_id`, `byte_count` and `sha256`, using the existing [archive manifest](ARCHIVE_TRANSFER.md). Maximum manifest size is 4 KiB. |
| `payload.bin` | Original bytes for that evidence ID. Each payload can be up to 256 MiB. |

The folder name is for the operator. Keep both UUIDs and the manifest stable across copies and retries. The manifest has no paths, names, or credentials. Finish writing both files before offering the folder for import. Copy the folder over USB into a local Windows directory, wait for copying to finish, then run this command once per folder against the archive database configured on the desktop.

```powershell
python -m desktop.usb_archive --archive-db data/archive.sqlite3 --folder C:/TalkerStaging/example
```

The command takes no network connection and leaves the copied folder in place. It rejects missing, unexpected, unsafe, oversized or mismatched files. A successful import prints the same status JSON as the [authenticated archive status route](ARCHIVE_TRANSFER.md#authenticated-http-exchanges), including the durable receipt. Reimporting the same intact folder returns the original receipt. A different manifest for the same transfer or evidence ID is a conflict.

The [synthetic fixture](tests/fixtures/usb_archive.json) shows the exact manifest and a UTF-8 representation of the payload. Write `payload_utf8` as UTF-8 bytes without adding a newline or BOM to produce `payload.bin`. The fixture wrapper is for tests. Write only its `manifest` object into `manifest.json`.

## Signed receipt returned by USB

After import, sign a separate `receipt.json` from PowerShell 7.2 or later using the dedicated signing certificate from the approved pairing. The signing command reverifies the archived payload before producing output.

```powershell
$signingCertificate = Get-Item -LiteralPath "Cert:\CurrentUser\My\<paired signing certificate thumbprint>"
$transferId = "6e7e361b-3aff-4bdc-9940-9d30aa530772"
$signedReceipt = ./tools/sign_usb_archive_receipt.ps1 -ArchiveDb data/archive.sqlite3 -TransferId $transferId -SigningCertificate $signingCertificate
$signedReceipt | Set-Content -LiteralPath C:/TalkerReturn/receipt.json -Encoding utf8NoBOM
```

The version 1 file contains two strings, `payload_b64` and `signature_b64`. Both use standard padded Base64 without whitespace. The decoded payload is UTF-8 JSON with the following fields.

| Field | Value |
| --- | --- |
| `type` | `talker.usb.receipt.v1` |
| `key_id` | Lowercase SHA-256 hex digest of the desktop signing public key's DER SubjectPublicKeyInfo bytes |
| `receipt` | The canonical archive receipt with its original four-field `manifest` and UTC `verified_at` |

The desktop signs the ASCII bytes `Talker USB receipt v1` followed by one LF and the exact decoded payload bytes with a dedicated P-256 key and SHA-256. The signature uses ASN.1 DER encoding for `(r, s)`. Android can verify with `Signature.getInstance("SHA256withECDSA")`. Verify the received bytes directly without reserializing JSON. [Android signature algorithm reference](https://developer.android.com/reference/java/security/Signature)

During owner-approved pairing, register the desktop's public key as DER SubjectPublicKeyInfo and confirm its SHA-256 fingerprint through a separate trusted channel, such as comparing it on the two devices in person. On Windows, the paired certificate's ECDSA public key provides these bytes through `ExportSubjectPublicKeyInfo()`. Keep the private key on the desktop. Bind each pending transfer to the approved signer. Select the verification key only from that previously trusted pairing. After signature verification, require the version, signer and all four manifest fields to match the pending transfer, and accept a valid replay idempotently. A key replacement requires a new trusted pairing. The receipt carries no public key or certificate.

The authenticated status route remains available when connected. Retain the protected phone copy through USB copy, import failure, unknown or changed signer, an unsigned or altered receipt, or a signed receipt for a different transfer.

## Cable-only desktop pairing

Use PowerShell 7.2 or later and select the same dedicated signing certificate that the desktop uses to sign archive receipts.

```powershell
$signingCertificate = Get-Item -LiteralPath "Cert:\CurrentUser\My\<paired signing certificate thumbprint>"
./tools/export_usb_desktop_identity.ps1 -SigningCertificate $signingCertificate -OutputDirectory C:/TalkerPairing
```

Choose an existing directory. The command verifies that the selected P-256 key can sign, writes the identity file and prints its SHA-256 fingerprint. Choose an empty destination for a new pairing file. The command preserves an existing identity file.

Copy `desktop-identity.json` from the desktop to the phone before transferring receipts. The file is a compact UTF-8 JSON object without a BOM and has exactly these fields.

| Field | Value |
| --- | --- |
| `type` | `talker.usb.identity.v1` |
| `spki_b64` | P-256 public key in DER SubjectPublicKeyInfo, standard padded Base64 without whitespace |
| `key_id` | 64 lowercase hexadecimal characters, the SHA-256 fingerprint of the decoded SPKI bytes and the same key ID used in signed receipts |

Display the full fingerprint in lowercase, in 16 groups of four hex digits separated by single spaces. The phone recomputes the fingerprint and displays it in the same format. The owner compares both displays in person and explicitly confirms before the phone trusts the key. Copying the file or importing a receipt cannot establish or replace trust. The file contains no certificate, private key, credentials or archive data.

The [synthetic public-only fixture](tests/fixtures/usb_desktop_identity.json) displays as `afab 24aa 6fa0 271c 435b 7dd6 1111 43d5 14e2 ec6c 27f2 cded 65c6 bb30 9a88 5ccd`. Use it for parse and display testing. Its private key was discarded.

## Batch folder convention

The phone freezes and retains the expected member manifests locally before offering a batch for copying. Stage a single parent directory with a UTF-8 `batch.json` and one existing two-file transfer folder named exactly after each manifest's lowercase `transfer_id`. The parent directory name is for the operator.

`batch.json` is an object with exactly `type` (`talker.usb.batch.v1`), `batch_id` (a lowercase UUIDv4) and `members` (a list of 1–1024 full, unchanged archive manifests). Each transfer ID and evidence ID appears once. Each member folder's manifest must match the corresponding index entry exactly. The index is limited to 512 KiB. Keep the same batch ID and member list across interrupted copies. Adding or removing members creates a new batch on the phone.

Copy the completed parent folder over USB. Select that folder for the desktop batch operation. The expected index and actual folders must match exactly. The desktop processes the transfers in index order. Each verified receipt is durable independently, so retrying an interrupted batch reuses its completed receipts.

```powershell
./tools/import_usb_archive_batch.ps1 -ArchiveDb data/archive.sqlite3 -Folder C:/TalkerStaging/example-batch -ReturnDirectory C:/TalkerReturn/example-batch -SigningCertificate $signingCertificate
```

Choose a new return directory under an existing local parent outside the copied batch. The command prints the batch ID, receipt count and return directory after publication. For a partial copy or signing error, fix the cause and rerun the same command. The copied source and any already verified archive records stay in place.

For a completed batch, copy the separate return directory containing one existing signed receipt envelope named `<transfer_id>.receipt.json` per member. The phone uses its own saved membership, checks the full signed manifest and paired desktop identity for every expected member, and treats a complete set as success. The batch ID and directory name are for correlation. They confer no authority to release copies. The desktop publishes the return directory only after all expected payloads are verified and their receipts signed.
