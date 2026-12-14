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

## 2026-12-02 · Cable-only archive confirmation

- Freeze USB batch membership on the phone. The copied folder and returned receipts cannot add, remove or replace a member of that batch.
- Verify each returned signature with the previously paired desktop public key and match the transfer ID, evidence ID, byte count and SHA-256 digest. Keep the phone's protected copies until all planned members pass. A missing or invalid receipt keeps the batch protected.

## 2026-12-03 · Protected ledger bundle staging

- Select rows from a complete, confirmed cash-flow index and apply the three-month cutoff using Cairo dates. Match the canonical desktop response to those selected local IDs and values. A partial or changed response leaves staging untouched.
- Keep one frozen ledger bundle per desktop origin in Android private storage. Check the exact payload and manifest before copying them to a local USB folder. Copy the manifest last and leave the protected bundle and ledger records in place.

## 2026-12-03 · Ledger USB confirmation

- Pin the explicitly approved desktop identity to the frozen ledger bundle. Verify the ledger signature domain, every member ID, exact manifest and UTC verification time before saving the returned file in Android private storage.
- Reverify the stored confirmation when Archive settings opens. Keep both protected bundle files and the ledger index through verification.

## Private receipt capture sessions

- Store session photos in the private receipt inbox under a stable session UUID and ordered filenames. Receipt IDs and SHA-256 deduplication continue to identify individual committed evidence. Keep the legacy receipt index readable and recover saved session files if Android stops before indexing.
- Start the two-minute camera inactivity timer after the first successful new save. Reset it on subsequent new saves. Preserve previously saved images when the user stops. A deliberate camera request that returns after expiry can still be retried as an individual photo.

## Review edits for grouped receipt photos

- Store wide or close labels, exclusion and logical group IDs together in an atomic private file beside the originals. A split gives the selected and subsequent photos in that group a new receipt ID while preserving their evidence IDs and source order.
- Leave excluded photos visible with an Include again action. Keep originals and the ledger intact through edits. Close an active capture session when the owner edits its saved views.

## Two-button home-screen widget

- Give Talker and Camera separate tap targets in one row. The camera target uses the existing private capture flow directly and the in-app camera remains available. Use a non-exported entry activity for the camera shortcut.
- Make desktop wide and close suggestions advisory. Respect optional manual labels and show uncertain assignments in receipt review.

## Approved receipt session text

- The home-screen widget has two targets. The Apps screen keeps the existing single Talker icon and standard launch behavior.
- Recognize the included images locally and show editable redacted text before approval. If typing introduces sensitive text caught by the filter, show the changed version and require another approval. Keep image bytes on the phone.
- Use the existing authenticated analysis route. Read the returned item suggestions, original currency, differences and uncertain roles as a draft. Preserve the current screen's edits on connection failure. A durable retry queue is a separate task.

## Restart-safe receipt analysis

- Save the explicitly approved, validated redacted text atomically before sending. Scope it to the desktop origin and receipt session. Restore it only when the source and ordered photo IDs and views still match. Keep the record in Android's private no-backup directory and omit images and the sync token.
- Reopening the matching receipt restores the editable preview for explicit resend. A validated draft clears the matching saved payload. Network failures keep it available.

## Continuous receipt camera preview

- Open one foreground CameraX preview from both Review and the Camera widget. A shutter tap stages one JPEG using the private receipt inbox. Use the existing ordered session storage and duplicate checks so both entry points produce the same review flow.
- Start or extend the two-minute window only when a new photo is saved. Stop ends the session, and Back returns to Review with any active session and its remaining time. A completed photo awaiting import stays private and uses the existing retry action. A partially written capture never enters Review.
- Ask for Android camera access when the camera opens. A declined request returns to Review so the owner can still choose an existing image.

## Opt-in screenshot sessions

- Start the session and show its status in Review before selecting the first screenshot. Each Add screenshot action opens the Android document picker for one local image, so shot order follows the owner's selections across Android versions. The two-minute inactivity timer starts after the first new save and extends only after another new save.
- Use the private receipt session and review models. Store a source marker in the session folder so interrupted indexing recovers screenshots with the correct source. Explicit Stop, expiry, and switching to the camera end the active screenshot session.
- This slice uses files explicitly selected in Android. Automatic capture from allowlisted apps requires a separate consent flow. Android's screenshot callback applies to the visible activity and provides no image. MediaProjection requires system consent per session. [Screenshot detection](https://developer.android.com/about/versions/14/features/screenshot-detection) · [MediaProjection](https://developer.android.com/media/grow/media-projection)

## Receipt draft corrections and optional learning

- Apply ordinary category corrections per row in the active review draft. An edit stays in memory until the draft closes. Remember is a separate explicit action using a valid barcode or an approved merchant and product. Read the active rule and its revision before creating or undoing it.
- Keep the exact approved decision and its ID available for manual retry while its editor is open if an acknowledgement is lost. Load the current rule after a conflict and require a fresh explicit decision. Reopening the editor loads the desktop's current rule. Undo changes future advice and preserves the current draft correction. Category decisions leave receipt and ledger records untouched.

## Managing custom categories on Android

- Open category management from the paired desktop controls in Sync. Read the tree into screen state, with a full reload after a mutation or a desktop cursor reset. Display archived labels and paths for reference. Require an explicit root fallback selection, and let descendants inherit it on the desktop. Applying custom categories to receipt drafts uses the separate v2 receipt integration.

## Custom receipt suggestions and learning versions

