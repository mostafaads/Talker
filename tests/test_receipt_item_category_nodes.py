from contextlib import closing
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import uuid4

from desktop.archive import EvidenceArchive
from desktop.receipt_item_learning import identify
from desktop.receipts import ReceiptStore
from desktop.recovery_snapshot import create_snapshot, restore_snapshot
from desktop.server import MIGRATIONS, connect, ingest
from test_category_tree import collect, create, decide
from test_receipt_http import FIXTURES, running, send


ITEM = {"barcode": "012345678905"}
MERCHANT_ITEM = {"merchant": "Example Market", "product": "Dark chocolate"}


def lookup(port, item=ITEM, *, version=2, first_seen=False, authenticated=True):
    route = "receipt-item-category-suggestions" if first_seen else "receipt-item-suggestions"
    return send(port, {"method": "POST", "path": f"/v{version}/{route}",
                       "body": {"item": item}, "authenticated": authenticated})


def put(port, identifier, body, *, version=2):
    return send(port, {"method": "PUT", "path": f"/v{version}/receipt-item-decisions/{identifier}",
                       "body": body})


def remember(revision=None, **fields):
    return {"action": "remember", "approved": True, "learn": True, "item": ITEM,
            "category_id": "groceries", "expected_revision": revision} | fields


def undo(revision):
    return {"action": "undo", "approved": True, "item": ITEM,
            "expected_revision": revision, "undo_decision_id": revision}


