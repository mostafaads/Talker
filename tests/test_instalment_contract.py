from collections import defaultdict
from datetime import datetime
from decimal import Decimal
import json
from pathlib import Path
import unittest
from uuid import UUID
from zoneinfo import ZoneInfo


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "instalment_reconciliation.json").read_text(encoding="utf-8"))


class InstalmentContractFixtureTest(unittest.TestCase):
    def test_review_examples_preserve_identities_and_define_exact_retry(self):
        purchases = {row["transaction_id"] for row in FIXTURE["purchases"]}
        plans = {row["plan_id"]: row["purchase_transaction_id"] for row in FIXTURE["plans"]}
        payments = {row["payment_id"]: row for row in FIXTURE["payments"]}
        cases = {row["name"]: row for row in FIXTURE["review_cases"]}
        for identifier in purchases | set(plans) | set(payments):
            self.assertEqual(UUID(identifier).version, 4)
        self.assertLessEqual(set(plans.values()), purchases)

        for case in cases.values():
            expected = case["expected"]
            self.assertEqual(expected["new_purchases"], 0)
            self.assertEqual(expected["new_payment_movements"], 0)
            request = case["input"]
            if request is not None:
                self.assertEqual(payments[request["payment_id"]]["evidence_id"], request["evidence_id"])
                self.assertEqual(len(request["target"]), 1)
                for field, identifier in request["target"].items():
                    self.assertIn(identifier, {"purchase_transaction_id": purchases, "plan_id": plans}[field])
            if expected["new_links"]:
                self.assertEqual(payments[request["payment_id"]]["status"], "confirmed")
                self.assertEqual(expected["acknowledgement"], {
                    key: request[key] for key in ("decision_id", "payment_id", "evidence_id", "target")
                })

        first = cases["confirm_plan_link"]
        replay = cases["exact_retry"]
        self.assertEqual(first["input"], replay["input"])
        self.assertEqual(first["expected"]["acknowledgement"], replay["expected"]["acknowledgement"])
        self.assertEqual(replay["expected"]["new_links"], 0)
        changed = cases["changed_decision"]
        self.assertEqual(changed["input"]["decision_id"], first["input"]["decision_id"])
        self.assertNotEqual(changed["input"]["target"], first["input"]["target"])
        self.assertEqual(changed["expected"]["new_links"], 0)
        second = cases["distinct_equal_payment"]["input"]
        self.assertNotEqual(second["payment_id"], first["input"]["payment_id"])
        self.assertEqual(payments[second["payment_id"]]["amount_minor"], payments[first["input"]["payment_id"]]["amount_minor"])
        for name in ("ambiguous_plan", "same_payment_new_decision", "pending_payment"):
            self.assertEqual(cases[name]["expected"]["new_links"], 0)
        self.assertEqual(len(cases["ambiguous_plan"]["proposed_targets"]), 2)

    def test_cleared_principal_is_grouped_by_purchase_within_each_cairo_period(self):
        sample = FIXTURE["accounting_example"]
        purchase = next(row for row in FIXTURE["purchases"] if row["transaction_id"] == sample["purchase_transaction_id"])
        confirmed = [row for row in FIXTURE["payments"] if row["status"] == "confirmed"]
        self.assertEqual({row["payment_id"] for row in confirmed}, set(sample["settled_principal_payment_ids"]))
        cairo = ZoneInfo("Africa/Cairo")
        outflow = defaultdict(int)
        for payment in confirmed:
            self.assertEqual(payment["currency"], purchase["currency"])
            day = datetime.fromisoformat(payment["occurred_at"]).astimezone(cairo).date().isoformat()
            outflow[day] += payment["amount_minor"]
        self.assertEqual(dict(outflow), sample["confirmed_actual_outflow_minor_by_cairo_day"])
        self.assertEqual(dict(outflow), sample["principal_spending_minor_by_cairo_day"])
        self.assertEqual(sample["spending_category_label"], "Installments")
        plans = {row["plan_id"]: row["purchase_transaction_id"] for row in FIXTURE["plans"]}
        for case in FIXTURE["review_cases"]:
            if case["expected"]["new_links"]:
                target = case["input"]["target"]
                item = target["purchase_transaction_id"] if "purchase_transaction_id" in target else plans[target["plan_id"]]
                self.assertEqual(item, purchase["transaction_id"])
        for period in sample["spending_periods"]:
            with self.subTest(period=period["range"]):
                item_total = sum(amount for day, amount in outflow.items() if period["start"] <= day <= period["end"])
                self.assertEqual(item_total, period["item_total_minor"])
        self.assertEqual(purchase["amount_minor"] - sum(outflow.values()), 40000)

    def test_financing_fees_count_each_in_range_payment_and_each_item_once(self):
        split = FIXTURE["accounting_example"]["payment_breakdown"]
        self.assertEqual(split["principal_minor"] + split["financing_fee_minor"], split["cash_outflow_minor"])
        example = FIXTURE["financing_fee_example"]
        cairo = ZoneInfo("Africa/Cairo")
        fees = 0
        items = set()
        for payment in example["cleared_fee_payments"]:
            day = datetime.fromisoformat(payment["cleared_at"]).astimezone(cairo).date().isoformat()
            if example["start"] <= day <= example["end"]:
                fees += payment["fee_minor"]
                items.add(payment["item_id"])
        product_cost = sum(example["original_price_minor_by_item"][item] for item in items)
        percentage = (Decimal(fees) * 100 / product_cost).quantize(Decimal("0.01"))
        self.assertEqual(
            {"fees_paid_minor": fees, "original_product_cost_minor": product_cost,
             "extra_percent": str(percentage)},
            example["expected"],
        )
