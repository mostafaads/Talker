from dataclasses import asdict
import json
from pathlib import Path
import tempfile
import unittest
from uuid import uuid4

from desktop.archive import EvidenceArchive, TransferNotFound
from desktop.usb_archive import import_batch


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "usb_archive.json").read_text(encoding="utf-8"))


class UsbArchiveBatchTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.folder = self.root / "copied-batch"
        self.folder.mkdir()
        self.output = self.root / "return"
        self.db = self.root / "archive.sqlite3"
        self.payload = FIXTURE["payload_utf8"].encode()
        self.members = [
            FIXTURE["manifest"],
            dict(FIXTURE["manifest"], transfer_id=str(uuid4()), evidence_id=str(uuid4())),
        ]
        self.index = {"type": "talker.usb.batch.v1", "batch_id": str(uuid4()), "members": self.members}
        self.write_index()
        for member in self.members:
            entry = self.folder / member["transfer_id"]
            entry.mkdir()
            (entry / "manifest.json").write_text(json.dumps(member), encoding="utf-8")
            (entry / "payload.bin").write_bytes(self.payload)

    def write_index(self):
        (self.folder / "batch.json").write_text(json.dumps(self.index), encoding="utf-8")

    def run_batch(self):
        return import_batch(self.folder, self.db, self.output)

    def test_partial_second_member_keeps_first_receipt_for_replay(self):
        first, second = (member["transfer_id"] for member in self.members)
        second_payload = self.folder / second / "payload.bin"
        second_payload.write_bytes(self.payload[:-1])
        with self.assertRaisesRegex(ValueError, f"{second}.*size"):
            self.run_batch()
        archive = EvidenceArchive(self.db)
        before = archive.get_status(first).receipt
        self.assertIsNotNone(before)
        with self.assertRaises(TransferNotFound):
            archive.get_status(second)
        self.assertFalse(self.output.exists())

        second_payload.write_bytes(self.payload)
        result = self.run_batch()
        self.assertEqual(result["batch_id"], self.index["batch_id"])
        self.assertEqual(result["transfer_ids"], [first, second])
        self.assertEqual(archive.get_status(first).receipt, before)
        self.assertEqual(asdict(archive.get_status(second).receipt.manifest), self.members[1])
        self.assertFalse(self.output.exists())

    def test_rejects_duplicate_and_incomplete_parent_membership(self):
        unexpected = self.folder / "unexpected.txt"
        unexpected.touch()
        with self.assertRaisesRegex(ValueError, "folders listed"):
            self.run_batch()
        unexpected.unlink()
        for member in (
            self.members[0],
            dict(self.members[1], evidence_id=self.members[0]["evidence_id"]),
        ):
            with self.subTest(transfer=member["transfer_id"]):
                self.index["members"] = [self.members[0], member]
                self.write_index()
                with self.assertRaisesRegex(ValueError, "Duplicate"):
                    self.run_batch()
        self.index["members"] = self.members
        self.write_index()
        (self.folder / self.members[1]["transfer_id"]).rename(self.root / "not-copied")
        with self.assertRaisesRegex(ValueError, "folders listed"):
            self.run_batch()
        self.assertFalse(self.db.exists())

    def test_rejects_different_child_manifest_and_changed_bytes(self):
        member = self.members[0]
        entry = self.folder / member["transfer_id"]
        path = entry / "manifest.json"
        path.write_text(json.dumps(dict(member, evidence_id=str(uuid4()))), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "differs from its batch"):
            self.run_batch()
        self.assertFalse(self.db.exists())
        path.write_text(json.dumps(member), encoding="utf-8")
        (entry / "payload.bin").write_bytes(b"?" * len(self.payload))
        with self.assertRaisesRegex(ValueError, "Copied bytes differ"):
            self.run_batch()
        self.assertFalse(self.output.exists())

    def test_requires_fresh_output_outside_the_copied_folder(self):
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, "must be new"):
            self.run_batch()
        self.output = self.folder / "return"
        with self.assertRaisesRegex(ValueError, "must be outside"):
            self.run_batch()
        self.assertFalse(self.db.exists())
