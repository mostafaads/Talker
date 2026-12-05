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

## Cross-app screenshot consent design

- The screenshot callback reports captures of Talker's own visible activities and leaves image bytes with Android. MediaProjection's public chooser allows the user to choose an app or the entire display. Its public configuration and callbacks do not give Talker the selected package to enforce an app allowlist. Keep the existing document picker as the supported path, including on the Galaxy S9 running Android 10 (API 29). [Screenshot detection](https://developer.android.com/about/versions/14/features/screenshot-detection) · [MediaProjection configuration](https://developer.android.com/reference/android/media/projection/MediaProjectionConfig) · [MediaProjection callback](https://developer.android.com/reference/android/media/projection/MediaProjection.Callback)
- A possible Android 14+ prototype would use Accessibility's window-specific screenshot API. The owner would enable Talker in Android settings, choose one synthetic app, and explicitly start a session. A visible Talker button would appear while that app's eligible window is active. Each tap would request one screenshot of that window. This changes the interaction from collecting Android's normal screenshots to tapping Talker's control. The proposed test needs owner approval and would use a disposable Android 16 emulator with synthetic images. [Accessibility window screenshot API](https://developer.android.com/reference/android/accessibilityservice/AccessibilityService#takeScreenshotOfWindow(int,java.util.concurrent.Executor,android.accessibilityservice.AccessibilityService.TakeScreenshotCallback))
- The prototype would verify the foreground window and its package before showing the button, again at the tap, and before saving the result. Switching apps, Stop, lock, permission revocation, expiry or an unverifiable window would prevent saving an in-flight result. Android's secure-window errors would leave no image. Test two ordered saves in the chosen app and zero saves for a different app, a secure window and a response that arrives after Stop. Existing private storage and explicit desktop approval apply.

## Synthetic window capture prototype

- The owner approved testing with Accessibility access on a disposable Android 16 emulator. The prototype lives in the Android debug source set, with its components disabled by default. It requires `talkerWindowCapturePrototype=true`, API 36 on the Android emulator, and dedicated application IDs. The only eligible target is the synthetic fixture app signed with the same debug key.
- Build two ignored copies of `mobile/` with `flutter build apk --debug`. Set `applicationId` to `com.talkerapp.talker.windowprototype` in the first copy and `com.talkerapp.receiptfixture` in the second. Append `talkerWindowCapturePrototype=true` to each copy's `android/gradle.properties`. Install both on the disposable emulator. Launch `com.talkerapp.talker.WindowCapturePrototypeActivity` in the first app, enable **Talker synthetic window capture** in Android Accessibility settings, and tap **Start synthetic window session**. The fixture provides a second receipt view and a protected test window.

## Synthetic capture publication boundary

- Keep the encoded PNG in memory until the selected window, screen and session pass the pre-import check. Prepare the private inbox copy on a worker. Recheck those conditions on the main thread after preparation and before publishing the image in Review.
- Discard rejected temporary imports and sweep abandoned prototype imports when the service reconnects. A stopped process leaves no ordinary receipt record for an unpublished image. Existing camera and document picker capture paths continue to use the same inbox validation.
- Keep a captured window's encoded PNG in memory until the service rechecks the session and window. Prepare the private inbox import off the main thread and recheck eligibility immediately before publishing the validated image. Clear abandoned prototype imports when the synthetic service reconnects. Camera and document-picker imports use the same inbox validation, hashing, deduplication and ordering.
