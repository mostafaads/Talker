"""Safety net storage. Call writes inside the server's immediate transaction."""
from base64 import urlsafe_b64decode, urlsafe_b64encode
import json
import re
import sqlite3


class AssetConflict(Exception):
    def __init__(self, error: str, **detail: int):
        self.body = {"error": error, **detail}


class AssetMissing(Exception):
    """The metadata for this asset has not committed."""


SNAPSHOT_FIELDS = "asset_id, snapshot_id, valuation_date, amount_minor, currency"


def put_asset(db: sqlite3.Connection, asset_id: str, body: dict) -> tuple[dict, bool]:
    mutation_id = body["mutation_id"]
    payload = json.dumps(body, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
    original = db.execute(
        "SELECT asset_id, payload, revision FROM asset_mutations WHERE mutation_id = ?", (mutation_id,),
    ).fetchone()
    if original is not None:
        if original[0] != asset_id or original[1] != payload:
            raise AssetConflict("asset_mutation_id_conflict")
        return {"asset_id": asset_id, "mutation_id": mutation_id, "revision": original[2]}, False
    current = db.execute("SELECT revision FROM assets WHERE asset_id = ?", (asset_id,)).fetchone()
    current_revision = current[0] if current else 0
    if body["expected_revision"] != current_revision:
        raise AssetConflict("asset_revision_conflict", current_revision=current_revision)
    revision = current_revision + 1
    db.execute(
        """INSERT INTO assets VALUES (?, ?, ?, ?, ?)
           ON CONFLICT(asset_id) DO UPDATE SET label = excluded.label,
               asset_type = excluded.asset_type, availability = excluded.availability, revision = excluded.revision""",
        (asset_id, body["label"], body["asset_type"], body.get("availability"), revision),
    )
    db.execute("INSERT INTO asset_mutations VALUES (?, ?, ?, ?)", (mutation_id, asset_id, payload, revision))
    return {"asset_id": asset_id, "mutation_id": mutation_id, "revision": revision}, current is None


def put_valuation(db: sqlite3.Connection, asset_id: str, snapshot_id: str, body: dict) -> tuple[dict, bool]:
    record = {"asset_id": asset_id, "snapshot_id": snapshot_id, **body}
    db.row_factory = sqlite3.Row
    original = db.execute(
        f"SELECT {SNAPSHOT_FIELDS} FROM asset_valuations WHERE snapshot_id = ?", (snapshot_id,),
    ).fetchone()
    if original is not None:
        if dict(original) != record:
            raise AssetConflict("asset_snapshot_id_conflict")
        return record, False
    require_asset(db, asset_id)
    db.execute(
        """INSERT INTO asset_valuations (asset_id, snapshot_id, valuation_date, amount_minor, currency)
           VALUES (?, ?, ?, ?, ?)""",
        (asset_id, snapshot_id, body["valuation_date"], body["amount_minor"], body["currency"]),
    )
    return record, True


def require_asset(db: sqlite3.Connection, asset_id: str) -> None:
    if db.execute("SELECT 1 FROM assets WHERE asset_id = ?", (asset_id,)).fetchone() is None:
        raise AssetMissing


def read_assets(db: sqlite3.Connection) -> dict:
    db.row_factory = sqlite3.Row
    rows = db.execute(
        """SELECT a.asset_id, a.label, a.asset_type, a.availability, a.revision,
                  v.snapshot_id, v.valuation_date, v.amount_minor, v.currency
           FROM assets AS a LEFT JOIN asset_valuations AS v ON v.sequence = (
               SELECT sequence FROM asset_valuations WHERE asset_id = a.asset_id
               ORDER BY valuation_date DESC, sequence DESC LIMIT 1
           ) ORDER BY a.asset_id""",
    )
    records = []
    for row in rows:
        record = dict(row)
        valuation = {key: record.pop(key) for key in ("snapshot_id", "valuation_date", "amount_minor", "currency")}
        record["latest_valuation"] = {"asset_id": record["asset_id"], **valuation} if valuation["snapshot_id"] else None
        records.append(record)
    return {"records": records}


def history_cursor(database_id: str, asset_id: str, ceiling: int, sequence: int, snapshot_id: str) -> str:
    raw = f"asset.{database_id}.{asset_id}.{ceiling}.{sequence}.{snapshot_id}".encode("ascii")
    return urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def read_history(db: sqlite3.Connection, asset_id: str, after: str | None, limit: int) -> dict:
    db.row_factory = sqlite3.Row
    require_asset(db, asset_id)
    database_id = db.execute("SELECT database_id FROM ledger_identity WHERE singleton = 1").fetchone()[0]
    latest_sequence = db.execute(
        "SELECT coalesce(max(sequence), 0) FROM asset_valuations WHERE asset_id = ?", (asset_id,),
    ).fetchone()[0]
    ceiling = latest_sequence
    anchor_date = None
    sequence = 0
    cursor = None
    if after is not None:
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,208}", after):
            raise ValueError("Invalid asset cursor")
        raw = urlsafe_b64decode(after + "=" * (-len(after) % 4)).decode("ascii")
        match = re.fullmatch(
            r"asset\.([0-9a-f]{32})\.([0-9a-f-]{36})\.([1-9][0-9]{0,18})\.([1-9][0-9]{0,18})\.([0-9a-f-]{36})",
            raw,
        )
        if match is None:
            raise ValueError("Invalid asset cursor")
        cursor_db, cursor_asset, raw_ceiling, raw_sequence, cursor_snapshot = match.groups()
        ceiling, sequence = int(raw_ceiling), int(raw_sequence)
        if history_cursor(cursor_db, cursor_asset, ceiling, sequence, cursor_snapshot) != after:
            raise ValueError("Invalid asset cursor")
        if (cursor_db != database_id or cursor_asset != asset_id
                or not sequence <= ceiling <= latest_sequence):
            raise AssetConflict("cursor_reset_required")
        anchor = db.execute(
            "SELECT valuation_date, snapshot_id FROM asset_valuations WHERE asset_id = ? AND sequence = ?",
            (asset_id, sequence),
        ).fetchone()
        if anchor is None or anchor["snapshot_id"] != cursor_snapshot:
            raise AssetConflict("cursor_reset_required")
        anchor_date, cursor = anchor["valuation_date"], after
    rows = db.execute(
        f"""SELECT sequence, {SNAPSHOT_FIELDS} FROM asset_valuations
            WHERE asset_id = ? AND sequence <= ? AND (? IS NULL OR (valuation_date, sequence) < (?, ?))
            ORDER BY valuation_date DESC, sequence DESC LIMIT ?""",
        (asset_id, ceiling, anchor_date, anchor_date, sequence, limit + 1),
    ).fetchall()
    records = []
    for row in rows[:limit]:
        record = dict(row)
        cursor = history_cursor(database_id, asset_id, ceiling, record.pop("sequence"), record["snapshot_id"])
        records.append(record)
    return {"records": records, "next_cursor": cursor, "has_more": len(rows) > limit}
