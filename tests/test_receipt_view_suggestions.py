from copy import deepcopy
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from uuid import uuid4

from desktop.receipt_sessions import assemble_receipt
from test_receipt_http import running, send


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "receipt_view_suggestions.json").read_text(encoding="utf-8"))


def session(parts, source="camera_photo"):
    return {
        "schema_version": 1, "approved": True, "session_id": str(uuid4()), "source": source,
        "expected_segments": len(parts),
        "segments": [{"segment_id": str(uuid4()), "ordinal": ordinal, "start_row": None, **part}
                     for ordinal, part in enumerate(deepcopy(parts), 1)],
    }


class ReceiptViewSuggestionsTest(unittest.TestCase):
    def test_synthetic_role_fixtures_and_replayed_segments(self):
        for name, case in FIXTURE.items():
            with self.subTest(case=name):
                request = session(case["segments"], "screenshot")
                result = assemble_receipt(request)
                suggestions = result["view_suggestions"]
                self.assertEqual([row["suggested_view"] for row in suggestions], case["views"])
                self.assertEqual([row["ordinal"] for row in suggestions], list(range(1, len(suggestions) + 1)))
                request["segments"].reverse()
                request["segments"].append(deepcopy(request["segments"][0]))
                self.assertEqual(assemble_receipt(request), result)
                if name == "shape_only":
                    self.assertEqual(suggestions[0]["cues"], ["insufficient_cues"])
                if name == "ambiguity_and_conflict":
                    self.assertIn("coverage_conflicts", suggestions[1]["cues"])

    def test_suggested_wide_view_does_not_become_the_assembly_guide(self):
        draft_session = session([
            {"view": "auto", "text": "Merchant: Synthetic Market\nTissues 4 EGP\nChocolate 5 EGP\nTotal 9 EGP"},
            {"view": "auto", "layout": {"coverage": "partial"}, "text": "Soap 3 EGP"},
        ])
        auto = assemble_receipt(draft_session)
        self.assertEqual([entry["suggested_view"] for entry in auto["view_suggestions"]], ["wide", "close"])
        self.assertEqual([row["description"] for row in auto["draft"]["items"]], ["Tissues", "Chocolate", "Soap"])

        draft_session["segments"][0]["view"] = "wide"
        draft_session["segments"][1]["view"] = "close"
        draft_session["segments"][0]["layout"] = {"coverage": "partial"}
        manual = assemble_receipt(draft_session)
        self.assertNotIn("view_suggestions", manual)
        self.assertEqual([row["description"] for row in manual["draft"]["items"]], ["Tissues", "Chocolate"])
        self.assertEqual(manual["issues"][0]["code"], "alignment_uncertain")

    def test_similar_suggested_close_shots_keep_distinct_identical_purchases(self):
        request = session([
            {"view": "auto", "layout": {"coverage": "partial"}, "text": "Chocolate 5 EGP"},
            {"view": "unknown", "layout": {"coverage": "partial"}, "text": "Chocolate 5 EGP\nTotal 10 EGP"},
        ])
        result = assemble_receipt(request)
        self.assertEqual([row["suggested_view"] for row in result["view_suggestions"]], ["close", "close"])
        self.assertEqual([row["description"] for row in result["draft"]["items"]], ["Chocolate", "Chocolate"])
        self.assertEqual(result["draft"]["reconciliation"]["total_remainder_minor"], 0)

    def test_endpoint_accepts_coarse_hints_and_rejects_image_fields(self):
        request = session(FIXTURE["wide_and_close_misleading_order"]["segments"])
        body = {"redacted": True, "session": request}
        route = {"method": "POST", "path": "/v1/receipt-sessions/analyze", "body": body}
        with TemporaryDirectory() as temporary, running(Path(temporary) / "ledger.sqlite3") as port:
            response = send(port, route)
            self.assertEqual(response["status"], 200)
            self.assertEqual(response["body"], assemble_receipt(request))
            request["segments"][0]["layout"]["pixel_width"] = 4000
            self.assertEqual(send(port, route), {"status": 400, "body": {"error": "receipt_session_invalid"}})
