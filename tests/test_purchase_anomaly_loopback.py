from contextlib import closing, contextmanager
import http.client
import json
from threading import Thread
import unittest
from uuid import uuid4

from desktop.server import connect
from tools.purchase_anomaly_review_harness import FIXTURE_PATH, TOKEN, fixture_server


FIXTURE = json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))
EXPORT = "/v1/ledger/export?format=json&start=2026-12-14&end=2026-12-14"


@contextmanager
def running(configured):
    with fixture_server(configured=configured) as (server, ledger):
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            yield server.server_port, ledger
        finally:
            server.shutdown()
            worker.join()


def read(port, path, token=TOKEN):
    with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=5)) as client:
        headers = {} if token is None else {"Authorization": f"Bearer {token}"}
        client.request("GET", path, headers=headers)
        response = client.getresponse()
        return response.status, json.loads(response.read())


def snapshot(ledger):
    with closing(connect(ledger)) as db:
        return tuple(db.iterdump())


class PurchaseAnomalyLoopbackTest(unittest.TestCase):
    def test_authenticated_fixture_exchanges_leave_ledger_and_export_unchanged(self):
        for configured in (True, False):
            with self.subTest(configured=configured), running(configured) as (port, ledger):
                before = snapshot(ledger)
                export = read(port, EXPORT)
                self.assertEqual(export[0], 200)
                self.assertEqual(len(export[1]["records"]), len(FIXTURE["purchases"]))
                for exchange in FIXTURE["exchanges"]:
                    if exchange["fixture_policy"] is not configured:
                        continue
                    with self.subTest(exchange=exchange["name"]):
                        expected = exchange["response"]
                        self.assertEqual(read(port, exchange["request"]["path"]),
                                         (expected["status"], expected["body"]))
                self.assertEqual(snapshot(ledger), before)
                self.assertEqual(read(port, EXPORT), export)

    def test_authentication_and_target_errors_follow_review_contract(self):
        path = FIXTURE["exchanges"][0]["request"]["path"]
        with running(True) as (port, _):
            for token in (None, "synthetic-wrong-token"):
                self.assertEqual(read(port, path, token), (401, {"error": "unauthorized"}))
            for invalid in (path + "?limit=1", "/v1/transactions/not-a-uuid/purchase-anomaly-review"):
                self.assertEqual(read(port, invalid), (400, {"error": "invalid_purchase_anomaly_review"}))
            self.assertEqual(read(port, f"/v1/transactions/{uuid4()}/purchase-anomaly-review"),
                             (404, {"error": "transaction_not_found"}))
