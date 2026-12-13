"""Link approved receipt provenance to an already confirmed card posting."""
from datetime import date, datetime, timezone
from fractions import Fraction
from itertools import groupby
import json
import re
import sqlite3
from zoneinfo import ZoneInfo

from .bank_alert_review import ReviewError, authorize_binding, canonical_merchant, validate_candidate, validate_id
from .ledger_export import CAIRO


EXPONENTS = {"EGP": 2, "USD": 2, "EUR": 2, "JPY": 0}
CANDIDATE_LIMIT = 20
LINK_FIELDS = {"approved", "transaction_id", "receipt_evidence_id", "debit_evidence_id", "expected_revision"}
REFERENCE_PART = re.compile(r"[a-zA-Z0-9_-]{1,128}")


def encode(value: dict) -> str:
    return json.dumps(value, sort_keys=True, ensure_ascii=True, separators=(",", ":"))


def validate_link(body: object) -> dict:
    if not isinstance(body, dict) or body.keys() != LINK_FIELDS or body["approved"] is not True:
        raise ValueError("An explicit receipt and debit approval is required")
    for key in ("transaction_id", "receipt_evidence_id", "debit_evidence_id"):
        validate_id(body[key])
    if body["expected_revision"] is not None:
        validate_id(body["expected_revision"])
    return body


def expense(db: sqlite3.Connection, transaction_id: str) -> tuple:
    row = db.execute(
        """SELECT occurred_at, currency, amount_minor, label FROM transactions
           WHERE transaction_id = ? AND kind = 'expense' AND status = 'confirmed'""",
        (transaction_id,),
    ).fetchone()
    if row is None:
        raise ReviewError(404, "cross_currency_transaction_not_found")
    return row


def approved_rows(receipts: sqlite3.Connection, evidence_id: str | None = None):
    return receipts.execute(
        """SELECT a.evidence_id, a.submitted_id, s.payload FROM receipt_submission AS s
           JOIN receipt_alias AS a USING (submitted_id)
           WHERE (? IS NULL OR a.evidence_id = ?) ORDER BY a.evidence_id, a.submitted_id""",
        (evidence_id, evidence_id),
    )


def receipt_details(payload: str) -> tuple:
    details = json.loads(payload)["extraction"]
    merchant = details["merchant"]
    return details["currency"], details["total_minor"], (
        canonical_merchant(merchant) if merchant else None
    ), details["receipt_date"]


def approved_receipt(receipts: sqlite3.Connection, supplied_id: str) -> tuple[str, tuple]:
    alias = receipts.execute("SELECT evidence_id FROM receipt_alias WHERE submitted_id = ?", (supplied_id,)).fetchone()
    if alias is None:
        raise ReviewError(404, "cross_currency_receipt_not_found")
    evidence_id = alias[0]
    details = {receipt_details(payload) for _, _, payload in approved_rows(receipts, evidence_id)}
    if not details:
        raise ReviewError(404, "cross_currency_receipt_not_found")
    if len(details) != 1:
        raise ReviewError(409, "cross_currency_receipt_metadata_conflict")
    return evidence_id, details.pop()


def posted_debit(db: sqlite3.Connection, transaction_id: str) -> tuple | None:
    return db.execute(
        """SELECT p.evidence_id, p.posted_on, p.fee_minor, p.fee_treatment,
                  p.reference_namespace, p.reference_token, c.payload, p.debit_id
           FROM posted_card_debits AS p JOIN bank_alert_candidates AS c USING (evidence_id)
           JOIN bank_alert_decisions AS d USING (evidence_id)
           WHERE p.transaction_id = ? AND d.transaction_id = p.transaction_id AND d.action = 'link_existing'""",
        (transaction_id,),
    ).fetchone()


def validate_debit(debit: tuple, transaction: tuple, bindings: dict | None) -> tuple[dict, str, str]:
    evidence_id, posted_on, _, _, namespace, token, payload, debit_id = debit
    validate_id(evidence_id)
    validate_id(debit_id)
    occurred, currency, total, label = transaction
    instant = datetime.fromisoformat(occurred)
    if instant.tzinfo is None or instant.utcoffset() != timezone.utc.utcoffset(None):
        raise ValueError("Expected a confirmed UTC occurrence")
    day = instant.astimezone(ZoneInfo(CAIRO)).date().isoformat()
    if posted_on is not None and date.fromisoformat(posted_on).isoformat() != posted_on:
        raise ValueError("Invalid posting date")
    if namespace is not None and not (REFERENCE_PART.fullmatch(namespace) and REFERENCE_PART.fullmatch(token)):
        raise ValueError("Invalid reference scope")
    bank = validate_candidate(json.loads(payload))
    if bindings is not None:
        authorize_binding(bindings, bank)
    if bank["kind"] != "purchase" or (bank["currency"], bank["amount_minor"]) != (currency, total):
        raise ReviewError(409, "cross_currency_debit_mismatch")
    if (bank["occurred_on"] and bank["occurred_on"] != day) or (
        bank["merchant"] and canonical_merchant(bank["merchant"]) != canonical_merchant(label)
    ):
        raise ReviewError(409, "cross_currency_debit_mismatch")
    return bank, day, instant.isoformat().replace("+00:00", "Z")


