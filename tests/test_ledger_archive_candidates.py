from contextlib import closing
import json
from pathlib import Path
import unittest
from unittest.mock import patch
from uuid import uuid4

from desktop.server import connect
from test_ledger_archive import LedgerArchiveFixture
from test_receipt_http import running, send


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "ledger_archive_candidates.json").read_text(encoding="utf-8"))
ROUTE = "/v1/ledger-archive/candidates"


class LedgerArchiveCandidatesTest(LedgerArchiveFixture, unittest.TestCase):
    def ask(self, port, body, *, authenticated=True):
        result = send(port, {"method": "POST", "path": ROUTE, "body": body, "authenticated": authenticated})
        return result["status"], result["body"]

    def test_exact_projection_preserves_sorted_combined_links_and_empty_evidence(self):
        with closing(connect(self.ledger)) as db, db:
            db.execute("INSERT INTO bank_alert_candidates VALUES (?, '{}')", (FIXTURE["bank_evidence_id"],))
            db.execute("INSERT INTO bank_alert_decisions VALUES (?, ?, ?, 'link_existing', ?)",
                       (str(uuid4()), FIXTURE["bank_evidence_id"], self.first["transaction_id"],
                        "2026-07-24T00:00:00Z"))
        with running(self.ledger, self.receipts) as port:
            original = (self.ledger.read_bytes(), self.receipts.read_bytes())
            self.assertEqual(self.ask(port, FIXTURE["request"], authenticated=False), (401, {"error": "unauthorized"}))
            self.assertEqual(self.ask(port, FIXTURE["request"]), (200, FIXTURE["response"]))
            self.assertEqual((self.ledger.read_bytes(), self.receipts.read_bytes()), original)
            with patch("desktop.ledger_export.MAX_LINKS", 1):
                self.assertEqual(self.ask(port, FIXTURE["request"]), (413, {"error": "archive_candidates_too_large"}))

    def test_missing_and_unconfirmed_requests_return_no_partial_results(self):
        known = self.first["transaction_id"]
        unknown = str(uuid4())
        with closing(connect(self.ledger)) as db, db:
            db.execute("PRAGMA ignore_check_constraints = ON")
            db.execute("UPDATE transactions SET status = 'pending' WHERE transaction_id = ?",
                       (self.second["transaction_id"],))
        with running(self.ledger, self.receipts) as port:
            for missing in (unknown, self.second["transaction_id"]):
                with self.subTest(missing=missing):
                    self.assertEqual(self.ask(port, {"transaction_ids": [known, missing]}),
                                     (404, {"error": "archive_candidates_missing"}))

    def test_requests_are_bounded_and_duplicates_rejected(self):
        known = self.first["transaction_id"]
        many = [str(uuid4()) for _ in range(129)]
        with running(self.ledger, self.receipts) as port:
            for ids in ([], [known, known], [known.upper()], [123]):
                with self.subTest(ids=ids):
                    self.assertEqual(self.ask(port, {"transaction_ids": ids}),
                                     (400, {"error": "archive_candidates_invalid"}))
            self.assertEqual(self.ask(port, {"transaction_ids": many[:128]}),
                             (404, {"error": "archive_candidates_missing"}))
            self.assertEqual(self.ask(port, {"transaction_ids": many}),
                             (413, {"error": "archive_candidates_too_large"}))
            self.assertEqual(self.ask(port, {"transaction_ids": ["x" * 8192]}),
                             (400, {"error": "invalid_body_length"}))

    def test_unavailable_receipt_store_never_returns_incomplete_link_sets(self):
        with running(self.ledger) as port:
            self.assertEqual(self.ask(port, FIXTURE["request"]),
                             (503, {"error": "archive_candidates_unavailable"}))
