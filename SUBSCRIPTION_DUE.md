# Subscription due dates

[Issue #186](https://github.com/mostafaads/Talker/issues/186) lists confirmed payment occurrences within a selected date range. The [#145 receipt matching hints](CROSS_CURRENCY_RECEIPT_MATCHING.md#match-and-approve) can help someone review a recurring purchase. Matching hints supply no confirmed schedule.

The read-only `desktop.subscription_due.subscription_due` function accepts explicit due occurrences and inclusive Cairo calendar dates. The upcoming screen supplies the first and last day of the current Cairo month by default, or the selected custom dates. A caller can select Weekly, Monthly and Yearly in any combination. Pass no frequency selection for **All**, or an explicit empty collection to select none.

The same subscription can appear multiple times through distinct occurrence IDs. Each occurrence is ordered by its due date and then its stable ID. Exact repeats of an occurrence ID produce one row. Conflicting confirmed copies require review. Unconfirmed suggestions, occurrences with unknown dates, and dates outside the selected bounds stay outside the result. Known amounts retain their original currency. A scheduled amount is separate from cleared Spending.

This draft filters supplied dates. Month-end, leap-year and missed-occurrence scheduling policies are still open. Optional per-subscription and per-occurrence reminders are a separate step.

Run `python -m unittest discover -s tests -p test_subscription_due.py -v` for the [synthetic fixture](tests/fixtures/subscription_due.json) covering combined filters, exact boundaries, multiple weekly dates, a year boundary, and an empty February without a supplied occurrence.


## Confirmed next dates and corrections

A trusted confirmed schedule supplies an occurrence with a stable `occurrence_id`, its `subscription_id`, `frequency`, and the next known Cairo `due_on` date. The optional `amount_minor` and `currency` retain the original scheduled amount. Use a distinct occurrence ID for each independently confirmed scheduled payment.

Use the same occurrence ID when correcting a date. Supply a `SubscriptionDueCorrection` with the ID, a positive integer `revision`, explicit confirmation and a replacement `due_on` as a Cairo calendar date. Assign newer revisions higher numbers within the occurrence. The existing filter uses the highest confirmed revision before applying date and frequency bounds. Identical revision replays collapse, and conflicting confirmed values for a revision require review. A confirmed null date removes the occurrence from dated results until a newer confirmed date arrives. An unconfirmed correction leaves the last confirmed date in effect. Corrections require a confirmed base occurrence, including one whose date was unknown.

### Android preview handoff

For Android #189, provide a filtered result row with `id` from `occurrence_id`, a display `label` from the confirmed subscription, and `dueOn` built from the ISO date's year, month and day. Use `amountMinor` and `currency` when supplied. A correction changes the date while preserving the row ID, subscription and amount. Refresh the selected range from the returned rows so an occurrence moved outside it disappears. Terms and amounts come from the schedule, and this read leaves Cash flow unchanged.

The synthetic checks exercise the existing filter across a December-to-January correction with out-of-order delivery, replay, unknown dates and confirmation checks. Run `python -m unittest discover -s tests -p "test_subscription*.py" -v`.

## Monthly scheduled obligations

For the #186 chart, call `desktop.monthly_obligations.monthly_obligations` with confirmed instalment dues, subscription occurrences, any #191 date corrections, and inclusive Cairo dates. Installments use their stable due-instance IDs. Subscriptions use their stable occurrence IDs. Exact replay adds one occurrence per ID within its source type, and conflicting confirmed copies require review.

The result has one row per Cairo month touched by the range, including empty months. Each row has `month` as YYYY-MM, `currencies`, and `unknown_currency_counts` keyed by segment. For each currency, return overall amounts and a `segments` map with keys `installments`, `weekly`, `monthly`, `yearly`, or `multi_year`. Multi-year includes biennial subscriptions. Use the segment keys for the Android legend.

Each currency subtotal and segment gives `known_minor`, `unknown_count`, and `total_minor`. A missing amount leaves the total null, while a confirmed zero remains zero. When currency is absent, show the occurrence through its segment's unknown-currency count. Keep separate bars or currency selection for different currencies. A charge contributes its full amount in its confirmed due month. The chart uses supplied dates and represents scheduled obligations separately from Cash flow.

Run `python -m unittest discover -s tests -p test_monthly_obligations.py -v` for the synthetic December-to-March example.
