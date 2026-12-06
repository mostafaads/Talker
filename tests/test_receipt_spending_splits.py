from contextlib import closing
from copy import deepcopy
import http.client
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.server import connect, ingest, migrate
from test_category_tree import collect
from test_receipt_http import TOKEN, running, send


FIXTURES = Path(__file__).with_name("fixtures")
FIXTURE = json.loads((FIXTURES / "receipt_spending_splits.json").read_text(encoding="utf-8"))
APPROVAL = next(step["request"]["body"] for step in json.loads(
    (FIXTURES / "receipt_http.json").read_text(encoding="utf-8")
)["steps"] if step.get("request", {}).get("path") == "/v1/receipt-candidates"
    and step.get("response", {}).get("status") == 201)


class ReceiptSpendingSplitsTest(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        root = Path(work.name)
        self.ledger, self.receipts = root / "ledger.sqlite3", root / "receipts.sqlite3"
        self.expense = FIXTURE["expense"]
        self.request = FIXTURE["request"]
        self.decision = FIXTURE["decision_id"]
        self.lookup = "/v1/receipt-spending-splits/" + self.expense["transaction_id"]
        migrate(self.ledger)
        with patch("desktop.server.uuid4", return_value=UUID(self.expense["transaction_id"])):
            self.seed_expense(self.expense)
        for row in FIXTURE["summary"]["unsplit_expenses"]:
            self.seed_expense(row)

    def seed_expense(self, row):
        ingest(self.ledger, {
            "event_id": str(uuid4()), "type": "manual_cash", "merchant": "Synthetic expense",
            "occurred_at": "2026-12-03T10:00:00Z", "time_zone": "Africa/Cairo",
            **{key: row[key] for key in ("category_id", "currency", "amount_minor")},
        })

    def link_receipt(self, port):
        approval = deepcopy(APPROVAL)
        approval["candidate"]["evidence_id"] = self.expense["evidence_id"]
        self.assertEqual(send(port, {"method": "POST", "path": "/v1/receipt-candidates", "body": approval})["status"], 201)
        linked = send(port, {"method": "POST", "path": "/v1/receipt-decisions", "body": {
            "decision_id": str(uuid4()), "evidence_id": self.expense["evidence_id"],
            "transaction_id": self.expense["transaction_id"], "action": "link_existing",
            "decided_at": "2026-12-03T11:00:00Z",
        }})
        self.assertEqual(linked["status"], 201)

    def submit(self, port, body, decision=None):
        result = send(port, {"method": "PUT", "path": "/v1/receipt-split-decisions/" + (decision or self.decision),
                             "body": body})
        return result["status"], result["body"]

    def read(self, port, authenticated=True):
        with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=10)) as client:
            client.request("GET", self.lookup, headers={"Authorization": "Bearer " + TOKEN} if authenticated else {})
            response = client.getresponse()
            return response.status, json.loads(response.read())

    def test_approval_replay_and_lookup_keep_the_total_once(self):
        with closing(connect(self.ledger)) as db:
            original = db.execute("SELECT * FROM transactions ORDER BY transaction_id").fetchall()
        approved = FIXTURE["success_response"]
        with running(self.ledger, self.receipts) as port:
            self.assertEqual(self.read(port, False), (401, {"error": "unauthorized"}))
            self.assertEqual(self.read(port), (404, {"error": "receipt_split_not_found"}))
            self.link_receipt(port)
            legacy = collect(port, "/v2/transactions")[1]
            cursor = collect(port, "/v3/transactions")[1]["next_cursor"]
            self.assertEqual(self.submit(port, self.request), (201, approved))
            self.assertEqual(self.read(port), (200, approved))
            self.assertEqual(collect(port, "/v2/transactions")[1], legacy)
            changed, = collect(port, f"/v3/transactions?after={cursor}")[1]["records"]
            self.assertEqual((changed["transaction_id"], changed["receipt_split_decision_id"]),
                             (self.expense["transaction_id"], self.decision))
        with running(self.ledger, self.receipts) as port:
            self.assertEqual(self.submit(port, self.request), (200, approved))
            cases = FIXTURE["cases"]
            change = cases["changed_replay"]
            self.assertEqual(self.submit(port, self.request | change["replace"]),
                             (change["status"], {"error": change["error"]}))
            second = cases["second_decision"]
            self.assertEqual(self.submit(port, self.request, second["decision_id"]),
                             (second["status"], {"error": second["error"]}))
        with closing(connect(self.ledger)) as db:
            self.assertEqual(db.execute("SELECT * FROM transactions ORDER BY transaction_id").fetchall(), original)
            summary = {}
            for currency, category, amount in db.execute(
                "SELECT currency, category_id, sum(amount_minor) FROM expense_category_contributions GROUP BY 1, 2"
            ):
                summary.setdefault(currency, {})[category] = amount
            self.assertEqual(summary, FIXTURE["summary"]["expected_minor_by_currency_and_category"])
            self.assertEqual({currency: sum(groups.values()) for currency, groups in summary.items()},
                             FIXTURE["summary"]["expected_total_minor_by_currency"])

    def test_invalid_approval_target_currency_and_sum_create_no_split(self):
        with running(self.ledger, self.receipts) as port:
            self.assertEqual(self.submit(port, self.request), (404, {"error": "receipt_split_target_missing"}))
            self.link_receipt(port)
            self.assertEqual(self.submit(port, self.request | {"approved": False}),
                             (400, {"error": "receipt_split_invalid"}))
            for name in ("invalid_currency", "invalid_sum"):
                case = FIXTURE["cases"][name]
                self.assertEqual(self.submit(port, self.request | case["replace"]),
                                 (case["status"], {"error": case["error"]}))
            self.assertEqual(self.read(port), (404, {"error": "receipt_split_not_found"}))
        with closing(connect(self.ledger)) as db:
            self.assertEqual(db.execute("SELECT count(*) FROM receipt_split_decisions").fetchone(), (0,))
            self.assertEqual(db.execute("SELECT count(*) FROM receipt_split_allocations").fetchone(), (0,))

    def test_combined_receipt_review(self):
        session = {
            "schema_version": 1, "approved": True, "session_id": str(uuid4()), "source": "camera_photo",
            "expected_segments": 3,
            "segments": [
                {"segment_id": str(uuid4()), "ordinal": 1, "view": "auto", "start_row": None,
                 "text": "Merchant: Synthetic Market\nTissues 24.50 EGP\nChocolate 7.25 EGP\n"
                         "Chocolate 7.25 EGP\nSubtotal 39.00 EGP\nTax 5.46 EGP\n"
                         "Discount 2.00 EGP\nTotal 42.46 EGP"},
                {"segment_id": str(uuid4()), "ordinal": 2, "view": "auto", "start_row": 2,
                 "layout": {"coverage": "partial"}, "text": "Chocolate 7.25 EGP"},
                {"segment_id": str(uuid4()), "ordinal": 3, "view": "close", "start_row": 3,
                 "text": "Chocolate 7.25 EGP"},
            ],
        }
        analysis_request = {"method": "POST", "path": "/v1/receipt-sessions/analyze",
                            "body": {"redacted": True, "session": session}}
        with running(self.ledger, self.receipts) as port:
            self.link_receipt(port)
            analysis = send(port, analysis_request)
            self.assertEqual(analysis["status"], 200)
            draft = analysis["body"]["draft"]
            self.assertEqual(analysis["body"]["totals_by_currency"], {"EGP": 4246})
            self.assertEqual([item["description"] for item in draft["items"]], ["Tissues", "Chocolate", "Chocolate"])
            self.assertEqual([[ref["ordinal"] for ref in item["sources"]] for item in draft["items"]],
                             [[1], [1, 2], [1, 3]])
            self.assertEqual([guess["suggested_view"] for guess in analysis["body"]["view_suggestions"]],
                             ["wide", "close"])
            self.assertEqual(draft["reconciliation"]["total_remainder_minor"], 0)
            self.assertEqual(self.read(port), (404, {"error": "receipt_split_not_found"}))

            session["segments"][0]["view"] = "wide"
            manual = send(port, analysis_request)
            self.assertEqual(manual["status"], 200)
            self.assertEqual([guess["ordinal"] for guess in manual["body"]["view_suggestions"]], [2])
            self.assertEqual(manual["body"]["draft"]["reconciliation"]["total_remainder_minor"], 0)
            self.assertEqual(len(manual["body"]["draft"]["items"]), 3)

            ambiguous = deepcopy(analysis_request)
            ambiguous_session = ambiguous["body"]["session"]
            ambiguous_session.update(expected_segments=1, segments=[{
                "segment_id": str(uuid4()), "ordinal": 1, "view": "unknown", "start_row": None,
                "text": "Unreadable fragment\nTotal 3.00 EUR\nTotal 4.00 USD",
            }])
            response = send(port, ambiguous)
            self.assertEqual(response["status"], 200)
            self.assertEqual(response["body"]["totals_by_currency"], {})
            self.assertIsNone(response["body"]["view_suggestions"][0]["suggested_view"])

            self.assertEqual(self.submit(port, self.request | {"approved": False}),
                             (400, {"error": "receipt_split_invalid"}))
            self.assertEqual(self.submit(port, self.request), (201, FIXTURE["success_response"]))
            self.assertEqual(self.submit(port, self.request), (200, FIXTURE["success_response"]))
            changed = FIXTURE["cases"]["changed_replay"]
            self.assertEqual(self.submit(port, self.request | changed["replace"]),
                             (409, {"error": "receipt_split_conflict"}))
            self.assertEqual(self.read(port), (200, FIXTURE["success_response"]))
        with closing(connect(self.ledger)) as db:
            self.assertEqual(db.execute(
                "SELECT amount_minor, currency FROM transactions WHERE transaction_id = ?",
                (self.expense["transaction_id"],),
            ).fetchone(), (4246, "EGP"))
            self.assertEqual(db.execute(
                """SELECT category_id, sum(amount_minor) FROM expense_category_contributions
                   WHERE transaction_id = ? GROUP BY category_id ORDER BY category_id""",
                (self.expense["transaction_id"],),
            ).fetchall(), [("groceries", 1646), ("shopping", 2600)])