- Use stable node IDs for draft choices and resolve paths using the paired desktop tree. Keep the built-in fallback with each choice. For reads only, negotiate v1 after a missing v2 route. Use the revision lookup's version for the approved write and every retry. A v1 desktop can still remember built-in choices. Readable but archived nodes are excluded from new selections.

## Android custom expense sync

- Cache category paths by paired desktop origin for offline entry. Freeze the custom node and built-in fallback in the queued v2 payload and bind the row to its original origin. A legacy desktop only receives eligible v1 expenses. Rebuild the remote part of the Android expense cache when switching transaction-feed versions or when the desktop resets the cursor. Preserve phone-authored rows and the outbox.
- Use v2 for custom category corrections, clearing a custom category within its existing built-in bucket, and Undo. Keep the v1 merchant-learning action available for supported built-in changes. Store the selected route version alongside the exact pending decision. Spending breakdowns continue to use their existing flat reads until the custom spending endpoint is integrated.

## Spending by period and currency

- Fetch confirmed totals for the selected inclusive Cairo date range. Use one desktop total per original currency. Approved allocations and parent rollups are already included in the response. Show custom paths as a breakdown of those totals. Keep local queued and blocked expenses separate.
- Keep the last verified summary for an exact range and connection while Talker remains open. Label it when the desktop is unavailable. When that summary is missing, show phone totals and indicate that approved receipt splits may be missing. Never combine the cached and desktop confirmed figures.

## One expense from a foreign receipt and a local card debit

- A matched USD 10 Gmail receipt and EGP 500 posted card debit are two sources for one purchase. Spending uses the verified EGP 500 debit once. Retain both evidence links, both currency and amount pairs, and the observed rate of EGP 50 per USD with the transaction timestamp and Cairo date. Keep a different bank posting date when available.
- Store the observed rate for each transaction. Multiple charges on the same day can yield different rates. An effective rate reflects the actual charge and may include fees. Record a separately identified fee when the bank provides it. Exact ingestion replay, pending versus posted status, refunds, and receipt/SMS arrival order must preserve one purchase identity. Ambiguous or repeated subscriptions go to Review. Unmatched evidence cannot establish a rate. [Desktop contract task](https://github.com/mostafaads/Talker/issues/137)
- Open **Receipt and exchange rate** from a confirmed transaction. Validate the service's exact ratio against its original amounts and exponents before formatting. Show the receipt and posted charge together with the Cairo transaction date and bank posting date. Require distinguishable receipt details and explicit selection before approval. Save the approved IDs, revision, and decision ID on the phone before sending, and replay the same request after an uncertain response. Approval links evidence to the existing expense. [Desktop implementation](https://github.com/mostafaads/Talker/pull/142) · [Candidate details](https://github.com/mostafaads/Talker/issues/143)

## Final card posting review

- The initial Android posting flow uses only the synthetic fixture in a debug build on loopback. An authorization cannot confirm a debit. A final posting attaches to one existing confirmed expense after explicit review. Save its decision separately from category and receipt approvals so retry uses the same request. Live bank capture and creation of a new expense are separate work.

## Android receipt split approval

- Start a split from a synced receipt linked to a confirmed expense. Use the expense's currency and exact amount. Android's first editor uses the built-in categories supported by the v1 split contract. Require explicit approval only when the allocations balance. A missing split route shows an unavailable message.
- After the owner approves the allocation, replay the identical approved receipt candidate to obtain its canonical evidence ID. This supports receipts saved before the editor and receipts with an existing canonical alias. Stage the split decision and complete request separately from other approvals before sending. Reopen through the authenticated split lookup, which also resolves a saved decision when its acknowledgement was lost.
- Use the existing v2 split lookup when available and retain the original write version with a pending decision. The editor offers active custom nodes only after a fresh category tree load. Reopen saved allocations by stable node ID, including archived paths. Fall back to the built-in v1 editor if the v2 route is absent. An unavailable tree leaves built-in choices available and permits cached labels for display only.

## Scheduled ledger archive eligibility

- Require explicit automatic-transfer opt-in and a configured Cairo window. The start minute is inclusive and the end is exclusive, including across midnight. Wi-Fi is allowed within that window, while mobile data requires its own opt-in.
- Select an existing verified staging snapshot for the same desktop. Recheck every member against the complete confirmed statement, the Cairo cutoff, and the persisted category correction queue. A blocked member defers the whole bundle. Carry the original membership and manifest into any later #70 retry.
- Before each network request, recheck the active origin and archive policy. If policy changes, let the desktop's last committed checkpoint govern the next eligible attempt with that same manifest. Report completion only after the client validates the durable receipt and policy still allows reporting it. A later eligible registration can recover a receipt that arrived after policy changed.
- Store consent separately for each desktop origin. Serialize storage commands with desktop switching. Match a wireless receipt against all four frozen manifest fields and keep it in a separate atomic file beside the private bundle. An invalid or mismatching receipt leaves the bundle available for retry.
- Show scheduled ledger consent beside the archive window and network settings, with the receiving desktop’s address. Reload consent for each selected desktop. Turning the switch off only updates that desktop’s consent flag.

## Advisory purchase review

- Open spending hints from Review and read the selected confirmed purchase from its current desktop. Resolve linked purchase labels, original amounts and Cairo times from that desktop’s local ledger. Use the desktop’s reason and cohort as supplied. An empty response shows no hints, while an unavailable read stays within the optional hints screen.
