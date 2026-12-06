# Custom expense categories and spending rollups

Desktop contract for [issue #124](https://github.com/mostafaads/Talker/issues/124), based on receipt learning commit `22ad428`. [Issue #127](https://github.com/mostafaads/Talker/issues/127) implements assignment, review and the v3 transaction feed with schema 13. [Issue #130](https://github.com/mostafaads/Talker/issues/130) implements custom splits and the spending summary with schema 14. The [synthetic cases](tests/fixtures/category_expense_rollups.json) cover the resulting wire shapes.

## Assignment and historical identity

An expense assignment is the pair `category_id` and `category_node_id`. The built-in category is required and the node ID is a lowercase UUIDv4 or null. A non-null ID must refer to an active node in the paired ledger, with the submitted built-in fallback. A null ID selects the built-in bucket directly. A historical assignment retains its node ID after rename and archive. A rename changes the path resolved from category tree sync. An archived node appears as a historical category and remains eligible for exact Undo to its saved assignment. It is unavailable for new expense or split selections.

All new endpoints use existing bearer authentication. Each write commits the canonical state, the decision or event acknowledgement, and any required feed entry in one ledger transaction.

| Endpoint | Contract |
| --- | --- |
| `POST /v2/events` | Accept the existing owner-submitted manual cash expense event with required `category_id` and `category_node_id`. Follow existing amount, currency and UTC validation. Keep the existing `event_id` and `transaction_id` acknowledgement. Use v1 for other event types. |
| `GET /v2/transactions/{transaction_id}/category-review` | Return `transaction_id`, current assignment pair, `revision`, `undo_decision_id`, and the existing built-in advisory `suggestion` or null. Both revision fields are null before a category decision. |
| `PUT /v2/category-decisions/{decision_id}` | Use a stable lowercase UUIDv4 and require `transaction_id`, `action`, `approved: true` and `expected_revision`. Correct adds the assignment pair. Undo adds `undo_decision_id` for the active correction and restores its saved previous pair. The acknowledgement extends v1 with `previous_category_node_id` and `category_node_id`. Receipt item learning is a separate explicit decision. |
| `GET /v3/transactions?after=…&limit=…` | Retain v2 record fields and transaction kinds. Add the page's `database_id` and, for expenses, `category_node_id`, `category_revision` and `receipt_split_decision_id`, explicitly null when absent. |
| `PUT /v2/receipt-split-decisions/{decision_id}` and `GET /v2/receipt-spending-splits/{transaction_id}` | Keep the v1 approval and acknowledgement envelope. Each allocation adds a required nullable `category_node_id`. Read the immutable allocations in approved order. |
| `GET /v2/spending-summary?start=YYYY-MM-DD&end=YYYY-MM-DD` | Return one spending summary for the inclusive Cairo calendar range as described below. |

V2 correction rejects an unchanged pair with `400 invalid_category_decision`. A v2 correction within the same built-in bucket can still change or explicitly clear the custom node. A legacy correction to the same built-in bucket retains the current 400 no-change result and keeps the node. A legacy correction to a different built-in bucket clears the node. Undo through either version restores the historical pair, including an archived node. The response follows the requested version's fields.

Create returns 201. Exact replay through the original write version returns 200 with the saved response, even after a later correction, rename or archive. Compare the validated request with the saved request before inspecting current revisions or node availability. Decisions and event IDs remain shared across versions. A changed request or a write version change under an already accepted ID produces the existing route's 409 ID conflict. A client keeps the version and payload frozen for pending writes.

For category corrections, a stale revision returns `409 category_revision_conflict` with `current_revision`. An unavailable Undo returns `409 category_undo_unavailable`. Across proposed writes, a syntactically valid but missing node returns `404 category_node_not_found`. An archived node or a fallback mismatch returns `409 category_node_archived` or `409 category_node_fallback_mismatch`. Invalid fields, approval or node syntax use the originating route's existing 400 validation response. Check every allocation before committing a split.

## Sync and split compatibility

- The v3 feed has an independent cursor namespace. A valid cursor from another scope or ledger returns `409 cursor_reset_required`. Anchor each v3 cursor to an immutable feed entry identity so a restore followed by new writes cannot silently reuse an old checkpoint. On reset rebuild the scoped cache and keep local outbox entries. Upsert records by canonical transaction ID. Publish a v3 change for a committed assignment or split as well as a new expense. Taxonomy rename and archive arrive through the separate tree feed. Resolve historical paths by UUID. Show the built-in label while an uncached path is being fetched.
- A v3 probe that returns 404 means the older ledger API is available through its existing routes. Keep a pending custom choice queued until the target supports its frozen write version. Surface authentication and transient errors through the ordinary sync behavior.
- Splits preserve the current limits and receipt link requirements. Each allocation uses a distinct node or a distinct legacy category/subcategory pair. For a custom node, `subcategory_id` must be null. This leaves the legacy subcategory slug available for an allocation with a null node ID. A split belongs to the canonical expense and is immutable across route versions. The original transaction still carries its own assignment pair. Later corrections change that pair for display and Undo while the approved split supplies its spending contributions.
- A v1 read of a v2 split drops node IDs and combines allocations with identical built-in category and legacy subcategory pairs, preserving first-occurrence order. If the projection has fewer than two rows, return `409 receipt_split_requires_category_tree`. The transaction and legacy flat totals remain available. Existing v1 split records retain their original payloads.

## Spending summary

Require one valid `start` date and one valid `end` date in ascending order. Missing, repeated, unknown or invalid parameters return `400 invalid_spending_summary_query`. Select confirmed expenses by `occurred_at` converted to `Africa/Cairo`, including both endpoints of the date range. Use one consistent ledger read for transactions, splits and taxonomy. An unsplit expense contributes its full amount at its assignment pair. A split expense contributes its allocations in place of that amount. Archived nodes retain their historical contributions and participate in ancestor totals. Existing cash-flow and refund treatment remains on its current routes.

Return `start`, `end`, `time_zone` and `currencies`, where the currency map is keyed by the expense's original ISO code. An empty range returns an empty map. Each currency entry contains:

- `total_minor`, the sum of its contributions.
- `legacy_totals`, a built-in category ID map. Each contribution is counted once using its built-in fallback.
- `node_totals`, a map keyed by owner-defined node UUID. Each entry contains `direct_minor` for amounts assigned to that node and `total_minor` for those direct amounts plus descendants. The tree feed supplies names and archived state. Ancestor and child totals overlap, so the overall currency total comes from contributions before rollup.

Amounts stay in integer minor units without currency conversion. The fixture includes a contribution just before Cairo midnight, one just after it, one approved split, direct parent assignments, and three currencies.

### Android spending verification

Pair the Android spending integration with Windows commit `a69be77c47e22c561fcbb887fc846689288bd801` from [draft #131](https://github.com/mostafaads/Talker/pull/131). The preceding desktop stack supplies [first-seen suggestions](https://github.com/mostafaads/Talker/pull/115), the [tree API](https://github.com/mostafaads/Talker/pull/120), [category-aware receipt learning](https://github.com/mostafaads/Talker/pull/123), and [assignment and v3 sync](https://github.com/mostafaads/Talker/pull/129). The Android expense client is in [draft #133](https://github.com/mostafaads/Talker/pull/133). The combined verification uses Python 3.11 or newer with SQLite 3.37 or newer and the Windows IANA data from `requirements.txt`.

Run this rehearsal from the verification branch after installing the desktop dependencies. It starts authenticated servers on ephemeral loopback ports and creates disposable SQLite stores.

```powershell
python -m unittest discover -s tests -p test_custom_splits_spending.py -k combined_windows_category -v
```

Use `expected_summary` from the [shared fixture](tests/fixtures/category_expense_rollups.json) as the spending response for December 6, 2026. It includes EGP 2,800 minor units, USD 700, and EUR 500, with direct and ancestor amounts keyed by stable node IDs. The `android_spending_periods` section provides the prior Cairo day and an empty day. The combined test renames Snacks to Treats, archives Chocolate, and preserves the archived node's historical totals. The test also checks v1 split projection, exact replay of a queued cash expense, and the same summary and archive records after restore.

## Archive and recovery

Keep v1 CSV, JSON and XLSX exports on the existing flat transaction projection. Preserve the v1 portable archive signature and canonical comparison. Retiring a source with custom category data requires a verified full SQLite recovery snapshot or a future portable version that can reconstruct assignments, custom splits, taxonomy and replay history.

Schema 13 adds null custom assignment IDs to existing transactions and decision history. Schema 14 adds null custom allocation IDs and marks existing splits as v1 for exact replay. A full SQLite snapshot retains the tree, archived nodes, assignments, allocations, replay data and v3 feed anchors. Before publishing a restore, verification checks category references, ancestor closure, inherited fallback, allocation counts and order, and the split currency and total. Use a pre-upgrade recovery snapshot for rollback to an older binary.
