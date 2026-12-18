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

The read-only calculation below is available for review. API routes, payment storage and provider integration remain separate.

## Spending and cash-flow policy

Count principal under **Installments** on the Cairo date each confirmed payment clears. Group payments by the original purchase ID so a direct purchase link and a plan link for the same item appear together. The original purchase remains in history. Its full price at purchase and any unpaid instalments make no contribution to the period's Spending total.

Apply the selected week, month or inclusive custom Cairo date range to payment clearance dates before grouping. Show each item's subtotal from the payments inside that range. Keep the item's identity when its payments appear in different periods.

The [fixture](tests/fixtures/instalment_reconciliation.json) contains an EGP 1,200.00 financed purchase with no cash movement when it was made. EGP 400.00 cleared on Dec 14 and another EGP 400.00 cleared on Dec 15. Each appears once in confirmed cash outflow. A custom range ending Dec 14 shows EGP 400.00 for the item, and December shows EGP 800.00. The third, pending payment contributes zero.

## Financing fees in Installments

Show the full cleared debit once in Cash flow. For an EGP 420.00 debit made up of EGP 400.00 principal and EGP 20.00 financing fee, display EGP 420.00 out. Within Spending → Installments, keep principal and financing fees as separate components under the original item. A total-paid figure includes both components once. If the evidence gives only the combined debit, leave its principal and fee split unresolved.

Add a **Financing fees** action with a text label inside Installments. The detail page starts with the selected Spending period and supports a custom range, including a year. Use Cairo clearance dates for the fees, even if their purchases occurred before the range. Per currency, show financing fees paid, original product cost, and the percentage paid extra.

For the percentage, divide fees actually paid in the selected period by the original one-time prices of the items whose fees are included, counting each item once, then multiply by 100. For example, EGP 1,000.00 in fees on products costing EGP 15,000.00 is **6.67% extra**. The label reads ‘Paid extra in this period’. If an included item’s price is unknown or unavailable in the same currency, still show the known fees and mark the percentage unavailable.

The synthetic fixtures cover payment splits, a year of fee payments, and repeated fee payments for one item. Run `python -m unittest discover -s tests -p test_instalment_contract.py -v` for the fixture checks.

## Read-only desktop calculation

`desktop.instalment_period.instalment_period` takes confirmed movement records, resolved purchase IDs for approved plan and purchase links, original item prices, and inclusive Cairo dates. It returns instalment cash outflow by currency, item subtotals, and the fee comparison. Identical observations with the same canonical payment ID count once. Conflicting records under one ID fail review. Unlinked confirmed payments contribute to outflow and await an item association. For combined ledger views, consume this instalment outflow once for each payment and keep the original financed purchase as history.

An unknown component leaves the corresponding item subtotal unknown. The fee report returns known fees and an unresolved payment count. The percentage is unavailable when the period has unresolved linked fees or an affected item lacks a comparable original price.

Run `python -m unittest discover -s tests -p "test_instalment*.py" -v` for the published fixtures and calculation tests.

## Due-instance handoff for reminders

