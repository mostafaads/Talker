from contextlib import closing, contextmanager
import json
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.bank_alert_review import load_bindings
from desktop.bank_alerts import parse_alert
from desktop.server import connect, create_server
from test_ledger_export import request_export
from test_receipt_http import FIXTURES, TOKEN, send


FIXTURE = json.loads((FIXTURES / "bank_alert_review.json").read_text(encoding="utf-8"))
EXCHANGES = FIXTURE["exchanges"]
ALERTS = json.loads((FIXTURES / "synthetic_bank_alerts.json").read_text(encoding="utf-8"))


@contextmanager
def running(database, config=FIXTURE["config"]):
    bindings = None if config is None else load_bindings(config)
    with create_server("127.0.0.1", 0, database, TOKEN, bank_sources=bindings) as service:
        worker = threading.Thread(target=service.serve_forever, daemon=True)
        worker.start()
        try:
            yield service.server_port
        finally:
            service.shutdown()
            worker.join()


def call(port, method, path, body=None, *, authenticated=True):
    return send(port, {"method": method, "path": path, "body": body, "authenticated": authenticated})


def make_candidate(index):
    alert = ALERTS[index]
    parsed = parse_alert(alert["provider"], alert["text"])
    assert parsed is not None
    binding = next(source for source in FIXTURE["config"]["sources"] if source["provider"] == parsed.provider)
    return {**binding, "schema_version": 1, "kind": parsed.kind, "currency": parsed.currency,
            "amount_minor": parsed.amount_minor, "merchant": parsed.merchant, "occurred_on": parsed.occurred_on,
            "transfer_direction": parsed.transfer_direction}


