from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import http.client
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import uuid4

from desktop.archive import EvidenceArchive
from desktop.receipts import ReceiptStore
from desktop.recovery_snapshot import SnapshotError, create_snapshot, fingerprint, restore_snapshot
from desktop.server import MIGRATIONS, connect, ingest, migrate
from test_receipt_http import FIXTURES, TOKEN, running, send


FIXTURE = json.loads((FIXTURES / "receipt_category_tree.json").read_text(encoding="utf-8"))
STEPS = FIXTURE["approval_and_rename"]["steps"]
TREE = "/v1/category-tree"
DECISIONS = "/v1/category-tree-decisions/"


def collect(port, path=TREE, *, authenticated=True):
    with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=10)) as client:
        headers = {"Authorization": f"Bearer {TOKEN}"} if authenticated else {}
        client.request("GET", path, headers=headers)
        reply = client.getresponse()
        return reply.status, json.loads(reply.read())


def decide(port, request, identifier=None, *, authenticated=True):
    response = send(port, {"method": "PUT", "path": DECISIONS + (identifier or str(uuid4())),
                           "body": request, "authenticated": authenticated})
    return response["status"], response["body"]


def create(node, label, parent=None):
    request = {"approved": True, "action": "create", "node_id": node,
               "expected_revision": None, "label": label, "parent_id": parent}
    return request | {"legacy_category_id": "groceries"} if parent is None else request


