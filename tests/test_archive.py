from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from dataclasses import replace
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from uuid import uuid4

from desktop.archive import (
    EvidenceArchive, Manifest, MAX_CHUNK_BYTES, OffsetMismatch, TransferConflict, VerificationFailed,
)


FIXTURE = json.loads(
    (Path(__file__).with_name("fixtures") / "archive_transfer.json").read_text(encoding="utf-8")
)


class ArchiveTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.path = self.root / "archive.sqlite3"
        self.archive = EvidenceArchive(self.path)
        self.manifest = Manifest(**FIXTURE["manifest"])
        self.parts = [part.encode("utf-8") for part in FIXTURE["chunks"]]

    def test_manifest_matches_synthetic_bytes_and_resumes_after_reopen(self):
        original = b"".join(self.parts)
        self.assertEqual(len(original), self.manifest.byte_count)
        self.assertEqual(hashlib.sha256(original).hexdigest(), self.manifest.sha256)
        transfer = self.manifest.transfer_id
        self.assertEqual(self.archive.start(self.manifest).next_offset, 0)
        self.assertIsNone(self.archive.append(transfer, 0, self.parts[0]).receipt)
        resumed = EvidenceArchive(self.path)
        checkpoint = resumed.start(self.manifest).next_offset
        self.assertEqual(checkpoint, FIXTURE["first_checkpoint"])
        with self.assertRaises(OffsetMismatch) as incomplete:
            resumed.finish(transfer)
        self.assertEqual(incomplete.exception.next_offset, checkpoint)
        with self.assertRaises(OffsetMismatch) as wrong:
            resumed.append(transfer, checkpoint + 1, self.parts[1])
        self.assertEqual(wrong.exception.next_offset, checkpoint)
        resumed.append(transfer, checkpoint, self.parts[1])
        verified = resumed.finish(transfer)
        self.assertEqual(resumed.finish(transfer), verified)
        self.assertEqual(EvidenceArchive(self.path).start(self.manifest).receipt, verified)
        target = self.root / "restored.bin"
        self.assertEqual(resumed.restore(transfer, target), verified)
        self.assertEqual(target.read_bytes(), original)
        with self.assertRaises(FileExistsError):
            resumed.restore(transfer, target)
        self.assertEqual(target.read_bytes(), original)
        with self.assertRaises(TransferConflict):
            resumed.reset_unverified(transfer)

    def test_concurrent_exact_chunk_replay_does_not_advance_twice(self):
        transfer = self.manifest.transfer_id
        self.archive.start(self.manifest)
        with ThreadPoolExecutor(max_workers=6) as executor:
            results = list(executor.map(
                lambda _: self.archive.append(transfer, 0, self.parts[0]), range(6),
            ))
        self.assertTrue(all(result.next_offset == len(self.parts[0]) for result in results))
        with self.assertRaises(OffsetMismatch):
            self.archive.append(transfer, 0, b"different")

    def test_manifest_conflicts_leave_original_transfer_intact(self):
        self.archive.start(self.manifest)
        for changed in [
            replace(self.manifest, byte_count=self.manifest.byte_count + 1),
            replace(self.manifest, transfer_id=str(uuid4())),
        ]:
            with self.assertRaises(TransferConflict):
                self.archive.start(changed)
        self.assertEqual(self.archive.start(self.manifest).next_offset, 0)
        for offset, data in [(-1, b"x"), (2**63, b"x"), (0, b""), (0, b"x" * (MAX_CHUNK_BYTES + 1))]:
            with self.assertRaises(ValueError):
                self.archive.append(self.manifest.transfer_id, offset, data)
        self.assertEqual(self.archive.start(self.manifest).next_offset, 0)

    def test_corruption_has_no_receipt_and_can_be_retried(self):
        transfer = self.manifest.transfer_id
        self.archive.start(self.manifest)
        self.archive.append(transfer, 0, b"!" * self.manifest.byte_count)
        with self.assertRaises(VerificationFailed):
            self.archive.finish(transfer)
        self.assertIsNone(EvidenceArchive(self.path).start(self.manifest).receipt)
        dest = self.root / "forbidden.bin"
        with self.assertRaises(ValueError):
            self.archive.restore(transfer, dest)
        self.assertFalse(dest.exists())
        self.assertEqual(self.archive.reset_unverified(transfer).next_offset, 0)
        self.archive.append(transfer, 0, b"".join(self.parts))
        self.assertEqual(self.archive.finish(transfer).manifest, self.manifest)

    def test_restore_rejects_damaged_archive_without_publishing_partial_bytes(self):
        transfer = self.manifest.transfer_id
        self.archive.start(self.manifest)
        self.archive.append(transfer, 0, b"".join(self.parts))
        self.archive.finish(transfer)
        with closing(self.archive.connect()) as db, db:
            db.execute("UPDATE archive_chunk SET data = ?", (b"?" * self.manifest.byte_count,))
        target = self.root / "corrupt.bin"
        with self.assertRaises(VerificationFailed):
            self.archive.restore(transfer, target)
        self.assertFalse(target.exists())
