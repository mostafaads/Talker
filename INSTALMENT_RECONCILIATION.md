# Instalment payment reconciliation draft

Talker tracks instalment payments separately from purchases and counts purchase principal once. This draft specifies the review association and replay invariants. The accounting examples are alternatives for review. The current desktop feeds, balances and [v1 export](LEDGER_EXPORT.md) continue to use their existing transaction kinds.

## Review one confirmed payment

1. Start with an independently confirmed payment and retain its original evidence ID, payment identity, original currency and amount, and confirmed occurrence instant. A due date or plan schedule is separate from the payment time. A credit-card alert, statement line or receipt alone may be incomplete. Pending or uncertain amounts and dates stay in review.
2. Offer existing purchase or plan references as suggestions. Use stable references and verified owner bindings when available. Equal amount, merchant, timing or an expected schedule can narrow review. They cannot establish identity, prove settlement or resolve competing targets.
3. Require the owner to explicitly select one confirmed purchase or one known plan for the confirmed payment. Keep both records and their original evidence. A plan can reference its existing purchase through the established relationship. A plan linked to multiple purchases needs a separately validated allocation before assigning principal to individual purchases.
4. Record one append-only association. Linking adds provenance to the existing payment and target. It creates zero purchase rows and zero additional cash movements. A distinct, independently confirmed payment may link to the same target even if its amount matches an earlier payment. Ambiguity preserves the original payment evidence and all candidate targets without adding an association.

## Decision and retry

The proposed decision uses stable UUIDv4 values for `decision_id`, `payment_id` and `evidence_id`, plus `approved: true` and a target containing exactly one `purchase_transaction_id` or `plan_id`. `payment_id` identifies the confirmed movement independently from its evidence. The acknowledgement repeats the decision ID, payment ID, evidence ID and chosen target.

Follow the [existing bank review conventions](BANK_RECONCILIATION.md) for owner authorization, explicit acknowledgement and replay. Once authorized, compare a retry with the saved decision before evaluating today's suggestions. Exact replay returns the original acknowledgement and adds zero links. A changed decision under the same ID conflicts. A new decision for an already linked payment leaves its existing association in place. Manual correction or supersession needs its own reviewed contract.

No API route, payment kind, plan provider or accounting projection is part of this draft.

## Spending and cash-flow policy for Mostafa

The [fixture](tests/fixtures/instalment_reconciliation.json) includes an EGP 1,200.00 financed purchase with no cash movement at origination. Two independent EGP 400.00 principal payments are confirmed on different Cairo days. A third is pending. Both accounting alternatives show the same confirmed money out on the actual payment days. The scheduled payment has no confirmed cash-flow contribution. If multiple observations describe the same settlement, they share one cash-flow identity. Where origination or settlement evidence is ambiguous, preserve it for review before projecting a new cash movement.

| Proposed treatment | Cairo date of purchase spending | Actual confirmed cash flow |
| --- | --- | --- |
| Recognize principal at purchase | EGP 1,200.00 on Dec 6. Later principal payments contribute zero additional spending. | EGP 400.00 out on Dec 14 and EGP 400.00 out on Dec 15. |
| Recognize principal as paid | EGP 400.00 on Dec 14 and EGP 400.00 on Dec 15. The purchase record remains in history. The remaining EGP 400.00 enters spending only if paid. | EGP 400.00 out on Dec 14 and EGP 400.00 out on Dec 15. |

A separately evidenced fee changes the full cash outflow. For example, a posted EGP 420.00 debit with EGP 400.00 principal and EGP 20.00 fee moves EGP 420.00 in cash and settles EGP 400.00 of principal. If the evidence gives only EGP 420.00, the split remains unresolved.

**Decision needed from Mostafa.** Should financed principal enter Spending on the original purchase date or as each principal payment clears? Should separately evidenced financing fees enter Spending on their payment date under a financing category, or be shown only in Cash flow? Until those choices are made, this draft defines association and replay only.

The synthetic examples include ambiguous targets, explicit plan and purchase links, exact retry, changed input, a fresh decision for the same payment, a distinct equal-amount payment, and pending evidence. Run `python -m unittest discover -s tests -p test_instalment_contract.py -v` for fixture consistency checks.
