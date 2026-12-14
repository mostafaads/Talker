from contextlib import closing
from datetime import timedelta
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.purchase_anomalies import purchase_anomaly_review
from desktop.server import connect, ingest, migrate


FIXTURE = json.loads((Path(__file__).with_name("fixtures") / "purchase_anomaly_review.json").read_text(encoding="utf-8"))


class PurchaseAnomalyReviewTest(unittest.TestCase):
    def test_shared_responses(self):
        policy = FIXTURE["synthetic_policy"]
        configured = {
            "window": timedelta(minutes=policy["window_minutes"]),
            "repeated_count": policy["repeated_count"],
            "frequency_count": policy["frequency_count"],
        }
        with TemporaryDirectory() as scratch:
            ledger = Path(scratch) / "ledger.sqlite3"
            migrate(ledger)
            for purchase in FIXTURE["purchases"]:
                identifier = purchase["transaction_id"]
                event = {field: purchase[field] for field in ("occurred_at", "amount_minor", "currency")}
                event.update(event_id=str(uuid4()), type="manual_cash", merchant="Synthetic fixture",
                             time_zone="Africa/Cairo")
                with patch("desktop.server.uuid4", return_value=UUID(identifier)):
                    self.assertEqual(ingest(ledger, event), (identifier, True))
            with closing(connect(ledger)) as db:
                db.execute("PRAGMA query_only = ON")
                for exchange in FIXTURE["exchanges"]:
                    with self.subTest(name=exchange["name"]):
                        expected = exchange["response"]["body"]
                        identifier = expected["transaction_id"]
                        kwargs = configured if exchange["fixture_policy"] else {}
                        self.assertEqual(exchange["request"], {
                            "method": "GET", "path": f"/v1/transactions/{identifier}/purchase-anomaly-review",
                        })
                        self.assertEqual(exchange["response"]["status"], 200)
                        self.assertEqual(purchase_anomaly_review(db, identifier, **kwargs), expected)
                example = next(row for row in FIXTURE["exchanges"] if row["name"] == "unconfigured")
                empty = example["response"]["body"]
                for missing in configured:
                    with self.subTest(missing=missing):
                        partial = {key: value for key, value in configured.items() if key != missing}
                        self.assertEqual(purchase_anomaly_review(db, empty["transaction_id"], **partial), empty)
