from contextlib import closing
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.archive import EvidenceArchive
from desktop.receipts import ReceiptStore
from desktop.recovery_snapshot import SnapshotError, create_snapshot, fingerprint, restore_snapshot
from desktop.server import MIGRATIONS, connect, decode_cursor
from test_category_tree import collect, decide
from test_receipt_http import FIXTURES, running, send


FIXTURE = json.loads((FIXTURES / "category_expense_rollups.json").read_text(encoding="utf-8"))
ASSIGNMENT = FIXTURE["assignment"]
NEW_EVENT = json.loads((FIXTURES / "manual_cash.json").read_text(encoding="utf-8"))
NODE = FIXTURE["tree"][-1]["node_id"]
TRANSACTION = ASSIGNMENT["transaction_id"]
V3 = "/v3/transactions"


def write(port, method, path, body):
    reply = send(port, {"method": method, "path": path, "body": body})
    return reply["status"], reply["body"]


def event(port, body, version=1):
    return write(port, "POST", f"/v{version}/events", body)


def correct(port, body, version=2, identifier=None):
    return write(port, "PUT", f"/v{version}/category-decisions/{identifier or uuid4()}", body)


def category(port, version=2):
    return collect(port, f"/v{version}/transactions/{TRANSACTION}/category-review")[1]


def seed_tree(port):
    revisions = {}
    for node in FIXTURE["tree"]:
        request = {key: node[key] for key in ("node_id", "parent_id", "label")}
        if node["parent_id"] is None:
            request["legacy_category_id"] = node["legacy_category_id"]
        status, outcome = decide(port, request | {"approved": True, "action": "create",
                                                 "expected_revision": None})
        assert status == 201, outcome
        revisions[node["node_id"]] = outcome["revision"]
    return revisions


