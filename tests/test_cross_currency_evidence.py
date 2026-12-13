from contextlib import closing
from copy import deepcopy
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import UUID, uuid4

from desktop.archive import EvidenceArchive
from desktop.ledger_archive import canonical_records
from desktop.receipts import ReceiptStore
from desktop.recovery_snapshot import SnapshotError, create_snapshot, fingerprint, restore_snapshot
from desktop.server import connect
from test_category_tree import collect
from test_expense_category_assignments import write
from test_receipt_http import FIXTURES, running
from test_receipt_spending_splits import APPROVAL


EXAMPLE = json.loads((FIXTURES / "cross_currency_receipt_matching.json").read_text(encoding="utf-8"))
RECEIPT = EXAMPLE["receipt"]
DEBIT = EXAMPLE["final_debit"]
BODY = EXAMPLE["approve"]["request"]
RESPONSE = EXAMPLE["approve"]["response"]
GET = EXAMPLE["wire"]["get"]
PUT = EXAMPLE["wire"]["approve"]
CANDIDATES = EXAMPLE["wire"]["review_candidate_examples"]
TX = BODY["transaction_id"]
SOURCE = "43000000-0000-4000-8000-000000000002"
BINDINGS = {SOURCE: (DEBIT["account_id"], "nbe", "sms")}


