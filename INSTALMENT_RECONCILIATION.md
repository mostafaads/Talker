# Instalment payment reconciliation draft

Talker tracks instalment payments separately from purchases and counts purchase principal once. This draft specifies the review association and replay invariants. It records the owner's decision on principal spending timing. The current desktop feeds, balances and [v1 export](LEDGER_EXPORT.md) continue to use their existing transaction kinds.

## Review one confirmed payment

1. Start with an independently confirmed payment and retain its original evidence ID, payment identity, original currency and amount, and confirmed occurrence instant. A due date or plan schedule is separate from the payment time. A credit-card alert, statement line or receipt alone may be incomplete. Pending or uncertain amounts and dates stay in review.
2. Offer existing purchase or plan references as suggestions. Use stable references and verified owner bindings when available. Equal amount, merchant, timing or an expected schedule can narrow review. They cannot establish identity, prove settlement or resolve competing targets.
3. Require the owner to explicitly select one confirmed purchase or one known plan for the confirmed payment. Keep both records and their original evidence. A plan can reference its existing purchase through the established relationship. A plan linked to multiple purchases needs a separately validated allocation before assigning principal to individual purchases.
4. Record one append-only association. Linking adds provenance to the existing payment and target. It creates zero purchase rows and zero additional cash movements. A distinct, independently confirmed payment may link to the same target even if its amount matches an earlier payment. Ambiguity preserves the original payment evidence and all candidate targets without adding an association.

## Decision and retry

The proposed decision uses stable UUIDv4 values for `decision_id`, `payment_id` and `evidence_id`, plus `approved: true` and a target containing exactly one `purchase_transaction_id` or `plan_id`. `payment_id` identifies the confirmed movement independently from its evidence. The acknowledgement repeats the decision ID, payment ID, evidence ID and chosen target.

Follow the [existing bank review conventions](BANK_RECONCILIATION.md) for owner authorization, explicit acknowledgement and replay. Once authorized, compare a retry with the saved decision before evaluating today's suggestions. Exact replay returns the original acknowledgement and adds zero links. A changed decision under the same ID conflicts. A new decision for an already linked payment leaves its existing association in place. Manual correction or supersession needs its own reviewed contract.

No API route, payment kind, plan provider or accounting projection is part of this draft.

## Spending and cash-flow policy

Count principal under **Installments** on the Cairo date each confirmed payment clears. Group payments by the original purchase ID so a direct purchase link and a plan link for the same item appear together. The original purchase remains in history. Its full price at purchase and any unpaid instalments make no contribution to the period's Spending total.

Apply the selected week, month or inclusive custom Cairo date range to payment clearance dates before grouping. Show each item's subtotal from the payments inside that range. Keep the item's identity when its payments appear in different periods.

The [fixture](tests/fixtures/instalment_reconciliation.json) contains an EGP 1,200.00 financed purchase with no cash movement when it was made. EGP 400.00 cleared on Dec 14 and another EGP 400.00 cleared on Dec 15. Each appears once in confirmed cash outflow. A custom range ending Dec 14 shows EGP 400.00 for the item, and December shows EGP 800.00. The third, pending payment contributes zero.

## Financing fee decision

Suppose EGP 420.00 leaves your account in one payment. EGP 400.00 pays for the item and EGP 20.00 is a financing fee. Cash flow shows the full EGP 420.00 that left your account. Should Spending under Installments also show EGP 420.00, or show EGP 400.00 and leave the fee visible only in Cash flow? If the evidence gives only the combined debit, the principal and fee split remains unresolved.

The draft records the confirmed principal rule. Fee treatment is open. The synthetic examples cover ambiguous targets, explicit plan and purchase links, exact retry, changed input, an already linked payment, and period totals. Run `python -m unittest discover -s tests -p test_instalment_contract.py -v` for the fixture checks.
