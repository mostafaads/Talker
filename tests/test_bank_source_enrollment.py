from contextlib import closing, contextmanager
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest
from uuid import uuid4

from desktop.server import connect, create_server
from test_bank_alert_review import call, make_candidate
from test_ledger_export import request_export
from test_receipt_http import FIXTURES, TOKEN


FIXTURE = json.loads((FIXTURES / "bank_source_enrollment.json").read_text(encoding="utf-8"))
ENROLLMENT_ID = FIXTURE["enrollment_id"]
ROUTE = "/v1/bank-source-enrollments/" + ENROLLMENT_ID


@contextmanager
def running(database, **options):
    with create_server("127.0.0.1", 0, database, TOKEN, **options) as service:
        worker = threading.Thread(target=service.serve_forever, daemon=True)
        worker.start()
        try:
            yield service.server_port
        finally:
            service.shutdown()
            worker.join()


def owner(database, action, enrollment_id=ENROLLMENT_ID, *options):
    return subprocess.run([sys.executable, "-m", "desktop.bank_source_admin", "--db", str(database),
                           action, enrollment_id, *options], capture_output=True, text=True, timeout=10, check=False)


class BankSourceEnrollmentTest(unittest.TestCase):
    def test_rejected_puts_return_json_before_the_connection_closes(self):
        denied = {"status": 404, "body": {"error": "not_found"}}
        unauthorized = {"status": 401, "body": {"error": "unauthorized"}}
        with tempfile.TemporaryDirectory() as temp:
            database = Path(temp) / "ledger.sqlite3"
            with running(database) as port:
                for _ in range(25):
                    self.assertEqual(call(port, "PUT", ROUTE, FIXTURE["request"]), denied)
            with running(database, enable_bank_enrollment=True) as port:
                for _ in range(25):
                    self.assertEqual(call(port, "PUT", ROUTE + "/activate", {}), denied)
                    self.assertEqual(call(port, "PUT", ROUTE, FIXTURE["request"], authenticated=False),
                                     unauthorized)
                self.assertEqual(call(port, "GET", ROUTE)["status"], 404)

    def test_local_activation_revocation_and_existing_evidence(self):
        with tempfile.TemporaryDirectory() as temp:
            database = Path(temp) / "ledger.sqlite3"
            with running(database, enable_bank_enrollment=True) as port:
                self.assertEqual(call(port, "GET", ROUTE, authenticated=False)["status"], 401)
                self.assertEqual(call(port, "GET", ROUTE)["status"], 404)
                self.assertEqual(call(port, "PUT", ROUTE, {**FIXTURE["request"], "status": "active"})["status"], 400)
                for status in (201, 200):
                    self.assertEqual(call(port, "PUT", ROUTE, FIXTURE["request"]),
                                     {"status": status, "body": FIXTURE["ack"]})
                self.assertEqual(call(port, "PUT", ROUTE, {**FIXTURE["request"], "provider": "nbe"}),
                                 {"status": 409, "body": {"error": "bank_enrollment_id_conflict"}})
                self.assertEqual(call(port, "GET", ROUTE)["body"], FIXTURE["pending"])
                self.assertEqual(call(port, "PUT", ROUTE + "/activate", {})["status"], 404)
                evidence = str(uuid4())
                candidate_path = "/v1/bank-alerts/" + evidence
                sample = make_candidate(0)
                self.assertEqual(call(port, "PUT", candidate_path, sample)["status"], 403)

                activate_id, revoke_id = str(uuid4()), str(uuid4())
                activation = owner(database, "activate", ENROLLMENT_ID, "--decision-id", activate_id)
                self.assertEqual(activation.returncode, 0, activation.stderr)
                granted = json.loads(activation.stdout)
                active = call(port, "GET", ROUTE)["body"]
                self.assertEqual(active["status"], "active")
                self.assertEqual(active["binding"], granted["binding"])
                binding = active["binding"]
                self.assertNotEqual(binding["source_id"], ENROLLMENT_ID)
                self.assertNotEqual(binding["source_id"], binding["account_id"])
                self.assertEqual(call(port, "PUT", candidate_path, {**sample, **binding, "account_id": str(uuid4())})["status"], 403)
                self.assertEqual(call(port, "PUT", candidate_path, {**sample, **binding, "provider": "nbe"})["status"], 403)
                self.assertEqual(call(port, "PUT", candidate_path, {**sample, **binding})["status"], 201)

                cash = {"type": "manual_cash", "event_id": str(uuid4()), "merchant": sample["merchant"],
                        "occurred_at": "2026-10-22T08:00:00Z", "time_zone": "Africa/Cairo",
                        "currency": "EGP", "amount_minor": sample["amount_minor"]}
                expense = call(port, "POST", "/v1/events", cash)["body"]["transaction_id"]
                link_path = "/v1/bank-alert-decisions/" + str(uuid4())
                link = {"action": "link_existing", "evidence_id": evidence, "transaction_id": expense}
                self.assertEqual(call(port, "PUT", link_path, link)["status"], 201)

                revocation = owner(database, "revoke", ENROLLMENT_ID, "--decision-id", revoke_id)
                self.assertEqual(revocation.returncode, 0, revocation.stderr)
                for action, decision_id, first_output in (
                    ("activate", activate_id, activation.stdout), ("revoke", revoke_id, revocation.stdout),
                ):
                    replay = owner(database, action, ENROLLMENT_ID, "--decision-id", decision_id)
                    self.assertEqual((replay.returncode, replay.stdout), (0, first_output), replay.stderr)
                self.assertEqual(owner(database, "activate", ENROLLMENT_ID, "--decision-id", str(uuid4())).returncode, 1)
                self.assertEqual(call(port, "GET", ROUTE)["body"], FIXTURE["revoked"])
                self.assertEqual(call(port, "GET", candidate_path)["status"], 403)
                self.assertEqual(call(port, "PUT", candidate_path, {**sample, **binding})["status"], 403)
                self.assertEqual(call(port, "PUT", link_path, link)["status"], 403)
                refund = {"action": "confirm_refund", "original_transaction_id": expense, "evidence_id": evidence,
                          "occurred_at": "2026-10-22T09:00:00Z"}
                self.assertEqual(call(port, "PUT", "/v1/bank-reconciliation/" + str(uuid4()), refund)["status"], 403)
                status, _, payload = request_export(port, "format=json&start=2026-10-22&end=2026-10-22")
                self.assertEqual(status, 200)
                self.assertEqual(json.loads(payload)["records"][0]["evidence_ids"], [evidence])
            with running(database, enable_bank_enrollment=True) as port:
                self.assertEqual(call(port, "GET", ROUTE)["body"], FIXTURE["revoked"])
                self.assertEqual(call(port, "PUT", candidate_path, {**sample, **binding})["status"], 403)
                self.assertEqual(call(port, "PUT", ROUTE, FIXTURE["request"])["body"], FIXTURE["ack"])
            with closing(connect(database)) as db:
                self.assertEqual(db.execute("SELECT action FROM bank_source_audit ORDER BY rowid").fetchall(),
                                 [("activate",), ("revoke",)])
                self.assertEqual(db.execute("SELECT count(*) FROM transactions").fetchone(), (1,))

    def test_default_disabled_and_owner_can_bind_an_existing_account(self):
        with tempfile.TemporaryDirectory() as temp:
            database = Path(temp) / "ledger.sqlite3"
            with running(database) as port:
                self.assertEqual(call(port, "GET", ROUTE)["status"], 404)
                self.assertEqual(call(port, "PUT", ROUTE, FIXTURE["request"])["status"], 404)
            with self.assertRaisesRegex(ValueError, "Select either"):
                create_server("127.0.0.1", 0, database, TOKEN, bank_sources={}, enable_bank_enrollment=True)
            with running(database, enable_bank_enrollment=True) as port:
                self.assertEqual(call(port, "PUT", ROUTE, FIXTURE["request"])["status"], 201)
                unknown = owner(database, "activate", ENROLLMENT_ID, "--decision-id", str(uuid4()),
                                "--account-id", str(uuid4()))
                self.assertEqual((unknown.returncode, unknown.stderr.strip()), (1, "bank_enrollment_account_unknown"))
                first_id = str(uuid4())
                first = owner(database, "activate", ENROLLMENT_ID, "--decision-id", first_id)
                self.assertEqual(first.returncode, 0, first.stderr)
                first = json.loads(first.stdout)["binding"]
                second_id = str(uuid4())
                second_route = "/v1/bank-source-enrollments/" + second_id
                self.assertEqual(call(port, "PUT", second_route, {"provider": "nbe", "channel": "sms"})["status"], 201)
                conflict = owner(database, "activate", second_id, "--decision-id", first_id)
                self.assertEqual((conflict.returncode, conflict.stderr.strip()), (1, "bank_enrollment_decision_conflict"))
                second = owner(database, "activate", second_id, "--decision-id", str(uuid4()),
                               "--account-id", first["account_id"])
                self.assertEqual(second.returncode, 0, second.stderr)
                binding = call(port, "GET", second_route)["body"]["binding"]
                self.assertEqual(binding["account_id"], first["account_id"])
                self.assertNotEqual(binding["source_id"], first["source_id"])
