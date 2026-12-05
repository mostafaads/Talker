# Receipt item category learning

After reviewing a receipt item, a paired client can look up a category suggestion. An ordinary correction stays in the review. Only choosing **Remember this category** sends a remember decision. **Undo** restores the suggestion that was effective before the targeted remember decision.

Both routes take authenticated JSON up to 8 KiB. Send an `item` object containing either `barcode` (GTIN-8, -12, -13 or -14 with a valid check digit) or both `merchant` and `product`. Merchant and product are short redacted labels. Their exact normalized pair is matched after Unicode NFKC, case folding and whitespace normalization. A valid barcode is matched in its submitted digit form. The client chooses which identity to submit for each reviewed item.

- `POST /v1/receipt-item-suggestions` takes `{"item": {...}}` and returns HTTP 200 with `revision` and `suggestion`. The revision is null before any decision for that item. A suggestion is null when no rule is active. Otherwise it contains `category_id`, `rule_version` (the active remember decision UUID), and `reason` (`remembered_barcode` or `remembered_merchant_product`).
- `PUT /v1/receipt-item-decisions/{decision_id}` takes a client-generated lowercase UUIDv4. Remember sends `action: "remember"`, `approved: true`, `learn: true`, `item`, `category_id` from the ledger categories, and `expected_revision` from lookup. Undo sends `action: "undo"`, `approved: true`, `item`, `expected_revision`, and `undo_decision_id` identifying the active remember rule.
- A new decision returns HTTP 201 with `decision_id`, `action`, `revision` (the new decision UUID), and the effective `suggestion`. Replaying the same normalized decision returns HTTP 200 with its original response, even after another decision.
- Reusing the UUID with different valid content returns HTTP 409 `receipt_item_decision_conflict`. A stale revision returns HTTP 409 `receipt_item_revision_conflict` with `current_revision`. Undoing a rule that is no longer active returns HTTP 409 `receipt_item_undo_unavailable`. A remember request with `learn: false` returns HTTP 400 `receipt_item_opt_in_required`. Other invalid item or decision fields return HTTP 400 `receipt_item_invalid`.

The desktop stores a hash of the normalized identity and the category and decision identifiers needed for replay and undo. Raw OCR, images and receipt text are excluded from these requests and logs. The suggestion belongs in review. Ledger entries and approved splits retain their existing values through remember and undo.

See the [synthetic chocolate example](tests/fixtures/receipt_item_learning.json) for the expected exchanges.