def make_observation(receipt: tuple, debit: tuple, transaction: tuple, day: str, occurred: str) -> dict:
    base, amount, _, _ = receipt
    _, posted_on, fee_minor, treatment, *_ = debit
    _, quote, total, _ = transaction
    if base == quote or base not in EXPONENTS or quote not in EXPONENTS or type(amount) is not int or amount <= 0:
        raise ReviewError(409, "cross_currency_amount_mismatch")
    quote_minor = total - fee_minor if treatment == "included_in_debit" else total
    if quote_minor <= 0:
        raise ReviewError(409, "cross_currency_fee_mismatch")
    b, q = EXPONENTS[base], EXPONENTS[quote]
    ratio = Fraction(quote_minor * 10**b, amount * 10**q)
    fee = None if fee_minor is None else {"currency": quote, "minor": fee_minor, "treatment": treatment}
    return {
        "rate_kind": "effective_card_rate" if fee is None else "observed_card_conversion",
        "base_currency": base, "base_amount_minor": amount, "base_minor_unit_exponent": b,
        "quote_currency": quote, "debit_amount_minor": total, "quote_minor_unit_exponent": q,
        "rate_quote_minor": quote_minor,
        "quote_per_base": {"numerator": str(ratio.numerator), "denominator": str(ratio.denominator)},
        "fee": fee, "occurred_at": occurred, "cairo_day": day, "posted_on": posted_on,
    }


def match_reason(receipt: tuple, receipt_ref: tuple | None, debit: tuple, label: str, day: str) -> str | None:
    _, _, merchant, receipt_day = receipt
    debit_ref = debit[4:6]
    same_reference = receipt_ref is not None and receipt_ref == debit_ref
    conflicting_reference = receipt_ref is not None and receipt_ref[0] == debit_ref[0] and not same_reference
    same_merchant = bool(merchant) and canonical_merchant(merchant) == canonical_merchant(label)
    if conflicting_reference or (merchant and not same_merchant) or (receipt_day and receipt_day != day):
        return None
    if same_reference:
        return "strong_reference"
    if same_merchant and receipt_day == day:
        return "owner_review"
    return None


def reference(db: sqlite3.Connection, evidence_id: str) -> tuple | None:
    return db.execute("""SELECT reference_namespace, reference_token FROM cross_currency_receipt_references
                         WHERE evidence_id = ?""", (evidence_id,)).fetchone()


def foreign_attachment(db: sqlite3.Connection, receipts: sqlite3.Connection, evidence_id: str,
                       transaction_id: str) -> bool:
    return any(connection.execute(sql, (evidence_id, transaction_id)).fetchone() is not None
               for connection, sql in (
                   (db, "SELECT 1 FROM cross_currency_links WHERE evidence_id = ? AND transaction_id <> ?"),
                   (receipts, "SELECT 1 FROM receipt_link WHERE evidence_id = ? AND transaction_id <> ?"),
               ))


def candidates(db: sqlite3.Connection, receipts: sqlite3.Connection, debit: tuple, transaction: tuple,
               transaction_id: str, day: str) -> list[dict]:
    matches = []
    for evidence_id, rows in groupby(approved_rows(receipts), key=lambda row: row[0]):
        variants = set()
        canonical_payload = None
        for _, submitted_id, payload in rows:
            variants.add(receipt_details(payload))
            if submitted_id == evidence_id:
                canonical_payload = payload
        if len(variants) != 1:
            continue
        details = variants.pop()
        currency, amount, _, _ = details
        if currency not in EXPONENTS or currency == transaction[1] or type(amount) is not int or amount <= 0:
            continue
        reason = match_reason(details, reference(db, evidence_id), debit, transaction[3], day)
        if reason and not foreign_attachment(db, receipts, evidence_id, transaction_id):
            match = {"receipt_evidence_id": evidence_id, "debit_evidence_id": debit[0], "reason": reason}
            if canonical_payload is not None:
                extraction = json.loads(canonical_payload)["extraction"]
                match["receipt"] = {
                    "merchant": extraction["merchant"], "invoice_date": extraction["receipt_date"],
                    "currency": currency, "total_minor": amount, "minor_unit_exponent": EXPONENTS[currency],
                }
            matches.append(match)
            if len(matches) == CANDIDATE_LIMIT:
                break
    shared_posting = db.execute(
        """SELECT 1 FROM posted_card_debits
           WHERE reference_namespace = ? AND reference_token = ? AND transaction_id <> ? LIMIT 1""",
        (*debit[4:6], transaction_id),
    ).fetchone()
    if len(matches) > 1 or shared_posting is not None:
        for match in matches:
            match["reason"] = "owner_review"
    return matches


