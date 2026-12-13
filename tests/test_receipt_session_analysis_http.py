from contextlib import closing
from copy import deepcopy
import http.client
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from desktop.server import connect
from test_receipt_http import TOKEN, running, send


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "receipt_session_analysis.json").read_text(encoding="utf-8"))
ROUTE = "/v1/receipt-sessions/analyze"


class ReceiptSessionAnalysisTest(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.ledger = self.root / "ledger.sqlite3"
        self.receipts = self.root / "receipts.sqlite3"

    def analyze(self, port, body):
        return send(port, {"method": "POST", "path": ROUTE, "body": body})

    def raw(self, port, method, body, headers):
        with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=10)) as client:
            client.request(method, ROUTE, body, headers)
            response = client.getresponse()
            return response.status, response.getheader("Cache-Control"), response.read()

    def test_wire_fixtures_replay_across_restart_without_persistence(self):
        for _ in range(2):
            with running(self.ledger, self.receipts) as port:
                initial = set(self.root.iterdir())
                for name, exchange in FIXTURE.items():
                    with self.subTest(case=name):
                        self.assertEqual(self.analyze(port, exchange["request"]),
                                         {"status": 200, "body": exchange["response"]})
                self.assertEqual(set(self.root.iterdir()), initial)
                with closing(connect(self.ledger)) as db:
                    self.assertEqual(db.execute("SELECT count(*) FROM source_events").fetchone(), (0,))
                    self.assertEqual(db.execute("SELECT count(*) FROM transactions").fetchone(), (0,))
                with closing(connect(self.receipts)) as db:
                    self.assertEqual(db.execute("SELECT count(*) FROM receipt_submission").fetchone(), (0,))

    def test_requires_auth_redaction_and_explicit_session_approval(self):
        request = FIXTURE["repeated_purchases"]["request"]
        with running(self.ledger) as port:
            headers = {"Authorization": "Bearer wrong", "Content-Type": "application/json"}
            status, cache, body = self.raw(port, "POST", b"", headers)
            self.assertEqual((status, cache, json.loads(body)), (401, "no-store", {"error": "unauthorized"}))
            for rejected in (
                {**request, "redacted": False},
                {**request, "session": {**request["session"], "approved": False}},
                {"session": request["session"]},
            ):
                self.assertEqual(self.analyze(port, rejected),
                                 {"status": 400, "body": {"error": "receipt_session_invalid"}})

    def test_media_size_and_invalid_text_are_rejected_without_echo(self):
        with running(self.ledger) as port:
            headers = {"Authorization": "Bearer " + TOKEN}
            status, _, body = self.raw(port, "POST", b"", {**headers, "Content-Type": "image/png"})
            self.assertEqual((status, json.loads(body)), (415, {"error": "expected_json"}))
            json_headers = {**headers, "Content-Type": "application/json"}
            status, _, body = self.raw(port, "POST", b"", {**json_headers, "Content-Length": "131073"})
            self.assertEqual((status, json.loads(body)), (413, {"error": "receipt_session_too_large"}))
            for malformed, expected in (
                (b'{"redacted":true,"redacted":false}', "receipt_session_invalid"),
                (b'{"redacted":true,"session":"synthetic-private-marker"}', "receipt_session_invalid"),
                (b"", "invalid_body_length"),
            ):
                status, _, body = self.raw(port, "POST", malformed, json_headers)
                self.assertEqual((status, json.loads(body)), (400, {"error": expected}))
                self.assertNotIn(b"synthetic-private-marker", body)

    def test_omits_redacted_or_unreadable_text_and_keeps_private_media_out(self):
        request = deepcopy(FIXTURE["ambiguous_currency"]["request"])
        request["session"]["segments"][0]["text"] = "Synthetic inaccessible text [REDACTED] 3.00 EGP\nTotal 3.00 EGP"
        with running(self.ledger) as port:
            status, cache, body = self.raw(port, "POST", json.dumps(request).encode(),
                                           {"Authorization": "Bearer " + TOKEN, "Content-Type": "application/json"})
            self.assertEqual((status, cache), (200, "no-store"))
            self.assertNotIn(b"Synthetic inaccessible text", body)
            item = json.loads(body)["draft"]["items"][0]
            self.assertEqual((item["description"], item["amount_minor"]), (None, 300))
            request["session"]["segments"][0]["image"] = "synthetic-binary-placeholder"
            self.assertEqual(self.analyze(port, request),
                             {"status": 400, "body": {"error": "receipt_session_invalid"}})
