# Canonical ledger archive candidates

Use the existing authenticated Talker connection. The phone selects confirmed older transactions from its local index, then calls `POST /v1/ledger-archive/candidates` with bearer authorization and a UTF-8 `application/json` body. The endpoint needs the canonical receipt database configured with `--receipt-db`.

Send an object containing exactly `transaction_ids`, a list of 1–128 distinct lowercase UUIDv4 transaction IDs. Request order is arbitrary. The request body limit is 8 KiB. Keep IDs in the body.

Success is HTTP 200 with one field, `records`. It contains exactly one [ledger bundle record](LEDGER_ARCHIVE.md) for each requested ID sorted by `transaction_id`. Each record has `transaction_id`, `event_id`, `kind`, `amount_minor`, `currency`, `cairo_date`, and `evidence_ids`. The evidence list is the sorted, duplicate-free union of the current canonical receipt and bank links, or an empty list for a record with no links. Labels, raw evidence, account details and credentials are excluded.

| Result | Meaning |
| --- | --- |
| `400 archive_candidates_invalid` | Invalid JSON, UUID, duplicate ID, empty selection or unexpected request fields. |
| `400 invalid_body_length` or `415 expected_json` | Invalid HTTP body length or media type. |
| `401 unauthorized` | Existing Talker authentication failed. |
| `404 archive_candidates_missing` | One or more IDs have no confirmed canonical record. |
| `413 archive_candidates_too_large` | Too many IDs or the complete evidence response exceeds the shared link limit. |
| `503 archive_candidates_unavailable` | A canonical store or required time-zone data is unavailable. |

Errors return no partial records. A successful response is a projection of the current canonical records. Freeze the chosen rows and membership on the phone when staging a bundle. The desktop checks those records again when the bundle is finalized. Age, eligibility, scheduling and cleanup remain phone policy.

The [synthetic fixture](tests/fixtures/ledger_archive_candidates.json) requests an expense with receipt and bank links and an income row without evidence. It sends the IDs in reverse order to demonstrate the stable response order.
