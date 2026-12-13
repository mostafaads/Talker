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

from desktop.server import MIGRATIONS, connect, create_server, encode_cursor, ingest, ledger_page, migrate

TOKEN = "synthetic-test-token-aaaaaaaaaaaaaaaa"
FIXTURES = Path(__file__).with_name("fixtures")
FIXTURE = json.loads(
    (FIXTURES / "manual_cash.json").read_text(encoding="utf-8")
)
CASHFLOW = json.loads((FIXTURES / "cashflow_contract.json").read_text(encoding="utf-8"))
CATEGORY_REVIEW = json.loads((FIXTURES / "category_correction.json").read_text(encoding="utf-8"))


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
            self.assertEqual(db.execute("PRAGMA user_version").fetchone(), (16,))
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
                    """SELECT transaction_id, label, amount_minor, currency, occurred_at,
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

    def test_live_cashflow_fixture(self):
        cases = CASHFLOW["event_cases"]
        events = {case["name"]: case["request"] for case in cases}
        exchanges = CASHFLOW["http_exchanges"]

        def exchange(name):
            case = exchanges[name]
            status, body = self.request(case["method"], case["path"], case.get("request"))
            self.assertEqual((status, body), (case["response"]["status"], case["response"]["body"]))

        self.assertEqual(self.request("GET", "/v2/transactions", token=None)[0], 401)
        self.assertEqual(self.request("GET", "/v1/income-sources", token=None)[0], 401)
        self.assertEqual(self.request("PUT", exchanges["income_source_create"]["path"],
                                      {"label": "Synthetic blocked source"}, token=None)[0], 401)
        self.assertEqual(self.submit(events["salary_offline_replay"]),
                         (409, {"error": "relation_not_ready"}))
        exchange("refund_dependency_pending")
        exchange("income_source_create")
        exchange("income_source_replay")
        self.assertEqual(self.request("PUT", exchanges["income_source_create"]["path"],
                                      {"label": "Synthetic changed source"}),
                         (409, {"error": "income_source_id_conflict"}))
        other_source = CASHFLOW["income_sources"][1]
        self.assertEqual(self.request("PUT", "/v1/income-sources/" + other_source["source_id"],
                                      {"label": other_source["label"]}), (201, other_source))
        exchange("income_source_read")

        ids = [UUID(case["expected"]["transaction_id"]) for case in cases]
        with patch("desktop.server.uuid4", side_effect=ids):
            for case in cases:
                expected = case["expected"]
                body = {"event_id": case["request"]["event_id"], "transaction_id": expected["transaction_id"]}
                self.assertEqual(self.submit(case["request"]), (expected["first_status"], body))
                self.assertEqual(self.submit(case["request"]), (expected["replay_status"], body))
        exchange("refund_conflicting_replay")

        status, legacy = self.request("GET", "/v1/transactions")
        self.assertEqual(status, 200)
        self.assertEqual([row["transaction_id"] for row in legacy["records"]], [str(ids[0])])
        self.assertNotIn("kind", legacy["records"][0])
        status, first = self.request("GET", "/v2/transactions?limit=2")
        self.assertEqual(status, 200)
        self.assertTrue(first["has_more"])
        expected_first = next(case["response"]["body"] for case in exchanges.values()
                              if case["path"] == "/v2/transactions?limit=2")
        self.assertEqual(first["records"], expected_first["records"])
        status, second = self.request("GET", "/v2/transactions?after=" + first["next_cursor"])
        self.assertEqual(status, 200)
        self.assertFalse(second["has_more"])
        for version, cursor in [(1, first["next_cursor"]), (2, legacy["next_cursor"])]:
            self.assertEqual(self.request("GET", f"/v{version}/transactions?after={cursor}"),
                             (409, {"error": "cursor_reset_required"}))
        rows = first["records"] + second["records"]
        self.assertEqual([row["transaction_id"] for row in rows], [str(key) for key in ids])
        self.assertEqual([row["kind"] for row in rows], [case["expected"]["kind"] for case in cases])
        self.assertEqual(rows[-1]["transfer_id"], events["owned_account_transfer"]["transfer_id"])
        self.assertEqual(rows[-2]["refund_of_transaction_id"], str(ids[0]))
        actual = {}
        for row in rows:
            totals = actual.setdefault(row["currency"], {"income_minor": 0, "spending_minor": 0})
            if row["kind"] == "income":
                totals["income_minor"] += row["amount_minor"]
            elif row["kind"] == "expense":
                totals["spending_minor"] += row["amount_minor"]
            elif row["kind"] == "refund":
                totals["spending_minor"] -= row["amount_minor"]
        for totals in actual.values():
            totals["net_minor"] = totals["income_minor"] - totals["spending_minor"]
        self.assertEqual(actual, CASHFLOW["expected"]["cashflow"])

    def test_category_review_fixture_preserves_ledger_identity_and_checkpoints(self):
        ids = CATEGORY_REVIEW["ids"]
        exchanges = CATEGORY_REVIEW["exchanges"]
        original = {**FIXTURE, "merchant": "Synthetic Market"}
        peer = {**original, "event_id": str(uuid4()), "merchant": " synthetic  MARKET "}
        with patch("desktop.server.uuid4", side_effect=[UUID(ids["tx"]), UUID(ids["peer"])]):
            self.assertEqual(self.submit(original)[0], 201)
            self.assertEqual(self.submit(peer)[0], 201)

        def exchange(name):
            case = exchanges[name]
            actual = self.request(case["method"], case["path"], case.get("request"))
            self.assertEqual(actual, (case["response"]["status"], case["response"]["body"]))

        initial = {version: self.request("GET", f"/v{version}/transactions")[1] for version in (1, 2)}
        with closing(connect(self.path)) as db:
            stored_payload = db.execute(
                "SELECT payload FROM source_events WHERE event_id = ?", (original["event_id"],),
            ).fetchone()[0]
        route = exchanges["correction"]["path"]
        correction = exchanges["correction"]["request"]
        self.assertEqual(self.request("PUT", route, correction, token=None)[0], 401)
        self.assertEqual(self.request("GET", exchanges["initial"]["path"], token=None)[0], 401)
        self.assertEqual(self.request("PUT", route, {**correction, "learn": "yes"})[0], 400)
        self.assertEqual(self.request("PUT", route, {**correction, "transaction_id": str(uuid4())}),
                         (404, {"error": "transaction_not_found"}))
        exchange("initial")
        exchange("correction")
        self.assertEqual(self.request("PUT", route, {**correction, "category_id": "dining"}),
                         (409, {"error": "category_decision_id_conflict"}))
        exchange("peer_suggestion")
        exchange("stale_revision")

        corrected = {}
        for version, page in initial.items():
            status, update = self.request("GET", f"/v{version}/transactions?after=" + page["next_cursor"])
            self.assertEqual(status, 200)
            self.assertEqual(update["records"], [{**page["records"][0], "category_id": "groceries"}])
            corrected[version] = update
        exchange("undo")
        exchange("peer_after_undo")
        exchange("replay_correction")
        for version, page in corrected.items():
            status, update = self.request("GET", f"/v{version}/transactions?after=" + page["next_cursor"])
            self.assertEqual(status, 200)
            self.assertEqual(update["records"], [initial[version]["records"][0]])
            status, fresh = self.request("GET", f"/v{version}/transactions")
            self.assertEqual(status, 200)
            self.assertEqual(fresh["records"], list(reversed(initial[version]["records"])))
        self.assertEqual(self.submit(original),
                         (200, {"event_id": original["event_id"], "transaction_id": ids["tx"]}))
        with closing(connect(self.path)) as db:
            self.assertEqual(db.execute("SELECT count(*) FROM category_decisions").fetchone(), (2,))
            self.assertEqual(db.execute("SELECT payload FROM source_events WHERE event_id = ?", (original["event_id"],))
                             .fetchone()[0], stored_payload)
            self.assertEqual(db.execute("PRAGMA foreign_key_check").fetchall(), [])

    def test_category_suggestions_need_explicit_review_and_undo_restores_prior_rule(self):
        original = {**FIXTURE, "merchant": "Synthetic merchant"}
        source = self.submit(original)[1]["transaction_id"]
        peer = self.submit({**original, "event_id": str(uuid4())})[1]["transaction_id"]

        def record(key, body):
            return self.request("PUT", "/v1/category-decisions/" + key, body)

        def review(key):
            return self.request("GET", f"/v1/transactions/{key}/category-review")[1]

        first, second, undo, accepted = (str(uuid4()) for _ in range(4))
        edit = {"transaction_id": source, "action": "correct", "expected_revision": None, "learn": True}
        self.assertEqual(record(first, {**edit, "category_id": "dining"})[0], 201)
        self.assertEqual(record(second, {**edit, "expected_revision": first, "category_id": "groceries"})[0], 201)
        self.assertEqual(review(peer)["category_id"], "uncategorized")
        self.assertEqual(review(peer)["suggestion"]["rule_version"], second)
        revert = {"transaction_id": source, "action": "undo", "expected_revision": second}
        self.assertEqual(record(str(uuid4()), {**revert, "undo_decision_id": first}),
                         (409, {"error": "category_undo_unavailable"}))
        self.assertEqual(record(undo, {**revert, "undo_decision_id": second})[0], 201)
        self.assertEqual(review(source)["undo_decision_id"], first)
        self.assertEqual(review(peer)["suggestion"]["rule_version"], first)
        explicit = {"transaction_id": peer, "action": "correct", "expected_revision": None}
        self.assertEqual(record(accepted, {**explicit, "category_id": "groceries", "suggestion_rule_version": second}),
                         (409, {"error": "category_suggestion_changed"}))
        self.assertEqual(record(accepted, {**explicit, "category_id": "dining", "suggestion_rule_version": first})[0], 201)
        self.assertEqual(review(peer)["category_id"], "dining")
        self.assertIsNone(review(peer)["suggestion"])
        self.assertEqual(record(str(uuid4()), {**revert, "expected_revision": undo, "undo_decision_id": first})[0], 201)
        self.assertEqual(review(source)["category_id"], "uncategorized")
        self.assertIsNone(review(source)["suggestion"])

    def test_category_writes_serialize_review_revision(self):
        transaction = self.submit()[1]["transaction_id"]

        def record(category_id):
            return self.request("PUT", "/v1/category-decisions/" + str(uuid4()), {
                "action": "correct", "transaction_id": transaction, "category_id": category_id,
                "expected_revision": None,
            })

        with ThreadPoolExecutor(max_workers=2) as executor:
            results = list(executor.map(record, ["dining", "shopping"]))
        self.assertEqual(sorted(status for status, _ in results), [201, 409])
        winning_revision = next(body["revision"] for status, body in results if status == 201)
        self.assertIn((409, {"error": "category_revision_conflict", "current_revision": winning_revision}), results)
        with closing(connect(self.path)) as db:
            self.assertEqual(db.execute("SELECT count(*) FROM category_decisions").fetchone(), (1,))
            self.assertEqual(db.execute("SELECT count(*) FROM transaction_feed").fetchone(), (2,))

    def test_safety_net_fixture_and_revision_replay(self):
        exchanges = CASHFLOW["http_exchanges"]
        assets = CASHFLOW["asset_cases"]
        ledger_before = self.request("GET", "/v2/transactions")
        self.assertEqual(self.request("GET", "/v1/assets", token=None)[0], 401)
        valuation = exchanges["valuation_create"]
        self.assertEqual(self.request("PUT", valuation["path"], valuation["request"]),
                         (409, {"error": "relation_not_ready"}))
        for name in ("asset_create", "asset_mutation_replay", "asset_revision_conflict",
                     "valuation_create", "valuation_replay"):
            exchange = exchanges[name]
            with self.subTest(name=name):
                self.assertEqual(self.request("PUT", exchange["path"], exchange["request"]),
                                 (exchange["response"]["status"], exchange["response"]["body"]))
        for asset in assets[1:]:
            metadata = {key: asset[key] for key in ("label", "asset_type", "availability")}
            metadata.update(expected_revision=0, mutation_id=str(uuid4()))
            self.assertEqual(self.request("PUT", "/v1/assets/" + asset["asset_id"], metadata)[0], 201)
        for asset, snapshot in ((assets[0], assets[0]["snapshots"][0]), (assets[1], assets[1]["snapshots"][0])):
            path = "/v1/assets/" + asset["asset_id"] + "/valuations/" + snapshot["snapshot_id"]
            body = {key: snapshot[key] for key in ("valuation_date", "amount_minor", "currency")}
            self.assertEqual(self.request("PUT", path, body)[0], 201)
            self.assertEqual(self.request("PUT", path, {**body, "amount_minor": 1}),
                             (409, {"error": "asset_snapshot_id_conflict"}))
        creation = exchanges["asset_create"]
        update = {**creation["request"], "expected_revision": 1, "mutation_id": str(uuid4()),
                  "label": "Synthetic renamed reserve"}
        self.assertEqual(self.request("PUT", creation["path"], update),
                         (200, {"asset_id": assets[0]["asset_id"], "mutation_id": update["mutation_id"], "revision": 2}))
        self.assertEqual(self.request("PUT", creation["path"], creation["request"]),
                         (200, creation["response"]["body"]))
        self.assertEqual(self.request("PUT", creation["path"], {**update, "label": "Synthetic changed payload"}),
                         (409, {"error": "asset_mutation_id_conflict"}))

        _, listing = self.request("GET", "/v1/assets")
        totals = {}
        for record in listing["records"]:
            latest = record["latest_valuation"]
            if latest is not None:
                totals.setdefault(record["availability"], {})[latest["currency"]] = latest["amount_minor"]
        self.assertEqual(totals, CASHFLOW["expected"]["asset_current_subtotals"])
        self.assertEqual(sum(record["latest_valuation"] is None for record in listing["records"]), 1)
        self.assertEqual(self.request("GET", "/v2/transactions"), ledger_before)
        with closing(connect(self.path)) as db:
            count = db.execute("SELECT count(*) FROM asset_valuations").fetchone()[0]
            self.assertEqual(count, CASHFLOW["expected"]["asset_snapshot_count_after_replays"])

    def test_valuation_history_checkpoint_keeps_a_stable_date_order(self):
        asset_id, other_asset = (item["asset_id"] for item in CASHFLOW["asset_cases"][:2])
        for key in (asset_id, other_asset):
            self.assertEqual(self.request("PUT", "/v1/assets/" + key, {
                "label": "Synthetic asset", "asset_type": "savings", "expected_revision": 0, "mutation_id": str(uuid4()),
            })[0], 201)
        path = f"/v1/assets/{asset_id}/valuations"
        ids = [str(uuid4()) for _ in range(4)]
        for snapshot_id, day in zip(ids, ("2026-11-01", "2026-11-30", "2026-11-30")):
            self.assertEqual(self.request("PUT", path + "/" + snapshot_id, {
                "valuation_date": day, "amount_minor": 0, "currency": "EGP",
            })[0], 201)
        status, page = self.request("GET", path + "?limit=1")
        self.assertEqual(status, 200)
        self.assertTrue(page["has_more"])
        self.assertEqual(page["records"][0]["snapshot_id"], ids[2])
        cursor = page["next_cursor"]
        self.assertEqual(self.request("GET", f"/v1/assets/{other_asset}/valuations?after=" + cursor),
                         (409, {"error": "cursor_reset_required"}))
        self.assertEqual(self.request("PUT", path + "/" + ids[3], {
            "valuation_date": "2026-11-15", "amount_minor": 1, "currency": "EGP",
        })[0], 201)
        status, page = self.request("GET", path + "?after=" + cursor)
        self.assertEqual(status, 200)
        self.assertFalse(page["has_more"])
        self.assertEqual([row["snapshot_id"] for row in page["records"]], [ids[1], ids[0]])
        status, fresh = self.request("GET", path)
        self.assertEqual(status, 200)
        self.assertEqual([row["snapshot_id"] for row in fresh["records"]], [ids[2], ids[1], ids[3], ids[0]])

    def test_refund_limit_is_atomic_and_replay_precedes_balance_check(self):
        expense = self.submit()[1]
        refund = {
            **{key: FIXTURE[key] for key in ("occurred_at", "time_zone", "currency")},
            "type": "manual_refund", "label": "Synthetic refund",
            "refund_of_transaction_id": expense["transaction_id"], "amount_minor": 20000,
        }
        attempts = [{**refund, "event_id": str(uuid4())} for _ in range(2)]
        with ThreadPoolExecutor(max_workers=2) as executor:
            results = list(executor.map(self.submit, attempts))
        self.assertEqual(sorted(status for status, _ in results), [201, 400])
        winner = next(index for index, (status, _) in enumerate(results) if status == 201)
        self.assertEqual(self.submit({**refund, "event_id": str(uuid4()), "amount_minor": 9705})[0], 201)
        self.assertEqual(self.submit(attempts[winner]), (200, results[winner][1]))
        self.assertEqual(self.submit({**refund, "event_id": str(uuid4()), "amount_minor": 1})[0], 400)

    def test_cashflow_upgrade_retains_legacy_checkpoint(self):
        migration_path = MIGRATIONS
        legacy_path = Path(self.temp.name) / "v2.sqlite3"
        with patch("desktop.server.MIGRATIONS") as migrations:
            migrations.glob.return_value = sorted(migration_path.glob("*.sql"))[:2]
            migrate(legacy_path)
        with closing(connect(legacy_path)) as db, db:
            transaction_id = str(uuid4())
            db.execute("INSERT INTO source_events VALUES (?, ?, ?)",
                       (FIXTURE["event_id"], json.dumps(FIXTURE), FIXTURE["occurred_at"]))
            db.execute(
                """INSERT INTO transactions (transaction_id, event_id, occurred_at, time_zone,
                            merchant, amount_minor, currency, category_id, source, status)
                   VALUES (?, ?, ?, ?, ?, ?, ?, 'uncategorized', 'manual_cash', 'confirmed')""",
                (transaction_id, FIXTURE["event_id"], FIXTURE["occurred_at"], FIXTURE["time_zone"],
                 FIXTURE["merchant"], FIXTURE["amount_minor"], FIXTURE["currency"]),
            )
            database_id = db.execute("SELECT database_id FROM ledger_identity").fetchone()[0]
        checkpoint = encode_cursor(database_id, 1, transaction_id)
        migrate(legacy_path)
        self.assertEqual(ledger_page(legacy_path, None, 1)["next_cursor"], checkpoint)
        self.assertEqual(ledger_page(legacy_path, (database_id, 1, transaction_id), 1)["records"], [])
        self.assertEqual(ingest(legacy_path, FIXTURE), (transaction_id, False))
        with closing(connect(legacy_path)) as db:
            self.assertEqual(db.execute("PRAGMA foreign_key_check").fetchall(), [])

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
