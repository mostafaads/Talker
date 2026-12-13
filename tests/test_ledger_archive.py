from contextlib import closing
from copy import deepcopy
from dataclasses import asdict
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.archive import EvidenceArchive, Manifest, TransferConflict, TransferNotFound, TransferUnverified, VerificationFailed
from desktop.ledger_archive import acknowledgement, import_bundle
from desktop.ledger_archive_restore import recover_bundle
from desktop.receipts import ReceiptStore
from desktop.recovery_snapshot import SnapshotError
from desktop.server import connect, ingest, migrate


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "ledger_archive_bundle.json").read_text(encoding="utf-8"))


class LedgerArchiveFixture:
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.folder = self.root / "copied-ledger"
        self.folder.mkdir()
        self.ledger = self.root / "canonical.sqlite3"
        self.receipts = self.root / "receipts.sqlite3"
        self.archive = self.root / "archive.sqlite3"
        self.bundle = deepcopy(FIXTURE["bundle"])
        self.manifest = FIXTURE["manifest"].copy()
        self.first, self.second = self.bundle["records"]
        migrate(self.ledger)
        source = str(uuid4())
        with closing(connect(self.ledger)) as db, db:
            db.execute("INSERT INTO income_sources VALUES (?, ?)", (source, "Synthetic source"))
        events = [
            {"type": "manual_cash", "merchant": "Synthetic expense"},
            {"type": "manual_income", "label": "Synthetic income", "income_source_id": source},
        ]
        for row, event in zip(self.bundle["records"], events):
            event.update({name: row[name] for name in ("event_id", "amount_minor", "currency")})
            event.update(occurred_at="2026-07-23T21:15:00Z", time_zone="Africa/Cairo")
            with patch("desktop.server.uuid4", return_value=UUID(row["transaction_id"])):
                self.assertEqual(ingest(self.ledger, event), (row["transaction_id"], True))
        store = ReceiptStore(self.receipts)
        evidence_id = self.first["evidence_ids"][0]
        store.register(evidence_id, sha256(b"synthetic payload").hexdigest())
        store.link_existing(str(uuid4()), evidence_id, self.first["transaction_id"], "2026-07-24T00:00:00Z")
        self.payload = self.stage(self.bundle)
        self.assertEqual(self.manifest, FIXTURE["manifest"])

    def stage(self, bundle):
        payload = json.dumps(bundle, separators=(",", ":")).encode()
        self.manifest.update(byte_count=len(payload), sha256=sha256(payload).hexdigest())
        (self.folder / "manifest.json").write_text(json.dumps(self.manifest), encoding="utf-8")
        (self.folder / "ledger-bundle.json").write_bytes(payload)
        return payload

    def run_import(self):
        return import_bundle(self.folder, self.ledger, self.receipts, self.archive)