class ExpenseCategoryAssignmentsTest(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.ledger = self.root / "ledger.sqlite3"

    def snapshot(self, name):
        receipts, archive = self.root / "receipts.sqlite3", self.root / "archive.sqlite3"
        ReceiptStore(receipts)
        EvidenceArchive(archive)
        return create_snapshot(self.ledger, receipts, archive, self.root / name)

    def test_contract_assignment_legacy_undo_and_archive_replay(self):
        with running(self.ledger) as port:
            tree = seed_tree(port)
            with patch("desktop.server.uuid4", return_value=UUID(TRANSACTION)):
                self.assertEqual(event(port, NEW_EVENT | {"category_id": "groceries"})[0], 201)
            original = {version: collect(port, f"/v{version}/transactions")[1] for version in (1, 2, 3)}
            self.assertEqual(category(port)["category_node_id"], None)
            self.assertEqual(collect(port, V3, authenticated=False), (401, {"error": "unauthorized"}))
            approval = ASSIGNMENT["correct_request"]
            identifier = ASSIGNMENT["correct_id"]
            for fields, expected in [
                ({"approved": False}, (400, "invalid_category_decision")),
                ({"category_node_id": str(uuid4())}, (404, "category_node_not_found")),
                ({"category_id": "shopping"}, (409, "category_node_fallback_mismatch")),
                ({"expected_revision": str(uuid4())}, (409, "category_revision_conflict")),
            ]:
                status, error = correct(port, approval | fields)
                self.assertEqual((status, error["error"]), expected)
            self.assertEqual(correct(port, approval, identifier=identifier), (201, ASSIGNMENT["correct_response"]))
            first_change = collect(port, V3 + "?after=" + original[3]["next_cursor"])[1]
            self.assertEqual(first_change["records"][0]["category_revision"], identifier)
            self.assertEqual(first_change["records"][0]["category_node_id"], NODE)
            for version in (1, 2):
                self.assertEqual(collect(port, f"/v{version}/transactions")[1], original[version])
            self.assertNotIn("category_node_id", category(port, 1))
            legacy = {"transaction_id": TRANSACTION, "action": "correct", "category_id": "groceries",
                      "expected_revision": identifier}
            self.assertEqual(correct(port, legacy, version=1), (400, {"error": "invalid_category_decision"}))
            different = str(uuid4())
            self.assertEqual(correct(port, legacy | {"category_id": "shopping"}, version=1, identifier=different)[0],
                             201)
            parent = FIXTURE["tree"][1]["node_id"]
            for action, node, fields in (("rename", parent, {"label": "Treats"}), ("archive", NODE, {})):
                self.assertEqual(decide(port, {"approved": True, "action": action, "node_id": node,
                                               "expected_revision": tree[node]} | fields)[0], 201)
            self.assertEqual(correct(port, approval, identifier=identifier), (200, ASSIGNMENT["correct_response"]))
            self.assertEqual(category(port)["category_id"], "shopping")
            self.assertEqual(correct(port, approval | {"expected_revision": different}),
                             (409, {"error": "category_node_archived"}))
            self.assertEqual(correct(port, legacy, version=1, identifier=identifier),
                             (409, {"error": "category_decision_id_conflict"}))
            undo = {"transaction_id": TRANSACTION, "action": "undo", "expected_revision": different,
                    "undo_decision_id": different}
            self.assertEqual(correct(port, undo, version=1)[0], 201)
            self.assertEqual(category(port)["category_node_id"], NODE)
            self.assertEqual(collect(port, V3)[1]["records"][0]["category_node_id"], NODE)

    def test_new_cash_exact_replay_and_version_validation(self):
        with running(self.ledger) as port:
            revisions = seed_tree(port)
            body = NEW_EVENT | {"category_id": "groceries", "category_node_id": NODE}
            self.assertEqual(event(port, NEW_EVENT, version=2), (400, {"error": "invalid_event"}))
            self.assertEqual(event(port, body), (400, {"error": "invalid_event"}))
            self.assertEqual(event(port, body | {"category_node_id": str(uuid4())}, version=2),
                             (404, {"error": "category_node_not_found"}))
            self.assertEqual(event(port, body | {"category_id": "shopping"}, version=2),
                             (409, {"error": "category_node_fallback_mismatch"}))
            status, ack = event(port, body, version=2)
            self.assertEqual(status, 201)
            self.assertEqual(set(ack), {"event_id", "transaction_id"})
            self.assertEqual(event(port, NEW_EVENT | {"category_id": "groceries"}),
                             (409, {"error": "event_id_conflict"}))
            clear = {"transaction_id": ack["transaction_id"], "action": "correct", "approved": True,
                     "expected_revision": None, "category_id": "groceries", "category_node_id": None}
            clear_id = str(uuid4())
            self.assertEqual(correct(port, clear, identifier=clear_id)[0], 201)
            self.assertEqual(decide(port, {"approved": True, "action": "archive", "node_id": NODE,
                                           "expected_revision": revisions[NODE]})[0], 201)
            self.assertEqual(event(port, body, version=2), (200, ack))
            self.assertEqual(event(port, body | {"event_id": str(uuid4())}, version=2),
                             (409, {"error": "category_node_archived"}))
            self.assertIsNone(collect(port, V3)[1]["records"][0]["category_node_id"])
            undo = {"transaction_id": ack["transaction_id"], "action": "undo", "approved": True,
                    "expected_revision": clear_id, "undo_decision_id": clear_id}
            undo_id = str(uuid4())
            status, restored = correct(port, undo, identifier=undo_id)
            self.assertEqual(status, 201)
            self.assertEqual(restored["category_node_id"], NODE)
            self.assertIsNone(restored["previous_category_node_id"])
            self.assertEqual(correct(port, undo, identifier=undo_id), (200, restored))
            self.assertEqual(collect(port, V3)[1]["records"][0]["category_node_id"], NODE)

    def test_schema_12_upgrade_keeps_legacy_checkpoints_and_nulls(self):
        old_migrations = self.root / "schema12"
        old_migrations.mkdir()
        for script in sorted(MIGRATIONS.glob("*.sql"))[:12]:
            shutil.copyfile(script, old_migrations / script.name)
        with patch("desktop.server.MIGRATIONS", old_migrations), running(self.ledger) as port:
            status, saved = event(port, NEW_EVENT)
            self.assertEqual(status, 201)
            transaction = saved["transaction_id"]
            decision = str(uuid4())
            request = {"transaction_id": transaction, "action": "correct", "category_id": "shopping",
                       "expected_revision": None}
            with closing(connect(self.ledger)) as db, db:
                db.execute(
                    """INSERT INTO category_decisions
                       (decision_id, transaction_id, action, payload, previous_category_id, category_id, recorded_at)
                       VALUES (?, ?, 'correct', ?, 'uncategorized', 'shopping', ?)""",
                    (decision, transaction, json.dumps(request | {"learn": False}, sort_keys=True,
                                                       separators=(",", ":")), NEW_EVENT["occurred_at"]),
                )
                db.execute("""UPDATE transactions SET category_id = 'shopping', category_revision = ?,
                              active_category_decision_id = ? WHERE transaction_id = ?""",
                           (decision, decision, transaction))
            before = [collect(port, f"/v{version}/transactions")[1] for version in (1, 2)]
        with running(self.ledger) as port:
            for version, legacy in enumerate(before, 1):
                path = f"/v{version}/transactions"
                self.assertEqual(collect(port, path)[1], legacy)
                self.assertEqual(collect(port, path + "?after=" + legacy["next_cursor"])[1]["records"], [])
                self.assertEqual(collect(port, V3 + "?after=" + legacy["next_cursor"]),
                                 (409, {"error": "cursor_reset_required"}))
            v3 = collect(port, V3)[1]
            row, = v3["records"]
            self.assertEqual(row, before[1]["records"][0] | {
                "category_node_id": None, "category_revision": decision, "receipt_split_decision_id": None,
            })
            self.assertEqual(collect(port, "/v2/transactions?after=" + v3["next_cursor"]),
                             (409, {"error": "cursor_reset_required"}))
            status, response = correct(port, request, version=1, identifier=decision)
            self.assertEqual((status, response["category_id"]), (200, "shopping"))
            self.assertNotIn("category_node_id", response)

    def test_restore_replay_and_divergent_v3_anchor(self):
        with running(self.ledger) as port:
            seed_tree(port)
            with patch("desktop.server.uuid4", return_value=UUID(TRANSACTION)):
                self.assertEqual(event(port, NEW_EVENT | {"category_id": "groceries"})[0], 201)
            first = collect(port, V3)[1]["next_cursor"]
        baseline = self.root / "baseline"
        self.snapshot(baseline.name)
        with running(self.ledger) as port:
            request, identifier = ASSIGNMENT["correct_request"], ASSIGNMENT["correct_id"]
            self.assertEqual(correct(port, request, identifier=identifier)[0], 201)
            later = collect(port, V3 + "?after=" + first)[1]["next_cursor"]
        committed = self.root / "committed"
        self.snapshot(committed.name)
        full = self.root / "full"
        restore_snapshot(committed, full)
        with running(full / "ledger.sqlite3") as port:
            self.assertEqual(collect(port, V3 + "?after=" + later)[1]["records"], [])
            self.assertEqual(correct(port, request, identifier=identifier), (200, ASSIGNMENT["correct_response"]))
        old = self.root / "old"
        restore_snapshot(baseline, old)
        with running(old / "ledger.sqlite3") as port:
            self.assertEqual(correct(port, request | {"category_id": "shopping", "category_node_id": None})[0], 201)
            other = collect(port, V3 + "?after=" + first)[1]["next_cursor"]
            self.assertEqual(decode_cursor(later, 3)[1], decode_cursor(other, 3)[1])
            self.assertEqual(collect(port, V3 + "?after=" + later), (409, {"error": "cursor_reset_required"}))
        corrupted = committed / "ledger.sqlite3"
        with closing(connect(corrupted)) as db, db:
            db.execute("UPDATE transactions SET category_id = 'shopping' WHERE transaction_id = ?", (TRANSACTION,))
        manifest = committed / "manifest.json"
        info = json.loads(manifest.read_text(encoding="utf-8"))
        info["files"]["ledger.sqlite3"] = fingerprint(corrupted)
        manifest.write_text(json.dumps(info), encoding="utf-8")
        with self.assertRaisesRegex(SnapshotError, "Cannot verify ledger database"):
            restore_snapshot(committed, self.root / "blocked")
