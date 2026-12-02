# Offline USB archive handoff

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

Confirm delivery from the authenticated status route before making any phone cleanup decision. A receipt JSON copied back over USB is informational until the phone can authenticate it. The phone retains its protected source through USB copy, import failure and unauthenticated receipt delivery.

The [synthetic fixture](tests/fixtures/usb_archive.json) shows the exact manifest and a UTF-8 representation of the payload. Write `payload_utf8` as UTF-8 bytes without adding a newline or BOM to produce `payload.bin`. The fixture wrapper is for tests. Write only its `manifest` object into `manifest.json`.
