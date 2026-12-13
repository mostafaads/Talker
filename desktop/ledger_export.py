"""One ledger projection shared by the JSON, CSV and XLSX downloads."""
import csv
from datetime import date, datetime
from io import BytesIO, StringIO
import json
import re
import sqlite3
from urllib.parse import parse_qs
from zoneinfo import ZoneInfo


CAIRO = "Africa/Cairo"
MAX_TRANSACTIONS = 10_000
MAX_LINKS = 50_000
FORMATS = {
    "json": "application/json",
    "csv": "text/csv; charset=utf-8",
    "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
}
COLUMNS = (
    "transaction_id", "event_id", "occurred_at", "cairo_date", "kind", "label", "category_id",
    "amount_minor", "currency", "income_minor", "spending_minor", "income_source_id",
    "refund_of_transaction_id", "transfer_id", "evidence_ids",
)
LINK_COLUMNS = ("transaction_id", "evidence_id")


class ExportTooLarge(Exception):
    """The caller should choose a narrower Cairo date range."""


def export_options(query: str) -> tuple[str, date, date]:
    params = parse_qs(query, keep_blank_values=True, strict_parsing=True, max_num_fields=3)
    if params.keys() != {"format", "start", "end"} or any(len(values) != 1 for values in params.values()):
        raise ValueError("Expected one format, start and end")
    file_format = params["format"][0]
    first, last = params["start"][0], params["end"][0]
    if file_format not in FORMATS:
        raise ValueError("Invalid export format")
    start, end = parse_date_range(first, last)
    return file_format, start, end


def parse_date_range(first: str, last: str) -> tuple[date, date]:
    if any(not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", day) for day in (first, last)):
        raise ValueError("Invalid date")
    start, end = date.fromisoformat(first), date.fromisoformat(last)
    if start > end:
        raise ValueError("Inverted date range")
    return start, end


def cairo_range_bounds(start: date, end: date) -> tuple[str, str]:
    """Bound the UTC query before applying exact Cairo dates."""
    lower = date.fromordinal(max(date.min.toordinal(), start.toordinal() - 1)).isoformat()
    upper = (date.fromordinal(end.toordinal() + 2).isoformat()
             if end.toordinal() + 2 <= date.max.toordinal() else "9999-12-32")
    return lower, upper


def ledger_records(db: sqlite3.Connection, start: date, end: date) -> list[dict]:
    cairo = ZoneInfo(CAIRO)
    db.row_factory = sqlite3.Row
    rows = db.execute(
        """SELECT transaction_id, event_id, occurred_at, kind, label, category_id, amount_minor,
                  currency, income_source_id, refund_of_transaction_id, transfer_id
           FROM transactions
           WHERE status = 'confirmed' AND occurred_at >= ? AND occurred_at < ?""",
        cairo_range_bounds(start, end),
    )
    entries = []
    for row in rows:
        occurred_at = datetime.fromisoformat(row["occurred_at"])
        try:
            local_day = occurred_at.astimezone(cairo).date()
        except OverflowError:
            continue
        if not start <= local_day <= end:
            continue
        if len(entries) == MAX_TRANSACTIONS:
            raise ExportTooLarge
        record = dict(row)
        kind, amount = record["kind"], record["amount_minor"]
        record.update(
            cairo_date=local_day.isoformat(),
            income_minor=amount if kind == "income" else 0,
            spending_minor=amount if kind == "expense" else -amount if kind == "refund" else 0,
            evidence_ids=[],
        )
        entries.append((occurred_at, record["transaction_id"], record))
    entries.sort(key=lambda entry: entry[:2])
    return [record for _, _, record in entries]


def add_evidence_links(db: sqlite3.Connection, records: list[dict], table: str) -> None:
    # The caller selects from the known link stores.
    if table not in ("bank_alert_decisions", "bank_reconciliation_links", "receipt_link", "receipt_store.receipt_link",
                     "cross_currency_links"):
        raise ValueError("Unknown evidence link store")
    by_id = {record["transaction_id"]: set(record["evidence_ids"]) for record in records}
    transaction_ids = list(by_id)
    total = sum(len(links) for links in by_id.values())
    for start in range(0, len(transaction_ids), 500):
        batch = transaction_ids[start:start + 500]
        placeholders = ",".join("?" for _ in batch)
        rows = db.execute(
            f"SELECT DISTINCT transaction_id, evidence_id FROM {table} WHERE transaction_id IN ({placeholders})",
            batch,
        )
        for transaction_id, evidence_id in rows:
            links = by_id[transaction_id]
            if evidence_id in links:
                continue
            if total == MAX_LINKS:
                raise ExportTooLarge
            links.add(evidence_id)
            total += 1
    for record in records:
        record["evidence_ids"] = sorted(by_id[record["transaction_id"]])


def csv_cell(value: str | int | list | None) -> str | int:
    if value is None:
        return ""
    if isinstance(value, list):
        return json.dumps(value, separators=(",", ":"))
    if isinstance(value, str):
        trimmed = re.sub(r"^[\s\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF]+", "", value)
        if value.startswith(("\t", "\r", "\n")) or trimmed.startswith(("=", "+", "-", "@", "＝", "＋", "－", "＠")):
            return "'" + value
    return value


def xlsx_bytes(records: list[dict]) -> bytes:
    from xlsxwriter import Workbook

    output = BytesIO()
    with Workbook(output, {"in_memory": True}) as workbook:
        ledger = workbook.add_worksheet("Ledger")
        evidence = workbook.add_worksheet("Evidence")
        header = workbook.add_format({"bold": True, "font_color": "#FFFFFF", "bg_color": "#17485E"})
        columns = COLUMNS[:-1]
        ledger.write_row(0, 0, columns, header)
        for column, width in enumerate((38, 38, 28, 14, 13, 32, 18, 16, 12, 16, 18, 38, 38, 38)):
            ledger.set_column(column, column, width)
        ledger.freeze_panes(1, 0)
        evidence.write_row(0, 0, LINK_COLUMNS, header)
        evidence.set_column(0, 1, 38)
        evidence.freeze_panes(1, 0)
        evidence_row = 1
        for row, record in enumerate(records, 1):
            for column, key in enumerate(columns):
                value = record[key]
                if isinstance(value, int):
                    ledger.write_number(row, column, value)
                elif value is not None:
                    ledger.write_string(row, column, value)
            for evidence_id in record["evidence_ids"]:
                evidence.write_string(evidence_row, 0, record["transaction_id"])
                evidence.write_string(evidence_row, 1, evidence_id)
                evidence_row += 1
        if records:
            ledger.autofilter(0, 0, len(records), len(columns) - 1)
        if evidence_row > 1:
            evidence.autofilter(0, 0, evidence_row - 1, 1)
    return output.getvalue()


def encode_export(file_format: str, start: date, end: date, records: list[dict]) -> bytes:
    if file_format == "xlsx":
        return xlsx_bytes(records)
    if file_format == "csv":
        output = StringIO(newline="")
        writer = csv.writer(output)
        writer.writerow(COLUMNS)
        writer.writerows([csv_cell(record[key]) for key in COLUMNS] for record in records)
        return output.getvalue().encode("utf-8-sig")
    return json.dumps({
        "schema_version": 1, "time_zone": CAIRO, "start_date": start.isoformat(), "end_date": end.isoformat(),
        "records": records,
    }, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
