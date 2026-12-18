from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from uuid import uuid4

from desktop.server import connect, ingest, migrate
from test_receipt_http import FIXTURES, running, send


FIXTURE = json.loads((FIXTURES / "receipt_item_learning.json").read_text(encoding="utf-8"))


class ReceiptItemLearningTest(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.ledger = Path(work.name) / "ledger.sqlite3"
        migrate(self.ledger)

    def lookup(self, port, item, authenticated=True):
        return send(port, {"method": "POST", "path": "/v1/receipt-item-suggestions",
                           "body": {"item": item}, "authenticated": authenticated})

    def decide(self, port, step, item=None, *, identifier=None, changes=None, authenticated=True):
        body = step["request"] | {"item": FIXTURE["item"] if item is None else item} | (changes or {})
        return send(port, {"method": "PUT", "path": "/v1/receipt-item-decisions/" + (identifier or step["id"]),
                           "body": body, "authenticated": authenticated})

    def test_remember_conflicts_undo_and_replay_across_restart(self):
        seed = json.loads((FIXTURES / "manual_cash.json").read_text(encoding="utf-8"))
        ingest(self.ledger, seed)
        with closing(connect(self.ledger)) as db:
            original = db.execute("SELECT * FROM transactions").fetchall()
        declined, first, second, undo = FIXTURE["decisions"]
        item, later, distinct = (FIXTURE[key] for key in ("item", "later_item", "distinct_item"))
        empty = {"status": 200, "body": FIXTURE["before_opt_in"]}
        with running(self.ledger) as port:
            self.assertEqual(self.lookup(port, item), empty)
            self.assertEqual(self.decide(port, declined), {"status": 400, "body": declined["response"]})
            self.assertEqual(self.lookup(port, item), empty)
            self.assertEqual(self.decide(port, first), {"status": 201, "body": first["response"]})
            self.assertEqual(self.lookup(port, later), {"status": 200, "body": {
                "revision": first["id"], "suggestion": first["response"]["suggestion"],
            }})
            self.assertEqual(self.lookup(port, distinct), empty)
            self.assertEqual(self.decide(port, second), {"status": 201, "body": second["response"]})
            self.assertEqual(self.decide(port, first, changes={"category_id": "dining"}),
                             {"status": 409, "body": {"error": "receipt_item_decision_conflict"}})
            self.assertEqual(self.decide(port, first, identifier=str(uuid4())), {"status": 409, "body": {
                "error": "receipt_item_revision_conflict", "current_revision": second["id"],
            }})
            self.assertEqual(self.decide(port, undo, changes={"undo_decision_id": first["id"]}),
                             {"status": 409, "body": {"error": "receipt_item_undo_unavailable"}})
            self.assertEqual(self.decide(port, undo), {"status": 201, "body": undo["response"]})
        with running(self.ledger) as port:
            self.assertEqual(self.decide(port, second, later), {"status": 200, "body": second["response"]})
            self.assertEqual(self.decide(port, undo), {"status": 200, "body": undo["response"]})
            self.assertEqual(self.lookup(port, later), {"status": 200, "body": {
                "revision": undo["id"], "suggestion": first["response"]["suggestion"],
            }})
            self.assertEqual(self.lookup(port, distinct), empty)
        with closing(connect(self.ledger)) as db:
            self.assertEqual(db.execute("SELECT * FROM transactions").fetchall(), original)
            keys = db.execute("SELECT DISTINCT item_key, match_type FROM receipt_item_decisions").fetchall()
            self.assertEqual(len(keys), 1)
            self.assertRegex(keys[0][0], r"^[0-9a-f]{64}$")
            self.assertEqual(db.execute("SELECT count(*) FROM receipt_item_decisions").fetchone(), (3,))

    def test_barcode_and_bounded_authenticated_routes(self):
        _, first, _, undo = FIXTURE["decisions"]
        barcode = {"barcode": "4006381333931"}
        invalid = {"status": 400, "body": {"error": "receipt_item_invalid"}}
        unauthorized = {"status": 401, "body": {"error": "unauthorized"}}
        with running(self.ledger) as port:
            self.assertEqual(self.lookup(port, barcode, authenticated=False), unauthorized)
            self.assertEqual(self.decide(port, first, barcode, authenticated=False), unauthorized)
            self.assertEqual(self.decide(port, first, barcode, changes={"approved": False}), invalid)
            self.assertEqual(self.lookup(port, {"barcode": "4006381333932"}), invalid)
            self.assertEqual(self.lookup(port, barcode | FIXTURE["item"]), invalid)
            self.assertEqual(self.lookup(port, {"merchant": "Synthetic Market", "product": "A" * 8192}),
                             {"status": 413, "body": {"error": "receipt_item_too_large"}})
            self.assertEqual(self.lookup(port, {"merchant": "Synthetic Market", "product": "Card 12345678"}),
                             invalid)
            remembered = {"category_id": "groceries", "rule_version": first["id"],
                          "reason": "remembered_barcode"}
            self.assertEqual(self.decide(port, first, barcode), {"status": 201, "body":
                             first["response"] | {"suggestion": remembered}})
            self.assertEqual(self.lookup(port, barcode), {"status": 200, "body": {
                "revision": first["id"], "suggestion": remembered,
            }})
            self.assertEqual(self.lookup(port, FIXTURE["item"]),
                             {"status": 200, "body": FIXTURE["before_opt_in"]})
            self.assertEqual(self.decide(port, undo, barcode, changes={
                "expected_revision": first["id"], "undo_decision_id": first["id"],
            }), {"status": 201, "body": undo["response"] | {"suggestion": None}})
            self.assertEqual(self.lookup(port, barcode), {"status": 200, "body": {
                "revision": undo["id"], "suggestion": None,
            }})

    def test_concurrent_remember_requests_with_same_revision(self):
        _, first, second, _ = FIXTURE["decisions"]
        with running(self.ledger) as port, ThreadPoolExecutor(2) as workers:
            one = workers.submit(self.decide, port, first)
            two = workers.submit(self.decide, port, second, changes={"expected_revision": None})
            results = sorted((one.result(), two.result()), key=lambda result: result["status"])
            self.assertEqual([result["status"] for result in results], [201, 409])
            winner = results[0]["body"]
            self.assertEqual(results[1]["body"], {
                "error": "receipt_item_revision_conflict", "current_revision": winner["decision_id"],
            })
            self.assertEqual(self.lookup(port, FIXTURE["item"]), {"status": 200, "body": {
                "revision": winner["decision_id"], "suggestion": winner["suggestion"],
            }})
