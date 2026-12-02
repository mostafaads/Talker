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
