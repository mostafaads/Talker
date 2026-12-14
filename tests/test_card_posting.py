from contextlib import closing
import csv
from io import BytesIO, StringIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from desktop.archive import EvidenceArchive
from desktop.card_posting import projected_bank_evidence
from desktop.ledger_archive import canonical_records
from desktop.recovery_snapshot import SnapshotError, create_snapshot, fingerprint, restore_snapshot
from desktop.server import connect
from test_category_tree import collect
from test_cross_currency_evidence import BODY as LINK_BODY, GET as LINK_GET, RESPONSE as LINK_RESPONSE
from test_cross_currency_evidence import seed_receipt, approve
from test_expense_category_assignments import write
from test_ledger_export import NS, request_export
from test_receipt_http import FIXTURES, running


FIXTURE = json.loads((FIXTURES / "card_posting_intake.json").read_text(encoding="utf-8"))
AUTH, POSTED, REVIEW, CONFIRM = (FIXTURE[key] for key in ("authorization", "posting", "review", "confirm"))
BINDING = FIXTURE["binding"]
BINDINGS = {BINDING["source_id"]: tuple(BINDING[key] for key in ("account_id", "provider", "channel"))}
TX = CONFIRM["request"]["transaction_id"]
DAY = LINK_RESPONSE["observation"]["cairo_day"]


def send_exchange(port, exchange, **changes):
    return write(port, exchange["method"], exchange["path"], exchange["request"] | changes)


def expected(exchange, status=None):
    return status or exchange["response"]["status"], exchange["response"]["body"]


def seed_expense(port, identifier=TX, **changes):
    item = POSTED["request"]
    event = {"event_id": str(uuid4()), "type": "manual_cash", "occurred_at": item["occurred_at"],
             "time_zone": "Africa/Cairo", "merchant": item["merchant"], "amount_minor": item["amount_minor"],
             "currency": item["currency"]} | changes
    with patch("desktop.server.uuid4", return_value=UUID(identifier)):
        assert write(port, "POST", "/v1/events", event)[0] == 201


