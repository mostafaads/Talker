# Confirmed purchase review hints

The Windows ledger review rule accepts a rolling elapsed-time window and two explicit counts. The original proposal of three equal-price purchases or five purchases within 30 minutes is exercised by synthetic fixtures. Deployment defaults remain open.

- A repeated-amount hint counts confirmed purchases with matching original currency and integer minor-unit amount, including repeats at the same merchant. An intervening purchase at another amount does not reset the window.
- A high-frequency hint counts confirmed purchases regardless of currency. It is a count and does not add monetary values together.
- Both rules include an occurrence exactly one window length before the closing purchase. Timestamp ties are ordered by the stable transaction ID. A hint lists the most recent threshold-sized set of canonical transaction IDs, ending with the triggering purchase. A purchase may qualify for both rules.

The query reads the canonical confirmed expense rows once. An exact retry or extra evidence attached to a purchase still contributes one row. Pending alerts and declines do not create expense rows. Refunds, reversals and transfers do not enter the window. The original confirmed purchase is still one historical purchase after a reversal.

The rules return review hints. Ledger balances, exports, rows and evidence links remain unchanged. This draft adds a callable Windows rule and fixtures. Review UI and delivery are outside this slice.

Run `python -m unittest discover -s tests -p test_purchase_anomalies.py -v` for the synthetic boundary and reconciliation fixtures.


## Proposed Review read

`GET /v1/transactions/{transaction_id}/purchase-anomaly-review` follows the transaction-scoped [category Review](CATEGORY_CORRECTION.md#read-before-reviewing) convention. Use the paired desktop bearer token. The route takes a canonical confirmed expense UUIDv4 and no query parameters. Its success body contains exactly `transaction_id` and `anomalies`.

Each entry contains `reason` (`repeated_amount` or `high_frequency`) and `transaction_ids`, an ordered list of distinct canonical purchase UUIDs. The requested ID is last. A hint belongs to its closing purchase even when other records contributed to it. If both reasons apply, repeated amount appears first. These are advisory references to rows already in the ledger. Resolve any display details from the paired ledger cache or feed.

A valid expense returns HTTP 200 with an empty `anomalies` array when there is no matching hint or any part of the local policy is unset. Missing policy does not infer a threshold. Policy is owned by the desktop. Android consumes the result without calculating its own thresholds. On an older server without the route, anomaly review stays unavailable.

A future handler uses the existing `401 unauthorized` and `404 transaction_not_found` conventions. Invalid request IDs or query fields return `400 invalid_purchase_anomaly_review`. It serves the validated expense and findings from the same ledger snapshot. This draft shares the response builder and [wire fixtures](tests/fixtures/purchase_anomaly_review.json). The HTTP handler remains unregistered.

The fixtures include separate repeated-amount and burst responses, a matching purchase with policy unset, and a configured purchase without a match. The same synthetic ledger supplies every response. Run `python -m unittest discover -s tests -p test_purchase_anomaly_review.py -v` to compare the fixture bodies with the Windows response builder.

## Disposable Android handoff

From this draft, run the fixture-only Windows server from the repository root.

```powershell
python -m tools.purchase_anomaly_review_harness --port 18765 --fixture-policy
```

Use base URL `http://127.0.0.1:18765` via the Android debug loopback connection and bearer token `synthetic-purchase-anomaly-fixture-token`. The server seeds the five purchases and uses the policy in the [shared fixture](tests/fixtures/purchase_anomaly_review.json). The canonical ID ending in `0003` returns the repeated-amount hint, and the ID ending in `0005` returns the high-frequency hint. Restart the harness without `--fixture-policy` for empty hints with the same purchase IDs. Stop with Ctrl+C to remove the temporary ledger.

The ordinary desktop entry point does not register this fixture route. No settings file or existing ledger is read by the harness. Run `python -m unittest discover -s tests -p test_purchase_anomaly_loopback.py -v` to repeat the authenticated responses and before-and-after checks on the ledger and JSON export.
