"""Normalize reviewed receipt OCR and track evidence without storing image bytes or transcripts."""
from contextlib import closing
from datetime import date, datetime
from pathlib import Path
import re
import sqlite3
from uuid import UUID


# The first normalized formats use currencies with two decimal places.
CURRENCY = r"EGP|USD"
NUMBER = r"[0-9]{1,7}(?:\.[0-9]{1,2})?"
PRICED = re.compile(
    rf"(?:(?P<prefix>{CURRENCY}) (?P<first>{NUMBER})|(?P<last>{NUMBER}) (?P<suffix>{CURRENCY}))",
    re.IGNORECASE,
)
FIELDS = ("merchant", "receipt_date", "currency", "total_minor", "tax_minor",
          "discount_minor", "fees_minor", "line_items", "payment_hint")


class ReceiptConflict(ValueError):
    """An evidence or decision UUID was reused for a different record."""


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


def safe_label(value: str) -> str | None:
    if (
        not value or len(value) > 120 or not any(c.isalpha() for c in value)
        or "[" in value or "]" in value or any(ord(c) < 32 for c in value)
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
                CREATE TABLE IF NOT EXISTS receipt_link (
                    decision_id TEXT PRIMARY KEY,
                    evidence_id TEXT NOT NULL REFERENCES receipt_evidence(evidence_id),
                    transaction_id TEXT NOT NULL, decided_at TEXT NOT NULL
                ) STRICT;
            """)

    def connect(self) -> sqlite3.Connection:
        db = sqlite3.connect(self.path, timeout=10)
        db.execute("PRAGMA foreign_keys = ON")
        db.execute("PRAGMA synchronous = FULL")
        return db

    def register(self, evidence_id: str, sha256: str) -> tuple[str, bool]:
        check_id(evidence_id)
        if not isinstance(sha256, str) or not re.fullmatch(r"[0-9a-f]{64}", sha256):
            raise ValueError("Invalid SHA-256")
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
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

    def link_existing(self, decision_id: str, evidence_id: str, transaction_id: str,
                      decided_at: str) -> bool:
        """Persist an explicit owner-approved link to a transaction verified by the caller."""
        for value in (decision_id, evidence_id, transaction_id):
            check_id(value)
        if (
            not isinstance(decided_at, str)
            or not re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z", decided_at)
        ):
            raise ValueError("Expected a UTC decision timestamp")
        decided_at = datetime.fromisoformat(decided_at).isoformat()
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            target = db.execute(
                "SELECT evidence_id FROM receipt_alias WHERE submitted_id = ?", (evidence_id,),
            ).fetchone()
            if target is None:
                raise ValueError("Unknown evidence ID")
            payload = (target[0], transaction_id, decided_at)
            previous = db.execute(
                "SELECT evidence_id, transaction_id, decided_at FROM receipt_link WHERE decision_id = ?",
                (decision_id,),
            ).fetchone()
            if previous is not None:
                if previous != payload:
                    raise ReceiptConflict("Decision ID has different link data")
                return False
            db.execute("INSERT INTO receipt_link VALUES (?, ?, ?, ?)", (decision_id, *payload))
            return True
