"""Derive paid due IDs from authoritative confirmed-payment allocations."""

from collections import Counter
from collections.abc import Iterable, Mapping
from dataclasses import dataclass


@dataclass(frozen=True)
class VerifiedDueAllocation:
    """An explicitly approved association, with its canonical payment state."""

    payment_id: str
    payment_status: str
    due_instance_id: str
    currency: str
    debit_minor: int
    applied_minor: int | None


def settled_due_ids(
    due_amounts: Mapping[str, tuple[str, int | None]],
    allocations: Iterable[VerifiedDueAllocation],
) -> frozenset[str]:
    """Return only due IDs proven paid in one paired ledger's verified history."""
    seen: dict[str, VerifiedDueAllocation] = {}
    applied: Counter[str] = Counter()
    for allocation in allocations:
        if allocation.payment_status != "confirmed":
            continue
        previous = seen.get(allocation.payment_id)
        if previous is not None:
            if previous != allocation:
                raise ValueError("Conflicting allocation for a confirmed payment")
            continue
        seen[allocation.payment_id] = allocation

        due = due_amounts.get(allocation.due_instance_id)
        amount = allocation.applied_minor
        if due is None or due[0] != allocation.currency or amount is None:
            continue
        if 0 < amount <= allocation.debit_minor:
            applied[allocation.due_instance_id] += amount

    return frozenset(
        due_id for due_id, (_, expected) in due_amounts.items()
        if expected is not None and expected > 0 and applied[due_id] == expected
    )
