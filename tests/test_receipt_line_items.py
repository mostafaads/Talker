import json
from pathlib import Path
import subprocess
import sys
import unittest

from desktop.receipt_line_items import suggest_line_items


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "receipt_line_items.json").read_text(encoding="utf-8"))


class ReceiptLineItemsTest(unittest.TestCase):
    def test_synthetic_review_contract(self):
        for name, case in FIXTURE.items():
            with self.subTest(name=name):
                self.assertEqual(suggest_line_items(case["text"]), case["expected"])

    def test_line_price_mismatch_preserves_printed_ledger_amount_for_review(self):
        result = suggest_line_items("Tissues 2 x 10.00 = 19.99 EGP\nFees 1.00 EGP\nTotal 20.99 EGP")
        item = result["items"][0]
        self.assertEqual((item["amount_minor"], item["unit_price_minor"], item["amount_source"]),
                         (1999, 1000, "printed"))
        self.assertEqual((item["category"], item["reason"]), (None, "line_total_mismatch"))
        self.assertEqual(result["reconciliation"]["total_remainder_minor"], 0)
        self.assertEqual(result["reconciliation"]["state"], "needs_review")

    def test_inclusive_conflicting_or_unpriced_adjustments_leave_total_remainders_unknown(self):
        for tax in ("VAT included 1.00 EGP", "Included tax 1.00 EGP", "Tax 1 EGP\nTax 2 EGP", "Tax unreadable"):
            with self.subTest(tax=tax):
                result = suggest_line_items(f"Chocolate 10 EGP\nSubtotal 10 EGP\n{tax}\nTotal 11 EGP")
                self.assertIsNone(result["tax_minor"])
                self.assertEqual(result["total_minor"], 1100)
                self.assertEqual(result["reconciliation"]["subtotal_remainder_minor"], 0)
                self.assertIsNone(result["reconciliation"]["total_remainder_minor"])
                self.assertIsNone(result["reconciliation"]["subtotal_to_total_remainder_minor"])
                self.assertEqual(result["reconciliation"]["state"], "needs_review")

    def test_indented_price_on_its_own_line_can_finish_a_wrapped_item(self):
        result = suggest_line_items("Tissues\n  12.50 EGP\nTotal 12.50 EGP")
        self.assertEqual(len(result["items"]), 1)
        item = result["items"][0]
        self.assertEqual((item["line"], item["description"], item["amount_minor"]), (1, "Tissues", 1250))
        self.assertEqual(result["reconciliation"]["state"], "balanced")

    def test_conflicting_totals_and_foreign_prices_do_not_guess_currency(self):
        rows = "Chocolate 2 USD\nTissues 10 EGP"
        result = suggest_line_items(rows + "\nTotal 10 EGP\nTotal 12 EGP")
        self.assertIsNone(result["currency"])
        self.assertIsNone(result["total_minor"])
        self.assertIsNone(result["reconciliation"]["item_sum_minor"])
        self.assertEqual(result["reconciliation"]["state"], "unknown_total")
        self.assertEqual([row["reason"] for row in result["items"]], ["currency_unknown"] * 2)
        result = suggest_line_items(rows + "\nTotal 10 EGP")
        self.assertEqual(result["items"][0]["reason"], "currency_mismatch")
        self.assertIsNone(result["items"][0]["amount_minor"])
        self.assertEqual(result["total_minor"], 1000)

    def test_sensitive_descriptions_and_unsupported_layout_are_omitted(self):
        result = suggest_line_items(
            "Merchant: Synthetic Market\nCard ending 1234\n"
            "Chocolate someone@example.test 5 EGP\nAccount 123456789 2 EGP\n"
            "Tissues 2 x 1 = ? 7 EGP\nChocolate 85\nTotal 7 EGP"
        )
        reasons = [row["reason"] for row in result["items"]]
        self.assertEqual(reasons, ["unreadable_description", "unreadable_description",
                                   "unpriced_or_unsupported", "unpriced_or_unsupported"])
        self.assertTrue(all(item["description"] is None for item in result["items"]))
        self.assertNotIn("example.test", json.dumps(result))

    def test_cli_requires_approval_and_returns_only_review_json(self):
        command = [sys.executable, "-m", "desktop.receipt_line_items"]
        sample = FIXTURE["mixed_arabic_english"]
        denied = subprocess.run(command, input=sample["text"].encode(), capture_output=True, timeout=20)
        self.assertNotEqual(denied.returncode, 0)
        self.assertEqual(denied.stdout, b"")
        result = subprocess.check_output([*command, "--approved"], input=sample["text"].encode(), timeout=20)
        self.assertEqual(json.loads(result), sample["expected"])
        with self.assertRaises(ValueError):
            suggest_line_items("a\n" * 201)
        with self.assertRaises(ValueError):
            suggest_line_items("a" * 32769)
