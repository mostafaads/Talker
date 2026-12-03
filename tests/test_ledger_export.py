from contextlib import closing
import csv
import http.client
from io import BytesIO, StringIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from desktop.ledger_export import csv_cell
from test_receipt_http import FIXTURES, TOKEN, running, send

SAMPLE = json.loads((FIXTURES / "ledger_export.json").read_text(encoding="utf-8"))
NS = {"s": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}


def request_export(port, query, *, authorized=True):
    headers = {"Authorization": f"Bearer {TOKEN}"} if authorized else {}
    with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=10)) as client:
        client.request("GET", "/v1/ledger/export?" + query, headers=headers)
        response = client.getresponse()
        return response.status, dict(response.getheaders()), response.read()


def call(port, method, path, body):
    return send(port, {"method": method, "path": path, "body": body})


class LedgerExportTest(unittest.TestCase):
    def test_three_formats_from_authenticated_ledger_and_evidence(self):
        records = SAMPLE["records"]
        receipts = json.loads((FIXTURES / "receipt_http.json").read_text(encoding="utf-8"))
        first_approval = next(step["request"]["body"] for step in receipts["steps"]
                              if step.get("request", {}).get("path") == "/v1/receipt-candidates"
                              and step.get("response", {}).get("status") == 201)
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            with running(root / "ledger.sqlite3", root / "receipts.sqlite3") as port:
                source = records[1]["income_source_id"]
                self.assertEqual(call(port, "PUT", "/v1/income-sources/" + source, {"label": "Synthetic salary"})["status"], 201)
                insert = (
                    {"type": "manual_cash", "merchant": records[0]["label"], "category_id": "groceries"},
                    {"type": "manual_income", "label": records[1]["label"], "income_source_id": source},
                    {"type": "manual_refund", "label": records[2]["label"],
                     "refund_of_transaction_id": records[0]["transaction_id"]},
                    {"type": "manual_transfer", "label": records[3]["label"], "transfer_id": records[3]["transfer_id"],
                     "from_account_ref": "synthetic-checking", "to_account_ref": "synthetic-savings"},
                )
                with patch("desktop.server.uuid4", side_effect=[UUID(row["transaction_id"]) for row in records]):
                    for row, fields in zip(records, insert):
                        body = {key: row[key] for key in ("event_id", "occurred_at", "amount_minor", "currency")}
                        body.update(fields, time_zone="Africa/Cairo")
                        self.assertEqual(call(port, "POST", "/v1/events", body)["status"], 201)
                # A UTC timestamp on the requested day can belong to the next Cairo day.
                self.assertEqual(call(port, "POST", "/v1/events", {
                    "event_id": str(uuid4()), "type": "manual_cash", "merchant": "Synthetic out of range",
                    "occurred_at": "2026-11-30T22:00:00Z", "time_zone": "Africa/Cairo",
                    "amount_minor": 9999, "currency": "EGP",
                })["status"], 201)
                evidence_id = records[0]["evidence_ids"][0]
                alias = str(uuid4())
                for submitted in (evidence_id, alias):
                    approval = call(port, "POST", "/v1/receipt-candidates", {
                        **first_approval, "candidate": {**first_approval["candidate"], "evidence_id": submitted},
                    })
                    self.assertEqual(approval["body"], {"evidence_id": evidence_id})
                    link = call(port, "POST", "/v1/receipt-decisions", {
                        "decision_id": str(uuid4()), "evidence_id": submitted, "transaction_id": records[0]["transaction_id"],
                        "action": "link_existing", "decided_at": "2026-11-30T12:00:00Z",
                    })
                    self.assertEqual(link["status"], 201)

                query = "start=2026-11-30&end=2026-11-30&format="
                self.assertEqual(request_export(port, query + "json", authorized=False)[0], 401)
                self.assertEqual(request_export(port, query + "pdf")[0], 400)
                self.assertEqual(request_export(port, "start=2026-12-01&end=2026-11-30&format=json")[0], 400)
                with patch("desktop.ledger_export.MAX_TRANSACTIONS", 1):
                    self.assertEqual(request_export(port, query + "json")[0], 413)
                with patch("desktop.ledger_export.MAX_LINKS", 0):
                    self.assertEqual(request_export(port, query + "json")[0], 413)
                status, _, data = request_export(port, "start=2026-12-02&end=2026-12-02&format=json")
                self.assertEqual((status, json.loads(data)["records"]), (200, []))
                outputs = {}
                for extension in ("json", "csv", "xlsx"):
                    status, headers, data = request_export(port, query + extension)
                    self.assertEqual(status, 200)
                    self.assertEqual(headers["Cache-Control"], "no-store")
                    self.assertIn('attachment; filename="talker-ledger-2026-11-30-2026-11-30.' + extension + '"',
                                  headers["Content-Disposition"])
                    outputs[extension] = data
                self.assertEqual(json.loads(outputs["json"]), SAMPLE)
                csv_rows = list(csv.DictReader(StringIO(outputs["csv"].decode("utf-8-sig"))))
                self.assertTrue(outputs["csv"].startswith(b"\xef\xbb\xbf"))
                self.assertEqual([row["transaction_id"] for row in csv_rows], [row["transaction_id"] for row in records])
                self.assertEqual(csv_rows[0]["label"], "'=1+1")
                self.assertEqual(json.loads(csv_rows[0]["evidence_ids"]), [evidence_id])
                self.assertEqual([int(row["spending_minor"]) for row in csv_rows], [20_000, 0, -5_000, 0])
                self.assert_workbook(outputs["xlsx"], records, evidence_id)

    def assert_workbook(self, payload, records, evidence_id):
        with ZipFile(BytesIO(payload)) as book:
            self.assertIsNone(book.testzip())
            strings = ["".join(item.itertext()) for item in ET.fromstring(book.read("xl/sharedStrings.xml"))]
            sheets = [ET.fromstring(book.read(f"xl/worksheets/sheet{n}.xml")) for n in (1, 2)]

            def read_cell(sheet, position):
                cell = sheet.find(f".//s:c[@r='{position}']", NS)
                value = cell.findtext("s:v", namespaces=NS)
                return strings[int(value)] if cell.get("t") == "s" else int(value)

            for sheet in sheets:
                self.assertIsNone(sheet.find(".//s:f", NS))
                self.assertIsNone(sheet.find(".//s:hyperlink", NS))
            self.assertEqual(read_cell(sheets[0], "F2"), "=1+1")
            self.assertEqual(read_cell(sheets[0], "A2"), records[0]["transaction_id"])
            self.assertEqual(read_cell(sheets[0], "D2"), "2026-11-30")
            self.assertEqual(read_cell(sheets[0], "J3"), 12_500)
            self.assertEqual(read_cell(sheets[0], "K4"), -5_000)
            self.assertEqual(read_cell(sheets[1], "B2"), evidence_id)

    def test_csv_formula_like_text_stays_literal_and_numbers_stay_numeric(self):
        for value in ("=1+1", "  +12", "\tlabel", "\ufeff @label", "＝1", "＠label"):
            with self.subTest(value=value):
                self.assertEqual(csv_cell(value), "'" + value)
        self.assertEqual(csv_cell(-5000), -5000)
        self.assertEqual(csv_cell("Synthetic ordinary label"), "Synthetic ordinary label")

    def test_summer_cairo_range_uses_daylight_offset(self):
        with tempfile.TemporaryDirectory() as temp, running(Path(temp) / "ledger.sqlite3") as port:
            times = ["2026-07-01T20:59:00Z", "2026-07-01T21:00:00Z", "2026-07-02T20:59:59Z", "2026-07-02T21:00:00Z"]
            for time in times:
                self.assertEqual(call(port, "POST", "/v1/events", {
                    "event_id": str(uuid4()), "type": "manual_cash", "merchant": "Synthetic summer purchase",
                    "occurred_at": time, "time_zone": "Africa/Cairo", "amount_minor": 100, "currency": "EGP",
                })["status"], 201)
            status, _, data = request_export(port, "start=2026-07-02&end=2026-07-02&format=json")
            self.assertEqual(status, 200)
            self.assertEqual([row["occurred_at"] for row in json.loads(data)["records"]], times[1:3])
