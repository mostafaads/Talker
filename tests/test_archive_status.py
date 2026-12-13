from contextlib import closing
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from uuid import uuid4

from desktop.archive import EvidenceArchive, Manifest


PAYLOAD = b"Synthetic archive status payload"


class ArchiveStatusTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.receipt = self.root / "receipt-archive.sqlite3"
        self.ledger = self.root / "ledger-archive.sqlite3"

    def command(self, limit):
        return [sys.executable, "-m", "desktop.archive_status", "--receipt-archive-db", str(self.receipt),
                "--ledger-archive-db", str(self.ledger), "--limit", str(limit)]

    def report(self, limit=20):
        raw = subprocess.check_output(self.command(limit), text=True, timeout=20)
        self.assertNotIn("sqlite", raw)
        self.assertNotIn("Synthetic archive status payload", raw)
        return json.loads(raw)

    def register(self, path):
        manifest = Manifest(str(uuid4()), str(uuid4()), len(PAYLOAD), sha256(PAYLOAD).hexdigest())
        EvidenceArchive(path).start(manifest)
        return manifest.transfer_id

    def test_empty_and_absent_stores_are_distinct_and_no_file_is_created(self):
        EvidenceArchive(self.receipt)
        self.assertEqual(self.report(), {
            "receipt": {"available": True, "transfers": []},
            "ledger": {"available": False, "transfers": []},
        })
        self.assertFalse(self.ledger.exists())

    def test_separate_stores_preserve_progress_and_verified_state_after_reopen(self):
        partial = self.register(self.receipt)
        verified = self.register(self.ledger)
        EvidenceArchive(self.receipt).append(partial, 0, PAYLOAD[:8])
        archive = EvidenceArchive(self.ledger)
        archive.append(verified, 0, PAYLOAD)
        receipt = archive.finish(verified)
        original_files = [path.read_bytes() for path in (self.receipt, self.ledger)]
        first = self.report()
        self.assertEqual(first, {
            "receipt": {"available": True, "transfers": [{
                "transfer_id": partial, "bytes_received": 8, "bytes_total": len(PAYLOAD),
                "state": "incomplete", "verified_at": None,
            }]},
            "ledger": {"available": True, "transfers": [{
                "transfer_id": verified, "bytes_received": len(PAYLOAD), "bytes_total": len(PAYLOAD),
                "state": "verified", "verified_at": receipt.verified_at,
            }]},
        })
        self.assertEqual(self.report(), first)
        self.assertEqual([path.read_bytes() for path in (self.receipt, self.ledger)], original_files)
        EvidenceArchive(self.receipt).append(partial, 8, PAYLOAD[8:])
        current = self.report()["receipt"]["transfers"][0]
        self.assertEqual(current["bytes_received"], len(PAYLOAD))
        self.assertEqual(current["state"], "incomplete")

    def test_limit_is_stable_and_a_damaged_store_is_unavailable(self):
        older = self.register(self.receipt)
        newer = self.register(self.receipt)
        self.assertEqual([row["transfer_id"] for row in self.report(2)["receipt"]["transfers"]], [newer, older])
        self.assertEqual([row["transfer_id"] for row in self.report(1)["receipt"]["transfers"]], [newer])
        result = subprocess.run(self.command(101), capture_output=True, text=True, timeout=20)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("--limit must be between 1 and 100", result.stderr)
        self.ledger.write_bytes(b"invalid archive")
        self.assertEqual(self.report()["ledger"], {"available": False, "transfers": []})
        # A malformed receipt timestamp must not leak arbitrary database text.
        with closing(EvidenceArchive(self.receipt).connect()) as db, db:
            db.execute("UPDATE archive_transfer SET verified_at = 'private value' WHERE transfer_id = ?", (newer,))
        self.assertEqual(self.report()["receipt"], {"available": False, "transfers": []})
