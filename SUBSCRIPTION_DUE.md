# Subscription due dates

[Issue #186](https://github.com/mostafaads/Talker/issues/186) lists confirmed payment occurrences within a selected date range. The [#145 receipt matching hints](CROSS_CURRENCY_RECEIPT_MATCHING.md#match-and-approve) can help someone review a recurring purchase. Matching hints supply no confirmed schedule.

The read-only `desktop.subscription_due.subscription_due` function accepts explicit due occurrences and inclusive Cairo calendar dates. The upcoming screen supplies the first and last day of the current Cairo month by default, or the selected custom dates. A caller can select Weekly, Monthly and Yearly in any combination. Pass no frequency selection for **All**, or an explicit empty collection to select none.

The same subscription can appear multiple times through distinct occurrence IDs. Each occurrence is ordered by its due date and then its stable ID. Exact repeats of an occurrence ID produce one row. Conflicting confirmed copies require review. Unconfirmed suggestions, occurrences with unknown dates, and dates outside the selected bounds stay outside the result. Known amounts retain their original currency. A scheduled amount is separate from cleared Spending.

This draft filters supplied dates. Month-end, leap-year and missed-occurrence scheduling policies are still open. Optional per-subscription and per-occurrence reminders are a separate step.

Run `python -m unittest discover -s tests -p test_subscription_due.py -v` for the [synthetic fixture](tests/fixtures/subscription_due.json) covering combined filters, exact boundaries, multiple weekly dates, a year boundary, and an empty February without a supplied occurrence.