class BankAlertReviewTest(unittest.TestCase):
    def test_linked_evidence_round_trip_and_revoked_source(self):
        with tempfile.TemporaryDirectory() as temp:
            database = Path(temp) / "ledger.sqlite3"
            target = FIXTURE["transaction_id"]
            with running(database) as port:
                case = EXCHANGES["submit"]
                request = case["request"]
                self.assertEqual(request, make_candidate(0))
                with patch("desktop.server.uuid4", return_value=UUID(target)):
                    expense = call(port, "POST", "/v1/events", {
                        "event_id": str(uuid4()), "type": "manual_cash", "occurred_at": "2026-10-21T21:30:00Z",
                        "time_zone": "Africa/Cairo", "merchant": "POST  Talabat.com",
                        "currency": "EGP", "amount_minor": request["amount_minor"],
                    })
                self.assertEqual(expense["status"], 201)
                source_id = request["source_id"]
                self.assertEqual(call(port, "GET", case["path"], authenticated=False)["status"], 401)
                self.assertEqual(call(port, "PUT", case["path"], {**request, "source_id": str(uuid4())}),
                                 {"status": 403, "body": {"error": "bank_source_not_allowed"}})
                self.assertEqual(call(port, "PUT", case["path"], {**request, "provider": "nbe"}),
                                 {"status": 403, "body": {"error": "bank_source_not_allowed"}})
                feed = call(port, "GET", "/v2/transactions")
                query = "format=json&start=2026-10-22&end=2026-10-22"
                self.assertEqual(json.loads(request_export(port, query)[2])["records"][0]["evidence_ids"], [])
                for name, item in EXCHANGES.items():
                    with self.subTest(name=name):
                        self.assertEqual(call(port, item["method"], item["path"], item.get("request")), item["response"])
                self.assertEqual(call(port, "GET", "/v2/transactions"), feed)
                self.assertEqual(call(port, "PUT", case["path"], request), EXCHANGES["replay"]["response"])
                self.assertEqual(call(port, "PUT", case["path"], {**request, "amount_minor": 1_000}),
                                 {"status": 409, "body": {"error": "bank_evidence_id_conflict"}})
                decision = EXCHANGES["link"]
                changed_decision = {**decision["request"], "transaction_id": str(uuid4())}
                self.assertEqual(call(port, "PUT", decision["path"], changed_decision),
                                 {"status": 409, "body": {"error": "bank_decision_id_conflict"}})
                self.assertEqual(call(port, "PUT", "/v1/bank-alert-decisions/" + str(uuid4()), decision["request"]),
                                 {"status": 409, "body": {"error": "bank_alert_already_reviewed"}})
                record = json.loads(request_export(port, query)[2])["records"][0]
                self.assertEqual((record["transaction_id"], record["amount_minor"], record["evidence_ids"]),
                                 (target, 29_700, [decision["request"]["evidence_id"]]))
            config = {"sources": [source for source in FIXTURE["config"]["sources"] if source["source_id"] != source_id]}
            with running(database, config) as port:
                self.assertEqual(call(port, "GET", case["path"])["status"], 403)
                self.assertEqual(call(port, "PUT", decision["path"], decision["request"])["status"], 403)
                record = json.loads(request_export(port, query)[2])["records"][0]
                self.assertEqual(record["evidence_ids"], [decision["request"]["evidence_id"]])
            with closing(connect(database)) as db:
                for table in ("transactions", "source_events", "bank_alert_candidates", "bank_alert_decisions"):
                    self.assertEqual(db.execute(f"SELECT count(*) FROM {table}").fetchone(), (1,))

    def test_rejects_raw_material_and_requires_explicit_consistent_purchase_link(self):
        case = EXCHANGES["submit"]
        request = case["request"]
        evidence = case["response"]["body"]["evidence_id"]
        with tempfile.TemporaryDirectory() as temp:
            database = Path(temp) / "ledger.sqlite3"
            with running(database, None) as port:
                self.assertEqual(call(port, "GET", case["path"])["status"], 404)
            with running(database) as port:
                rejects = [
                    {"raw_message": ALERTS[0]["text"]}, {"reference": ALERTS[4]["expected"]["reference"]},
                    {"merchant": ALERTS[0]["text"]}, {"merchant": "Your code is 123"},
                    {"merchant": "OTP 123"}, {"merchant": "Synthetic merchant 1234"},
                    {"merchant": "123"}, {"merchant": "Account number 12 34 56 78"},
                    {"schema_version": True}, {"amount_minor": True}, {"channel": "notification"},
                ]
                for changes in rejects:
                    with self.subTest(changes=changes):
                        self.assertEqual(call(port, "PUT", case["path"], {**request, **changes}),
                                         {"status": 400, "body": {"error": "invalid_bank_alert"}})
                self.assertEqual(call(port, "GET", case["path"])["status"], 404)
                self.assertEqual(call(port, "PUT", case["path"], request)["status"], 201)
                wrong = {"evidence_id": evidence, "action": "link_existing", "transaction_id": str(uuid4())}
                self.assertEqual(call(port, "PUT", "/v1/bank-alert-decisions/" + str(uuid4()), wrong),
                                 {"status": 409, "body": {"error": "bank_match_not_confirmed"}})
                self.assertEqual(call(port, "GET", "/v2/transactions")["body"]["records"], [])
                self.assertEqual(call(port, "GET", case["path"])["body"]["transaction_id"], None)
                for index, extra in [(3, {}), (4, {}), (5, {}), (6, {}), (6, {"kind": "reversal"})]:
                    key = str(uuid4())
                    path = "/v1/bank-alerts/" + key
                    self.assertEqual(call(port, "PUT", path, {**make_candidate(index), **extra})["status"], 201)
                    self.assertEqual(call(port, "PUT", "/v1/bank-alert-decisions/" + str(uuid4()),
                                          {**wrong, "evidence_id": key}),
                                     {"status": 409, "body": {"error": "bank_reconciliation_required"}})
                    self.assertEqual(call(port, "GET", path)["body"]["status"], "pending")
                dismiss = {"evidence_id": evidence, "action": "dismiss"}
                path = "/v1/bank-alert-decisions/" + str(uuid4())
                result = call(port, "PUT", path, dismiss)
                self.assertEqual(result["status"], 201)
                self.assertEqual(result["body"]["status"], "dismissed")
                self.assertEqual(call(port, "PUT", path, dismiss), {**result, "status": 200})
            with closing(connect(database)) as db:
                self.assertEqual(db.execute("SELECT count(*) FROM transactions").fetchone(), (0,))
                self.assertEqual(db.execute("SELECT count(*) FROM source_events").fetchone(), (0,))
                self.assertEqual(db.execute("SELECT count(*) FROM bank_alert_candidates").fetchone(), (6,))
                self.assertEqual(db.execute("SELECT count(*) FROM bank_alert_decisions").fetchone(), (1,))
