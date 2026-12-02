from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import json
from pathlib import Path
import tempfile
import unittest

from desktop.receipts import ReceiptConflict, ReceiptStore, extract_receipt, matching_proposals
from desktop.server import connect, ingest, migrate


FIXTURES = Path(__file__).with_name("fixtures")
FIXTURE = json.loads((FIXTURES / "receipt_candidates.json").read_text(encoding="utf-8"))


class ReceiptPipelineTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.store = ReceiptStore(self.root / "evidence.sqlite3")

    def test_synthetic_transcripts_produce_only_expected_fields(self):
        for name, case in FIXTURE["cases"].items():
            with self.subTest(name=name):
                extracted = extract_receipt(case["synthetic_ocr"])
                if case["candidate"] is None:
                    self.assertTrue(all(value is None for value in extracted.values()))
                else:
                    self.assertEqual(extracted, case["candidate"]["extraction"])

    def test_conflicting_totals_and_unpriced_values_stay_unknown(self):
        for text in [
            "Synthetic Shop | Total EGP 10 | Total USD 10",
            "Synthetic Shop | Total 10.00 | Tax 2.00",
            "Synthetic Shop | Subtotal EGP 10 | Paid EGP 10",
        ]:
            self.assertTrue(all(value is None for value in extract_receipt(text).values()))
        details = extract_receipt("Card 1234 5678 1234 5678 | Total EGP 10 | Tax USD 5")
        self.assertIsNone(details["merchant"])
        self.assertIsNone(details["tax_minor"])

    def test_byte_replay_survives_concurrency_and_restart(self):
        first = FIXTURE["cases"]["camera_receipt"]["candidate"]
        alias = FIXTURE["cases"]["blurry_camera"]["candidate"]
        original_id, digest = first["evidence_id"], first["sha256"]
        self.assertEqual(self.store.register(original_id, digest), (original_id, True))
        with ThreadPoolExecutor(max_workers=6) as pool:
            answers = list(pool.map(lambda _: self.store.register(alias["evidence_id"], digest), range(6)))
        self.assertEqual(answers, [(original_id, False)] * 6)
        reopened = ReceiptStore(self.store.path)
        with self.assertRaises(ReceiptConflict):
            reopened.register(alias["evidence_id"], alias["sha256"])
        with self.assertRaises(ReceiptConflict):
            reopened.register(original_id, alias["sha256"])
        self.assertEqual(reopened.register(alias["evidence_id"], digest), (original_id, False))

    def test_matching_and_decisions_link_distinct_evidence_without_creating_expenses(self):
        path = self.root / "ledger.sqlite3"
        migrate(path)
        seed = json.loads((FIXTURES / "manual_cash.json").read_text(encoding="utf-8"))
        seed.update(merchant="Synthetic Market", occurred_at="2026-12-01T08:05:00Z")
        transaction, _ = ingest(path, seed)
        row = {"transaction_id": transaction, "merchant": seed["merchant"],
               "local_date": "2026-12-01", "currency": "EGP", "amount_minor": 29705,
               "status": "confirmed"}
        rows = [row, {**row, "merchant": "Other", "transaction_id": "wrong"},
                {**row, "status": "pending", "transaction_id": "pending"}]
        for name, decision in zip(("camera_receipt", "screenshot_same_purchase"),
                                  FIXTURE["confirmed_links"]["decisions"], strict=True):
            candidate = FIXTURE["cases"][name]["candidate"]
            self.assertEqual(matching_proposals(candidate["extraction"], rows), [transaction])
            self.assertEqual(
                matching_proposals(candidate["extraction"], [row, {**row, "transaction_id": "other"}]),
                sorted([transaction, "other"]),
            )
            self.assertEqual(
                matching_proposals({**candidate["extraction"], "receipt_date": None}, rows), [],
            )
            self.store.register(candidate["evidence_id"], candidate["sha256"])
            values = decision["decision_id"], candidate["evidence_id"], transaction, decision["decided_at"]
            self.assertTrue(self.store.link_existing(*values))
            self.assertFalse(self.store.link_existing(*values))
            with self.assertRaises(ReceiptConflict):
                self.store.link_existing(*values[:3], "2026-12-01T08:31:00Z")

        with closing(connect(path)) as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM transactions").fetchone(), (1,))
        with closing(self.store.connect()) as db:
            self.assertEqual(db.execute(
                "SELECT COUNT(DISTINCT evidence_id), COUNT(DISTINCT transaction_id) FROM receipt_link"
            ).fetchone(), (2, 1))
