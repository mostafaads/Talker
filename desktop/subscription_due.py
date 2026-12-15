"""Filter explicit, confirmed subscription occurrences by Cairo calendar day."""

from collections.abc import Collection, Iterable
from dataclasses import dataclass
from datetime import date
from typing import Literal

Frequency = Literal["weekly", "monthly", "yearly"]


@dataclass(frozen=True)
class SubscriptionOccurrence:
    occurrence_id: str
    subscription_id: str
    frequency: Frequency
    due_on: date | None
    confirmed: bool
    amount_minor: int | None = None
    currency: str | None = None


def subscription_due(
    occurrences: Iterable[SubscriptionOccurrence],
    start: date,
    end: date,
    frequencies: Collection[Frequency] | None = None,
) -> list[SubscriptionOccurrence]:
    """Return scheduled occurrences for inclusive, already resolved Cairo dates."""
    if start > end:
        raise ValueError("Invalid subscription date range")

    confirmed: dict[str, SubscriptionOccurrence] = {}
    for occurrence in occurrences:
        if not occurrence.confirmed:
            continue
        previous = confirmed.setdefault(occurrence.occurrence_id, occurrence)
        if previous != occurrence:
            raise ValueError("Conflicting confirmed subscription occurrence")

    selected = [
        (occurrence.due_on, occurrence.occurrence_id, occurrence)
        for occurrence in confirmed.values()
        if occurrence.due_on is not None and start <= occurrence.due_on <= end
        and (frequencies is None or occurrence.frequency in frequencies)
    ]
    return [occurrence for _, _, occurrence in sorted(selected, key=lambda row: row[:2])]
