# Receipt-candidate contract

This is the shared evidence contract for the desktop pipeline and Android capture. Use the same candidate for a Talker camera capture, an eligible Camera app photo, a screenshot, or explicit Android Share. See the [synthetic OCR fixtures](tests/fixtures/receipt_candidates.json) for complete examples.

## Envelope and evidence identity

| Field | Contract |
| --- | --- |
| `schema_version` | Integer `1`. |
| `evidence_id` | Lowercase UUIDv4 issued when the image is first staged. Persist it across app restarts, reviews and retries. |
| `sha256` | Lowercase 64-character SHA-256 of the original staged image bytes. Hash the bytes before any crop, rotation or OCR preprocessing. |
| `source` | `camera_photo`, `screenshot`, or `manual_share`. This records how the image entered Talker. |
| `captured_at` | Original capture instant in UTC, or null if it cannot be established. Never use the import time as a substitute. |
| `staged_at` | UTC instant when Talker staged the evidence. |
| `assessment` | `likely_receipt` or `needs_review`, with integer `confidence` from 0 to 100 or null. `quality_flags` is a list containing zero or more of `blurred` and `rotated`. |
| `extraction` | The suggested fields below. The image remains in the private inbox until review. |

An identical byte hash within the owner's evidence store reuses the existing evidence ID. An evidence ID received with different bytes is a conflict. Different photos or screenshots are distinct evidence even if they show the same purchase. Confirmed links can attach both evidence IDs to one existing transaction. Record that decision separately, with its own ID. Matching suggestions never create a second expense, and matching amounts alone never authorize a link.

PR #8's local inbox already stores a UUID, byte hash and received time for Share. Map that ID and hash directly. Its received time is a staging time. Populate `captured_at` only when the original capture metadata supports it.

## Suggested fields

Include `merchant`, `receipt_date` (ISO calendar date), `currency` (three-letter uppercase code), `total_minor`, `tax_minor`, `discount_minor`, `fees_minor`, `line_items` and `payment_hint`. Each field may be null. Null means unknown. Zero means the amount is shown as zero, and an empty line-item list means the image shows no items. Do not infer a currency or substitute the capture date for the receipt date. If currency is unknown, keep minor-unit money fields null.

Use integer minor units in the stated currency. Store a discount as a nonnegative amount to subtract. For a line item, include `description`, `quantity` as a decimal string such as `"1"` or null, and `amount_minor` or null. The payment hint is null or an object with `method` (`cash`, `card`, `bank_transfer`, `mobile_wallet`, or `other`) and optional `last_four` digits. Strip full card and account numbers, authorization codes, paths and private OCR text from the contract. Confidence describes the receipt assessment. It is neither match confidence nor approval.

## Review and privacy

- Keep likely and uncertain candidates in local review. A blurry photo may need review even when its merchant is legible. Rotate a working copy for OCR and retain the hash of the original.
- Ordinary photos and screenshots stay where they were taken. Automatic intake creates no candidate and no notification for them. Manual Share is explicit and uncertain items can be reviewed locally.
- Approving a screenshot can queue a Gallery move after destination verification and system consent. A camera-photo original stays in the Camera app's Gallery when an evidence copy is approved. This contract does not issue filesystem operations.
- Keep raw images and provider templates local. Sync only approved, minimized metadata and decisions through authenticated encrypted transport. A future verified media-transfer contract handles explicitly approved image bytes.

The fixture suite checks envelope fields, missing values, image quality, local discard behavior, exact-image replay and distinct evidence links. Its OCR strings and digest values are synthetic. It does not run OCR or access the Gallery.
## Desktop integration and link decisions

The desktop extraction path accepts a normalized OCR transcript in memory. Its first supported formats are explicitly labeled EGP and USD totals, dates, line items and payment hints. It keeps conflicting or unreadable values unknown. Phone-side triage remains responsible for keeping ordinary images out of the inbox. The desktop stores the evidence ID and hash, rather than the transcript or image. A future media transfer must separately verify the original bytes against the claimed hash.

Matching uses the confirmed expense's merchant, Cairo calendar date, currency and total. The ledger caller supplies the local date. Missing information produces no proposal. Multiple eligible rows are returned for review. A proposal never changes the ledger.

Send one confirmed decision per evidence item, with `decision_id` (stable UUIDv4), `evidence_id`, `transaction_id`, `action` equal to `link_existing`, and `decided_at` in UTC. The desktop must verify the referenced expense and owner approval before calling its link store. The store resolves aliases to the canonical evidence ID, persists the append-only decision and accepts an exact retry without writing it twice. Reusing a decision ID for a different link conflicts. The ledger transaction is unchanged. Android can use this payload after joint review.

## Authenticated HTTP exchanges

Enable the receipt sidecar with `python -m desktop.server --receipt-db data/receipts.sqlite3`. The listener stays on IPv4 loopback by default and uses the existing bearer token. Non-loopback binds require TLS. The receipt routes are available only when the sidecar is configured.

- `POST /v1/receipt-candidates` takes JSON with `approved: true` and the minimized `candidate` envelope. Return the canonical `evidence_id`, with 201 for a first approval and 200 for an exact replay or second alias of the same bytes. The server rejects raw OCR and unapproved candidates.
- `POST /v1/receipt-decisions` takes the link payload above. The server checks that the evidence was approved and the target is an existing confirmed expense before a new link. It returns `decision_id` and `transaction_id`, with 201 for a committed decision and 200 for an exact replay.
- A changed submission or decision under the same ID returns 409 `receipt_conflict`. A missing approved evidence item or confirmed expense returns 404 `receipt_target_missing`. Retain the pending decision and retry with the same ID after its dependency arrives. Invalid payloads return 400, and transient storage errors return 503.

See the [receipt HTTP fixture](tests/fixtures/receipt_http.json) for complete requests, responses and a server restart.

## Planned receipt screening and line-item review

- **Android screening.** Treat a screenshot or photo as an image source. Look for several local cues, such as merchant text, currency or total labels and repeated price rows. Keep ordinary images in place. Let the owner review uncertain images, share one explicitly, or mark one as a receipt or ordinary image. Keep the original private during screening.
- **Desktop analysis.** After the owner approves an analysis request, send only the necessary, redacted text through the authenticated Talker connection. Queue the request on the phone during an outage. Deeper OCR on an image needs a separate explicit action and transfer contract. The existing candidate endpoint continues to accept minimized approved metadata.
- **Item review.** Suggest amounts, quantities and categories or subcategories per item. Tissues may belong to household supplies while chocolate belongs to snacks. Reconcile the proposed splits with the receipt total, label unresolved amounts, and apply only an explicit approval. Keep the original expense total.
- **Learning.** Keep receipt-screening feedback local. Keep merchant and item category corrections as reviewable, reversible suggestions. A remembered correction can suggest a category for a later receipt.

The [desktop line-item first phase](https://github.com/mostafaads/Talker/issues/84) uses synthetic OCR text. Android screening, text transfer and split review will use its published interface.