class ReceiptItemCategoryNodesTest(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.ledger = self.root / "ledger.sqlite3"

    def test_validation_precedence_and_legacy_projection(self):
        node, node_revision, rule = (str(uuid4()) for _ in range(3))
        with running(self.ledger) as port:
            event = json.loads((FIXTURES / "manual_cash.json").read_text(encoding="utf-8"))
            ingest(self.ledger, event)
            feeds = [collect(port, path) for path in ("/v1/transactions", "/v2/transactions")]
            self.assertEqual(lookup(port, authenticated=False)["status"], 401)
            self.assertEqual(lookup(port, {"product": "dark chocolate"}, first_seen=True)
                             ["body"]["suggestion"]["category_node_id"], None)
            self.assertEqual(decide(port, create(node, "Chocolate"), node_revision)[0], 201)
            for fields, code, error in [
                ({"category_node_id": "invalid"}, 400, "receipt_item_invalid"),
                ({"category_node_id": str(uuid4())}, 404, "receipt_item_category_not_found"),
                ({"category_node_id": node, "category_id": "shopping"}, 409, "receipt_item_category_mismatch"),
                ({"category_node_id": node, "learn": False}, 400, "receipt_item_opt_in_required"),
            ]:
                response = put(port, rule, remember(**fields))
                self.assertEqual((response["status"], response["body"]["error"]), (code, error))
            self.assertEqual(put(port, rule, remember(category_node_id=node), version=1)["status"], 400)
            self.assertEqual(lookup(port)["body"], {"revision": None, "suggestion": None})
            self.assertEqual(put(port, str(uuid4()), remember(item=MERCHANT_ITEM, category_id="shopping"),
                                 version=1)["status"], 201)
            request = remember(category_node_id=node)
            ack = put(port, rule, request)
            self.assertEqual(ack["status"], 201)
            suggestion = {"category_id": "groceries", "category_node_id": node,
                          "rule_version": rule, "reason": "remembered_barcode"}
            self.assertEqual(ack["body"]["suggestion"], suggestion)
            first = lookup(port, MERCHANT_ITEM | ITEM, first_seen=True)["body"]
            self.assertEqual((first["revision_basis"], first["suggestion"]), ("barcode", suggestion))
            self.assertEqual(lookup(port, version=1)["body"]["suggestion"],
                             {key: value for key, value in suggestion.items() if key != "category_node_id"})
            self.assertEqual(put(port, rule, remember())["body"]["error"], "receipt_item_decision_conflict")
            self.assertEqual([collect(port, path) for path in ("/v1/transactions", "/v2/transactions")], feeds)

    def test_rename_archive_undo_and_exact_replay_after_recovery(self):
        node, initial, rename, archive, first, second, undo_id, last = (str(uuid4()) for _ in range(8))
        newer, undo_archived = str(uuid4()), str(uuid4())
        with running(self.ledger) as port:
            self.assertEqual(decide(port, create(node, "Chocolate"), initial)[0], 201)
            old_request = remember(category_node_id=node)
            old = put(port, first, old_request)
            self.assertEqual(old["status"], 201)
            change = {"approved": True, "action": "rename", "node_id": node,
                      "label": "Treats", "expected_revision": initial}
            self.assertEqual(decide(port, change, rename)[0], 201)
            self.assertEqual(lookup(port)["body"]["suggestion"], old["body"]["suggestion"])
            self.assertEqual(put(port, second, remember(first, category_id="shopping"))["status"], 201)
            undo_request = undo(second)
            restored = put(port, undo_id, undo_request)
            self.assertEqual(restored["status"], 201)
            self.assertEqual(restored["body"]["suggestion"], old["body"]["suggestion"])
            archive_request = {key: value for key, value in change.items() if key != "label"}
            self.assertEqual(decide(port, archive_request | {"action": "archive", "expected_revision": rename},
                                    archive)[0], 201)
            projected = old["body"]["suggestion"] | {"category_node_id": None}
            self.assertEqual(lookup(port)["body"]["suggestion"], projected)
            self.assertEqual(lookup(port, first_seen=True)["body"]["suggestion"], projected)
            rejected = put(port, str(uuid4()), remember(undo_id, category_node_id=node))
            self.assertEqual((rejected["status"], rejected["body"]["error"]),
                             (409, "receipt_item_category_archived"))
            self.assertEqual(put(port, str(uuid4()), remember(first))["body"]["error"],
                             "receipt_item_revision_conflict")
            self.assertEqual(put(port, newer, remember(undo_id, category_id="shopping"))["status"], 201)
            self.assertEqual(put(port, undo_archived, undo(newer))["body"]["suggestion"], projected)
            cleared = put(port, last, undo(first) | {"expected_revision": undo_archived})
            self.assertEqual((cleared["status"], cleared["body"]["suggestion"]), (201, None))
        receipts, archive_db = self.root / "receipts.sqlite3", self.root / "archive.sqlite3"
        ReceiptStore(receipts)
        EvidenceArchive(archive_db)
        snapshot, recovered = self.root / "snapshot", self.root / "recovered"
        create_snapshot(self.ledger, receipts, archive_db, snapshot)
        restore_snapshot(snapshot, recovered)
        with running(recovered / "ledger.sqlite3") as port:
            for identifier, request, original in [(first, old_request, old), (undo_id, undo_request, restored)]:
                replay = put(port, identifier, request)
                self.assertEqual((replay["status"], replay["body"]), (200, original["body"]))
            self.assertEqual(lookup(port)["body"], {"revision": last, "suggestion": None})

    def test_schema_11_rule_keeps_legacy_response_after_migration(self):
        migrations = self.root / "schema11"
        migrations.mkdir()
        for path in sorted(MIGRATIONS.glob("*.sql"))[:11]:
            shutil.copyfile(path, migrations / path.name)
        rule = str(uuid4())
        with patch("desktop.server.MIGRATIONS", migrations), running(self.ledger):
            with closing(connect(self.ledger)) as db, db:
                key, match = identify(ITEM)
                db.execute(
                    """INSERT INTO receipt_item_decisions
                       (decision_id, item_key, match_type, action, category_id, active_rule_id)
                       VALUES (?, ?, ?, 'remember', 'groceries', ?)""", (rule, key, match, rule),
                )
        with running(self.ledger) as port:
            legacy = {"category_id": "groceries", "rule_version": rule, "reason": "remembered_barcode"}
            self.assertEqual(lookup(port, version=1)["body"]["suggestion"], legacy)
            self.assertEqual(lookup(port)["body"]["suggestion"], legacy | {"category_node_id": None})
            replay = put(port, rule, remember(), version=1)
            self.assertEqual((replay["status"], replay["body"]["suggestion"]), (200, legacy))