[Issue #180](https://github.com/mostafaads/Talker/issues/180) requires a confirmed settlement of one exact due instalment before its reminders are cleared. The ordinary Cash flow transaction feed exposes transaction and event IDs, status, amounts, currency, and existing refund and transfer relationships. The instalment review draft adds a payment-to-purchase or payment-to-plan association. Those identifiers cannot distinguish two equal instalments within the same plan. The period calculation groups by purchase and does not prove a due occurrence is settled.

### Missing evidence and proof

- Give each scheduled instalment a stable `due_instance_id` within the paired ledger. Retain its plan, Cairo due date, currency and verified amount due separately. A date or an index in an editable schedule is insufficient as identity.
- Extend the explicit review flow to record an approved allocation from a canonical `payment_id` to that `due_instance_id`, including the exact `applied_minor` in the due currency. The existing decision ID supplies replay identity. Apply only independently confirmed and settled funds. A plan-only link, ambiguous destination, unknown due amount, unknown applied amount, or currency mismatch leaves settlement unproven.
- Publish a durable **fully settled** result for the due ID once distinct confirmed allocations establish that the due balance is paid. A partial allocation stays open. Replaying the same allocation never increases the applied amount. An unrelated equal debit cannot supply an allocation. Android consumes the authoritative settlement result in its paired-ledger scope, without deriving it from Cash flow totals. The transport, persisted allocation shape and any explicit reopening policy need a separate implementation decision.

### Android handoff

Key the local advance, due-day, snoozed and displayed reminders by paired ledger and due ID. When a verified fully settled result arrives, including on reconnect after an offline payment, persist that result and idempotently cancel all four reminder forms for that due ID. Reconcile persisted results with local reminders after restart. A replay or older unpaid snapshot must not restore a settled reminder. Keep the other due IDs, opt-out state and per-installment preferences intact.

The [synthetic fixture](tests/fixtures/instalment_due_reminders.json) has two equal EGP dues in one plan. It covers a partial payment and its replay, settlement during an offline snooze, replay after cancellation, and a stale unpaid view. This draft defines the missing evidence and handoff only.

### Read-only settlement calculation

`desktop.instalment_due_settlement.settled_due_ids` accepts known due amounts and explicitly approved allocations from one paired ledger. It returns the exact due IDs whose distinct confirmed payments cover the verified amount due. Unknown amounts, currency mismatches and over-allocation cannot establish settlement. Conflicting allocations for the same canonical payment must go back to review.

This calculation expects a complete authoritative history. A caller must persist and synchronize the settled result before Android can use it to clear reminders. The independent post-due check-in and “I paid” feedback in #180 are review paths and do not establish settlement. The allowed-app picker in #182 stays with Android.

Verified the nine #181 fixture steps and missing, mismatched and conflicting evidence with `python -m unittest discover -s tests -p test_instalment_due_settlement.py -v`.

## valU SMS evidence for clearance

The [owner clarification in #180](https://github.com/mostafaads/Talker/issues/180) allows a successfully confirmed valU instalment payment SMS to establish clearance once it is reconciled to the exact due. [Provider screenshots in #182](https://github.com/mostafaads/Talker/issues/182) supply the plan and its schedule. A due notice, approval, decline or equal amount alone supplies no clearance.

At #184's baseline, `desktop.bank_alerts.parse_alert` supports synthetic valU purchase, decline and refund alerts. It has no distinct successful instalment payment case. It can parse an optional generic reference locally, and the v1 bank Review candidate omits that reference. Its source and account IDs scope ownership. They carry neither a plan or due ID nor an amount explicitly allocated to that due. The existing purchase link targets an already recorded expense. It cannot create the verified allocation used by the due-settlement calculation.

The missing bridge needs a verified successful-payment format, a stable payment identity in the verified owner scope, and an explicit allocation to the exact due ID with its amount and currency. If one confirmation covers several dues, each allocation needs independent proof. Preserve supported evidence in Review when the exact allocation or payment identity remains unresolved. The current parser leaves unrecognized message formats outside bank Review, so a confirmed payment intake path still needs to be defined. Use a minimized synthetic example that preserves the provider's successful-payment and reference structure when specifying that path.

A bank or card observation proven to be the same movement should attach to the existing canonical payment as additional evidence. If the relationship remains ambiguous, hold the evidence in Review. The due calculation consumes verified allocations for canonical payment identities; repeated evidence carries no separate amount. The existing calculation supports a single due allocation per payment. A multi-due allocation contract remains open.

A disposable authenticated Windows check submitted the existing referenced synthetic purchase and decline, then replayed both. The Review candidates stayed pending with no canonical transaction or due allocation. Illustrative payment-success, due-notice and approval strings were unsupported. Both bank parser tests and both due-settlement tests passed. This trace establishes the current contract gap. It does not verify a provider SMS format or Android intake.
