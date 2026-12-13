"""Normalize reviewed receipt OCR and track evidence without storing image bytes or transcripts."""
from contextlib import closing
from datetime import date, datetime
from pathlib import Path
import json
import re
import sqlite3
from uuid import UUID


# The first normalized formats use currencies with two decimal places.
CURRENCY = r"EGP|USD|EUR"
NUMBER = r"[0-9]{1,7}(?:\.[0-9]{1,2})?"
PRICED = re.compile(
    rf"(?:(?P<prefix>{CURRENCY}) (?P<first>{NUMBER})|(?P<last>{NUMBER}) (?P<suffix>{CURRENCY}))",
    re.IGNORECASE,
)
FIELDS = ("merchant", "receipt_date", "currency", "total_minor", "tax_minor",
          "discount_minor", "fees_minor", "line_items", "payment_hint")


class ReceiptConflict(ValueError):
    """An evidence or decision UUID was reused for a different record."""


class ReceiptTargetMissing(ValueError):
    """An approved link refers to missing evidence or a missing expense."""


def utc_timestamp(value: str) -> str:
    if not isinstance(value, str) or not re.fullmatch(
        r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z", value,
    ):
        raise ValueError("Expected a UTC timestamp")
    return datetime.fromisoformat(value).isoformat()


def validate_approval(value: object) -> dict:
    if not isinstance(value, dict) or value.keys() != {"approved", "candidate"} or value["approved"] is not True:
        raise ValueError("Receipt must be explicitly approved")
    body = value["candidate"]
    if not isinstance(body, dict) or body.keys() != {
        "schema_version", "evidence_id", "sha256", "source", "captured_at", "staged_at",
        "assessment", "extraction",
    }:
        raise ValueError("Invalid candidate envelope")
    if type(body["schema_version"]) is not int or body["schema_version"] != 1:
        raise ValueError("Unsupported receipt schema version")
    check_id(body["evidence_id"])
    if body["source"] not in ("camera_photo", "screenshot", "manual_share"):
        raise ValueError("Invalid receipt source")
    staged = datetime.fromisoformat(utc_timestamp(body["staged_at"]))
    captured = body["captured_at"]
    if captured is not None and datetime.fromisoformat(utc_timestamp(captured)) > staged:
        raise ValueError("Capture time follows staging")
    assessment = body["assessment"]
    if not isinstance(assessment, dict) or assessment.keys() != {"classification", "confidence", "quality_flags"}:
        raise ValueError("Invalid receipt assessment")
    if assessment["classification"] not in ("likely_receipt", "needs_review"):
        raise ValueError("Invalid receipt classification")
    confidence = assessment["confidence"]
    if confidence is not None and (type(confidence) is not int or not 0 <= confidence <= 100):
        raise ValueError("Invalid receipt confidence")
    flags = assessment["quality_flags"]
    if not isinstance(flags, list) or len(flags) > 2 or any(flag not in ("blurred", "rotated") for flag in flags):
        raise ValueError("Invalid quality flags")
    if len(set(flags)) != len(flags):
        raise ValueError("Duplicate quality flags")
    details = body["extraction"]
    if not isinstance(details, dict) or details.keys() != set(FIELDS):
        raise ValueError("Invalid extraction fields")
    merchant = details["merchant"]
    if merchant is not None and (not isinstance(merchant, str) or safe_label(merchant) is None):
        raise ValueError("Invalid merchant")
    receipt_date = details["receipt_date"]
    if receipt_date is not None and (
        not isinstance(receipt_date, str) or date.fromisoformat(receipt_date).isoformat() != receipt_date
    ):
        raise ValueError("Invalid receipt date")
    currency = details["currency"]
    if currency is not None and (not isinstance(currency, str) or not re.fullmatch(r"[A-Z]{3}", currency)):
        raise ValueError("Invalid currency")

    def check_amount(amount):
        if amount is not None and (
            currency is None or type(amount) is not int or not 0 <= amount <= 9_007_199_254_740_991
        ):
            raise ValueError("Invalid receipt amount")

    for key in ("total_minor", "tax_minor", "discount_minor", "fees_minor"):
        check_amount(details[key])
    items = details["line_items"]
    if items is not None:
        if not isinstance(items, list) or len(items) > 100:
            raise ValueError("Invalid line items")
        for item in items:
            if not isinstance(item, dict) or item.keys() != {"description", "quantity", "amount_minor"}:
                raise ValueError("Invalid line item")
            label, quantity = item["description"], item["quantity"]
            if not isinstance(label, str) or safe_label(label) is None:
                raise ValueError("Invalid line item description")
            if quantity is not None and (
                not isinstance(quantity, str) or not re.fullmatch(r"[0-9]{1,9}(?:\.[0-9]{1,6})?", quantity)
            ):
                raise ValueError("Invalid line item quantity")
            check_amount(item["amount_minor"])
    hint = details["payment_hint"]
    if hint is not None:
        if not isinstance(hint, dict) or hint.keys() not in ({"method"}, {"method", "last_four"}):
            raise ValueError("Invalid payment hint")
        if hint["method"] not in ("cash", "card", "bank_transfer", "mobile_wallet", "other"):
            raise ValueError("Invalid payment method")
        if "last_four" in hint and (
            not isinstance(hint["last_four"], str) or not re.fullmatch(r"[0-9]{4}", hint["last_four"])
        ):
            raise ValueError("Invalid payment hint digits")
    return body


