from contextlib import closing
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock
from uuid import uuid4

from desktop.receipt_first_seen_categories import ProductCategory, load_catalog
from desktop.server import CATEGORIES, connect, ingest, migrate
from test_receipt_http import FIXTURES, running, send


FIXTURE = json.loads((FIXTURES / "receipt_first_seen_categories.json").read_text(encoding="utf-8"))
ROUTE = "/v1/receipt-item-category-suggestions"


class FirstSeenCategoryTest(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.ledger = Path(work.name) / "ledger.sqlite3"
        self.catalog = load_catalog(FIXTURE["catalog"], CATEGORIES)

    def assess(self, port, body, *, authenticated=True):
        return send(port, {"method": "POST", "path": ROUTE, "body": body, "authenticated": authenticated})

    def decide(self, port, identifier, **body):
        return send(port, {"method": "PUT", "path": f"/v1/receipt-item-decisions/{identifier}",
                           "body": {"approved": True, **body}})

    def test_first_seen_catalog_and_wording_keep_the_ledger_untouched(self):
        migrate(self.ledger)
        seed = json.loads((FIXTURES / "manual_cash.json").read_text(encoding="utf-8"))
        ingest(self.ledger, seed)
        with closing(connect(self.ledger)) as db:
            original = db.execute("SELECT * FROM transactions").fetchall()
        with running(self.ledger, receipt_product_catalog=self.catalog) as port:
            for case in FIXTURE["cases"]:
                with self.subTest(case=case):
                    request = {key: case[key] for key in ("item", "currency") if key in case}
                    response = self.assess(port, request)
                    self.assertEqual(response["status"], 200)
                    data = response["body"]
                    expected_suggestion = None
                    if "category_id" in case:
                        expected_suggestion = {"category_id": case["category_id"], "rule_version": None,
                                               "reason": f"first_seen_{case['source']}"}
                    evidence = [{"source": case["source"], "match": case["match"]}] if "source" in case else []
                    basis = "barcode" if "barcode" in case["item"] else (
                        "merchant_product" if "merchant" in case["item"] else None
                    )
                    self.assertEqual(data, {
                        "status": case["status"], "suggestion": expected_suggestion,
                        "currency": case.get("currency"), "proposed_label": case.get("proposed_label"),
                        "evidence": evidence, "public_lookup": "not_used", "revision": None,
                        "revision_basis": basis,
                    })
            for currency in ("EGP", "USD", "EUR"):
                data = self.assess(port, {"item": {"product": "Dark chocolate"}, "currency": currency})["body"]
                self.assertEqual((data["currency"], data["suggestion"]["category_id"]), (currency, "groceries"))
        with closing(connect(self.ledger)) as db:
            self.assertEqual(db.execute("SELECT * FROM transactions").fetchall(), original)
            self.assertEqual(db.execute("SELECT count(*) FROM receipt_item_decisions").fetchone(), (0,))

    def test_public_lookup_receives_only_one_identifier_and_can_fail(self):
        provider = Mock()
        matched, unavailable = (FIXTURE["public_cases"][key] for key in ("matched", "unavailable"))
        provider.lookup.side_effect = [
            [ProductCategory(**entry) for entry in matched["response"]],
            TimeoutError("Synthetic provider timeout"),
            [],
        ]
        with running(self.ledger, receipt_product_catalog=self.catalog, public_product_lookup=provider) as port:
            for fixture, state in ((matched, "matched"), (unavailable, "unavailable"), (unavailable, "no_match")):
                response = self.assess(port, {"item": fixture["item"], "currency": fixture["currency"]})
                self.assertEqual(response["status"], 200)
                data = response["body"]
                self.assertEqual(data["public_lookup"], state)
                provider.lookup.assert_called_with(**fixture["lookup"])
                if state == "matched":
                    self.assertEqual(data["suggestion"]["category_id"], "groceries")
                    self.assertEqual(data["evidence"], [{"source": "public_lookup", "match": "barcode"}])
                else:
                    self.assertEqual(data["status"], "product_unidentified")
                    self.assertIsNone(data["suggestion"])
            self.assertEqual(self.assess(port, {"item": {"product": "Dark chocolate"}})["body"]["public_lookup"],
                             "not_used")
            self.assertEqual(self.assess(port, {"item": {"product": "Standard pass"}})["body"]["public_lookup"],
                             "not_used")
            self.assertEqual(provider.lookup.call_count, 3)

    def test_remember_precedence_and_undo_restore_first_seen_lookup(self):
        text_identity = {"merchant": "Synthetic Hardware", "product": "Seal"}
        barcode_identity = {"barcode": "20012342"}
        request = {"item": text_identity | barcode_identity}
        text_rule, barcode_rule, undo_barcode, undo_text = (str(uuid4()) for _ in range(4))
        with running(self.ledger, receipt_product_catalog=self.catalog) as port:
            self.assertEqual(self.assess(port, request)["body"]["suggestion"]["category_id"], "groceries")
            self.assertEqual(self.decide(port, text_rule, action="remember", learn=True,
                                         item=text_identity, category_id="transport",
                                         expected_revision=None)["status"], 201)
            response = self.assess(port, request)["body"]
            self.assertEqual((response["revision_basis"], response["revision"]), ("merchant_product", text_rule))
            self.assertEqual(response["suggestion"], {
                "category_id": "transport", "reason": "remembered_merchant_product", "rule_version": text_rule,
            })
            self.assertEqual(self.decide(port, barcode_rule, action="remember", learn=True,
                                         item=barcode_identity, category_id="health",
                                         expected_revision=None)["status"], 201)
            response = self.assess(port, request)["body"]
            self.assertEqual((response["revision_basis"], response["revision"]), ("barcode", barcode_rule))
            self.assertEqual(response["suggestion"], {
                "category_id": "health", "reason": "remembered_barcode", "rule_version": barcode_rule,
            })
        with running(self.ledger, receipt_product_catalog=self.catalog) as port:
            self.assertEqual(self.assess(port, request)["body"]["revision"], barcode_rule)
            self.assertEqual(self.decide(port, undo_barcode, action="undo", item=barcode_identity,
                                         expected_revision=barcode_rule, undo_decision_id=barcode_rule)["status"], 201)
            self.assertEqual(self.assess(port, request)["body"]["revision"], text_rule)
            self.assertEqual(self.decide(port, undo_text, action="undo", item=text_identity, expected_revision=text_rule,
                                         undo_decision_id=text_rule)["status"], 201)
            response = self.assess(port, request)["body"]
            self.assertEqual((response["revision_basis"], response["revision"]), ("barcode", undo_barcode))
            self.assertEqual(response["suggestion"], {
                "category_id": "groceries", "reason": "first_seen_local_catalog", "rule_version": None,
            })

    def test_invalid_or_unauthenticated_requests_never_reach_lookup(self):
        provider = Mock()
        with running(self.ledger, public_product_lookup=provider) as port:
            self.assertEqual(self.assess(port, {"item": {"product": "Tissues"}}, authenticated=False)["status"], 401)
            for body in (
                {"item": {"barcode": "20012345", "product": "Tissues"}},
                {"item": {"merchant": "Synthetic Market", "barcode": "20012342"}},
                {"item": {"product": "Email: fake@example.test"}},
                {"item": {"product": "Tissues", "amount": 100}},
                {"item": {"product": "Tissues"}, "currency": "egp"},
                {"item": {"product": "Tissues"}, "receipt": "synthetic text"},
            ):
                self.assertEqual(self.assess(port, body), {"status": 400, "body": {"error": "receipt_item_invalid"}})
            oversized = self.assess(port, {"item": {"product": "A" * 8192}})
            self.assertEqual(oversized, {"status": 413, "body": {"error": "receipt_item_too_large"}})
            provider.lookup.assert_not_called()
