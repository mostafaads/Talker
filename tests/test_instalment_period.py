from dataclasses import replace
from datetime import date, datetime
import json
from pathlib import Path
import unittest

from desktop.instalment_period import InstalmentPayment, instalment_period


FIXTURE = json.loads(
    (Path(__file__).with_name("fixtures") / "instalment_reconciliation.json").read_text(encoding="utf-8")
)


class InstalmentPeriodTest(unittest.TestCase):
    def test_cleared_principal_periods_use_original_item_and_count_replay_once(self):
        sample = FIXTURE["accounting_example"]
        purchase_id = sample["purchase_transaction_id"]
        plans = {row["plan_id"]: row["purchase_transaction_id"] for row in FIXTURE["plans"]}
        links = {}
        for case in FIXTURE["review_cases"]:
            if case["expected"]["new_links"]:
                request = case["input"]
                target = request["target"]
                links[request["payment_id"]] = (
                    plans[target["plan_id"]] if "plan_id" in target else target["purchase_transaction_id"]
                )
        payments = []
        for row in FIXTURE["payments"]:
            confirmed = row["status"] == "confirmed"
            payments.append(InstalmentPayment(
                row["payment_id"], confirmed,
                datetime.fromisoformat(row["occurred_at"]) if confirmed else None,
                row["currency"], row["amount_minor"], links.get(row["payment_id"]), row["amount_minor"], 0,
            ))

        for period in sample["spending_periods"]:
            with self.subTest(period=period["range"]):
                result = instalment_period(
                    payments + payments[:1], {purchase_id: ("EGP", 120000)},
                    date.fromisoformat(period["start"]), date.fromisoformat(period["end"]),
                )
                total = period["item_total_minor"]
                self.assertEqual(result["cash_outflow_minor"], {"EGP": total})
                self.assertEqual(result["items"], [{
                    "purchase_id": purchase_id, "currency": "EGP", "total_paid_minor": total,
                    "principal_minor": total, "financing_fee_minor": 0,
                }])

    def test_fee_percentage_uses_each_affected_price_once_and_filters_on_cairo_day(self):
        sample = FIXTURE["financing_fee_example"]
        currency = sample["currency"]
        prices = {key: (currency, value) for key, value in sample["original_price_minor_by_item"].items()}
        payments = [
            InstalmentPayment(str(index), True, datetime.fromisoformat(row["cleared_at"]),
                              currency, row["fee_minor"], row["item_id"], 0, row["fee_minor"])
            for index, row in enumerate(sample["cleared_fee_payments"])
        ]
        start, end = date.fromisoformat(sample["start"]), date.fromisoformat(sample["end"])
        result = instalment_period(payments, prices, start, end)
        self.assertEqual(result["financing_fees"][currency],
                         sample["expected"] | {"unresolved_fee_payment_count": 0})

        for unavailable in (None, ("USD", 1000000)):
            with self.subTest(price=unavailable):
                incomplete = prices.copy()
                affected_id = payments[0].purchase_id
                if unavailable is None:
                    del incomplete[affected_id]
                else:
                    incomplete[affected_id] = unavailable
                report = instalment_period(payments, incomplete, start, end)["financing_fees"][currency]
                self.assertEqual(report["fees_paid_minor"], sample["expected"]["fees_paid_minor"])
                self.assertIsNone(report["original_product_cost_minor"])
                self.assertIsNone(report["extra_percent"])

    def test_gross_debit_stays_known_when_the_split_or_purchase_link_is_missing(self):
        split = FIXTURE["accounting_example"]["payment_breakdown"]
        cleared = datetime.fromisoformat("2026-12-14T21:59:00Z")
        known = InstalmentPayment("1", True, cleared, "EGP", split["cash_outflow_minor"], "item",
                                  split["principal_minor"], split["financing_fee_minor"])
        day = date(2026, 12, 14)
        prices = {"item": ("EGP", 120000)}
        result = instalment_period([known], prices, day, day)
        self.assertEqual(result["cash_outflow_minor"], {"EGP": 42000})
        self.assertEqual(result["items"][0], {
            "purchase_id": "item", "currency": "EGP", "total_paid_minor": 42000,
            "principal_minor": 40000, "financing_fee_minor": 2000,
        })

        unknown_split = replace(known, payment_id="2", principal_minor=None, fee_minor=None)
        unlinked = replace(known, payment_id="3", purchase_id=None)
        result = instalment_period([known, unknown_split, unlinked], prices, day, day)
        self.assertEqual(result["cash_outflow_minor"], {"EGP": 126000})
        self.assertEqual(result["items"], [{
            "purchase_id": "item", "currency": "EGP", "total_paid_minor": 84000,
            "principal_minor": None, "financing_fee_minor": None,
        }])
        self.assertEqual(result["financing_fees"]["EGP"], {
            "fees_paid_minor": 2000, "unresolved_fee_payment_count": 1,
            "original_product_cost_minor": None, "extra_percent": None,
        })
        with self.assertRaisesRegex(ValueError, "Conflicting confirmed instalment payment"):
            instalment_period([known, replace(known, purchase_id="another item")], prices, day, day)