def minor(value: str) -> int:
    whole, _, fraction = value.partition(".")
    return int(whole) * 100 + int(fraction.ljust(2, "0"))


def priced(text: str) -> tuple[str, int] | None:
    match = PRICED.fullmatch(text)
    if match:
        return (match["prefix"] or match["suffix"]).upper(), minor(match["first"] or match["last"])
    return None


def distinct(values):
    unique = set(values)
    return unique.pop() if len(unique) == 1 else None


def valid_gtin(value: object) -> bool:
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]{8}|[0-9]{12,14}", value):
        return False
    total = sum(int(digit) * (3 if index % 2 else 1)
                for index, digit in enumerate(reversed(value)))
    return total % 10 == 0


def safe_label(value: str) -> str | None:
    if (
        not value or len(value) > 120 or not any(c.isalpha() for c in value)
        or "[" in value or "]" in value or any(ord(c) < 32 or 0xD800 <= ord(c) <= 0xDFFF for c in value)
        or re.search(r"(?:\d[ -]?){8,}|\b(?:otp|authorization|password|card|account)\b",
                     value, re.IGNORECASE)
    ):
        return None
    return value


def extract_receipt(transcript: str) -> dict:
    """Parse the supported explicitly labeled OCR formats, leaving uncertain data empty."""
    fields = dict.fromkeys(FIELDS)
    lines = [" ".join(part.split()) for part in re.split(r"[\n|]", transcript) if part.strip()]
    total = distinct(
        result for line in lines
        if (match := re.fullmatch(r"total\s*:?\s+(.+)", line, re.IGNORECASE))
        and (result := priced(match[1])) is not None
    )
    if total is None:
        return fields
    currency, fields["total_minor"] = total
    fields["currency"] = currency
    fields["merchant"] = safe_label(lines[0]) if not re.match(
        rf"(?:total|tax|discount|fees?|subtotal|balance|paid)\b|{CURRENCY}\b", lines[0], re.IGNORECASE
    ) else None

    dates, hints, items = [], [], []
    amounts = {key: [] for key in ("tax_minor", "discount_minor", "fees_minor")}
    for line in lines[1:]:
        if re.fullmatch(r"\d{4}-\d{2}-\d{2}", line):
            try:
                dates.append(date.fromisoformat(line).isoformat())
            except ValueError:
                pass
            continue
        if match := re.fullmatch(r"(tax|discount|fees?)\s*:?\s+(.+)", line, re.IGNORECASE):
            value = priced(match[2])
            if value is None and re.fullmatch(NUMBER, match[2]):
                value = currency, minor(match[2])
            if value is not None and value[0] == currency:
                name = match[1].lower().rstrip("s")
                amounts[("fees" if name == "fee" else name) + "_minor"].append(value[1])
            continue
        if re.fullmatch(r"cash", line, re.IGNORECASE):
            hints.append(("cash", None))
        elif match := re.fullmatch(r"card ending ([0-9]{4})", line, re.IGNORECASE):
            hints.append(("card", match[1]))
        elif match := re.fullmatch(rf"(?:(?P<quantity>{NUMBER}) x )?(?P<label>.+?) (?P<price>{NUMBER} (?:{CURRENCY}))", line, re.IGNORECASE):
            item = priced(match["price"])
            name = safe_label(match["label"])
            if item is not None and item[0] == currency and name and name.lower() not in (
                "total", "subtotal", "balance", "change", "cash", "paid",
            ):
                items.append({"description": name, "quantity": match["quantity"], "amount_minor": item[1]})

    fields.update({key: distinct(values) for key, values in amounts.items()})
    fields["receipt_date"] = distinct(dates)
    fields["line_items"] = items or None
    if hint := distinct(hints):
        fields["payment_hint"] = {"method": hint[0]}
        if hint[1] is not None:
            fields["payment_hint"]["last_four"] = hint[1]
    return fields


def matching_proposals(extraction: dict, confirmed_rows) -> list[str]:
    """Return eligible existing IDs for review; callers supply each row's Cairo local date."""
    merchant = extraction["merchant"]
    if not merchant or not extraction["receipt_date"] or extraction["total_minor"] is None:
        return []
    key = (" ".join(merchant.casefold().split()), extraction["receipt_date"],
           extraction["currency"], extraction["total_minor"])
    return sorted({
        row["transaction_id"] for row in confirmed_rows
        if row["status"] == "confirmed" and row.get("kind", "expense") == "expense"
        and (" ".join(row["merchant"].casefold().split()), row["local_date"],
             row["currency"], row["amount_minor"]) == key
    })


def check_id(value: str) -> None:
    if not isinstance(value, str) or (parsed := UUID(value)).version != 4 or str(parsed) != value:
        raise ValueError("Expected a lowercase UUIDv4")


