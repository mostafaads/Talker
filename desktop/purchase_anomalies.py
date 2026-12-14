"""Read-only review hints over confirmed canonical purchases."""

from collections import defaultdict, deque
from dataclasses import dataclass
from datetime import datetime, timedelta
import sqlite3
from typing import Literal


@dataclass(frozen=True)
class PurchaseAnomaly:
    kind: Literal["repeated_amount", "high_frequency"]
    transaction_ids: tuple[str, ...]


def purchase_anomalies(
    db: sqlite3.Connection, *, window: timedelta, repeated_count: int, frequency_count: int,
) -> list[PurchaseAnomaly]:
    if window <= timedelta(0) or any(type(count) is not int or count < 2 for count in (repeated_count, frequency_count)):
        raise ValueError("Choose a positive window and thresholds of at least two")

    rows = db.execute(
        """SELECT occurred_at, transaction_id, currency, amount_minor
           FROM transactions WHERE kind = 'expense' AND status = 'confirmed'"""
    )
    purchases = sorted((datetime.fromisoformat(at), identifier, currency, minor)
                       for at, identifier, currency, minor in rows)
    recent = deque(maxlen=frequency_count)
    equal_amounts = defaultdict(lambda: deque(maxlen=repeated_count))
    findings = []
    for occurred_at, identifier, currency, amount in purchases:
        equal = equal_amounts[currency, amount]
        equal.append((occurred_at, identifier))
        recent.append((occurred_at, identifier))
        if len(equal) == repeated_count and occurred_at - equal[0][0] <= window:
            findings.append(PurchaseAnomaly("repeated_amount", tuple(row[1] for row in equal)))
        if len(recent) == frequency_count and occurred_at - recent[0][0] <= window:
            findings.append(PurchaseAnomaly("high_frequency", tuple(row[1] for row in recent)))
    return findings


def purchase_anomaly_review(
    db: sqlite3.Connection, transaction_id: str, *, window: timedelta | None = None,
    repeated_count: int | None = None, frequency_count: int | None = None,
) -> dict:
    """Build the advisory response for a caller-validated confirmed expense."""
    if window is None or repeated_count is None or frequency_count is None:
        return {"transaction_id": transaction_id, "anomalies": []}

    findings = purchase_anomalies(db, window=window, repeated_count=repeated_count,
                                  frequency_count=frequency_count)
    return {
        "transaction_id": transaction_id,
        "anomalies": [
            {"reason": hint.kind, "transaction_ids": list(hint.transaction_ids)}
            for hint in findings if hint.transaction_ids[-1] == transaction_id
        ],
    }
