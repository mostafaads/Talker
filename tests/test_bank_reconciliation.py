from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.server import connect
from test_bank_alert_review import FIXTURE as REVIEW, call, running
from test_ledger_export import request_export
from test_receipt_http import FIXTURES


FIXTURE = json.loads((FIXTURES / "bank_reconciliation.json").read_text(encoding="utf-8"))
EXCHANGES = FIXTURE["exchanges"]
IDS = FIXTURE["ids"]
SOURCE, DEBIT = REVIEW["config"]["sources"]
CREDIT = {**DEBIT, "source_id": "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
          "account_id": "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"}
CONFIG = {"sources": [SOURCE, DEBIT, CREDIT]}
MERCHANT = "Synthetic bank reconciliation store"
DAY = "2026-10-22"
EXPORT = f"format=json&start={DAY}&end={DAY}"


def candidate(binding=SOURCE, kind="purchase", amount=29_700, currency="EGP", direction=None):
    return {**binding, "schema_version": 1, "kind": kind, "amount_minor": amount, "currency": currency,
            "merchant": MERCHANT if direction is None else None, "occurred_on": DAY,
            "transfer_direction": direction}


class BankReconciliationTest(unittest.TestCase):
    def submit(self, port, data, key=None):
        evidence_id = key or str(uuid4())
        self.assertEqual(call(port, "PUT", "/v1/bank-alerts/" + evidence_id, data)["status"], 201)
        return evidence_id

    def expense(self, port, amount, key=None, link=True):
        key = key or str(uuid4())
        cash = {"event_id": str(uuid4()), "type": "manual_cash", "occurred_at": DAY + "T08:00:00Z",
                "time_zone": "Africa/Cairo", "merchant": MERCHANT, "currency": "EGP", "amount_minor": amount}
        with patch("desktop.server.uuid4", return_value=UUID(key)):
            self.assertEqual(call(port, "POST", "/v1/events", cash)["status"], 201)
        if link:
            proof = self.submit(port, candidate(amount=amount))
            self.assertEqual(call(port, "PUT", "/v1/bank-alert-decisions/" + str(uuid4()), {
                "action": "link_existing", "evidence_id": proof, "transaction_id": key,
            })["status"], 201)
        return key

    def reconcile(self, port, body, key=None):
        return call(port, "PUT", "/v1/bank-reconciliation/" + (key or str(uuid4())), body)

    def assert_exchange(self, port, name):
        exchange = EXCHANGES[name]
        self.assertEqual(call(port, exchange["method"], exchange["path"], exchange["request"]),
                         exchange["response"])

    def export(self, port):
        status, _, payload = request_export(port, EXPORT)
        self.assertEqual(status, 200)
        return json.loads(payload)["records"]

    def test_confirmed_wire_examples_update_totals_and_evidence_exactly_once(self):
        with tempfile.TemporaryDirectory() as temp:
            database = Path(temp) / "ledger.sqlite3"
            with running(database, CONFIG) as port:
                self.expense(port, 29_700, IDS["original"])
                self.expense(port, 12_000, IDS["otherOriginal"])
                self.submit(port, candidate(kind="refund", amount=5_000), IDS["refund"])
                self.submit(port, candidate(kind="reversal", amount=12_000), IDS["reversal"])
                self.submit(port, candidate(DEBIT, "transfer_leg", 10_000, direction="out"), IDS["transferDebit"])
                self.submit(port, candidate(CREDIT, "transfer_leg", 10_000, direction="in"), IDS["transferCredit"])
                pending = self.export(port)
                self.assertEqual(len(pending), 2)
                self.assertEqual(sum(row["spending_minor"] for row in pending), 41_700)
                legacy = call(port, "GET", "/v1/transactions")
                checkpoint = call(port, "GET", "/v2/transactions")["body"]["next_cursor"]
                with patch("desktop.server.uuid4",
                           side_effect=[UUID(IDS[name]) for name in ("refundTransaction", "reversalTransaction", "transferTransaction")]):
                    for name in ("refund", "reversal", "transfer"):
                        self.assert_exchange(port, name)
                self.assert_exchange(port, "refund_id_conflict")
                self.assertEqual(call(port, "GET", "/v1/transactions"), legacy)
                changes = call(port, "GET", "/v2/transactions?after=" + checkpoint)["body"]["records"]
                self.assertEqual([record["kind"] for record in changes], ["refund", "refund", "transfer"])
                records = self.export(port)
                self.assertEqual(len(records), 5)
                self.assertEqual(sum(row["spending_minor"] for row in records), 24_700)
                self.assertEqual(sum(row["income_minor"] for row in records), 0)
                by_id = {row["transaction_id"]: row for row in records}
                self.assertEqual(by_id[IDS["original"]]["amount_minor"], 29_700)
                self.assertEqual(by_id[IDS["refundTransaction"]]["evidence_ids"], [IDS["refund"]])
                self.assertEqual(by_id[IDS["reversalTransaction"]]["evidence_ids"], [IDS["reversal"]])
                self.assertEqual(by_id[IDS["transferTransaction"]]["evidence_ids"], [IDS["transferDebit"], IDS["transferCredit"]])
                self.assertEqual(by_id[IDS["transferTransaction"]]["spending_minor"], 0)
            with running(database, CONFIG) as port:
                for name in ("refund_replay", "transfer_replay"):
                    self.assert_exchange(port, name)
                self.assertEqual(self.export(port), records)
                receipt = call(port, "GET", "/v1/bank-alerts/" + IDS["transferCredit"])["body"]
                self.assertEqual((receipt["status"], receipt["transaction_id"]), ("linked", IDS["transferTransaction"]))
                self.assertEqual(call(port, "PUT", "/v1/bank-alert-decisions/" + str(uuid4()), {
                    "action": "dismiss", "evidence_id": IDS["refund"],
                })["body"]["error"], "bank_alert_already_reviewed")
            with running(database, {"sources": [SOURCE, DEBIT]}) as port:
                replay = EXCHANGES["transfer_replay"]
                self.assertEqual(call(port, replay["method"], replay["path"], replay["request"]),
                                 {"status": 403, "body": {"error": "bank_source_not_allowed"}})

    def test_rejects_inconsistent_or_unowned_refunds_and_transfer_legs(self):
        with tempfile.TemporaryDirectory() as temp, running(Path(temp) / "ledger.sqlite3", CONFIG) as port:
            owner = self.expense(port, 29_700)
            unproved = self.expense(port, 29_700, link=False)
            refund = {"action": "confirm_refund", "original_transaction_id": owner, "occurred_at": DAY + "T10:00:00Z"}
            for data, original, at, error in [
                (candidate(DEBIT, "refund", 5000), owner, "10:00", "ownership_unconfirmed"),
                (candidate(kind="refund", amount=5000), unproved, "10:00", "ownership_unconfirmed"),
                (candidate(kind="refund", amount=5000, currency="USD"), owner, "10:00", "mismatch"),
                (candidate(kind="refund", amount=29_701), owner, "10:00", "mismatch"),
                (candidate(kind="refund", amount=5000), owner, "07:00", "mismatch"),
            ]:
                with self.subTest(original=original, error=error, data=data):
                    result = self.reconcile(port, {**refund, "evidence_id": self.submit(port, data),
                                                   "original_transaction_id": original, "occurred_at": DAY + f"T{at}:00Z"})
                    self.assertEqual(result, {"status": 409, "body": {"error": "bank_reconciliation_" + error}})
            debit = self.submit(port, candidate(DEBIT, "transfer_leg", 10_000, direction="out"))
            transfer = {"action": "confirm_transfer", "debit_evidence_id": debit, "occurred_at": DAY + "T10:00:00Z"}
            self.assertEqual(self.reconcile(port, {**transfer, "credit_evidence_id": str(uuid4())})["status"], 404)
            for data, error in [
                (candidate(DEBIT, "transfer_leg", 10_000, direction="in"), "ownership_unconfirmed"),
                (candidate(CREDIT, "transfer_leg", 10_000, "USD", "in"), "mismatch"),
                (candidate(CREDIT, "transfer_leg", 10_001, direction="in"), "mismatch"),
                (candidate(CREDIT, "transfer_leg", 10_000, direction="out"), "mismatch"),
            ]:
                with self.subTest(error=error, data=data):
                    credit = self.submit(port, data)
                    self.assertEqual(self.reconcile(port, {**transfer, "credit_evidence_id": credit}),
                                     {"status": 409, "body": {"error": "bank_reconciliation_" + error}})
            self.assertEqual(len(self.export(port)), 2)

    def test_concurrent_refunds_and_failed_evidence_write_leave_consistent_ledger(self):
        with tempfile.TemporaryDirectory() as temp:
            database = Path(temp) / "ledger.sqlite3"
            with running(database, CONFIG) as port:
                original = self.expense(port, 29_700)
                fields = {"action": "confirm_refund", "original_transaction_id": original,
                          "occurred_at": DAY + "T10:00:00Z"}
                refund = [{**fields, "evidence_id": self.submit(port, candidate(kind="refund", amount=20_000))}
                          for _ in range(2)]
                with closing(connect(database)) as db, db:
                    db.execute("""CREATE TRIGGER fail_reconciliation BEFORE INSERT ON bank_reconciliation_evidence
                                   BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END""")
                self.assertEqual(self.reconcile(port, refund[0])["status"], 503)
                self.assertEqual(len(self.export(port)), 1)
                with closing(connect(database)) as db, db:
                    db.execute("DROP TRIGGER fail_reconciliation")
                with ThreadPoolExecutor(max_workers=2) as workers:
                    outcomes = list(workers.map(lambda item: self.reconcile(port, item), refund))
                self.assertEqual(sorted(result["status"] for result in outcomes), [201, 409])
                reversal = self.submit(port, candidate(kind="reversal", amount=29_700))
                self.assertEqual(self.reconcile(port, {**fields, "action": "confirm_reversal", "evidence_id": reversal}),
                                 {"status": 409, "body": {"error": "bank_reconciliation_mismatch"}})
                self.assertEqual(sum(row["spending_minor"] for row in self.export(port)), 9_700)
            with closing(connect(database)) as db:
                self.assertEqual(db.execute("SELECT count(*) FROM source_events").fetchone(), (2,))
                self.assertEqual(db.execute("SELECT count(*) FROM bank_reconciliation_decisions").fetchone(), (1,))
                self.assertEqual(db.execute("SELECT count(*) FROM bank_reconciliation_evidence").fetchone(), (1,))
                self.assertEqual(db.execute("PRAGMA foreign_key_check").fetchall(), [])