class ReceiptStore:
    """SQLite evidence identity and append-only links. The canonical ledger stays separate."""

    def __init__(self, path: Path):
        self.path = path
        path.parent.mkdir(parents=True, exist_ok=True)
        with closing(self.connect()) as db, db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS receipt_evidence (
                    evidence_id TEXT PRIMARY KEY, sha256 TEXT NOT NULL UNIQUE
                ) STRICT;
                CREATE TABLE IF NOT EXISTS receipt_alias (
                    submitted_id TEXT PRIMARY KEY,
                    evidence_id TEXT NOT NULL REFERENCES receipt_evidence(evidence_id)
                ) STRICT;
                CREATE TABLE IF NOT EXISTS receipt_submission (
                    submitted_id TEXT PRIMARY KEY REFERENCES receipt_alias(submitted_id),
                    payload TEXT NOT NULL
                ) STRICT;
                CREATE TABLE IF NOT EXISTS receipt_link (
                    decision_id TEXT PRIMARY KEY,
                    evidence_id TEXT NOT NULL REFERENCES receipt_evidence(evidence_id),
                    transaction_id TEXT NOT NULL, decided_at TEXT NOT NULL
                ) STRICT;
                CREATE INDEX IF NOT EXISTS receipt_link_transaction ON receipt_link(transaction_id, evidence_id);
            """)

    def connect(self) -> sqlite3.Connection:
        db = sqlite3.connect(self.path, timeout=10)
        db.execute("PRAGMA foreign_keys = ON")
        db.execute("PRAGMA synchronous = FULL")
        return db

    def register(self, evidence_id: str, sha256: str) -> tuple[str, bool]:
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            return self.register_in_transaction(db, evidence_id, sha256)

    @staticmethod
    def register_in_transaction(db, evidence_id, sha256):
        check_id(evidence_id)
        if not isinstance(sha256, str) or not re.fullmatch(r"[0-9a-f]{64}", sha256):
            raise ValueError("Invalid SHA-256")
        previous = db.execute(
            """SELECT e.evidence_id, e.sha256 FROM receipt_alias a
               JOIN receipt_evidence e USING (evidence_id) WHERE a.submitted_id = ?""",
            (evidence_id,),
        ).fetchone()
        if previous is not None:
            if previous[1] != sha256:
                raise ReceiptConflict("Evidence ID has a different hash")
            return previous[0], False
        existing = db.execute(
            "SELECT evidence_id FROM receipt_evidence WHERE sha256 = ?", (sha256,),
        ).fetchone()
        canonical = evidence_id if existing is None else existing[0]
        if existing is None:
            db.execute("INSERT INTO receipt_evidence VALUES (?, ?)", (canonical, sha256))
        db.execute("INSERT INTO receipt_alias VALUES (?, ?)", (evidence_id, canonical))
        return canonical, existing is None

    def approve(self, value: object) -> tuple[str, bool]:
        candidate = validate_approval(value)
        evidence_id = candidate["evidence_id"]
        payload = json.dumps(candidate, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            canonical, created = self.register_in_transaction(db, evidence_id, candidate["sha256"])
            previous = db.execute(
                "SELECT payload FROM receipt_submission WHERE submitted_id = ?", (evidence_id,),
            ).fetchone()
            if previous is not None:
                if previous[0] != payload:
                    raise ReceiptConflict("Evidence ID has different approved metadata")
                return canonical, False
            already_approved = db.execute(
                """SELECT 1 FROM receipt_submission s JOIN receipt_alias a USING (submitted_id)
                   WHERE a.evidence_id = ? LIMIT 1""", (canonical,),
            ).fetchone()
            db.execute("INSERT INTO receipt_submission VALUES (?, ?)", (evidence_id, payload))
            return canonical, created or already_approved is None

    def link_existing(self, decision_id: str, evidence_id: str, transaction_id: str,
                      decided_at: str, *, require_approval=False, verify_target=None) -> bool:
        """Persist an explicit owner-approved link to a transaction verified by the caller."""
        for value in (decision_id, evidence_id, transaction_id):
            check_id(value)
        decided_at = utc_timestamp(decided_at)
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            target = db.execute(
                "SELECT evidence_id FROM receipt_alias WHERE submitted_id = ?", (evidence_id,),
            ).fetchone()
            if target is None:
                raise ReceiptTargetMissing("Unknown evidence ID")
            payload = (target[0], transaction_id, decided_at)
            previous = db.execute(
                "SELECT evidence_id, transaction_id, decided_at FROM receipt_link WHERE decision_id = ?",
                (decision_id,),
            ).fetchone()
            if previous is not None:
                if previous != payload:
                    raise ReceiptConflict("Decision ID has different link data")
                return False
            if require_approval and db.execute(
                """SELECT 1 FROM receipt_submission s JOIN receipt_alias a USING (submitted_id)
                   WHERE a.evidence_id = ? LIMIT 1""", (target[0],),
            ).fetchone() is None:
                raise ReceiptTargetMissing("Unknown approved evidence ID")
            if verify_target is not None:
                verify_target(transaction_id, target[0])
            db.execute("INSERT INTO receipt_link VALUES (?, ?, ?, ?)", (decision_id, *payload))
            return True
