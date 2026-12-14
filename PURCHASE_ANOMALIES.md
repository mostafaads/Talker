# Confirmed purchase review hints

The Windows ledger review rule accepts a rolling elapsed-time window and two explicit counts. The original proposal of three equal-price purchases or five purchases within 30 minutes is exercised by synthetic fixtures. Deployment defaults remain open.

- A repeated-amount hint counts confirmed purchases with matching original currency and integer minor-unit amount, including repeats at the same merchant. An intervening purchase at another amount does not reset the window.
- A high-frequency hint counts confirmed purchases regardless of currency. It is a count and does not add monetary values together.
- Both rules include an occurrence exactly one window length before the closing purchase. Timestamp ties are ordered by the stable transaction ID. A hint lists the most recent threshold-sized set of canonical transaction IDs, ending with the triggering purchase. A purchase may qualify for both rules.

The query reads the canonical confirmed expense rows once. An exact retry or extra evidence attached to a purchase still contributes one row. Pending alerts and declines do not create expense rows. Refunds, reversals and transfers do not enter the window. The original confirmed purchase is still one historical purchase after a reversal.

The rules return review hints. Ledger balances, exports, rows and evidence links remain unchanged. This draft adds a callable Windows rule and fixtures. Review UI and delivery are outside this slice.

Run `python -m unittest discover -s tests -p test_purchase_anomalies.py -v` for the synthetic boundary and reconciliation fixtures.
