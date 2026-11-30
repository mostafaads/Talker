from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.server import MIGRATIONS, connect, create_server, ingest, ledger_page, migrate

TOKEN = "synthetic-test-token-aaaaaaaaaaaaaaaa"
FIXTURES = Path(__file__).with_name("fixtures")
FIXTURE = json.loads(
    (FIXTURES / "manual_cash.json").read_text(encoding="utf-8")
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
            headers = {"Content-Type": "application/json"}
            if token is not None:
                headers["Authorization"] = f"Bearer {token}"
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
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (2,))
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
        _, page = self.request("GET", "/v1/transactions")
        checkpoint = page["next_cursor"]
        self.server.shutdown()
        with create_server("127.0.0.1", 0, self.path, TOKEN) as restarted:
            self.server = restarted
            thread = threading.Thread(target=restarted.serve_forever, daemon=True)
            thread.start()
            try:
                self.assertEqual(self.submit(), (200, first[1]))
                self.assertEqual(
                    self.request("GET", "/v1/transactions?after=" + checkpoint),
                    (200, {"records": [], "next_cursor": checkpoint, "has_more": False}),
                )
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

    def test_ledger_wire_fixtures(self):
        exchanges = json.loads((FIXTURES / "ledger_api.json").read_text(encoding="utf-8"))
        with closing(connect(self.path)) as db, db:
            db.execute(
                "UPDATE ledger_identity SET database_id = ?",
                ("a8fb608011f54d178c660b00d74bef05",),
            )
        ids = [UUID(exchanges[name]["response"]["body"]["transaction_id"])
               for name in ("legacy", "categorized")]
        with patch("desktop.server.uuid4", side_effect=ids):
            for name, exchange in exchanges.items():
                with self.subTest(case=name):
                    self.assertEqual(
                        self.request(exchange["method"], exchange["path"], exchange.get("request")),
                        (exchange["response"]["status"], exchange["response"]["body"]),
                    )
        self.assertEqual(
            self.request("GET", exchanges["second_page"]["path"]),
            (200, exchanges["second_page"]["response"]["body"]),
        )

    def test_category_validation_and_replay(self):
        for category in [None, [], 1, "Groceries", "unknown"]:
            with self.subTest(category=category):
                self.assertEqual(self.submit({**FIXTURE, "category_id": category})[0], 400)
        categorized = {**FIXTURE, "category_id": "dining"}
        status, acknowledgement = self.submit(categorized)
        self.assertEqual(status, 201)
        self.assertEqual(self.submit(categorized), (200, acknowledgement))
        self.assertEqual(self.submit({**categorized, "category_id": "health"})[0], 409)
        self.assertEqual(self.submit(FIXTURE)[0], 409)
        legacy = {**FIXTURE, "event_id": str(uuid4())}
        status, acknowledgement = self.submit({**legacy, "category_id": "uncategorized"})
        self.assertEqual(status, 201)
        self.assertEqual(self.submit(legacy), (200, acknowledgement))

    def test_ledger_auth_and_invalid_queries(self):
        for token in [None, "wrong"]:
            self.assertEqual(self.request("GET", "/v1/transactions", token=token)[0], 401)
        for query, code in [
            ("limit=0", "invalid_limit"),
            ("limit=201", "invalid_limit"),
            ("limit=01", "invalid_limit"),
            ("limit=1&limit=2", "invalid_query"),
            ("extra=1", "invalid_query"),
            ("limit", "invalid_query"),
            ("after=", "invalid_cursor"),
            ("after=a", "invalid_cursor"),
            ("after=%2F", "invalid_cursor"),
        ]:
            with self.subTest(query=query):
                self.assertEqual(
                    self.request("GET", "/v1/transactions?" + query), (400, {"error": code}),
                )

    def test_ledger_pagination_is_bounded_and_includes_late_arrivals(self):
        first = self.request("GET", "/v1/transactions")
        self.assertEqual(first[0], 200)
        self.assertEqual(first[1]["records"], [])
        for _ in range(101):
            ingest(self.path, {**FIXTURE, "event_id": str(uuid4())})
        url = "/v1/transactions?after=" + first[1]["next_cursor"]
        status, page = self.request("GET", url)
        self.assertEqual(status, 200)
        self.assertEqual(len(page["records"]), 100)
        self.assertTrue(page["has_more"])
        backdated = {**FIXTURE, "event_id": str(uuid4()), "occurred_at": "2026-01-01T00:00:00Z"}
        _, acknowledgement = self.submit(backdated)
        next_url = "/v1/transactions?limit=200&after=" + page["next_cursor"]
        status, last = self.request("GET", next_url)
        self.assertEqual(status, 200)
        self.assertEqual(len(last["records"]), 2)
        self.assertEqual(last["records"][-1]["transaction_id"], acknowledgement["transaction_id"])
        self.assertFalse(last["has_more"])
        ids = {row["transaction_id"] for row in page["records"] + last["records"]}
        self.assertEqual(len(ids), 102)
        self.assertEqual(self.request("GET", url), (200, page))

    def test_ledger_rejects_a_checkpoint_from_another_database(self):
        replacement = self.path.with_name("replacement.sqlite3")
        migrate(replacement)
        after = ledger_page(replacement, None, 1)["next_cursor"]
        self.assertEqual(
            self.request("GET", "/v1/transactions?after=" + after),
            (409, {"error": "cursor_reset_required"}),
        )

    def test_ledger_rejects_a_replaced_checkpoint_row(self):
        self.assertEqual(self.submit()[0], 201)
        _, initial = self.request("GET", "/v1/transactions")
        another = {**FIXTURE, "event_id": str(uuid4())}
        _, replacement = self.submit(another)
        with closing(connect(self.path)) as db, db:
            db.execute("DELETE FROM transaction_feed")
            db.execute(
                "INSERT INTO transaction_feed VALUES (1, ?)", (replacement["transaction_id"],),
            )
        self.assertEqual(
            self.request("GET", "/v1/transactions?after=" + initial["next_cursor"]),
            (409, {"error": "cursor_reset_required"}),
        )

    def test_upgrade_preserves_v1_transactions_and_original_event_payload(self):
        legacy = self.path.with_name("version-one.sqlite3")
        transaction_id = str(uuid4())
        payload = json.dumps(FIXTURE, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
        with closing(connect(legacy)) as db, db:
            db.executescript((MIGRATIONS / "001_initial.sql").read_text(encoding="utf-8"))
            db.execute("PRAGMA user_version = 1")
            db.execute("INSERT INTO source_events VALUES (?, ?, ?)",
                       (FIXTURE["event_id"], payload, FIXTURE["occurred_at"]))
            db.execute(
                "INSERT INTO transactions VALUES (?, ?, ?, ?, ?, ?, ?, 'manual_cash', 'confirmed')",
                (transaction_id, FIXTURE["event_id"], FIXTURE["occurred_at"], FIXTURE["time_zone"],
                 FIXTURE["merchant"], FIXTURE["amount_minor"], FIXTURE["currency"]),
            )
        migrate(legacy)
        migrate(legacy)
        self.assertEqual(ingest(legacy, {**FIXTURE, "category_id": "uncategorized"}),
                         (transaction_id, False))
        self.assertEqual(ledger_page(legacy, None, 10)["records"], [{
            "transaction_id": transaction_id, "event_id": FIXTURE["event_id"],
            "occurred_at": FIXTURE["occurred_at"], "time_zone": "Africa/Cairo",
            "merchant": FIXTURE["merchant"], "amount_minor": 29705, "currency": "EGP",
            "category_id": "uncategorized", "source": "manual_cash", "status": "confirmed",
        }])
        with closing(connect(legacy)) as db:
            self.assertEqual(db.execute("SELECT payload FROM source_events").fetchall(), [(payload,)])
            self.assertEqual(db.execute("PRAGMA foreign_key_check").fetchall(), [])

    def test_non_loopback_cleartext_is_disallowed(self):
        with self.assertRaisesRegex(ValueError, "requires TLS"):
            create_server("0.0.0.0", 0, self.path, TOKEN)


if __name__ == "__main__":
    unittest.main()
