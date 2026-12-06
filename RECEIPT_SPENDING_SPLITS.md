# Approved receipt spending splits

This contract covers one explicitly approved allocation of an existing confirmed expense. The phone reviews the receipt lines and any unresolved overlap, tax, discount, fee or rounding before the owner approves the complete allocation. The desktop receives category amounts and the receipt reference. It does not derive allocations from OCR.

## Authenticated split decision

Use the existing authenticated Talker connection. Submit a UTF-8 JSON body with `PUT /v1/receipt-split-decisions/{decision_id}`. The decision ID is a stable lowercase UUIDv4. Its body has exactly these fields.

| Field | Value |
| --- | --- |
| `approved` | Boolean true, after review of the complete split. |
| `transaction_id` | Lowercase UUIDv4 of the existing confirmed canonical expense. |
| `evidence_id` | Lowercase UUIDv4 of the canonical approved receipt already linked to that expense. |
| `currency` | The expense's unchanged original three-letter ISO currency code. |
| `allocations` | An ordered array of 2–100 approved category allocations. |

Each allocation contains exactly `category_id`, `subcategory_id` and `amount_minor`. Use an existing Talker category ID. The optional subcategory is null or the exact reviewer-selected lowercase slug, up to 64 characters, matching `[a-z0-9]+(?:_[a-z0-9]+)*`. A subcategory is scoped to its parent category. Preserve this value as approved. Each category/subcategory pair appears once. Amounts are positive integer minor units. Their sum must equal the canonical expense's original amount. Printed costs and adjustments can contribute only through the complete approved allocation.

On success return `decision_id`, `transaction_id`, `evidence_id`, `currency`, `expense_total_minor` and the approved `allocations` in their original order. A new decision returns 201. An exact replay returns 200 with the same response. JSON key order is immaterial. Array order is significant. A changed payload under the same decision ID, or a second decision for an already split transaction, returns `409 receipt_split_conflict`. This slice proposes one immutable split per expense. Replacing or revoking a split needs its own reviewed decision protocol.

| Result | Meaning |
| --- | --- |
| `400 receipt_split_invalid` | Invalid JSON, fields, ID, approval, category or amount. |
| `400 invalid_body_length` | Invalid or missing length, unsupported request framing, or a truncated body. |
| `401 unauthorized` | Existing Talker bearer authentication failed. |
| `404 receipt_split_target_missing` | The confirmed expense or its linked canonical receipt was missing. |
| `409 receipt_split_conflict` | A decision or transaction already has a conflicting split. |
| `413 receipt_split_too_large` | JSON body exceeds 32 KiB. |
| `415 expected_json` | Request did not use the JSON media type. |
| `422 receipt_split_currency_mismatch` | The input currency differs from the original expense. |
| `422 receipt_split_sum_mismatch` | Allocation sum differs from the original expense amount. |
| `503 receipt_split_unavailable` | Required ledger or receipt storage is unavailable. |

Rejected requests create no split. Authenticated `GET /v1/receipt-spending-splits/{transaction_id}` returns the stored success object or `404 receipt_split_not_found`. The split tables are keyed by decision ID, with a unique transaction ID. The server commits the decision and allocations together after validating the canonical expense and receipt link. The original expense, event, receipt link and ledger export keep their existing values.

## Category summary read model

For a category summary over confirmed expenses, select the canonical expense rows for the Cairo date range. Each selected expense contributes either its full amount in its existing category or its approved allocations. The contribution for a split expense is the allocation set. Group by original currency and approved category. Optional subcategory detail rolls up to the parent and adds no separate amount to the currency total. One expense of 4,246 EGP minor units with two allocations of 2,600 and 1,646 contributes exactly 4,246 EGP minor units to its date range.

The per-transaction lookup exposes the approved decision. The shared `expense_category_contributions` SQL view supplies category summaries with the replacement amounts and original `occurred_at` for Cairo date filtering. It projects confirmed expenses. Existing cash-flow, refund and export behavior stays on the existing routes.

The [synthetic exchange fixture](tests/fixtures/receipt_spending_splits.json) covers the original expense, the complete split, an exact replay, conflicting reuse, invalid currency and sum, and totals for split and unsplit expenses in separate currencies.

Use the [category-aware split and spending routes](CATEGORY_EXPENSE_ROLLUPS.md#sync-and-split-compatibility) when allocations need stable custom node IDs. The v1 per-expense read projects v2 allocations to built-in category and subcategory pairs and combines matching pairs in their first-occurrence order. If only one pair remains, the read returns `409 receipt_split_requires_category_tree`. The v2 spending summary still includes that expense's full contribution in its original currency.

## Rehearse receipt review and splits on Windows

The review branch combines automatic-role commit `b4916d8` from [PR #99](https://github.com/mostafaads/Talker/pull/99) and approved-split commit `2d6f7ad` from [PR #96](https://github.com/mostafaads/Talker/pull/96). Run the combined synthetic test from the checkout root.

```powershell
python -m unittest discover -s tests -p test_receipt_spending_splits.py -k combined_receipt_review -v
```

The test uses temporary databases and the loopback listener. It reviews one approved text session with automatic and manual roles, preserves distinct repeated purchases, and checks an ambiguous view and currency. It then approves a separate split against the confirmed expense, checks exact and changed replay, and verifies the two allocations still sum to the original expense once.
