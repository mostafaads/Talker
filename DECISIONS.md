# Implementation decisions

## 2026-11-30 · Android spending ledger

- Persist the Android ledger and outbox together. Bring pending version-1 entries forward without rebuilding their original event payloads, and keep phone-created rows after acknowledgements.
- Group expenses by calendar date in Africa/Cairo using packaged IANA time zone data. The first implementation uses Monday-start weeks and shows the exact range. Keep confirmed, queued and blocked EGP separate and preserve original currencies in history.
- Read authenticated desktop pages using an endpoint-scoped cursor. Commit rows and the cursor together. When the desktop signals a stale cursor, replace that endpoint's imported rows after receiving the first replacement page and retain phone-created records and unsent events.
- Use the desktop ledger endpoint as a capability check for category-aware ingestion. Older desktops can still ack uncategorized events while categorized entries stay queued.

## 2026-11-30

- Start with manual cash in EGP. It exercises a real capture, outbox retry and desktop ledger write without requesting sensitive Android permissions or Gmail access.
- Use Android's Kotlin `SQLiteOpenHelper` through a Flutter method channel. The local queue uses Android's application-private database, excludes the database from system backup and device transfer, and serializes channel database operations on a worker. Android storage encryption depends on the test device.
- Store cash as integer piastres, a UTC capture instant and the explicit `Africa/Cairo` ledger time zone. Dashboard last-sync time follows the device clock. Foreign-currency ingestion and conversion are later work.
- Use Python's standard library with SQLite WAL, full synchronous commits, schema versioning and a transaction covering both source event and transaction inserts. The mobile capture UUID remains stable. The desktop generates and returns a separate canonical transaction UUID.
- Run a foreground sync poll with persisted per-event backoff for transient ingestion failures. On health check failure, leave the queue untouched and try again on the next foreground poll. Show permanent API rejections as blocked so later events can proceed. Blocked records stay in SQLite for a future review workflow.
- Keep connection details in memory for this prototype. Accept HTTPS with system certificate validation for non-loopback connections and allow debug cleartext only at IPv4 loopback for ADB reverse. Use environment-supplied bearer auth and avoid printing headers or event payloads in server logs. Persistent device credentials and encrypted exports are later work.
- Track source, coordination documents and synthetic fixtures in Git. Keep the supplied handoff in the local workspace. Use a private GitHub repository and short-lived branches for coordination between the two machines.

## 2026-12-01 · Receipt approval sync

- Store the approved receipt envelope and optional link decision together, scoped to the configured desktop origin. Freeze the payload and stable decision ID before any network request. Record the candidate acknowledgement before dispatching the link.
- Send only the approved review fields and evidence metadata. OCR text and images remain outside this exchange. Receipt backup is a separate action.

## 2026-12-02 · Android bank source approval and reconciliation

- Keep source approval on the desktop. Android stores a pending enrollment ID before the first request and refreshes its state with the same ID. Opaque bindings are returned after approval and cleared from cached enrollment state when revoked.
- Keep synthetic alert and reconciliation rows scoped to the desktop origin in the existing private review store. Freeze the decision ID, target and UTC instant before sending. A transfer's outgoing row owns the decision and reserves its paired incoming alert until the review is resolved.
- Use the shared synthetic date and timestamp in the debug flow. Reversals project as refunds and paired internal transfers remain separate from income and spending. Canonical results arrive through the existing desktop feed.

## 2026-12-02 · Manual income synchronization

- Store pending income and source labels in a versioned private cash-flow database, scoped to the selected desktop origin. Stage a new source and its first income entry together. Keep the event ID and amount intact when a request is retried.
- Show pending income separately from the confirmed statement. Remove the queued row only when its canonical income arrives through the v2 feed. The v1 expense feed stays expense-only.

## 2026-12-02 · Remember the selected desktop

