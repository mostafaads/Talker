from contextlib import closing
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from desktop.archive import EvidenceArchive, Manifest, MAX_CHUNK_BYTES, TransferConflict, TransferNotFound
from desktop.usb_archive import import_folder, MAX_MANIFEST_BYTES, MAX_PAYLOAD_BYTES
from test_archive_http import ROOT, running, send


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "usb_archive.json").read_text(encoding="utf-8"))


class UsbArchiveTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        staged = self.root / "phone-staging"
        staged.mkdir()
        self.payload = FIXTURE["payload_utf8"].encode()
        (staged / "manifest.json").write_text(json.dumps(FIXTURE["manifest"]), encoding="utf-8")
        (staged / "payload.bin").write_bytes(self.payload)
        self.folder = self.root / "desktop-copy"
        shutil.copytree(staged, self.folder)
        self.manifest_path = self.folder / "manifest.json"
        self.payload_path = self.folder / "payload.bin"
        self.db = self.root / "archive.sqlite3"
        self.manifest = Manifest(**FIXTURE["manifest"])

    def assert_no_receipt(self):
        with self.assertRaises(TransferNotFound):
            EvidenceArchive(self.db).get_status(self.manifest.transfer_id)

    def test_offline_cli_copy_replay_and_authenticated_restore(self):
        command = [sys.executable, "-m", "desktop.usb_archive", "--folder", str(self.folder),
                   "--archive-db", str(self.db)]
        original_manifest = self.manifest_path.read_bytes()
        # The server only starts after both offline imports have exited.
        receipt = json.loads(subprocess.check_output(command, text=True, timeout=20))
        self.assertEqual(json.loads(subprocess.check_output(command, text=True, timeout=20)), receipt)
        self.assertEqual(receipt["next_offset"], len(self.payload))
        self.assertEqual(receipt["receipt"]["manifest"], FIXTURE["manifest"])
        self.assertEqual(self.manifest_path.read_bytes(), original_manifest)
        self.assertEqual(self.payload_path.read_bytes(), self.payload)
        lookup = {"method": "GET", "path": f"{ROOT}/{self.manifest.transfer_id}"}
        with running(self.root) as port:
            self.assertEqual(send(port, lookup, token=None)["status"], 401)
            self.assertEqual(send(port, lookup), {"status": 200, "json": receipt})
            restored = send(port, {**lookup, "path": lookup["path"] + "/restore"})
            self.assertEqual(restored["status"], 200)
            self.assertEqual(restored["synthetic_utf8"].encode(), self.payload)

    def test_partial_and_changed_copy_leaves_no_transfer(self):
        for bad in (self.payload[:-1], b"!" * len(self.payload)):
            with self.subTest(length=len(bad)):
                self.payload_path.write_bytes(bad)
                with self.assertRaisesRegex(ValueError, "differ"):
                    import_folder(self.folder, self.db)
                self.assert_no_receipt()
        self.payload_path.write_bytes(self.payload)
        self.assertIsNotNone(import_folder(self.folder, self.db).receipt)
        self.payload_path.write_bytes(b"!" * len(self.payload))
        with self.assertRaisesRegex(ValueError, "differ"):
            import_folder(self.folder, self.db)

    def test_bad_copy_preserves_wireless_checkpoint_and_good_copy_completes_it(self):
        archive = EvidenceArchive(self.db)
        archive.start(self.manifest)
        first = self.payload[:4]
        checkpoint = archive.append(self.manifest.transfer_id, 0, first)
        self.payload_path.write_bytes(b"!" * len(self.payload))
        with self.assertRaisesRegex(ValueError, "differ"):
            import_folder(self.folder, self.db)
        self.assertEqual(archive.append(self.manifest.transfer_id, 0, first), checkpoint)
        self.payload_path.write_bytes(self.payload)
        verified = import_folder(self.folder, self.db)
        self.assertEqual(archive.get_status(self.manifest.transfer_id), verified)

        different = b"?" * len(self.payload)
        self.payload_path.write_bytes(different)
        self.manifest_path.write_text(json.dumps(
            dict(FIXTURE["manifest"], sha256=hashlib.sha256(different).hexdigest())
        ), encoding="utf-8")
        with self.assertRaises(TransferConflict):
            import_folder(self.folder, self.db)
        self.assertEqual(archive.get_status(self.manifest.transfer_id), verified)

    def test_rejects_missing_and_unsafe_entries(self):
        self.payload_path.unlink()
        with self.assertRaisesRegex(ValueError, "exactly"):
            import_folder(self.folder, self.db)
        self.payload_path.mkdir()
        with self.assertRaisesRegex(ValueError, "ordinary file"):
            import_folder(self.folder, self.db)
        self.payload_path.rmdir()
        outside = self.root / "outside.bin"
        outside.write_bytes(self.payload)
        os.link(outside, self.payload_path)
        with self.assertRaisesRegex(ValueError, "single link"):
            import_folder(self.folder, self.db)
        self.payload_path.unlink()
        self.payload_path.write_bytes(self.payload)
        with self.assertRaisesRegex(ValueError, "outside"):
            import_folder(self.folder, self.folder / "archive.sqlite3")
        self.assert_no_receipt()

    def test_rejects_oversized_ambiguous_and_path_bearing_manifests(self):
        for body, error in (
            (" " * (MAX_MANIFEST_BYTES + 1), "size"),
            (json.dumps(dict(FIXTURE["manifest"], byte_count=MAX_PAYLOAD_BYTES + 1)), "limit"),
            (json.dumps(dict(FIXTURE["manifest"], path="../outside.bin")), "fields"),
            (json.dumps(FIXTURE["manifest"])[:-1] + ', "byte_count": 37}', "Duplicate"),
        ):
            with self.subTest(error=error):
                self.manifest_path.write_text(body, encoding="utf-8")
                with self.assertRaisesRegex(ValueError, error):
                    import_folder(self.folder, self.db)
                self.assert_no_receipt()

    def test_multichunk_copy_round_trip(self):
        payload = b"x" * MAX_CHUNK_BYTES + self.payload
        self.payload_path.write_bytes(payload)
        self.manifest_path.write_text(json.dumps(
            dict(FIXTURE["manifest"], byte_count=len(payload), sha256=hashlib.sha256(payload).hexdigest())
        ), encoding="utf-8")
        status = import_folder(self.folder, self.db)
        output = self.root / "restored.bin"
        self.assertEqual(EvidenceArchive(self.db).restore(self.manifest.transfer_id, output), status.receipt)
        self.assertEqual(output.read_bytes(), payload)

    def test_signing_lookup_refuses_unverified_or_corrupt_archive(self):
        command = [sys.executable, "-m", "desktop.usb_archive", "--archive-db", str(self.db),
                   "--receipt-for", self.manifest.transfer_id]
        archive = EvidenceArchive(self.db)
        archive.start(self.manifest)
        unverified = subprocess.run(command, capture_output=True, text=True, timeout=20)
        self.assertEqual(unverified.returncode, 1)
        self.assertEqual(unverified.stdout, "")
        self.assertIn("no verified receipt", unverified.stderr)
        import_folder(self.folder, self.db)
        with closing(archive.connect()) as db, db:
            db.execute("UPDATE archive_chunk SET data = ?", (b"?" * len(self.payload),))
        corrupt = subprocess.run(command, capture_output=True, text=True, timeout=20)
        self.assertEqual(corrupt.returncode, 1)
        self.assertEqual(corrupt.stdout, "")
        self.assertIn("differ from the archive manifest", corrupt.stderr)
