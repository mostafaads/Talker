from contextlib import closing, contextmanager
import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import patch
from uuid import UUID

from desktop.server import connect, create_server, ingest


FIXTURES = Path(__file__).with_name("fixtures")
TOKEN = "synthetic-fixture-token-aaaaaaaaaaaaaaaa"


@contextmanager
def running(ledger, evidence=None, **options):
    with create_server("127.0.0.1", 0, ledger, TOKEN, receipt_database=evidence, **options) as service:
        thread = threading.Thread(target=service.serve_forever, daemon=True)
        thread.start()
        try:
            yield service.server_port
        finally:
            service.shutdown()
            thread.join()


def send(port, request):
    headers = {"Content-Type": "application/json"}
    if request.get("authenticated", True):
        headers["Authorization"] = f"Bearer {TOKEN}"
    with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=10)) as client:
        client.request(request["method"], request["path"], json.dumps(request["body"]), headers)
        response = client.getresponse()
        return {"status": response.status, "body": json.loads(response.read())}


class ReceiptHTTPTest(unittest.TestCase):
    def test_expected_exchanges_and_restart(self):
        fixture = json.loads((FIXTURES / "receipt_http.json").read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as temp:
            ledger = Path(temp) / "ledger.sqlite3"
            evidence = Path(temp) / "evidence.sqlite3"
            steps = iter(fixture["steps"])
            with running(ledger, evidence) as port:
                for step in steps:
                    if step.get("operation") == "restart_server":
                        break
                    if step.get("operation") == "seed_confirmed_expense":
                        seed = json.loads((FIXTURES / "manual_cash.json").read_text(encoding="utf-8"))
                        with patch("desktop.server.uuid4", return_value=UUID(fixture["ledger_transaction_id"])):
                            self.assertEqual(ingest(ledger, seed), (fixture["ledger_transaction_id"], True))
                    else:
                        with self.subTest(step=step["name"]):
                            self.assertEqual(send(port, step["request"]), step["response"])
            with running(ledger, evidence) as port:
                for step in steps:
                    with self.subTest(step=step["name"]):
                        self.assertEqual(send(port, step["request"]), step["response"])
            with closing(connect(ledger)) as db:
                self.assertEqual(db.execute("SELECT COUNT(*) FROM transactions").fetchone(), (1,))
            with closing(connect(evidence)) as db:
                self.assertEqual(db.execute("SELECT count(*) FROM receipt_submission").fetchone(), (2,))
                self.assertEqual(db.execute(
                    "SELECT count(*),count(DISTINCT transaction_id) FROM receipt_link"
                ).fetchone(), (2, 1))

    def test_receipt_routes_require_explicit_enablement(self):
        with tempfile.TemporaryDirectory() as temp, running(Path(temp) / "ledger.sqlite3") as port:
            result = send(port, {"method": "POST", "path": "/v1/receipt-candidates", "body": {}})
            self.assertEqual(result, {"status": 404, "body": {"error": "not_found"}})
