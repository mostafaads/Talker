"""Summarize already confirmed instalment payments for a Cairo date range."""

from collections import defaultdict
from collections.abc import Iterable, Mapping
from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal, ROUND_HALF_UP
from zoneinfo import ZoneInfo

from .ledger_export import CAIRO


@dataclass(frozen=True)
class InstalmentPayment:
    payment_id: str
    confirmed: bool
    cleared_at: datetime | None
    currency: str
    debit_minor: int
    purchase_id: str | None = None
    principal_minor: int | None = None
    fee_minor: int | None = None


def instalment_period(
    payments: Iterable[InstalmentPayment],
    original_prices: Mapping[str, tuple[str, int]],
    start: date,
    end: date,
) -> dict:
    """Use a payment's resolved purchase ID for both plan and direct links."""
    if start > end:
        raise ValueError("Invalid instalment date range")

    cairo = ZoneInfo(CAIRO)
    seen: dict[str, InstalmentPayment] = {}
    cash_outflow: defaultdict[str, int] = defaultdict(int)
    groups: defaultdict[tuple[str, str], list[InstalmentPayment]] = defaultdict(list)

    for payment in payments:
        if not payment.confirmed or payment.cleared_at is None:
            continue
        if payment.payment_id in seen:
            if seen[payment.payment_id] != payment:
                raise ValueError("Conflicting confirmed instalment payment")
            continue
        seen[payment.payment_id] = payment

        if payment.cleared_at.utcoffset() is None:
            raise ValueError("Expected a timezone-aware clearance timestamp")
        if not start <= payment.cleared_at.astimezone(cairo).date() <= end:
            continue

        parts = (payment.principal_minor, payment.fee_minor)
        known_parts = [part for part in parts if part is not None]
        if (payment.debit_minor <= 0 or any(part < 0 for part in known_parts)
                or sum(known_parts) > payment.debit_minor
                or (len(known_parts) == 2 and sum(known_parts) != payment.debit_minor)):
            raise ValueError("Invalid instalment payment amounts")

        cash_outflow[payment.currency] += payment.debit_minor
        if payment.purchase_id is not None:
            groups[payment.currency, payment.purchase_id].append(payment)

    items = []
    known_fees: defaultdict[str, int] = defaultdict(int)
    unresolved_fees: defaultdict[str, int] = defaultdict(int)
    fee_items: defaultdict[str, set[str]] = defaultdict(set)

    for (currency, purchase_id), rows in sorted(groups.items()):
        principals = [row.principal_minor for row in rows]
        fees = [row.fee_minor for row in rows]
        known_fee_total = sum(fee for fee in fees if fee is not None)
        unresolved = fees.count(None)
        items.append({
            "purchase_id": purchase_id,
            "currency": currency,
            "total_paid_minor": sum(row.debit_minor for row in rows),
            "principal_minor": sum(principals) if None not in principals else None,
            "financing_fee_minor": known_fee_total if not unresolved else None,
        })
        known_fees[currency] += known_fee_total
        unresolved_fees[currency] += unresolved
        if known_fee_total:
            fee_items[currency].add(purchase_id)

    fee_summary = {}
    for currency in sorted(known_fees):
        prices = [original_prices.get(purchase_id) for purchase_id in fee_items[currency]]
        comparable = bool(prices) and not unresolved_fees[currency] and all(
            price is not None and price[0] == currency and price[1] > 0 for price in prices
        )
        cost = sum(price[1] for price in prices) if comparable else None
        percent = None
        if cost is not None:
            ratio = Decimal(known_fees[currency]) * 100 / cost
            percent = str(ratio.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))
        fee_summary[currency] = {
            "fees_paid_minor": known_fees[currency],
            "unresolved_fee_payment_count": unresolved_fees[currency],
            "original_product_cost_minor": cost,
            "extra_percent": percent,
        }

    return {"cash_outflow_minor": dict(cash_outflow), "items": items, "financing_fees": fee_summary}
