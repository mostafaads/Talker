# Ledger export v1

Use bearer-authenticated `GET /v1/ledger/export?format=json&start=2026-11-30&end=2026-11-30`. Supported formats are `json`, `csv` and `xlsx`. Both bounds are required, inclusive local dates in Africa/Cairo. The order is UTC occurrence time followed by transaction ID. Responses are attachments, use `Cache-Control: no-store`, and are generated on demand. The Android owner explicitly chooses the range and format.

| Field | Meaning |
| --- | --- |
| transaction_id, event_id | Stable ledger and originating event UUIDs |
| occurred_at, cairo_date | Original UTC time and its Africa/Cairo calendar date |
| kind, label, category_id | Transaction kind, display label and current expense category when present |
| amount_minor, currency | Positive original amount in integer minor units and original currency |
| income_minor, spending_minor | Contributions in original minor units. Income contributes only to income. An expense increases spending and a linked refund decreases it. A transfer contributes zero to both. |
| income_source_id, refund_of_transaction_id, transfer_id | Stable relationship IDs when applicable. A linked expense can precede the export range. |
| evidence_ids | Distinct canonical confirmed evidence IDs in ascending order. Empty when there are no known links. |

Sum the contribution columns separately for each currency. An expense that has two confirmed pieces of evidence still has one ledger row. No image, original event payload, receipt path or account reference is included.

JSON includes `schema_version` (1), `time_zone` (Africa/Cairo), `start_date`, `end_date` and `records`. Optional scalar fields are null and evidence IDs are arrays. CSV uses UTF-8 with a BOM and the table's column order, with days in ISO form, blank optional values and a JSON array in the `evidence_ids` cell. Text that a spreadsheet could treat as a formula is prefixed by an apostrophe in CSV. JSON retains the original text.

The XLSX `Ledger` sheet uses the same columns through transfer ID, with dates and stable identifiers represented as ISO text and integer monetary cells. The `Evidence` sheet contains a transaction ID and evidence ID on each row. This avoids duplicating ledger amounts and lets each evidence ID remain a separate cell. Labels and identifiers are literal text cells with no formulas or hyperlinks.

An empty range returns an empty JSON array or spreadsheet headers. Invalid format, dates or query fields return `400 invalid_export_query`. A result exceeding 10,000 transactions or 50,000 distinct links returns `413 export_too_large`. A client can request a narrower range. Downloads require the same bearer authentication and TLS policy as the ledger.

[Sample JSON output](tests/fixtures/ledger_export.json) uses synthetic data for every kind and includes a canonical evidence link. Generate CSV and XLSX examples from the same fixture in a local export directory.

## Desktop setup and verification

Install the export packages with `python -m pip install -r requirements.txt`. The server loads the XLSX writer only for XLSX downloads. On Windows the timezone package supplies the IANA rules for Cairo.

All three formats include evidence IDs stored in the ledger, including confirmed bank alerts, bank reconciliation evidence, and canonical receipt IDs from confirmed cross-currency links. Launch with `--receipt-db` to also include receipt links stored only in the receipt database. With that database omitted, those sidecar-only links are absent from the export.

An exported receipt ID identifies the evidence associated with a transaction. Looking up the stored receipt metadata and hash requires the matching receipt database. Recovering the original receipt bytes requires a separately transferred and verified archive copy. See the [receipt evidence contract](RECEIPT_CONTRACT.md) and the [recovery runbook](RECOVERY_SNAPSHOT.md).

Run `python -m unittest discover -s tests -v` after installing the dependencies. Export tests read all formats from the actual loopback route with synthetic records and linked receipts. All local export files are ignored by Git.
