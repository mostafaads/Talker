from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest

from desktop.server import connect, create_server, migrate

TOKEN = "synthetic-test-token-aaaaaaaaaaaaaaaa"
FIXTURE = json.loads(
    Path(__file__).with_name("fixtures").joinpath("manual_cash.json").read_text(encoding="utf-8")
)


class DesktopTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name) / "talker.sqlite3"
        self.server = create_server("127.0.0.1", 0, self.path, TOKEN)
        self.addCleanup(self.server.server_close)
        thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(self.server.shutdown)

    def request(self, method, path, event=None, token=TOKEN):
        client = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=10)
        with closing(client):
            headers = {"Content-Type": "application/json", "Authorization": f"Bearer {token}"}
            client.request(method, path, json.dumps(event) if event is not None else None, headers)
            response = client.getresponse()
            return response.status, json.loads(response.read())

    def submit(self, event=FIXTURE):
        return self.request("POST", "/v1/events", event)

    def test_health_auth_and_schema(self):
        self.assertEqual(self.request("GET", "/health"), (200, {"status": "ok"}))
        self.assertEqual(self.request("POST", "/v1/events", FIXTURE, token="wrong")[0], 401)
        migrate(self.path)
        with closing(connect(self.path)) as db:
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (1,))
            self.assertEqual(db.execute("SELECT COUNT(*) FROM source_events").fetchone(), (0,))

    def test_concurrent_duplicate_retries_and_conflict(self):
        with ThreadPoolExecutor(max_workers=8) as executor:
            responses = list(executor.map(lambda _: self.submit(), range(8)))
        statuses = [status for status, _ in responses]
        self.assertEqual(statuses.count(201), 1)
        self.assertEqual(statuses.count(200), 7)
        acknowledgements = [body for _, body in responses]
        self.assertTrue(all(body == acknowledgements[0] for body in acknowledgements))
        self.assertEqual(self.submit({**FIXTURE, "amount_minor": 500})[0], 409)
        with closing(connect(self.path)) as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM source_events").fetchone(), (1,))
            self.assertEqual(
                db.execute(
                    """SELECT transaction_id, merchant, amount_minor, currency, occurred_at,
                              time_zone, status FROM transactions"""
                ).fetchall(),
                [(acknowledgements[0]["transaction_id"], FIXTURE["merchant"], 29705, "EGP",
                  FIXTURE["occurred_at"], "Africa/Cairo", "confirmed")],
            )

    def test_retry_after_desktop_restart(self):
        first = self.submit()
        self.server.shutdown()
        with create_server("127.0.0.1", 0, self.path, TOKEN) as restarted:
            self.server = restarted
            thread = threading.Thread(target=restarted.serve_forever, daemon=True)
            thread.start()
            try:
                self.assertEqual(self.submit(), (200, first[1]))
            finally:
                restarted.shutdown()
                thread.join()

    def test_failed_transaction_rolls_back_source_event(self):
        with closing(connect(self.path)) as db, db:
            db.execute(
                """CREATE TRIGGER fail_transaction BEFORE INSERT ON transactions
                   BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END"""
            )
        self.assertEqual(self.submit()[0], 503)
        with closing(connect(self.path)) as db, db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM source_events").fetchone(), (0,))
            db.execute("DROP TRIGGER fail_transaction")
        self.assertEqual(self.submit()[0], 201)

    def test_bad_events_do_not_create_rows(self):
        for changes in [
            {"amount_minor": True}, {"amount_minor": 0}, {"amount_minor": 297.05},
            {"currency": "USD"}, {"occurred_at": "2026-11-30"}, {"merchant": " "},
            {"merchant": "\ud800"}, {"event_id": "bad"}, {"available_balance": 30437},
        ]:
            with self.subTest(changes=changes):
                self.assertEqual(self.submit({**FIXTURE, **changes})[0], 400)
        with closing(connect(self.path)) as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM transactions").fetchone(), (0,))

    def test_non_loopback_cleartext_is_disallowed(self):
        with self.assertRaisesRegex(ValueError, "requires TLS"):
            create_server("0.0.0.0", 0, self.path, TOKEN)


if __name__ == "__main__":
    unittest.main()