- Save only a valid desktop origin after Sync now and restore it at startup. Exclude these preferences from Android backup and device transfer. Keep the bearer token in memory.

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

## 2026-12-02 · Combined recovery verification

- Verify both recovery directions over the same loopback HTTPS smoke. Keep the pre-upgrade rollback snapshot and the post-upgrade snapshot in separate directories so each test can check its own schema and expected records.

## 2026-12-02 · Offline USB archive import

- Keep each payload and its path-free manifest in a two-file transfer folder. The local import uses bounded reads and commits the verified payload and its canonical receipt in one archive transaction. A failed copy leaves any prior wireless checkpoint available.
- Use the authenticated status route when connected. For offline confirmation, sign the canonical receipt with a dedicated P-256 desktop key only after rechecking the stored payload. Phone cleanup requires the paired key and a match to the pending manifest.
- Freeze batch membership in the phone's local index and use a copy of it to enumerate the expected desktop imports. Commit each archive transfer independently for restart recovery. Publish the signed receipt directory as one unit after all expected members are verified and signed.
- Export the desktop identity as a dedicated public-only file. Use the same P-256 key validation and SPKI hash for both identity export and receipt signing. Require the owner to compare and confirm the full fingerprint on the phone before it stores the key as trusted.
- Keep ledger bundles minimal and verify each proposed record against the canonical ledger and complete evidence links. Use the existing archive for durable storage and byte-identical restore, while the phone retains its ledger index and protected copy.
- Sign ledger acknowledgements with the paired desktop identity and a ledger-specific type and signature domain. Bind the frozen bundle ID, transaction membership and exact durable manifest. Recheck the archived bytes and current canonical records before signing.
- Recover a ledger bundle and its archived receipt files into a staged directory using read-only stores. Derive output names from verified evidence IDs. Preserve bank-only evidence as references and publish the complete folder together.
- Store wireless ledger transfers separately from photo transfers. Confirm ledger bytes and canonical records while finalizing the archive transaction, then publish the durable receipt on the authenticated ledger route.
- Use the same read-only canonical projection for candidate lookup and final bundle verification. A bounded authenticated selection returns all requested records and their complete evidence links, or an error.
- Report archive status from persisted checkpoints in registration order. Keep the receipt and ledger stores independent and show an unavailable state without opening either store for writes.
- Use format 2 when a snapshot includes the separate wireless ledger archive. Continue accepting three-database format 1. Verify the additional archive's chunk checkpoints and completed payload hashes before publishing.
- Run the archive HTTPS rehearsal with a disposable loopback certificate provided directly to the smoke client's trust context. Reuse the existing Windows certificate wrapper and exercise the same archive flow as the plain loopback rehearsal.
- Keep line-item suggestions in explicit local review. Preserve the printed receipt total and printed line amounts, flag disagreements with quantity and unit-price math, and expose any reconciliation difference without allocating it to a category.
- Assemble approved receipt segments by stable ordinal and corroborated row position. Preserve distinct purchases and segment provenance. Use same-currency reconciliation explanations for review without editing the draft or ledger.
- Keep authenticated receipt analysis stateless and require an explicitly approved, redacted text session. Apply a separate wire size limit and return the existing review draft without persisting request data.
- Treat automatic receipt view suggestions as advisory. Assemble with the submitted roles and position evidence. Keep manual overrides authoritative and leave ambiguity visible instead of using shape or capture order to choose a role.
- Store an explicitly approved receipt split as its own immutable decision. Use one category contribution source per confirmed expense so its allocations replace the expense only in category summaries.
- Match reviewed receipt items by validated GTIN or exact normalized merchant and product. Store a hash of the identity with append-only category decisions. Remember and Undo advance the item revision and affect later review suggestions. Ledger categories and approved splits keep their existing values.
- Send the original HTTP error for an early rejected PUT, then discard any small, unambiguous unread body before closing. Bound the discarded size and time so the handler can close even if the client omits or stalls the body.