class CategoryTreeTest(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.ledger = self.root / "ledger.sqlite3"

    def test_fixture_replay_and_independent_paginated_changes(self):
        with running(self.ledger) as port:
            self.assertEqual(collect(port, authenticated=False), (401, {"error": "unauthorized"}))
            self.assertEqual(decide(port, STEPS[1]["request"], authenticated=False),
                             (401, {"error": "unauthorized"}))
            initial = collect(port)[1]
            self.assertEqual(initial["changes"], [])
            self.assertFalse(initial["has_more"])
            acks = []
            for step in STEPS:
                status, body = decide(port, step["request"], step["decision_id"])
                self.assertEqual(status, step["status"], body)
                if status == 201:
                    acks.append(body)
                if status == 200:
                    self.assertEqual(body, acks[-1])
            self.assertEqual(acks[2]["node"]["legacy_category_id"], "groceries")
            self.assertEqual(acks[3]["node"]["label"], "Treats")
            status, first = collect(port, TREE + f"?after={initial['next_cursor']}&limit=2")
            self.assertEqual(status, 200)
            self.assertTrue(first["has_more"])
            _, final = collect(port, TREE + f"?after={first['next_cursor']}&limit=2")
            self.assertFalse(final["has_more"])
            changes = [{"node": ack["node"], "revision": ack["revision"]} for ack in acks]
            self.assertEqual(first["changes"] + final["changes"], changes)
            _, empty = collect(port, TREE + f"?after={final['next_cursor']}")
            self.assertEqual(empty, {**final, "changes": []})
            _, legacy = collect(port, "/v1/transactions")
            self.assertEqual(collect(port, TREE + f"?after={legacy['next_cursor']}"),
                             (409, {"error": "cursor_reset_required"}))
            self.assertEqual(collect(port, f"/v1/transactions?after={final['next_cursor']}"),
                             (409, {"error": "cursor_reset_required"}))
            self.assertEqual(collect(port, TREE + "?after=bad"), (400, {"error": "invalid_cursor"}))
        with running(self.root / "other.sqlite3") as other:
            self.assertEqual(collect(other, TREE + f"?after={final['next_cursor']}"),
                             (409, {"error": "cursor_reset_required"}))

    def test_archive_tombstones_names_and_saved_replay(self):
        root, child, other = (str(uuid4()) for _ in range(3))
        root_revision, child_revision, archived = (str(uuid4()) for _ in range(3))
        with running(self.ledger) as port:
            self.assertEqual(decide(port, create(root, "Food"), root_revision)[0], 201)
            request = create(child, "  Dark   chocolate  ", root)
            status, first = decide(port, request, child_revision)
            self.assertEqual(status, 201)
            self.assertEqual(first["node"]["label"], "Dark chocolate")
            self.assertEqual(decide(port, create(other, "ＤＡＲＫ chocolate", root)),
                             (409, {"error": "category_tree_label_conflict"}))
            archive = {"approved": True, "action": "archive", "node_id": root,
                       "expected_revision": root_revision}
            self.assertEqual(decide(port, archive), (409, {"error": "category_tree_active_children"}))
            before = collect(port)[1]["next_cursor"]
            self.assertEqual(decide(port, archive | {"node_id": child, "expected_revision": child_revision},
                                    archived)[0], 201)
            self.assertEqual(decide(port, request | {"label": "Dark chocolate"}, child_revision), (200, first))
            _, after = collect(port, TREE + f"?after={before}")
            self.assertEqual(after["changes"], [{"node": {**first["node"], "archived": True},
                                                 "revision": archived}])
            self.assertEqual(decide(port, create(other, "Dark chocolate", root)),
                             (409, {"error": "category_tree_label_conflict"}))
            self.assertEqual(decide(port, archive)[0], 201)
            self.assertEqual(decide(port, create(other, "Biscuit", root)),
                             (409, {"error": "category_tree_parent_archived"}))

    def test_bad_fields_depth_and_concurrent_writes(self):
        with running(self.ledger) as port:
            for label in ("", "Food/Chocolate", "Food／Chocolate", "Food\x00", "A" * 81):
                self.assertEqual(decide(port, create(str(uuid4()), label)),
                                 (400, {"error": "category_tree_invalid"}))
            self.assertEqual(decide(port, create(str(uuid4()), "Missing parent", str(uuid4()))),
                             (404, {"error": "category_tree_node_not_found"}))
            self.assertEqual(decide(port, create(str(uuid4()), "A" * 8192)),
                             (413, {"error": "category_tree_too_large"}))
            parent = None
            for depth in range(1, 10):
                node = str(uuid4())
                self.assertEqual(decide(port, create(node, f"Node {depth}", parent))[0],
                                 201 if depth <= 8 else 400)
                parent = node
            revisions = [str(uuid4()), str(uuid4())]
            with ThreadPoolExecutor(2) as pool:
                replies = list(pool.map(lambda revision: decide(port, create(str(uuid4()), "Tea"), revision),
                                        revisions))
            self.assertEqual(sorted(status for status, _ in replies), [201, 409])

    def test_schema_10_upgrade_and_snapshot_restore_preserve_legacy_and_tree(self):
        old_scripts = self.root / "migrations"
        old_scripts.mkdir()
        for migration in sorted(MIGRATIONS.glob("*.sql"))[:10]:
            shutil.copyfile(migration, old_scripts / migration.name)
        with patch("desktop.server.MIGRATIONS", old_scripts):
            migrate(self.ledger)
            with closing(connect(self.ledger)) as db:
                self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (10,))
            event = json.loads((FIXTURES / "manual_cash.json").read_text(encoding="utf-8"))
            ingest(self.ledger, event)
            with running(self.ledger) as port:
                before = [collect(port, path) for path in ("/v1/transactions", "/v2/transactions")]
        root, revision = str(uuid4()), str(uuid4())
        with running(self.ledger) as port:
            self.assertEqual(collect(port)[1]["changes"], [])
            self.assertEqual(decide(port, create(root, "Food"), revision)[0], 201)
            self.assertEqual([collect(port, path) for path in ("/v1/transactions", "/v2/transactions")], before)
            tree = collect(port)[1]
            self.assertEqual(collect(port, TREE + f"?after={tree['next_cursor']}")[1]["changes"], [])
        with closing(connect(self.ledger)) as db:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (13,))
            self.assertEqual(db.execute("SELECT count(*) FROM receipt_item_decisions").fetchone(), (0,))
        receipts, archive = self.root / "receipt.sqlite3", self.root / "archive.sqlite3"
        ReceiptStore(receipts)
        EvidenceArchive(archive)
        snapshot, restored = self.root / "snapshot", self.root / "restored"
        create_snapshot(self.ledger, receipts, archive, snapshot)
        restore_snapshot(snapshot, restored)
        with running(restored / "ledger.sqlite3") as port:
            self.assertEqual(collect(port)[1], tree)
            self.assertEqual([collect(port, path) for path in ("/v1/transactions", "/v2/transactions")], before)
            self.assertEqual(decide(port, create(root, "Food"), revision)[0], 200)
        corrupt = snapshot / "ledger.sqlite3"
        with closing(connect(corrupt)) as db, db:
            db.execute("UPDATE category_tree_nodes SET depth = 2")
        manifest_file = snapshot / "manifest.json"
        manifest = json.loads(manifest_file.read_text(encoding="utf-8"))
        manifest["files"]["ledger.sqlite3"] = fingerprint(corrupt)
        manifest_file.write_text(json.dumps(manifest), encoding="utf-8")
        blocked = self.root / "invalid-restored"
        with self.assertRaisesRegex(SnapshotError, "Cannot verify ledger database"):
            restore_snapshot(snapshot, blocked)
        self.assertFalse(blocked.exists())
