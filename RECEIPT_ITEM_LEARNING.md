# Receipt item category learning

After reviewing a receipt item, a paired client can look up a category suggestion. An ordinary correction stays in the review. Only choosing **Remember this category** sends a remember decision. **Undo** restores the suggestion that was effective before the targeted remember decision.

Both routes take authenticated JSON up to 8 KiB. Send an `item` object containing either `barcode` (GTIN-8, -12, -13 or -14 with a valid check digit) or both `merchant` and `product`. Merchant and product are short redacted labels. Their exact normalized pair is matched after Unicode NFKC, case folding and whitespace normalization. A valid barcode is matched in its submitted digit form. The client chooses which identity to submit for each reviewed item.

- `POST /v1/receipt-item-suggestions` takes `{"item": {...}}` and returns HTTP 200 with `revision` and `suggestion`. The revision is null before any decision for that item. A suggestion is null when no rule is active. Otherwise it contains `category_id`, `rule_version` (the active remember decision UUID), and `reason` (`remembered_barcode` or `remembered_merchant_product`).
- `PUT /v1/receipt-item-decisions/{decision_id}` takes a client-generated lowercase UUIDv4. Remember sends `action: "remember"`, `approved: true`, `learn: true`, `item`, `category_id` from the ledger categories, and `expected_revision` from lookup. Undo sends `action: "undo"`, `approved: true`, `item`, `expected_revision`, and `undo_decision_id` identifying the active remember rule.
- A new decision returns HTTP 201 with `decision_id`, `action`, `revision` (the new decision UUID), and the effective `suggestion`. Replaying the same normalized decision returns HTTP 200 with its original response, even after another decision.
- Reusing the UUID with different valid content returns HTTP 409 `receipt_item_decision_conflict`. A stale revision returns HTTP 409 `receipt_item_revision_conflict` with `current_revision`. Undoing a rule that is no longer active returns HTTP 409 `receipt_item_undo_unavailable`. A remember request with `learn: false` returns HTTP 400 `receipt_item_opt_in_required`. Other invalid item or decision fields return HTTP 400 `receipt_item_invalid`.

The desktop stores a hash of the normalized identity and the category and decision identifiers needed for replay and undo. Raw OCR, images and receipt text are excluded from these requests and logs. The suggestion belongs in review. Ledger entries and approved splits retain their existing values through remember and undo.

See the [synthetic chocolate example](tests/fixtures/receipt_item_learning.json) for the expected exchanges.

## Category tree support

Clients opt in through `POST /v2/receipt-item-suggestions`, `POST /v2/receipt-item-category-suggestions`, and `PUT /v2/receipt-item-decisions/{decision_id}`. The first two retain the [existing lookup requests](RECEIPT_FIRST_SEEN_CATEGORIES.md). Every non-null v2 suggestion adds `category_node_id` alongside the built-in `category_id`. The node ID is null for built-in suggestions and for remembered rules whose custom node has been archived. Clients resolve current labels through [category tree sync](RECEIPT_CATEGORY_TREE.md#owner-decisions-and-compatible-reads).

A v2 Remember may supply `category_node_id` as a lowercase UUIDv4 or null. A supplied UUID must identify an active node whose built-in fallback matches the submitted `category_id`. An unknown UUID returns HTTP 404 `receipt_item_category_not_found`. An archived node or different fallback returns HTTP 409 `receipt_item_category_archived` or `receipt_item_category_mismatch`, respectively. All other approval, identity and revision rules still apply.

Both API versions share decision IDs, revisions and saved rules. V1 reads and acknowledgements continue to expose the built-in projection. An archived node keeps its remembered rule and built-in fallback, including its precedence over first-seen evidence. Undo restores the previous rule and resolves its current node availability. A replay returns the node projection originally acknowledged by that decision, even if the tree or active rule has since changed. Renames preserve rule and node IDs. Lookup, Remember and Undo leave transaction and split data intact.
