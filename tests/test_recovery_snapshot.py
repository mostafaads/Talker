from contextlib import closing
from hashlib import sha256
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from uuid import uuid4

from desktop.archive import EvidenceArchive, Manifest
from desktop.receipts import ReceiptStore
from desktop.recovery_snapshot import SnapshotError, create_snapshot, fingerprint, restore_snapshot, verify_snapshot
from desktop.server import connect, ingest, migrate


FIXTURES = Path(__file__).with_name("fixtures")


class RecoverySnapshotTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.ledger = self.root / "source-ledger.sqlite3"
        self.receipts = self.root / "source-receipts.sqlite3"
        self.archive = self.root / "source-archive.sqlite3"
        self.snapshot = self.root / "snapshot"
        self.restored = self.root / "restored"
        migrate(self.ledger)
        self.event = json.loads((FIXTURES / "manual_cash.json").read_text(encoding="utf-8"))
        self.transaction = ingest(self.ledger, self.event)[0]
        self.payload = b"Talker synthetic recovery payload."
        self.transfer = str(uuid4())
        self.evidence = str(uuid4())
        digest = sha256(self.payload).hexdigest()
        receipts = ReceiptStore(self.receipts)
        receipts.register(self.evidence, digest)
        receipts.link_existing(str(uuid4()), self.evidence, self.transaction, "2026-12-01T00:00:00Z")
        archive = EvidenceArchive(self.archive)
        archive.start(Manifest(self.transfer, self.evidence, len(self.payload), digest))
        archive.append(self.transfer, 0, self.payload)
        archive.finish(self.transfer)

    def create(self):
        create_snapshot(self.ledger, self.receipts, self.archive, self.snapshot)

    def assert_no_staging(self):
        self.assertEqual(list(self.root.glob(".talker-recovery-*")), [])

    def command(self, *args):
        return subprocess.run([sys.executable, "-m", "desktop.recovery_snapshot", *map(str, args)],
                              capture_output=True, text=True, timeout=20, check=False)

    def test_cli_round_trip_preserves_rows_links_and_original_files(self):
        original_files = {path: fingerprint(path) for path in (self.ledger, self.receipts, self.archive)}
        create = self.command("create", "--ledger", self.ledger, "--receipts", self.receipts,
                              "--archive", self.archive, "--destination", self.snapshot)
        self.assertEqual(create.returncode, 0, create.stderr)
        verify = self.command("verify", self.snapshot)
        self.assertEqual(verify.returncode, 0, verify.stderr)
        restore = self.command("restore", self.snapshot, "--destination", self.restored)
        self.assertEqual(restore.returncode, 0, restore.stderr)
        verify_snapshot(self.restored)
        with closing(sqlite3.connect(self.restored / "ledger.sqlite3")) as db:
            self.assertEqual(db.execute("SELECT transaction_id, event_id FROM transactions").fetchall(),
                             [(self.transaction, self.event["event_id"])])
        with closing(sqlite3.connect(self.restored / "receipts.sqlite3")) as db:
            self.assertEqual(db.execute("SELECT evidence_id, transaction_id FROM receipt_link").fetchall(),
                             [(self.evidence, self.transaction)])
        output = self.root / "recovered-synthetic.bin"
        EvidenceArchive(self.restored / "archive.sqlite3").restore(self.transfer, output)
        self.assertEqual(output.read_bytes(), self.payload)
        self.assertEqual({path: fingerprint(path) for path in original_files}, original_files)
        self.assert_no_staging()

    def test_committed_wal_is_included_without_a_snapshot_sidecar(self):
        with closing(connect(self.ledger)) as db:
            db.execute("BEGIN")
            db.execute("SELECT count(*) FROM transactions").fetchone()
            event = {**self.event, "event_id": str(uuid4())}
            new_transaction = ingest(self.ledger, event)[0]
            self.assertTrue(Path(f"{self.ledger}-wal").is_file())
            self.create()
        self.assertEqual({path.name for path in self.snapshot.iterdir()},
                         {"manifest.json", "ledger.sqlite3", "receipts.sqlite3", "archive.sqlite3"})
        with closing(sqlite3.connect(self.snapshot / "ledger.sqlite3")) as db:
            self.assertEqual(db.execute("SELECT transaction_id FROM transactions WHERE event_id = ?",
                                        (event["event_id"],)).fetchone(), (new_transaction,))

    def test_hash_and_database_tampering_fail_without_publishing(self):
        self.create()
        archive = self.snapshot / "archive.sqlite3"
        archive.write_bytes(b"synthetic damaged database")
        with self.assertRaisesRegex(SnapshotError, "SHA-256"):
            verify_snapshot(self.snapshot)
        with self.assertRaisesRegex(SnapshotError, "SHA-256"):
            restore_snapshot(self.snapshot, self.restored)
        manifest = self.snapshot / "manifest.json"
        entries = json.loads(manifest.read_text())
        entries["files"][archive.name] = fingerprint(archive)
        manifest.write_text(json.dumps(entries), encoding="utf-8")
        with self.assertRaisesRegex(SnapshotError, "verify archive"):
            restore_snapshot(self.snapshot, self.restored)
        self.assertFalse(self.restored.exists())
        self.assert_no_staging()

    def test_missing_input_and_partial_set_do_not_publish(self):
        self.archive.unlink()
        with self.assertRaisesRegex(SnapshotError, "Missing archive database"):
            self.create()
        self.assertFalse(self.snapshot.exists())
        self.assert_no_staging()
        EvidenceArchive(self.archive)
        self.create()
        (self.snapshot / "receipts.sqlite3").unlink()
        with self.assertRaisesRegex(SnapshotError, "incomplete"):
            restore_snapshot(self.snapshot, self.restored)
        self.assertFalse(self.restored.exists())
        self.assert_no_staging()

    def test_existing_destination_and_nested_restore_are_rejected(self):
        self.create()
        with self.assertRaisesRegex(SnapshotError, "already exists"):
            self.create()
        self.restored.mkdir()
        with self.assertRaisesRegex(SnapshotError, "already exists"):
            restore_snapshot(self.snapshot, self.restored)
        with self.assertRaisesRegex(SnapshotError, "outside the snapshot"):
            restore_snapshot(self.snapshot, self.snapshot / "nested")
        self.assertEqual(list(self.restored.iterdir()), [])
        verify_snapshot(self.snapshot)
        self.assert_no_staging()

    def test_copy_failure_cleans_partial_staging(self):
        self.create()
        real_copy = shutil.copyfile

        def fail_second(source, destination):
            if destination.name == "receipts.sqlite3":
                self.assertTrue((destination.parent / "ledger.sqlite3").is_file())
                raise OSError("synthetic write failure")
            return real_copy(source, destination)

        with patch("desktop.recovery_snapshot.shutil.copyfile", side_effect=fail_second):
            with self.assertRaises(OSError):
                restore_snapshot(self.snapshot, self.restored)
        self.assertFalse(self.restored.exists())
        verify_snapshot(self.snapshot)
        self.assert_no_staging()