class LedgerArchiveTest(LedgerArchiveFixture, unittest.TestCase):
    def test_offline_cli_replay_and_restore_leave_canonical_files_untouched(self):
        originals = (self.ledger.read_bytes(), self.receipts.read_bytes())
        command = [sys.executable, "-m", "desktop.ledger_archive", "--folder", str(self.folder),
                   "--ledger-db", str(self.ledger), "--receipt-db", str(self.receipts), "--archive-db", str(self.archive)]
        first = json.loads(subprocess.check_output(command, text=True, timeout=20))
        self.assertEqual(first, asdict(self.run_import()))
        self.assertEqual(first["receipt"]["manifest"], self.manifest)
        archive = EvidenceArchive(self.archive)
        with closing(archive.connect()) as db:
            self.assertEqual(db.execute("SELECT count(*) FROM archive_transfer").fetchone()[0], 1)
        restored = self.root / "restored.json"
        archive.restore(self.manifest["transfer_id"], restored)
        self.assertEqual(restored.read_bytes(), self.payload)
        self.assertEqual((self.ledger.read_bytes(), self.receipts.read_bytes()), originals)
        self.assertEqual((self.folder / "ledger-bundle.json").read_bytes(), self.payload)

    def test_modified_amount_currency_date_event_and_links_are_rejected(self):
        changes = {
            "amount_minor": 100,
            "currency": "USD",
            "cairo_date": "2026-07-23",
            "event_id": str(uuid4()),
            "evidence_ids": [],
        }
        originals = (self.ledger.read_bytes(), self.receipts.read_bytes())
        for field, value in changes.items():
            with self.subTest(field=field):
                changed = deepcopy(self.bundle)
                changed["records"][0][field] = value
                self.stage(changed)
                with self.assertRaisesRegex(ValueError, "differs from the confirmed"):
                    self.run_import()
                self.assertFalse(self.archive.exists())
        self.assertEqual((self.ledger.read_bytes(), self.receipts.read_bytes()), originals)

    def test_missing_and_unconfirmed_rows_are_rejected(self):
        missing = deepcopy(self.bundle)
        missing["records"][1]["transaction_id"] = str(uuid4())
        missing["records"].sort(key=lambda row: row["transaction_id"])
        self.stage(missing)
        with self.assertRaisesRegex(ValueError, "missing or unconfirmed"):
            self.run_import()
        self.stage(self.bundle)
        # Simulate an unconfirmed row without changing the canonical schema.
        with closing(connect(self.ledger)) as db, db:
            db.execute("PRAGMA ignore_check_constraints = ON")
            db.execute("UPDATE transactions SET status = 'pending' WHERE transaction_id = ?",
                       (self.second["transaction_id"],))
        with self.assertRaisesRegex(ValueError, "missing or unconfirmed"):
            self.run_import()
        self.assertFalse(self.archive.exists())

    def test_bank_reference_is_required_alongside_receipt_reference(self):
        evidence_id, decision_id = str(uuid4()), str(uuid4())
        with closing(connect(self.ledger)) as db, db:
            db.execute("INSERT INTO bank_alert_candidates VALUES (?, ?)", (evidence_id, "{}"))
            db.execute("INSERT INTO bank_alert_decisions VALUES (?, ?, ?, 'link_existing', ?)",
                       (decision_id, evidence_id, self.first["transaction_id"], "2026-07-24T00:00:00Z"))
        with self.assertRaisesRegex(ValueError, "canonical evidence"):
            self.run_import()
        self.first["evidence_ids"] = sorted([*self.first["evidence_ids"], evidence_id])
        self.stage(self.bundle)
        self.assertEqual(asdict(self.run_import().receipt.manifest), self.manifest)

    def test_tampered_bytes_extra_private_fields_and_misordered_records(self):
        path = self.folder / "ledger-bundle.json"
        path.write_bytes(self.payload + b" ")
        with self.assertRaisesRegex(ValueError, "bytes differ"):
            self.run_import()
        changed = deepcopy(self.bundle)
        changed["records"][0]["label"] = "Synthetic private field"
        self.stage(changed)
        with self.assertRaisesRegex(ValueError, "record fields"):
            self.run_import()
        self.stage({**self.bundle, "records": self.bundle["records"][::-1]})
        with self.assertRaisesRegex(ValueError, "sorted"):
            self.run_import()
        self.assertFalse(self.archive.exists())

    def test_different_bytes_for_verified_identity_conflict(self):
        first = self.run_import()
        payload = json.dumps(self.bundle, indent=2).encode()
        (self.folder / "ledger-bundle.json").write_bytes(payload)
        manifest = dict(self.manifest, byte_count=len(payload), sha256=sha256(payload).hexdigest())
        (self.folder / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
        with self.assertRaises(TransferConflict):
            self.run_import()
        self.assertEqual(EvidenceArchive(self.archive).get_status(self.manifest["transfer_id"]), first)

    def test_rejects_using_canonical_database_for_archive(self):
        with self.assertRaisesRegex(ValueError, "separate from the canonical"):
            import_bundle(self.folder, self.ledger, self.receipts, self.ledger)

    def test_acknowledgement_binds_verified_receipt_and_exact_membership(self):
        status = self.run_import()
        self.folder.rename(self.root / "source-staging")
        args = (self.manifest["transfer_id"], "a" * 64, self.ledger, self.receipts, self.archive)
        claims = acknowledgement(*args)
        self.assertEqual(claims, {
            "type": "talker.usb.ledger.ack.v1",
            "key_id": "a" * 64,
            "bundle_id": self.bundle["bundle_id"],
            "transaction_ids": [self.first["transaction_id"], self.second["transaction_id"]],
            "receipt": asdict(status.receipt),
        })
        self.assertEqual(acknowledgement(*args), claims)
        with closing(connect(self.ledger)) as db, db:
            db.execute("UPDATE transactions SET amount_minor = amount_minor + 1")
        with self.assertRaisesRegex(ValueError, "differs from the confirmed"):
            acknowledgement(*args)

    def test_acknowledgement_rejects_unverified_corrupt_and_nonledger_archive(self):
        archive = EvidenceArchive(self.archive)
        manifest = Manifest(**self.manifest)
        archive.start(manifest)
        args = ("a" * 64, self.ledger, self.receipts, self.archive)
        with self.assertRaises(TransferUnverified):
            acknowledgement(manifest.transfer_id, *args)
        self.run_import()
        with closing(archive.connect()) as db, db:
            db.execute("UPDATE archive_chunk SET data = ?", (b"x" * manifest.byte_count,))
        with self.assertRaises(VerificationFailed):
            acknowledgement(manifest.transfer_id, *args)

        payload = b'{"type":"synthetic-photo"}'
        photo = Manifest(str(uuid4()), str(uuid4()), len(payload), sha256(payload).hexdigest())
        archive.import_complete(photo, BytesIO(payload))
        with self.assertRaisesRegex(ValueError, "ledger bundle fields"):
            acknowledgement(photo.transfer_id, *args)

    @unittest.skipUnless(os.name == "nt" and shutil.which("pwsh"), "Windows PowerShell 7.2 required")
    def test_windows_signer_and_public_fixture(self):
        self.run_import()
        script = Path(__file__).with_name("smoke_usb_ledger_acknowledgement_windows.ps1")
        result = subprocess.run(
            ["pwsh", "-NoProfile", "-File", str(script),
             "-LedgerDb", str(self.ledger), "-ReceiptDb", str(self.receipts), "-ArchiveDb", str(self.archive)],
            capture_output=True, text=True, timeout=30,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def archive_recovery_inputs(self):
        receipt = self.run_import().receipt
        evidence = b"synthetic payload"
        manifest = Manifest(str(uuid4()), self.first["evidence_ids"][0], len(evidence), sha256(evidence).hexdigest())
        evidence_receipt = EvidenceArchive(self.archive).import_complete(manifest, BytesIO(evidence))
        return receipt, evidence_receipt, evidence

    def test_recovery_cli_publishes_verified_copy_without_modifying_sources(self):
        bank_evidence = str(uuid4())
        with closing(connect(self.ledger)) as db, db:
            db.execute("INSERT INTO bank_alert_candidates VALUES (?, '{}')", (bank_evidence,))
            db.execute("INSERT INTO bank_alert_decisions VALUES (?, ?, ?, 'link_existing', ?)",
                       (str(uuid4()), bank_evidence, self.second["transaction_id"], "2026-07-24T00:00:00Z"))
        self.second["evidence_ids"] = [bank_evidence]
        payload = self.stage(self.bundle)
        bundle, receipt, evidence = self.archive_recovery_inputs()
        inputs = (self.archive, self.ledger, self.receipts, self.folder / "ledger-bundle.json")
        original = [path.read_bytes() for path in inputs]
        destination = self.root / "fresh recovery"
        command = [sys.executable, "-m", "desktop.ledger_archive_restore", "--transfer-id", bundle.manifest.transfer_id,
                   "--ledger-db", str(self.ledger), "--receipt-db", str(self.receipts), "--archive-db", str(self.archive),
                   "--destination", str(destination)]
        self.assertEqual(json.loads(subprocess.check_output(command, text=True, timeout=20)),
                         {"restored": True, "evidence_count": 1})
        self.assertEqual({path.name for path in destination.iterdir()},
                         {"evidence", "index.json", "ledger-bundle.json", "manifest.json"})
        self.assertEqual((destination / "ledger-bundle.json").read_bytes(), payload)
        self.assertEqual(json.loads((destination / "manifest.json").read_bytes()), asdict(bundle.manifest))
        index = json.loads((destination / "index.json").read_bytes())
        self.assertEqual(index, {
            "type": "talker.ledger.recovery.v1",
            "ledger_receipt": asdict(bundle),
            "transaction_ids": [record["transaction_id"] for record in self.bundle["records"]],
            "evidence_receipts": [asdict(receipt)],
        })
        self.assertEqual((destination / "evidence" / (receipt.manifest.evidence_id + ".bin")).read_bytes(),
                         evidence)
        self.assertEqual([path.read_bytes() for path in inputs], original)

    def test_recovery_refuses_missing_or_tampered_payload_without_publishing(self):
        bundle = self.run_import().receipt
        destination = self.root / "recover"
        args = (bundle.manifest.transfer_id, self.ledger, self.receipts, self.archive, destination)
        with self.assertRaises(TransferNotFound):
            recover_bundle(*args)
        _, receipt, evidence = self.archive_recovery_inputs()
        archive = EvidenceArchive(self.archive)
        with closing(archive.connect()) as db, db:
            db.execute("UPDATE archive_chunk SET data = ? WHERE transfer_id = ?",
                       (b"x" * len(evidence), receipt.manifest.transfer_id))
        with self.assertRaises(VerificationFailed):
            recover_bundle(*args)
        self.assertFalse(destination.exists())
        self.assertEqual(list(self.root.glob(".talker-ledger-*")), [])

    def test_recovery_refuses_existing_destination_and_path_traversal(self):
        bundle, _, _ = self.archive_recovery_inputs()
        destination = self.root / "exists"
        destination.mkdir()
        sentinel = destination / "keep.txt"
        sentinel.write_bytes(b"keep")
        args = (bundle.manifest.transfer_id, self.ledger, self.receipts, self.archive)
        with self.assertRaises(SnapshotError):
            recover_bundle(*args, destination)
        with self.assertRaisesRegex(ValueError, "traverse"):
            recover_bundle(*args, destination / ".." / "escaped")
        self.assertEqual(sentinel.read_bytes(), b"keep")
        self.assertFalse((self.root / "escaped").exists())