class CardPostingTest(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.ledger = self.root / "ledger.sqlite3"
        self.receipts = self.root / "receipts.sqlite3"

    def test_exact_wire_end_to_end_without_posting_seed(self):
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_expense(port)
            seed_receipt(port, self.ledger)
            self.assertEqual(collect(port, REVIEW["path"], authenticated=False), (401, {"error": "unauthorized"}))
            self.assertEqual(collect(port, REVIEW["path"]), (404, {"error": "card_posting_not_found"}))
            self.assertEqual(send_exchange(port, POSTED), expected(POSTED))
            self.assertEqual(collect(port, LINK_GET["path"]), (200, LINK_GET["unmatched"]))
            self.assertEqual(send_exchange(port, AUTH), expected(AUTH))
            self.assertEqual(collect(port, REVIEW["path"]), expected(REVIEW))
            self.assertEqual(send_exchange(port, POSTED), expected(POSTED, 200))
            self.assertEqual(send_exchange(port, CONFIRM), expected(CONFIRM))
            self.assertEqual(send_exchange(port, CONFIRM), expected(CONFIRM, 200))
            self.assertEqual(collect(port, LINK_GET["path"]), (200, LINK_GET["review"]))
            self.assertEqual(approve(port, LINK_BODY), (201, LINK_RESPONSE))
            summary = collect(port, f"/v2/spending-summary?start={DAY}&end={DAY}")[1]
            self.assertEqual(summary["currencies"]["EGP"]["total_minor"], 50000)
            self.assertEqual(len(collect(port, "/v3/transactions")[1]["records"]), 1)
        rows, _ = canonical_records([TX], self.ledger, self.receipts)
        self.assertEqual(set(rows[0]["evidence_ids"]), {LINK_BODY["receipt_evidence_id"], LINK_BODY["debit_evidence_id"]})

    def test_exports_omit_only_sidecar_evidence_when_receipts_are_unconfigured(self):
        sidecar_id, refund_id = str(uuid4()), str(uuid4())
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_expense(port)
            seed_receipt(port, self.ledger)
            self.assertEqual(send_exchange(port, POSTED), expected(POSTED))
            self.assertEqual(send_exchange(port, CONFIRM), expected(CONFIRM))
            self.assertEqual(approve(port, LINK_BODY), (201, LINK_RESPONSE))
            seed_receipt(port, self.ledger, evidence_id=sidecar_id, digest="9" * 64, reference=False)
            self.assertEqual(write(port, "POST", "/v1/receipt-decisions", {
                "action": "link_existing", "transaction_id": TX, "evidence_id": sidecar_id,
                "decision_id": str(uuid4()), "decided_at": "2026-12-06T10:00:00Z",
            })[0], 201)
            refund = projected_bank_evidence(POSTED["request"]) | {"kind": "refund", "amount_minor": 7500}
            self.assertEqual(write(port, "PUT", f"/v1/bank-alerts/{refund_id}", refund)[0], 201)
            status, result = write(port, "PUT", f"/v1/bank-reconciliation/{uuid4()}", {
                "action": "confirm_refund", "evidence_id": refund_id, "original_transaction_id": TX,
                "occurred_at": "2026-12-06T10:00:00Z",
            })
            self.assertEqual(status, 201, result)
            refund_transaction = result["transaction_id"]
            ledger_links = [(TX, evidence_id) for evidence_id in sorted(
                (LINK_BODY["receipt_evidence_id"], LINK_BODY["debit_evidence_id"])
            )] + [(refund_transaction, refund_id)]
            attached_links = sorted(ledger_links[:2] + [(TX, sidecar_id)]) + ledger_links[2:]
            self.assert_export_links(port, attached_links)
        with running(self.ledger, bank_sources=BINDINGS) as port:
            self.assert_export_links(port, ledger_links)

    def assert_export_links(self, port, expected_links):
        query = f"start={DAY}&end={DAY}&format="
        for extension in ("json", "csv", "xlsx"):
            with self.subTest(format=extension):
                status, _, payload = request_export(port, query + extension)
                self.assertEqual(status, 200)
                if extension == "json":
                    links = [(row["transaction_id"], evidence) for row in json.loads(payload)["records"]
                             for evidence in row["evidence_ids"]]
                elif extension == "csv":
                    rows = csv.DictReader(StringIO(payload.decode("utf-8-sig")))
                    links = [(row["transaction_id"], evidence) for row in rows
                             for evidence in json.loads(row["evidence_ids"])]
                else:
                    with ZipFile(BytesIO(payload)) as book:
                        strings = ["".join(item.itertext()) for item in ET.fromstring(book.read("xl/sharedStrings.xml"))]
                        sheet = ET.fromstring(book.read("xl/worksheets/sheet2.xml"))
                        links = [tuple(strings[int(value.text)] for value in row.findall("s:c/s:v", NS))
                                 for row in sheet.findall(".//s:row", NS)[1:]]
                self.assertEqual(links, expected_links)

    def test_authorization_conflicts_duplicate_state_and_wrong_binding(self):
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_expense(port)
            self.assertEqual(send_exchange(port, AUTH), expected(AUTH))
            self.assertEqual(collect(port, REVIEW["path"])[1]["status"], "authorization_only")
            auth_id = AUTH["response"]["body"]["evidence_id"]
            self.assertEqual(send_exchange(port, CONFIRM, posted_evidence_id=auth_id),
                             (409, {"error": "card_posting_not_confirmable"}))
            self.assertEqual(send_exchange(port, POSTED, account_id=str(uuid4())),
                             (403, {"error": "bank_source_not_allowed"}))
            self.assertEqual(send_exchange(port, POSTED), expected(POSTED))
            self.assertEqual(send_exchange(port, POSTED, amount_minor=51200),
                             (409, {"error": "card_posting_evidence_conflict"}))
            duplicate, evidence = str(uuid4()), str(uuid4())
            self.assertEqual(write(port, "PUT", f"/v2/card-posting-evidence/{evidence}",
                                   POSTED["request"] | {"debit_id": duplicate})[0], 201)
            state = collect(port, REVIEW["path"])[1]
            self.assertEqual((state["status"], state["duplicate_debit_ids"], state["revision"]),
                             ("conflict", [duplicate], evidence))
            self.assertEqual(send_exchange(port, CONFIRM), (409, {"error": "card_posting_not_confirmable"}))
        with running(self.ledger, self.receipts, bank_sources={}) as port:
            self.assertEqual(send_exchange(port, POSTED), (403, {"error": "bank_source_not_allowed"}))
            self.assertEqual(collect(port, REVIEW["path"]), (403, {"error": "bank_source_not_allowed"}))

    def test_reuse_legacy_link_late_authorization_and_restore(self):
        fee_id = str(uuid4())
        fee = {"currency": "EGP", "amount_minor": 1000, "treatment": "separate_posting", "fee_evidence_id": fee_id}
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_expense(port)
            posted = POSTED["response"]["body"]["evidence_id"]
            self.assertEqual(write(port, "PUT", f"/v1/bank-alerts/{posted}",
                                   projected_bank_evidence(POSTED["request"]))[0], 201)
            legacy = {"action": "link_existing", "transaction_id": TX, "evidence_id": posted}
            self.assertEqual(write(port, "PUT", f"/v1/bank-alert-decisions/{uuid4()}", legacy)[0], 201)
            self.assertEqual(send_exchange(port, POSTED, fee=fee), expected(POSTED))
            other = str(uuid4())
            seed_expense(port, other, amount_minor=49900)
            self.assertEqual(send_exchange(port, CONFIRM, transaction_id=other),
                             (409, {"error": "card_posting_transaction_mismatch"}))
            self.assertEqual(send_exchange(port, CONFIRM), expected(CONFIRM))
            self.assertEqual(send_exchange(port, AUTH), expected(AUTH))
            self.assertEqual(collect(port, REVIEW["path"])[1]["revision"], CONFIRM["response"]["body"]["revision"])
            self.assertEqual(send_exchange(port, CONFIRM), expected(CONFIRM, 200))
        with closing(connect(self.ledger)) as db:
            self.assertEqual(db.execute("SELECT fee_minor, fee_treatment FROM posted_card_debits").fetchone(),
                             (1000, "separate_posting"))
            self.assertEqual(db.execute("SELECT count(*) FROM bank_alert_decisions").fetchone(), (1,))
            self.assertEqual(db.execute("SELECT count(*) FROM transactions").fetchone(), (2,))
        archive, snap, restored = (self.root / name for name in ("archive.db", "snapshot", "restored"))
        EvidenceArchive(archive)
        create_snapshot(self.ledger, self.receipts, archive, snap)
        restore_snapshot(snap, restored)
        with running(restored / "ledger.sqlite3", restored / "receipts.sqlite3", bank_sources=BINDINGS) as port:
            self.assertEqual(send_exchange(port, CONFIRM), expected(CONFIRM, 200))
            self.assertEqual(send_exchange(port, POSTED, fee=fee), expected(POSTED, 200))
        with running(restored / "ledger.sqlite3", restored / "receipts.sqlite3", bank_sources={}) as port:
            self.assertEqual(send_exchange(port, CONFIRM), (403, {"error": "bank_source_not_allowed"}))
        with closing(connect(snap / "ledger.sqlite3")) as db, db:
            db.execute("UPDATE posted_card_debits SET fee_minor = 2")
        manifest = snap / "manifest.json"
        info = json.loads(manifest.read_text(encoding="utf-8"))
        info["files"]["ledger.sqlite3"] = fingerprint(snap / "ledger.sqlite3")
        manifest.write_text(json.dumps(info), encoding="utf-8")
        with self.assertRaisesRegex(SnapshotError, "Cannot verify ledger database"):
            restore_snapshot(snap, self.root / "rejected")

    def test_indistinguishable_existing_expenses_require_an_established_link(self):
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_expense(port)
            seed_expense(port, str(uuid4()))
            self.assertEqual(send_exchange(port, POSTED), expected(POSTED))
            self.assertEqual(send_exchange(port, CONFIRM), (409, {"error": "card_posting_expense_ambiguous"}))
            with closing(connect(self.ledger)) as db:
                self.assertEqual(db.execute("SELECT count(*) FROM posted_card_debits").fetchone(), (0,))
                self.assertEqual(db.execute("SELECT count(*) FROM bank_alert_candidates").fetchone(), (0,))
