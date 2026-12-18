"""Group confirmed scheduled bills into Cairo calendar months."""

from collections import defaultdict
from collections.abc import Iterable
from dataclasses import dataclass
from datetime import date

from .subscription_due import SubscriptionDueCorrection, SubscriptionOccurrence, subscription_due


@dataclass(frozen=True)
class InstalmentDue:
    due_instance_id: str
    due_on: date | None
    confirmed: bool
    amount_minor: int | None = None
    currency: str | None = None


def _amounts(amounts: list[int | None]) -> dict:
    known = sum(amount for amount in amounts if amount is not None)
    unknown = amounts.count(None)
    return {"known_minor": known, "unknown_count": unknown, "total_minor": None if unknown else known}


def monthly_obligations(
    instalments: Iterable[InstalmentDue],
    subscriptions: Iterable[SubscriptionOccurrence],
    start: date,
    end: date,
    *,
    corrections: Iterable[SubscriptionDueCorrection] = (),
) -> list[dict]:
    """Return chart rows for inclusive, already resolved Cairo dates."""
    subscription_rows = subscription_due(subscriptions, start, end, corrections=corrections)
    confirmed: dict[str, InstalmentDue] = {}
    for due in instalments:
        if not due.confirmed:
            continue
        if confirmed.setdefault(due.due_instance_id, due) != due:
            raise ValueError("Conflicting confirmed instalment due")

    rows = [
        (due.due_on, "installments", due.currency, due.amount_minor)
        for due in confirmed.values() if due.due_on is not None and start <= due.due_on <= end
    ]
    rows.extend((row.due_on, row.frequency, row.currency, row.amount_minor) for row in subscription_rows)

    amounts = defaultdict(lambda: defaultdict(lambda: defaultdict(list)))
    unknown_currency = defaultdict(lambda: defaultdict(int))
    for due_on, segment, currency, amount in rows:
        month = (due_on.year, due_on.month)
        if currency is None:
            unknown_currency[month][segment] += 1
        else:
            amounts[month][currency][segment].append(amount)

    chart = []
    year, month = start.year, start.month
    last_month = (end.year, end.month)
    while (year, month) <= last_month:
        period = (year, month)
        currencies = {}
        for currency, segments in amounts.get(period, {}).items():
            currencies[currency] = _amounts([amount for values in segments.values() for amount in values]) | {
                "segments": {segment: _amounts(values) for segment, values in segments.items()}
            }
        chart.append({
            "month": f"{year:04d}-{month:02d}",
            "currencies": currencies,
            "unknown_currency_counts": dict(unknown_currency.get(period, {})),
        })
        year, month = (year + 1, 1) if month == 12 else (year, month + 1)
    return chart
