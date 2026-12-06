from contextlib import closing
from copy import deepcopy
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.archive import EvidenceArchive
from desktop.category_review import CATEGORIES
from desktop.ledger_archive import canonical_records, verify_records
from desktop.receipt_first_seen_categories import load_catalog
from desktop.recovery_snapshot import SnapshotError, create_snapshot, fingerprint, restore_snapshot
from desktop.server import MIGRATIONS, connect, ingest
from test_category_tree import collect, decide
from test_expense_category_assignments import FIXTURE, NODE, V3, seed_tree, write
from test_receipt_item_category_nodes import ITEM, lookup, put, remember, undo
from test_receipt_http import running
from test_receipt_spending_splits import APPROVAL


SPLIT = FIXTURE["split"]
TARGET = SPLIT["transaction_id"]
DECISION = SPLIT["decision_id"]
SUMMARY = "/v2/spending-summary?start=2026-12-06&end=2026-12-06"


def submit(port, body, version=2):
    return write(port, "PUT", f"/v{version}/receipt-split-decisions/{DECISION}", body)


def read(port, version=2):
    return collect(port, f"/v{version}/receipt-spending-splits/{TARGET}")


class CustomSplitsSpendingTest(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.ledger = self.root / "ledger.sqlite3"
        self.receipts = self.root / "receipts.sqlite3"
        self.request = {key: SPLIT[key] for key in ("transaction_id", "evidence_id", "currency", "allocations")}
        self.request["approved"] = True

    def seed_expense(self, row):
        event = {key: row[key] for key in ("amount_minor", "currency", "occurred_at", "category_id")}
        event.update(event_id=str(uuid4()), type="manual_cash", merchant="Synthetic category expense",
                     time_zone="Africa/Cairo")
        if row.get("category_node_id"):
            event["category_node_id"] = row["category_node_id"]
        with patch("desktop.server.uuid4", return_value=UUID(row["transaction_id"])):
            self.assertTrue(ingest(self.ledger, event)[1])

    def seed_linked_receipt(self, port):
        approval = deepcopy(APPROVAL)
        approval["candidate"]["evidence_id"] = SPLIT["evidence_id"]
        self.assertEqual(write(port, "POST", "/v1/receipt-candidates", approval)[0], 201)
        body = {"decision_id": str(uuid4()), "evidence_id": SPLIT["evidence_id"], "transaction_id": TARGET,
                "action": "link_existing", "decided_at": "2026-12-06T12:00:00Z"}
        self.assertEqual(write(port, "POST", "/v1/receipt-decisions", body)[0], 201)

    def seed_target(self, amount):
        row = next(row for row in FIXTURE["expenses"] if row["transaction_id"] == TARGET)
        self.seed_expense(row | {"amount_minor": amount})

    def test_combined_windows_category_release_candidate(self):
        catalog = load_catalog([ITEM | {"product": "Synthetic chocolate", "category_id": "shopping"}], CATEGORIES)
        opts = {"receipt_product_catalog": catalog}
        rule, undo_id = str(uuid4()), str(uuid4())
        choose = remember(category_node_id=NODE)
        expense = FIXTURE["expenses"][0]
        queued = {
            "event_id": str(uuid4()), "type": "manual_cash", "merchant": "Synthetic chocolate",
            "time_zone": "Africa/Cairo", "occurred_at": expense["occurred_at"].replace("+00:00", "Z"),
            **{key: expense[key] for key in ("currency", "amount_minor", "category_id", "category_node_id")},
        }
        with running(self.ledger, self.receipts, **opts) as port:
            revisions = seed_tree(port)
            initial = lookup(port, first_seen=True)["body"]
            self.assertEqual(initial["suggestion"]["category_id"], "shopping")
            self.assertIsNone(initial["suggestion"]["category_node_id"])
            original_rule_ack = put(port, rule, choose)
            self.assertEqual(original_rule_ack["status"], 201)
            custom = lookup(port, first_seen=True)["body"]
            self.assertEqual(custom["suggestion"]["category_node_id"], NODE)
            legacy = lookup(port, version=1, first_seen=True)["body"]["suggestion"]
            self.assertEqual(legacy["category_id"], "groceries")
            self.assertNotIn("category_node_id", legacy)
            self.assertEqual(collect(port, V3)[1]["records"], [])
        frozen = json.dumps(queued)
        with running(self.ledger, self.receipts, **opts) as port:
            # Deliver a previously queued request and then retry its identical payload after losing the ack.
            with patch("desktop.server.uuid4", return_value=UUID(expense["transaction_id"])):
                status, ack = write(port, "POST", "/v2/events", json.loads(frozen))
            self.assertEqual(status, 201)
            self.assertEqual(write(port, "POST", "/v2/events", json.loads(frozen)), (200, ack))
            record, = collect(port, V3)[1]["records"]
            self.assertEqual(record["category_node_id"], NODE)
            for row in FIXTURE["expenses"][1:]:
                if row["kind"] == "expense":
                    self.seed_expense(row)
            self.seed_linked_receipt(port)
            ids = sorted([ack["transaction_id"], TARGET])
            archive_records, hashes = canonical_records(ids, self.ledger, self.receipts, include_receipt_hashes=True)
            self.assertEqual(submit(port, self.request), (201, SPLIT))
            parent = FIXTURE["tree"][1]["node_id"]
            renamed, name_ack = decide(port, {"approved": True, "node_id": parent, "action": "rename",
                                              "label": "Treats", "expected_revision": revisions[parent]})
            self.assertEqual((renamed, name_ack["node"]["label"]), (201, "Treats"))
            self.assertEqual(lookup(port, first_seen=True)["body"]["suggestion"], custom["suggestion"])
            self.assertEqual(decide(port, {"approved": True, "node_id": NODE, "action": "archive",
                                           "expected_revision": revisions[NODE]})[0], 201)
            self.assertEqual(lookup(port, first_seen=True)["body"]["suggestion"],
                             custom["suggestion"] | {"category_node_id": None})
            self.assertEqual(put(port, rule, choose), original_rule_ack | {"status": 200})
            undo_ack = put(port, undo_id, undo(rule))
            self.assertEqual(undo_ack["status"], 201)
            self.assertEqual(lookup(port, first_seen=True)["body"]["suggestion"], initial["suggestion"])
            self.assertEqual(read(port, 1), (200, SPLIT | {"allocations": FIXTURE["legacy_split_allocations"]}))
            self.assertEqual(collect(port, SUMMARY), (200, FIXTURE["expected_summary"]))
            for period in FIXTURE["android_spending_periods"].values():
                path = f"/v2/spending-summary?start={period['start']}&end={period['end']}"
                self.assertEqual(collect(port, path), (200, period))
            ledger = collect(port, V3)[1]
            tree = collect(port)[1]
        archive, snapshot, restored = (self.root / name for name in ("archive.sqlite3", "snapshot", "restored"))
        EvidenceArchive(archive)
        create_snapshot(self.ledger, self.receipts, archive, snapshot)
        restore_snapshot(snapshot, restored)
        restored_db, restored_receipts = restored / "ledger.sqlite3", restored / "receipts.sqlite3"
        with running(restored_db, restored_receipts, **opts) as port:
            self.assertEqual(collect(port, V3)[1], ledger)
            self.assertEqual(collect(port)[1], tree)
            self.assertEqual(write(port, "POST", "/v2/events", json.loads(frozen)), (200, ack))
            self.assertEqual(put(port, undo_id, undo(rule)), undo_ack | {"status": 200})
            self.assertEqual(submit(port, self.request), (200, SPLIT))
            self.assertEqual(collect(port, SUMMARY), (200, FIXTURE["expected_summary"]))
            self.assertEqual(verify_records(archive_records, restored_db, restored_receipts,
                                            include_receipt_hashes=True), hashes)

    def test_summary_rolls_up_original_currencies_and_preserves_archive(self):
        with running(self.ledger, self.receipts) as port:
            revisions = seed_tree(port)
            for row in FIXTURE["expenses"]:
                if row["kind"] == "expense":
                    self.seed_expense(row)
                else:
                    source = str(uuid4())
                    self.assertEqual(write(port, "PUT", f"/v1/income-sources/{source}",
                                           {"label": "Synthetic income"})[0], 201)
                    event = {key: row[key] for key in ("occurred_at", "amount_minor", "currency")}
                    event.update(type="manual_income", label="Synthetic income", income_source_id=source,
                                 event_id=str(uuid4()), time_zone="Africa/Cairo")
                    self.assertTrue(ingest(self.ledger, event)[1])
            self.seed_linked_receipt(port)
            canonical, hashes = canonical_records([TARGET], self.ledger, self.receipts, include_receipt_hashes=True)
            legacy_ledger = collect(port, "/v2/transactions")[1]
            v3_cursor = collect(port, V3)[1]["next_cursor"]
            before = collect(port, SUMMARY)[1]["currencies"]["EGP"]
            self.assertEqual(before["legacy_totals"], {"groceries": 1000, "other": 1800})
            self.assertEqual(submit(port, self.request), (201, SPLIT))
            self.assertEqual(read(port), (200, SPLIT))
            self.assertEqual(read(port, 1), (200, SPLIT | {"allocations": FIXTURE["legacy_split_allocations"]}))
            projected, = collect(port, f"{V3}?after={v3_cursor}")[1]["records"]
            self.assertEqual((projected["transaction_id"], projected["receipt_split_decision_id"]), (TARGET, DECISION))
            self.assertEqual(collect(port, "/v2/transactions")[1], legacy_ledger)
            self.assertEqual(collect(port, SUMMARY), (200, FIXTURE["expected_summary"]))
            self.assertEqual(verify_records(canonical, self.ledger, self.receipts, include_receipt_hashes=True), hashes)
            previous = {"approved": True, "node_id": NODE, "expected_revision": revisions[NODE]}
            renamed, live = decide(port, previous | {"action": "rename", "label": "Dark chocolate"})
            self.assertEqual(renamed, 201)
            self.assertEqual(decide(port, previous | {"action": "archive", "expected_revision": live["revision"]})[0],
                             201)
            self.assertEqual(submit(port, self.request), (200, SPLIT))
            self.assertEqual(collect(port, SUMMARY), (200, FIXTURE["expected_summary"]))
            self.assertEqual(collect(port, SUMMARY, authenticated=False), (401, {"error": "unauthorized"}))
            for query in ("", "?start=2026-12-06", "?start=2026-02-30&end=2026-12-06",
                          "?start=2026-12-07&end=2026-12-06", "?start=2026-12-06&end=2026-12-06&end=2026-12-06"):
                self.assertEqual(collect(port, "/v2/spending-summary" + query),
                                 (400, {"error": "invalid_spending_summary_query"}))
            self.assertEqual(collect(port, "/v2/spending-summary?start=2026-12-07&end=2026-12-07")[1]["currencies"],
                             {})

    def test_validation_single_bucket_and_full_restore(self):
        allocations = FIXTURE["single_bucket_split"]["allocations"]
        request = self.request | {"allocations": allocations}
        with running(self.ledger, self.receipts) as port:
            revisions = seed_tree(port)
            self.seed_target(1000)
            self.assertEqual(submit(port, request), (404, {"error": "receipt_split_target_missing"}))
            self.seed_linked_receipt(port)
            for fields, status, error in [
                ({"category_node_id": str(uuid4())}, 404, "category_node_not_found"),
                ({"category_node_id": NODE}, 400, "receipt_split_invalid"),
                ({"category_id": "other"}, 409, "category_node_fallback_mismatch"),
                ({"subcategory_id": "snacks"}, 400, "receipt_split_invalid"),
                ({"amount_minor": 401}, 422, "receipt_split_sum_mismatch"),
            ]:
                invalid = request | {"allocations": [allocations[0] | fields, allocations[1]]}
                self.assertEqual(submit(port, invalid), (status, {"error": error}))
            self.assertEqual(submit(port, request | {"currency": "EUR"}),
                             (422, {"error": "receipt_split_currency_mismatch"}))
            self.assertEqual(read(port), (404, {"error": "receipt_split_not_found"}))
            self.assertEqual(collect(port, SUMMARY)[1]["currencies"]["EGP"]["legacy_totals"], {"other": 1000})
            status, saved = submit(port, request)
            self.assertEqual(status, 201)
            self.assertEqual(read(port, 1), (409, {"error": "receipt_split_requires_category_tree"}))
            self.assertEqual(submit(port, request | {"allocations": list(reversed(allocations))}),
                             (409, {"error": "receipt_split_conflict"}))
            legacy = request | {"allocations": FIXTURE["legacy_split_allocations"]}
            self.assertEqual(submit(port, legacy, 1), (409, {"error": "receipt_split_conflict"}))
            self.assertEqual(decide(port, {"action": "archive", "approved": True, "node_id": NODE,
                                           "expected_revision": revisions[NODE]})[0], 201)
            summary = collect(port, SUMMARY)[1]
            self.assertEqual(summary["currencies"]["EGP"]["legacy_totals"],
                             FIXTURE["single_bucket_split"]["legacy_totals"])
        archive, snap, restored = (self.root / name for name in ("archive.sqlite3", "snapshot", "restored"))
        EvidenceArchive(archive)
        create_snapshot(self.ledger, self.receipts, archive, snap)
        restore_snapshot(snap, restored)
        with running(restored / "ledger.sqlite3", restored / "receipts.sqlite3") as port:
            self.assertEqual(read(port), (200, saved))
            self.assertEqual(submit(port, request), (200, saved))
            self.assertEqual(collect(port, SUMMARY), (200, summary))
        corrupt = snap / "ledger.sqlite3"
        with closing(connect(corrupt)) as db, db:
            db.execute("UPDATE receipt_split_allocations SET amount_minor = amount_minor + 1 WHERE ordinal = 0")
        manifest = snap / "manifest.json"
        info = json.loads(manifest.read_text(encoding="utf-8"))
        info["files"]["ledger.sqlite3"] = fingerprint(corrupt)
        manifest.write_text(json.dumps(info), encoding="utf-8")
        with self.assertRaisesRegex(SnapshotError, "Cannot verify ledger database"):
            restore_snapshot(snap, self.root / "blocked")

    def test_migrate_schema_13_split_and_replay_legacy(self):
        old_migrations = self.root / "schema13"
        old_migrations.mkdir()
        for path in sorted(MIGRATIONS.glob("*.sql"))[:13]:
            shutil.copyfile(path, old_migrations / path.name)
        expected = SPLIT | {"allocations": FIXTURE["legacy_split_allocations"]}
        with patch("desktop.server.MIGRATIONS", old_migrations), running(self.ledger, self.receipts) as port:
            self.seed_target(1800)
            self.seed_linked_receipt(port)
            with closing(connect(self.ledger)) as db, db:
                db.execute("INSERT INTO receipt_split_decisions VALUES (?, ?, ?, ?, ?)",
                           (DECISION, TARGET, SPLIT["evidence_id"], "EGP", 1800))
                db.executemany("INSERT INTO receipt_split_allocations VALUES (?, ?, ?, ?, ?)", (
                    (DECISION, ordinal, row["category_id"], row["subcategory_id"], row["amount_minor"])
                    for ordinal, row in enumerate(expected["allocations"])
                ))
            cursor = collect(port, V3)[1]["next_cursor"]
        with running(self.ledger, self.receipts) as port:
            self.assertEqual(read(port, 1), (200, expected))
            request = self.request | {"allocations": expected["allocations"]}
            self.assertEqual(submit(port, request, 1), (200, expected))
            v2_projection = [row | {"category_node_id": None} for row in expected["allocations"]]
            self.assertEqual(read(port, 2), (200, expected | {"allocations": v2_projection}))
            self.assertEqual(submit(port, request | {"allocations": v2_projection}),
                             (409, {"error": "receipt_split_conflict"}))
            self.assertEqual(collect(port, f"{V3}?after={cursor}")[1]["records"], [])
