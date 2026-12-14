"""Serve the purchase-anomaly Review fixture from a disposable IPv4 loopback server."""

import argparse
from contextlib import closing, contextmanager
from datetime import timedelta
import json
from pathlib import Path
import re
import sqlite3
from tempfile import TemporaryDirectory
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.purchase_anomalies import purchase_anomaly_review
from desktop.server import create_server, ingest, migrate, validate_id


FIXTURE_PATH = Path(__file__).resolve().parents[1] / "tests" / "fixtures" / "purchase_anomaly_review.json"
TOKEN = "synthetic-purchase-anomaly-fixture-token"
REVIEW_PATH = re.compile(r"/v1/transactions/([^/]+)/purchase-anomaly-review")


@contextmanager
def fixture_server(*, configured: bool, port: int = 0):
    """Yield the local server and its fresh synthetic ledger until the caller closes them."""
    fixture = json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))
    policy = {}
    if configured:
        values = fixture["synthetic_policy"]
        policy = {
            "window": timedelta(minutes=values["window_minutes"]),
            "repeated_count": values["repeated_count"],
            "frequency_count": values["frequency_count"],
        }

    with TemporaryDirectory(prefix="talker-anomaly-review-") as scratch:
        ledger = Path(scratch) / "ledger.sqlite3"
        migrate(ledger)
        for purchase in fixture["purchases"]:
            event = {field: purchase[field] for field in ("occurred_at", "amount_minor", "currency")}
            event.update(event_id=str(uuid4()), type="manual_cash", merchant="Synthetic fixture",
                         time_zone="Africa/Cairo")
            with patch("desktop.server.uuid4", return_value=UUID(purchase["transaction_id"])):
                ingest(ledger, event)

        with create_server("127.0.0.1", port, ledger, TOKEN) as server:
            class FixtureHandler(server.RequestHandlerClass):
                def do_GET(self):
                    path, query_separator, _ = self.path.partition("?")
                    route = REVIEW_PATH.fullmatch(path)
                    if route is None:
                        return super().do_GET()
                    if not self.authorized():
                        return
                    try:
                        transaction_id = validate_id(route[1])
                        if query_separator:
                            raise ValueError("Unexpected query")
                    except ValueError:
                        self.respond(400, {"error": "invalid_purchase_anomaly_review"})
                        return

                    try:
                        with closing(sqlite3.connect(ledger.as_uri() + "?mode=ro", uri=True)) as db:
                            db.execute("BEGIN")
                            known_purchase = db.execute(
                                """SELECT 1 FROM transactions
                                   WHERE transaction_id = ? AND kind = 'expense' AND status = 'confirmed'""",
                                (transaction_id,),
                            ).fetchone()
                            if known_purchase is None:
                                self.respond(404, {"error": "transaction_not_found"})
                                return
                            response = purchase_anomaly_review(db, transaction_id, **policy)
                    except sqlite3.Error:
                        self.respond(503, {"error": "storage_unavailable"})
                        return
                    self.respond(200, response)

            server.RequestHandlerClass = FixtureHandler
            yield server, ledger


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=0, help="IPv4 loopback port, or 0 for a free port")
    parser.add_argument("--fixture-policy", action="store_true", help="Enable only the synthetic fixture policy")
    args = parser.parse_args()
    with fixture_server(configured=args.fixture_policy, port=args.port) as (server, _):
        print(f"Talker synthetic Review on http://127.0.0.1:{server.server_port}", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
