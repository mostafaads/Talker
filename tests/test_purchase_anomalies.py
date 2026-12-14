from contextlib import closing
from datetime import timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from uuid import uuid4

from desktop.purchase_anomalies import PurchaseAnomaly, purchase_anomalies
from desktop.server import connect, ingest, migrate
import test_bank_reconciliation as bank


# The original proposal supplies these values for the synthetic fixture only.
POLICY = {"window": timedelta(minutes=30), "repeated_count": 3, "frequency_count": 5}


class PurchaseAnomalyTest(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.database = Path(scratch.name) / "ledger.sqlite3"
        migrate(self.database)

    def expense(self, minute, amount, *, late=False):
        instant = "00.000001" if late else "00"
        event = {"event_id": str(uuid4()), "type": "manual_cash", "merchant": "Synthetic store",
                 "occurred_at": f"{bank.DAY}T08:{minute:02d}:{instant}Z", "time_zone": "Africa/Cairo",
                 "amount_minor": amount, "currency": "EGP"}
        identifier, created = ingest(self.database, event)
        self.assertTrue(created)
        return identifier, event

    def findings(self):
        with closing(connect(self.database)) as db:
            db.execute("PRAGMA query_only = ON")
            return purchase_anomalies(db, **POLICY)

    def test_both_thresholds_include_the_exact_boundary_and_preserve_distinct_purchases(self):
        first, _ = self.expense(0, 12000)
        fourth, _ = self.expense(20, 8000)
        second, _ = self.expense(5, 7000)
        third, _ = self.expense(10, 12000)
        self.assertEqual(self.findings(), [])
        last, _ = self.expense(30, 12000)
        self.assertEqual(self.findings(), [
            PurchaseAnomaly("repeated_amount", (first, third, last)),
            PurchaseAnomaly("high_frequency", (first, second, third, fourth, last)),
        ])
        with closing(connect(self.database)) as db:
            self.assertEqual(db.execute("SELECT count(*), sum(amount_minor) FROM transactions").fetchone(),
                             (5, 51000))
            self.assertEqual(purchase_anomalies(db, **(POLICY | {"window": timedelta(minutes=29)})), [])

    def test_just_outside_window_and_equal_minor_units_in_other_currency(self):
        self.expense(0, 12000)
        self.expense(5, 7000)
        self.expense(10, 12000)
        self.expense(20, 8000)
        last, _ = self.expense(30, 12000, late=True)
        self.assertEqual(self.findings(), [])
        with closing(connect(self.database)) as db, db:
            # Represent a canonical non-EGP purchase in the synthetic ledger.
            db.execute("UPDATE transactions SET currency = 'USD' WHERE transaction_id = ?", (last,))
            self.assertEqual(purchase_anomalies(db, **(POLICY | {"window": timedelta(minutes=31)})), [
                PurchaseAnomaly("high_frequency", tuple(row[0] for row in db.execute(
                    "SELECT transaction_id FROM transactions ORDER BY occurred_at, transaction_id"
                ))),
            ])

    def test_replayed_purchase_decline_transfer_and_reversal_do_not_inflate_counts(self):
        helper = bank.BankReconciliationTest()
        with bank.running(self.database, bank.CONFIG) as port:
            helper.expense(port, 12000, bank.IDS["otherOriginal"])
            self.expense(1, 12000)
            replay_id, event = self.expense(2, 7000)
            self.expense(3, 8000)
            self.assertEqual(ingest(self.database, event), (replay_id, False))
            self.assertEqual(self.findings(), [])
            helper.submit(port, bank.candidate(kind="declined", amount=12000))
            helper.submit(port, bank.candidate(kind="purchase", amount=12000))
            reversal = helper.submit(port, bank.candidate(kind="reversal", amount=12000))
            debit = helper.submit(port, bank.candidate(bank.DEBIT, "transfer_leg", 12000, direction="out"))
            credit = helper.submit(port, bank.candidate(bank.CREDIT, "transfer_leg", 12000, direction="in"))
            self.assertEqual(self.findings(), [])
            self.assertEqual(helper.reconcile(port, {
                "action": "confirm_reversal", "original_transaction_id": bank.IDS["otherOriginal"],
                "evidence_id": reversal, "occurred_at": bank.DAY + "T08:04:00Z",
            })["status"], 201)
            self.assertEqual(helper.reconcile(port, {
                "action": "confirm_transfer", "debit_evidence_id": debit,
                "credit_evidence_id": credit, "occurred_at": bank.DAY + "T08:05:00Z",
            })["status"], 201)
            before = helper.export(port)
            self.assertEqual(sorted(row["kind"] for row in before),
                             ["expense", "expense", "expense", "expense", "refund", "transfer"])
            self.assertEqual(self.findings(), [])
            self.assertEqual(helper.export(port), before)
