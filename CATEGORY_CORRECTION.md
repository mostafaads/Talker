# Category corrections and suggestions

These authenticated routes extend the desktop ledger from PR #7. Keep original events immutable. Use the same category identifiers as manual cash and a lowercase UUIDv4 for every decision and transaction ID.

## Read before reviewing

`GET /v1/transactions/{transaction_id}/category-review` returns `transaction_id`, `category_id`, `revision`, `undo_decision_id` and `suggestion`. A revision is the most recent decision ID for this expense, or null before its first decision. The undo ID identifies the most recent correction still in effect, or null.

A suggestion is either null or an object with `category_id`, `rule_version` and `reason`. The first rule matches the normalized merchant of a separate expense whose effective correction explicitly opted into learning. The newest such correction supplies the suggestion and its decision ID is the rule version. Undo can withdraw that rule or restore an earlier correction. A suggestion never changes an expense, including when the target already has a category. Same-category suggestions are omitted.

## Record an explicit decision

Use `PUT /v1/category-decisions/{decision_id}` after the owner confirms a change. Both actions take `transaction_id`, `expected_revision` (the revision from the read response, possibly null) and `action`.

- `correct` requires `category_id` and permits `learn` (defaults to false). When applying a specific suggestion, send its `rule_version` as `suggestion_rule_version`. A stale suggestion must be reviewed again.
- `undo` requires `undo_decision_id` from the read response. It restores the prior category and makes the preceding correction eligible for undo. Undo remains an append-only decision.

The first commit returns 201 with `decision_id`, `transaction_id`, `action`, `previous_category_id`, `category_id` and `revision`. Exact replay returns the original acknowledgement with 200 even after another change. Reusing the decision ID with a changed validated payload returns `409 category_decision_id_conflict`. A stale revision returns `409 category_revision_conflict` with `current_revision`. Stale suggestions and unavailable undo targets return `409 category_suggestion_changed` and `409 category_undo_unavailable` respectively. Missing expenses return `404 transaction_not_found`. Invalid fields, a non-expense target and no-op corrections return `400 invalid_category_decision`.

Persist the decision, ledger projection and feed position together. Keep the decision ID, target, server commit time, previous category, new category and any accepted suggestion version for audit. The phone can retain a queued decision on a transport failure. On a conflict it should refresh the review state and let the owner decide again.

## Sync the changed expense

An accepted correction or undo makes the same canonical transaction appear in both its current v1 expense and v2 cash-flow feeds after existing checkpoints. The ID, original event ID, time, amount, currency and merchant are unchanged. Clients upsert a record by transaction ID. A page serves the latest category for a transaction even if several changes happened during an outage. Keep v1 and v2 checkpoints independent. Rule suggestions alone do not advance either feed.

The [synthetic exchanges](tests/fixtures/category_correction.json) give the phone implementation the decision and conflict payloads. Bulk offline rule snapshots and any item-based rules are separate from this increment.