def read(db: sqlite3.Connection, receipts: sqlite3.Connection | None, transaction_id: str, bindings: dict) -> dict:
    transaction = expense(db, transaction_id)
    row = db.execute("SELECT response_json FROM cross_currency_links WHERE transaction_id = ?",
                     (transaction_id,)).fetchone()
    if row is not None:
        saved = json.loads(row[0])
        return {"transaction_id": transaction_id, "observation": saved["observation"],
                "revision": saved["revision"], "status": "linked", "candidates": []}
    matches = []
    debit = posted_debit(db, transaction_id)
    if receipts is not None and debit is not None:
        try:
            _, day, _ = validate_debit(debit, transaction, bindings)
        except ReviewError as error:
            if error.status != 403:
                raise
        else:
            matches = candidates(db, receipts, debit, transaction, transaction_id, day)
    return {"transaction_id": transaction_id, "observation": None, "revision": None,
            "status": "review" if matches else "unmatched", "candidates": matches}


def commit(db: sqlite3.Connection, receipts: sqlite3.Connection | None, decision_id: str, body: dict,
           bindings: dict) -> tuple[dict, bool]:
    payload = encode(body)
    previous = db.execute("SELECT request_json, response_json FROM cross_currency_links WHERE decision_id = ?",
                          (decision_id,)).fetchone()
    if previous is not None:
        if previous[0] != payload:
            raise ReviewError(409, "cross_currency_decision_conflict")
        return json.loads(previous[1]), False
    transaction_id = body["transaction_id"]
    transaction = expense(db, transaction_id)
    if body["expected_revision"] is not None:
        raise ReviewError(409, "cross_currency_revision_conflict")
    if db.execute("SELECT 1 FROM cross_currency_links WHERE transaction_id = ?", (transaction_id,)).fetchone():
        raise ReviewError(409, "cross_currency_revision_conflict")
    debit = posted_debit(db, transaction_id)
    if debit is None or debit[0] != body["debit_evidence_id"]:
        raise ReviewError(409, "cross_currency_debit_not_confirmed")
    bank, day, occurred = validate_debit(debit, transaction, bindings)
    if receipts is None:
        raise ReviewError(503, "cross_currency_storage_unavailable")
    evidence_id, receipt = approved_receipt(receipts, body["receipt_evidence_id"])
    if foreign_attachment(db, receipts, evidence_id, transaction_id):
        raise ReviewError(409, "cross_currency_receipt_already_linked")
    if match_reason(receipt, reference(db, evidence_id), debit, transaction[3], day) is None:
        raise ReviewError(409, "cross_currency_match_not_confirmed")
    observation = make_observation(receipt, debit, transaction, day, occurred)
    response = {"decision_id": decision_id, "transaction_id": transaction_id, "revision": decision_id,
                "receipt_evidence_id": evidence_id, "debit_evidence_id": debit[0], "observation": observation}
    db.execute("""INSERT INTO cross_currency_links
                  (decision_id, transaction_id, evidence_id, debit_evidence_id, account_id, request_json, response_json)
                  VALUES (?, ?, ?, ?, ?, ?, ?)""",
               (decision_id, transaction_id, evidence_id, debit[0], bank["account_id"], payload, encode(response)))
    return response, True


def verify_links(db: sqlite3.Connection, receipts: sqlite3.Connection) -> None:
    if db.execute("PRAGMA user_version").fetchone()[0] < 15:
        return
    for decision_id, transaction_id, evidence_id, bank_id, account_id, request, response in db.execute(
        """SELECT decision_id, transaction_id, evidence_id, debit_evidence_id, account_id,
                  request_json, response_json FROM cross_currency_links"""
    ):
        validate_id(decision_id)
        body = validate_link(json.loads(request))
        transaction = expense(db, transaction_id)
        debit = posted_debit(db, transaction_id)
        alias = receipts.execute("SELECT evidence_id FROM receipt_alias WHERE submitted_id = ?",
                                 (body["receipt_evidence_id"],)).fetchone()
        if (debit is None or debit[0] != bank_id or body["transaction_id"] != transaction_id
                or body["debit_evidence_id"] != bank_id or body["expected_revision"] is not None
                or alias != (evidence_id,) or foreign_attachment(db, receipts, evidence_id, transaction_id)):
            raise ValueError("Invalid cross-currency evidence links")
        bank, day, occurred = validate_debit(debit, transaction, None)
        saved = json.loads(response)
        expected_ids = {"decision_id": decision_id, "transaction_id": transaction_id, "revision": decision_id,
                        "receipt_evidence_id": evidence_id, "debit_evidence_id": bank_id}
        if (saved.keys() != expected_ids.keys() | {"observation"}
                or any(saved[key] != value for key, value in expected_ids.items())
                or bank["account_id"] != account_id):
            raise ValueError("Invalid cross-currency acknowledgement")
        if not any(
            matches_observation(payload, debit, transaction, day, occurred, saved["observation"])
            for _, _, payload in approved_rows(receipts, evidence_id)
        ):
            raise ValueError("Invalid observed rate")


def matches_observation(payload: str, debit: tuple, transaction: tuple, day: str, occurred: str,
                        saved: dict) -> bool:
    try:
        return make_observation(receipt_details(payload), debit, transaction, day, occurred) == saved
    except ReviewError:
        return False
