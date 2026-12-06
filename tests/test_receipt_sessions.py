from copy import deepcopy
import json
from pathlib import Path
import subprocess
import sys
import unittest

from desktop.receipt_sessions import assemble_receipt, explain_remainder


FIXTURES = json.loads((Path(__file__).with_name("fixtures") / "receipt_sessions.json").read_text(encoding="utf-8"))


class ReceiptSessionTest(unittest.TestCase):
    def test_ordered_three_photo_overlap_keeps_provenance_and_one_total(self):
        session = deepcopy(FIXTURES["overlap"])
        assembled = assemble_receipt(session)
        self.assertEqual(assembled["issues"], [])
        self.assertEqual(assembled["totals_by_currency"], {"EGP": 1800})
        items = assembled["draft"]["items"]
        self.assertEqual([item["description"] for item in items], ["Tissues", "Chocolate", "Soap"])
        self.assertEqual([[ref["ordinal"] for ref in item["sources"]] for item in items], [[1, 2], [1, 2], [2, 3]])
        self.assertEqual(assembled["draft"]["reconciliation"]["state"], "balanced")
        session["segments"].append(deepcopy(session["segments"][1]))
        self.assertEqual(assemble_receipt(session), assembled)

    def test_wide_positions_keep_two_identical_close_scans_and_ignore_equivalent_currency(self):
        assembled = assemble_receipt(FIXTURES["wide_repeated"])
        self.assertEqual(assembled["totals_by_currency"], {"EUR": 1000})
        items = assembled["draft"]["items"]
        self.assertEqual([item["description"] for item in items], ["Chocolate", "Chocolate"])
        self.assertEqual([item["barcode"] for item in items], ["4006381333931"] * 2)
        self.assertEqual([[ref["line"] for ref in item["sources"]] for item in items], [[1, 1], [2, 1]])
        self.assertEqual([[ref["ordinal"] for ref in item["sources"]] for item in items], [[1, 2], [1, 3]])
        self.assertEqual(assembled["draft"]["reconciliation"]["total_remainder_minor"], 0)

    def test_unique_wide_alignment_enriches_details_without_a_position_hint(self):
        session = deepcopy(FIXTURES["wide_repeated"])
        session["expected_segments"] = 2
        session["segments"] = session["segments"][:2]
        session["segments"][0]["text"] = "Tissues 5.00 EUR\nChocolate 5.00 EUR\nTotal 10.00 EUR"
        session["segments"][1]["start_row"] = None
        session["segments"][1]["text"] = "Chocolate 2 x 2.50 = 5.00 EUR [barcode: 4006381333931]"
        items = assemble_receipt(session)["draft"]["items"]
        self.assertEqual(len(items), 2)
        self.assertEqual((items[1]["quantity"], items[1]["unit_price_minor"], items[1]["barcode"]),
                         ("2", 250, "4006381333931"))
        self.assertEqual([ref["ordinal"] for ref in items[1]["sources"]], [1, 2])

    def test_short_draft_keeps_one_and_two_row_explanations_without_altering_rows(self):
        result = assemble_receipt(FIXTURES["usd_remainder"])
        self.assertEqual(result["totals_by_currency"], {"USD": 1500})
        self.assertEqual(len(result["draft"]["items"]), 1)
        self.assertEqual(result["draft"]["reconciliation"]["total_remainder_minor"], 1000)
        self.assertEqual([issue["code"] for issue in result["issues"]], ["alignment_uncertain"])
        self.assertEqual([item["amount_minor"] for item in result["issues"][0]["items"]], [1000, 500, 500, 1200])
        self.assertEqual([[change["amount_minor"] for change in suggestion["changes"]]
                          for suggestion in result["suggestions"]], [[1000], [500, 500]])
        self.assertTrue(all(suggestion["currency"] == "USD" for suggestion in result["suggestions"]))

    def test_high_draft_keeps_ambiguous_rows_and_suggests_removing_only_the_flagged_copy(self):
        session = deepcopy(FIXTURES["wide_repeated"])
        session["expected_segments"] = 2
        session["segments"] = session["segments"][1:]
        for ordinal, segment in enumerate(session["segments"], 1):
            segment.update(ordinal=ordinal, start_row=None, text="Chocolate 5.00 EUR")
        session["segments"][1]["text"] += "\nTotal 5.00 EUR"
        result = assemble_receipt(session)
        self.assertEqual(len(result["draft"]["items"]), 2)
        self.assertEqual(result["draft"]["reconciliation"]["total_remainder_minor"], -500)
        self.assertEqual(result["suggestions"][0]["changes"][0]["action"], "remove")
        self.assertEqual(result["suggestions"][0]["changes"][0]["row"], 2)
        self.assertEqual(result["issues"][0]["code"], "possible_duplicate")

    def test_missing_segment_and_second_receipt_do_not_silently_change_total(self):
        session = deepcopy(FIXTURES["overlap"])
        session["segments"] = [session["segments"][1], session["segments"][0]]
        session["segments"][0]["text"] = "Merchant: Synthetic One\nTissues 10 EGP\nTotal 10 EGP"
        session["segments"][1]["text"] = "Merchant: Synthetic Two\nChocolate 99 EGP\nTotal 99 EGP"
        result = assemble_receipt(session)
        self.assertEqual(result["totals_by_currency"], {"EGP": 1000})
        self.assertEqual(result["issues"][0]["ordinals"], [2])
        self.assertEqual(result["issues"][1]["code"], "possible_second_receipt")
        self.assertEqual(result["issues"][1]["sources"][0]["ordinal"], 3)
        self.assertEqual(len(result["draft"]["items"]), 1)

    def test_rounding_and_unknown_or_conflicting_currency(self):
        session = deepcopy(FIXTURES["usd_remainder"])
        session["expected_segments"] = 1
        session["segments"] = session["segments"][:1]
        segment = session["segments"][0]
        segment["text"] = ("Tissues 10.00 EUR\nSubtotal 10.00 EUR\nTax 0.15 EUR\nDiscount 0.05 EUR\n"
                           "Fees 0.02 EUR\nRounding -0.02 EUR\nTotal 10.10 EUR")
        result = assemble_receipt(session)
        self.assertEqual(result["draft"]["rounding_minor"], -2)
        self.assertEqual(result["draft"]["reconciliation"]["total_remainder_minor"], 0)
        for text in ("Chocolate $ 5.00\nTotal $5.00", "Total 5.00 USD\nTotal 5.00 EUR"):
            with self.subTest(text=text):
                segment["text"] = text
                result = assemble_receipt(session)
                self.assertEqual(result["totals_by_currency"], {})
                self.assertIsNone(result["draft"]["reconciliation"]["total_remainder_minor"])
                self.assertIn("currency_unresolved", [issue["code"] for issue in result["issues"]])

    def test_offsetting_search_can_include_a_larger_flagged_row(self):
        changes = [
            {"action": "add", "amount_minor": 1200, "row": None, "sources": []},
            {"action": "remove", "amount_minor": 200, "row": 2, "sources": []},
        ]
        self.assertEqual(explain_remainder(changes, "USD", 1000),
                         [{"delta_minor": 1000, "currency": "USD", "changes": changes}])

    def test_conflicting_replay_is_rejected_and_cli_needs_explicit_approval(self):
        session = deepcopy(FIXTURES["overlap"])
        session["segments"].append(dict(session["segments"][0], text="Conflicting synthetic text"))
        with self.assertRaisesRegex(ValueError, "Conflicting segment replay"):
            assemble_receipt(session)
        command = [sys.executable, "-m", "desktop.receipt_sessions"]
        valid = FIXTURES["overlap"]
        self.assertEqual(json.loads(subprocess.check_output(command, input=json.dumps(valid).encode(), timeout=20)),
                         assemble_receipt(valid))
        invalid = {**valid, "approved": False}
        result = subprocess.run(command, input=json.dumps(invalid).encode(), capture_output=True, timeout=20)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
