"""Normalize Talker's synthetic NBE and valU alert formats before reconciliation."""
from dataclasses import dataclass
from datetime import date, datetime
import re


SENSITIVE = re.compile(r"\b(?:otp|one[- ]time (?:code|password)|verification code|security code)\b", re.I)
MONEY = r"(?P<currency>EGP|USD) (?P<amount>[0-9]{1,7}(?:\.[0-9]{1,2})?)"
PURCHASE = re.compile(rf"Purchase {MONEY} at (?P<merchant>[^;]+)", re.I)
DECLINE = re.compile(rf"Declined {MONEY}(?: at (?P<merchant>[^;]+))?", re.I)
TRANSFER = re.compile(rf"(?P<direction>Transfer debit|Card credit) {MONEY}", re.I)
REFUND = re.compile(rf"Refund {MONEY} at (?P<merchant>[^;]+)", re.I)
REFERENCE = re.compile(r"[A-Za-z][A-Za-z0-9_-]{0,31}")
ACCOUNT_LIKE = re.compile(r"(?:\d[ -]?){8,}")


@dataclass(frozen=True)
class BankAlert:
    provider: str
    kind: str
    currency: str
    amount_minor: int
    merchant: str | None
    occurred_on: str | None
    reference: str | None
    transfer_direction: str | None


def minor(amount: str) -> int:
    whole, _, fraction = amount.partition(".")
    return int(whole) * 100 + int(fraction.ljust(2, "0"))


def local_date(text: str) -> str | None:
    for pattern, parser in (
        (r"[0-9]{4}-[0-9]{2}-[0-9]{2}", date.fromisoformat),
        (r"[0-9]{2}-[0-9]{2}-[0-9]{4}", lambda value: datetime.strptime(value, "%d-%m-%Y").date()),
    ):
        if re.fullmatch(pattern, text):
            return parser(text).isoformat()
    return None


def parse_alert(provider: str, text: str) -> BankAlert | None:
    """Accept a provider already verified by the caller's allowlist; never return message text."""
    if provider not in ("nbe", "valu") or not isinstance(text, str) or len(text) > 1000:
        return None
    has_invalid_character = any(
        (ord(c) < 32 and c not in "\n\r\t") or 0xD800 <= ord(c) <= 0xDFFF
        for c in text
    )
    if has_invalid_character or SENSITIVE.search(text):
        return None
    parts = [" ".join(part.split()) for part in text.split(";")]
    sender, separator, detail = parts[0].partition(":")
    if not separator or sender.strip().casefold() != provider:
        return None

    patterns = [
        ("purchase", PURCHASE), ("declined", DECLINE), ("refund", REFUND),
    ]
    if provider == "nbe":
        patterns.append(("transfer_leg", TRANSFER))
    for kind, pattern in patterns:
        match = pattern.fullmatch(detail.strip())
        if match:
            break
    else:
        return None

    fields = {}
    for part in parts[1:]:
        key, separator, value = part.partition(":")
        key = key.strip().casefold()
        if not separator or not value.strip() or key in fields or key not in {
            "date", "ref", "available balance", "remaining limit", "reason",
        }:
            return None
        fields[key] = value.strip()
    try:
        occurred_on = local_date(fields["date"]) if "date" in fields else None
    except ValueError:
        return None
    if "date" in fields and occurred_on is None:
        return None
    reference = fields.get("ref")
    if reference and (not REFERENCE.fullmatch(reference) or ACCOUNT_LIKE.search(reference)):
        return None
    merchant = match.groupdict().get("merchant")
    if merchant and (len(merchant) > 120 or ACCOUNT_LIKE.search(merchant)):
        return None
    amount = minor(match["amount"])
    if not amount:
        return None
    direction = match.groupdict().get("direction")
    return BankAlert(
        provider, kind, match["currency"].upper(), amount, merchant, occurred_on, reference,
        {"transfer debit": "out", "card credit": "in"}[direction.casefold()] if direction else None,
    )
