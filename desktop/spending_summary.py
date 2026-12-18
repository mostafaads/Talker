"""Aggregate each confirmed expense's contributions by original currency."""
from datetime import date, datetime
import sqlite3
from urllib.parse import parse_qs
from zoneinfo import ZoneInfo

from .category_tree import MAX_DEPTH
from .ledger_export import CAIRO, cairo_range_bounds, parse_date_range


def options(query: str) -> tuple[date, date]:
    params = parse_qs(query, keep_blank_values=True, strict_parsing=True, max_num_fields=2)
    if params.keys() != {"start", "end"} or any(len(values) != 1 for values in params.values()):
        raise ValueError("Expected one start and end date")
    return parse_date_range(params["start"][0], params["end"][0])


def summarize(db: sqlite3.Connection, start: date, end: date) -> dict:
    """Read taxonomy and spending contributions from the caller's SQLite snapshot."""
    cairo = ZoneInfo(CAIRO)
    parents = dict(db.execute("SELECT node_id, parent_id FROM category_tree_nodes"))
    currencies = {}
    contributions = db.execute(
        """SELECT occurred_at, currency, category_id, category_node_id, amount_minor
           FROM expense_category_contributions WHERE occurred_at >= ? AND occurred_at < ?""",
        cairo_range_bounds(start, end),
    )
    for occurred_at, currency, category, node, amount in contributions:
        try:
            day = datetime.fromisoformat(occurred_at).astimezone(cairo).date()
        except OverflowError:
            continue
        if not start <= day <= end:
            continue
        group = currencies.setdefault(currency, {"total_minor": 0, "legacy_totals": {}, "node_totals": {}})
        group["total_minor"] += amount
        legacy = group["legacy_totals"]
        legacy[category] = legacy.get(category, 0) + amount
        direct_node = node
        for _ in range(MAX_DEPTH):
            if node is None:
                break
            if node not in parents:
                raise sqlite3.DatabaseError("Missing node in expense category ancestry")
            totals = group["node_totals"].setdefault(node, {"direct_minor": 0, "total_minor": 0})
            if node == direct_node:
                totals["direct_minor"] += amount
            totals["total_minor"] += amount
            node = parents[node]
        if node is not None:
            raise sqlite3.DatabaseError("Invalid expense category ancestry")
    return {"start": start.isoformat(), "end": end.isoformat(), "time_zone": CAIRO, "currencies": currencies}
