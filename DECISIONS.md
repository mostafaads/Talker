# Implementation decisions

## 2026-11-30

- Start with manual cash in EGP. It exercises a real capture, outbox retry and desktop ledger write without requesting sensitive Android permissions or Gmail access.
- Use Android's Kotlin `SQLiteOpenHelper` through a Flutter method channel. The local queue uses Android's application-private database, excludes the database from system backup and device transfer, and serializes channel database operations on a worker. Android storage encryption depends on the test device.
- Store cash as integer piastres, a UTC capture instant and the explicit `Africa/Cairo` ledger time zone. Dashboard last-sync time follows the device clock. Foreign-currency ingestion and conversion are later work.
- Use Python's standard library with SQLite WAL, full synchronous commits, schema versioning and a transaction covering both source event and transaction inserts. The mobile capture UUID remains stable. The desktop generates and returns a separate canonical transaction UUID.
- Run a foreground sync poll with persisted per-event backoff for transient ingestion failures. On health check failure, leave the queue untouched and try again on the next foreground poll. Show permanent API rejections as blocked so later events can proceed. Blocked records stay in SQLite for a future review workflow.
- Keep connection details in memory for this prototype. Accept HTTPS with system certificate validation for non-loopback connections and allow debug cleartext only at IPv4 loopback for ADB reverse. Use environment-supplied bearer auth and avoid printing headers or event payloads in server logs. Persistent device credentials and encrypted exports are later work.
- Track source, coordination documents and synthetic fixtures in Git. Keep the supplied handoff in the local workspace. Use a private GitHub repository and short-lived branches for coordination between the two machines.

## 2026-11-30 · Desktop ledger contract

- Preserve the original manual cash event and acknowledgement. Treat an absent category and an explicit `uncategorized` as equivalent for replay. A changed category on the same event is a conflict. Category corrections will need a separate revision and incremental-read contract.
- Page by an append-only SQLite sequence generated in the same commit as each transaction. This keeps backdated arrivals visible and avoids relying on timestamps or SQLite's implicit row IDs for checkpoints.
- Bind each opaque cursor to the local database identity and its last transaction. A replaced database or a restored copy without the checkpoint returns `cursor_reset_required` so the phone can refresh its downloaded ledger while keeping unsent events.

## 2026-12-01 · Cash-flow feed

- Use the existing transaction feed's durable sequence for both projections with independently versioned checkpoints. A schema upgrade preserves the ledger identity, transaction IDs, existing feed positions and source-event payloads. Income, refunds and transfers appear only in v2.
- Run relation validation after replay detection and inside the transaction that commits a new event. This keeps partial-refund limits atomic and lets the client retry pending dependencies with the original UUID.

## 2026-12-01 · Category review

- Use the last decision ID as the expense's optimistic revision. Keep the original event immutable and record undo as another decision. Validate revisions and any selected suggestion inside the same transaction that changes the expense projection and appends a feed position.
- Preserve historical feed positions as cursor anchors. When a transaction changed more than once during a gap, serve its current state at its latest position. Both feed versions keep their existing wire shape.
- Derive the initial exact-merchant suggestion from the newest effective correction that explicitly opted into learning. Undo can remove that version or restore the earlier correction. Applying a suggestion requires a separate explicit correction.

## 2026-12-01 · Ledger exports

- Project a single confirmed ledger row per transaction with signed spending contributions and a separate canonical evidence mapping. Resolve dates using Cairo's timezone rules and retain original currency and stable transaction relationships.
- Quote spreadsheet-sensitive CSV text and write XLSX labels as literal cells. Keep signed amounts numeric and keep raw text in JSON. Read receipt links from the existing configured store and generate the download in memory under per-request row and link limits.

## 2026-12-01 · Synthetic bank review

- The desktop binds the minimized payload to a locally permitted source, account alias and channel. It stores no message or reference field. The Android adapter still verifies its own capture allowlist. Revocation gates candidate access without erasing prior confirmed evidence.
- Review is append-only. A confirmed purchase link extends the canonical expense's evidence mapping without rewriting ledger values or advancing transaction checkpoints. Other candidate kinds await their reconciliation links.

## 2026-12-01 · Bank reconciliation

- Require a prior same-account purchase-evidence link before confirming a refund or full reversal. Treat a reversal as the existing v2 refund projection and retain the explicit reversal decision for traceability.
- Require two currently allowed accounts with opposite transfer legs and equal original amounts and currencies. Reuse the existing v2 transfer projection. Commit the canonical event, evidence mappings and reconciliation decision together.

## 2026-12-01 · Synthetic source enrollment

- Keep activation and revocation in an explicit local owner command. The Android bearer can request and read enrollment, and the server allocates opaque binding IDs after approval.
- Read active bindings inside each bank review or reconciliation transaction. Keep the audit append-only and preserve previously confirmed evidence when the source is revoked.
