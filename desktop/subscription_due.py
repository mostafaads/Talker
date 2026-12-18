"""Filter explicit, confirmed subscription occurrences by Cairo calendar day."""

from collections.abc import Collection, Iterable
from dataclasses import dataclass, replace
from datetime import date
from typing import Literal

Frequency = Literal["weekly", "monthly", "yearly", "multi_year"]


@dataclass(frozen=True)
class SubscriptionOccurrence:
    occurrence_id: str
    subscription_id: str
    frequency: Frequency
    due_on: date | None
    confirmed: bool
    amount_minor: int | None = None
    currency: str | None = None


@dataclass(frozen=True)
class SubscriptionDueCorrection:
    occurrence_id: str
    revision: int
    due_on: date | None
    confirmed: bool


def subscription_due(
    occurrences: Iterable[SubscriptionOccurrence],
    start: date,
    end: date,
    frequencies: Collection[Frequency] | None = None,
    *,
    corrections: Iterable[SubscriptionDueCorrection] = (),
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

    revisions: dict[tuple[str, int], SubscriptionDueCorrection] = {}
    latest: dict[str, SubscriptionDueCorrection] = {}
    for correction in corrections:
        occurrence_id = correction.occurrence_id
        if not correction.confirmed or occurrence_id not in confirmed:
            continue
        if type(correction.revision) is not int or correction.revision < 1:
            raise ValueError("Invalid subscription date correction revision")
        key = (occurrence_id, correction.revision)
        if revisions.setdefault(key, correction) != correction:
            raise ValueError("Conflicting confirmed subscription date correction")
        current = latest.get(occurrence_id)
        if current is None or correction.revision > current.revision:
            latest[occurrence_id] = correction

    for occurrence_id, correction in latest.items():
        confirmed[occurrence_id] = replace(confirmed[occurrence_id], due_on=correction.due_on)

    selected = [
        (occurrence.due_on, occurrence.occurrence_id, occurrence)
        for occurrence in confirmed.values()
        if occurrence.due_on is not None and start <= occurrence.due_on <= end
        and (frequencies is None or occurrence.frequency in frequencies)
    ]
    return [occurrence for _, _, occurrence in sorted(selected, key=lambda row: row[:2])]