def seed_debit(port, ledger, *, posted=True, total=None, fee=(None, None), tx=TX, debit=DEBIT):
    amount = debit["amount_minor"] if total is None else total
    event = {"event_id": str(uuid4()), "type": "manual_cash", "occurred_at": debit["occurred_at"],
             "time_zone": "Africa/Cairo", "merchant": debit["merchant"], "amount_minor": amount,
             "currency": debit["currency"]}
    with patch("desktop.server.uuid4", return_value=UUID(tx)):
        assert write(port, "POST", "/v1/events", event)[0] == 201
    candidate = {"source_id": SOURCE, "account_id": DEBIT["account_id"], "provider": "nbe", "channel": "sms",
                 "schema_version": 1, "kind": "purchase", "currency": DEBIT["currency"], "amount_minor": amount,
                 "merchant": DEBIT["merchant"], "occurred_on": RESPONSE["observation"]["cairo_day"],
                 "transfer_direction": None}
    assert write(port, "PUT", "/v1/bank-alerts/" + debit["evidence_id"], candidate)[0] == 201
    link = {"action": "link_existing", "evidence_id": debit["evidence_id"], "transaction_id": tx}
    assert write(port, "PUT", f"/v1/bank-alert-decisions/{uuid4()}", link)[0] == 201
    if posted:
        with closing(connect(ledger)) as db, db:
            db.execute(
                """INSERT INTO posted_card_debits
                   (debit_id, evidence_id, transaction_id, posted_on, fee_minor, fee_treatment,
                    reference_namespace, reference_token) VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                (debit["debit_id"], debit["evidence_id"], tx, debit["posted_on"], *fee,
                 debit["reference"]["namespace"], debit["reference"]["token"]),
            )


def seed_receipt(port, ledger, *, evidence_id=RECEIPT["evidence_id"], digest=None, reference=True, extraction=None):
    payload = deepcopy(APPROVAL)
    candidate = payload["candidate"]
    candidate.update(evidence_id=evidence_id, sha256=digest or "8" * 64)
    candidate["extraction"].update(merchant=RECEIPT["merchant"], receipt_date=RECEIPT["invoice_date"],
                                   currency=RECEIPT["currency"], total_minor=RECEIPT["total_minor"],
                                   tax_minor=None, discount_minor=None, fees_minor=None, line_items=None)
    if extraction is not None:
        candidate["extraction"].update(extraction)
    status, result = write(port, "POST", "/v1/receipt-candidates", payload)
    assert status in (200, 201), result
    if reference:
        with closing(connect(ledger)) as db, db:
            db.execute("""INSERT INTO cross_currency_receipt_references
                          (evidence_id, reference_namespace, reference_token) VALUES (?, ?, ?)""",
                       (result["evidence_id"], RECEIPT["reference"]["namespace"], RECEIPT["reference"]["token"]))
    return result["evidence_id"]


def approve(port, body=BODY, path=PUT["path"]):
    return write(port, "PUT", path, body)


class CrossCurrencyEvidenceTest(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.ledger = self.root / "ledger.sqlite3"
        self.receipts = self.root / "receipts.sqlite3"

    def test_wire_replay_archive_and_restore(self):
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_debit(port, self.ledger)
            self.assertEqual(collect(port, GET["path"], authenticated=False), (401, {"error": "unauthorized"}))
            self.assertEqual(collect(port, GET["path"]), (200, GET["unmatched"]))
            seed_receipt(port, self.ledger)
            self.assertEqual(collect(port, GET["path"]), (200, GET["review"]))
            self.assertEqual(approve(port), (PUT["status"], RESPONSE))
            linked = collect(port, GET["path"])[1]
            self.assertEqual(linked, GET["linked"])
            self.assertEqual({key: linked[key] for key in GET["android_fields"]},
                             {key: RESPONSE[key] for key in GET["android_fields"]})
            self.assertEqual(approve(port), (PUT["replay_status"], RESPONSE))
            self.assertEqual(approve(port, BODY | {"expected_revision": str(uuid4())})[1]["error"],
                             "cross_currency_decision_conflict")
            self.assertEqual(approve(port, path=f"/v2/cross-currency-link-decisions/{uuid4()}")[1]["error"],
                             "cross_currency_revision_conflict")
            records = collect(port, "/v1/transactions")[1]["records"]
            self.assertEqual([(row["currency"], row["amount_minor"]) for row in records], [("EGP", 50000)])
        records, hashes = canonical_records([TX], self.ledger, self.receipts, include_receipt_hashes=True)
        self.assertEqual(records[0]["evidence_ids"], sorted((RECEIPT["evidence_id"], DEBIT["evidence_id"])))
        self.assertEqual(hashes, {RECEIPT["evidence_id"]: "8" * 64})
        archive, snap, restored = (self.root / name for name in ("archive.db", "snapshot", "restored"))
        EvidenceArchive(archive)
        create_snapshot(self.ledger, self.receipts, archive, snap)
        restore_snapshot(snap, restored)
        with running(restored / "ledger.sqlite3", restored / "receipts.sqlite3") as port:
            self.assertEqual(collect(port, GET["path"]), (200, GET["linked"]))
            self.assertEqual(approve(port), (200, RESPONSE))
        restored_records = canonical_records([TX], restored / "ledger.sqlite3", restored / "receipts.sqlite3",
                                             include_receipt_hashes=True)
        self.assertEqual(restored_records, (records, hashes))
        corrupted = snap / "ledger.sqlite3"
        with closing(connect(corrupted)) as db, db:
            bad = deepcopy(RESPONSE)
            bad["observation"]["quote_per_base"]["numerator"] = "51"
            db.execute("UPDATE cross_currency_links SET response_json = ?", (json.dumps(bad),))
        manifest = snap / "manifest.json"
        info = json.loads(manifest.read_text(encoding="utf-8"))
        info["files"]["ledger.sqlite3"] = fingerprint(corrupted)
        manifest.write_text(json.dumps(info), encoding="utf-8")
        with self.assertRaisesRegex(SnapshotError, "Cannot verify cross-currency evidence"):
            restore_snapshot(snap, self.root / "rejected")

    def test_review_ambiguity_alias_and_fees(self):
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_receipt(port, self.ledger)
            alias = str(uuid4())
            self.assertEqual(seed_receipt(port, self.ledger, evidence_id=alias, reference=False,
                                          extraction={"merchant": "synthetic stream"}),
                             RECEIPT["evidence_id"])
            repeat = CANDIDATES["repeat_subscription"]
            other = repeat["receipt_evidence_id"]
            seed_receipt(port, self.ledger, evidence_id=other, digest="9" * 64, reference=False,
                         extraction={"total_minor": 1200})
            seed_debit(port, self.ledger, total=51000, fee=(1000, "included_in_debit"))
            detail = collect(port, GET["path"])[1]
            self.assertIsNone(detail["observation"])
            self.assertEqual(len(detail["candidates"]), 2)
            self.assertEqual({row["reason"] for row in detail["candidates"]}, {"owner_review"})
            details = {row["receipt_evidence_id"]: row["receipt"] for row in detail["candidates"]}
            original = GET["review"]["candidates"][0]["receipt"]
            self.assertEqual(details, {RECEIPT["evidence_id"]: original, other: repeat["receipt"]})
            self.assertIn(repeat, detail["candidates"])
            self.assertEqual(approve(port, BODY | {"approved": False}),
                             (400, {"error": "cross_currency_invalid"}))
            self.assertEqual(approve(port, BODY | {"receipt_evidence_id": str(uuid4())}),
                             (404, {"error": "cross_currency_receipt_not_found"}))
            written, ack = approve(port, BODY | {"receipt_evidence_id": alias})
            self.assertEqual(written, 201)
            self.assertEqual(ack["receipt_evidence_id"], RECEIPT["evidence_id"])
            rate = ack["observation"]
            self.assertEqual(rate["fee"], {"currency": "EGP", "minor": 1000, "treatment": "included_in_debit"})
            self.assertEqual(rate["quote_per_base"], {"numerator": "50", "denominator": "1"})
            self.assertEqual(rate["debit_amount_minor"], 51000)
            self.assertEqual(approve(port, BODY | {"receipt_evidence_id": alias}), (200, ack))

    def test_candidate_details_allow_missing_labels_and_omit_alias_only_metadata(self):
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_debit(port, self.ledger)
            seed_receipt(port, self.ledger, extraction={"merchant": None, "receipt_date": None})
            _, result = collect(port, GET["path"])
            candidate, = result["candidates"]
            self.assertEqual(candidate, CANDIDATES["missing_labels"])
            alias_only = CANDIDATES["alias_only_approval"]
            canonical = alias_only["receipt_evidence_id"]
            ReceiptStore(self.receipts).register(canonical, "9" * 64)
            alias = str(uuid4())
            self.assertEqual(seed_receipt(port, self.ledger, evidence_id=alias, digest="9" * 64, reference=False),
                             canonical)
            _, result = collect(port, GET["path"])
            candidates = {candidate["receipt_evidence_id"]: candidate for candidate in result["candidates"]}
            self.assertEqual(candidates[canonical], alias_only)
            self.assertNotIn(alias, candidates)
            self.assertIsNone(result["observation"])

    def test_bank_alert_link_is_not_proof_of_final_posting_or_active_account(self):
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_receipt(port, self.ledger)
            seed_debit(port, self.ledger, posted=False)
            self.assertEqual(approve(port), (409, {"error": "cross_currency_debit_not_confirmed"}))
            with closing(connect(self.ledger)) as db, db:
                db.execute("INSERT INTO posted_card_debits (debit_id, evidence_id, transaction_id) VALUES (?, ?, ?)",
                           (DEBIT["debit_id"], DEBIT["evidence_id"], TX))
        with running(self.ledger, self.receipts, bank_sources={}) as port:
            self.assertEqual(collect(port, GET["path"]), (200, GET["unmatched"]))
            self.assertEqual(approve(port), (403, {"error": "bank_source_not_allowed"}))
        with closing(connect(self.ledger)) as db:
            self.assertEqual(db.execute("SELECT count(*) FROM cross_currency_links").fetchone(), (0,))

    def test_one_receipt_per_purchase_and_distinct_rates_on_same_day(self):
        with running(self.ledger, self.receipts, bank_sources=BINDINGS) as port:
            seed_debit(port, self.ledger)
            seed_receipt(port, self.ledger)
            self.assertEqual(approve(port), (201, RESPONSE))
            tx, evidence, debit_id = (str(uuid4()) for _ in range(3))
            separate = DEBIT | {"evidence_id": evidence, "debit_id": debit_id}
            seed_debit(port, self.ledger, total=51200, tx=tx, debit=separate, fee=(1000, "separate_posting"))
            request = BODY | {"transaction_id": tx, "debit_evidence_id": evidence}
            path = f"/v2/cross-currency-link-decisions/{uuid4()}"
            self.assertEqual(approve(port, request, path), (409, {"error": "cross_currency_receipt_already_linked"}))
            legacy = {"action": "link_existing", "decision_id": str(uuid4()), "evidence_id": RECEIPT["evidence_id"],
                      "transaction_id": tx, "decided_at": "2026-12-06T10:00:00Z"}
            self.assertEqual(write(port, "POST", "/v1/receipt-decisions", legacy),
                             (409, {"error": "receipt_conflict"}))
            receipt_id = seed_receipt(port, self.ledger, evidence_id=str(uuid4()), digest="9" * 64, reference=False)
            status, linked = approve(port, request | {"receipt_evidence_id": receipt_id}, path)
            self.assertEqual(status, 201)
            self.assertEqual(linked["observation"]["quote_per_base"], {"numerator": "256", "denominator": "5"})
            self.assertEqual(linked["observation"]["cairo_day"], RESPONSE["observation"]["cairo_day"])
            self.assertEqual(linked["observation"]["rate_quote_minor"], 51200)
