"""Report recent receipt and ledger archive checkpoints without modifying either store."""
import argparse
from contextlib import closing
from datetime import datetime, timezone
import json
from pathlib import Path
import sqlite3

from .archive import EvidenceArchive, check_uuid


DEFAULT_LIMIT = 20
MAX_LIMIT = 100


def summarize_archive(path: Path, limit: int) -> dict:
    if not 1 <= limit <= MAX_LIMIT:
        raise ValueError("Archive status limit is out of range")
    try:
        archive = EvidenceArchive(path, read_only=True)
        transfers = []
        with closing(archive.connect()) as db:
            rows = db.execute(
                """SELECT transfer_id, next_offset, byte_count, verified_at
                   FROM archive_transfer ORDER BY rowid DESC LIMIT ?""",
                (limit,),
            )
            for transfer_id, received, total, verified_at in rows:
                check_uuid(transfer_id)
                if type(received) is not int or type(total) is not int or not 0 <= received <= total or total <= 0:
                    raise ValueError("Invalid archive checkpoint")
                if verified_at is not None and (
                    not isinstance(verified_at, str) or not verified_at.endswith("Z") or received != total
                    or datetime.fromisoformat(verified_at).tzinfo != timezone.utc
                ):
                    raise ValueError("Invalid archive verification record")
                transfers.append({
                    "transfer_id": transfer_id,
                    "bytes_received": received,
                    "bytes_total": total,
                    "state": "incomplete" if verified_at is None else "verified",
                    "verified_at": verified_at,
                })
        return {"available": True, "transfers": transfers}
    except (OSError, ValueError, sqlite3.Error):
        # Local database names and diagnostics are intentionally excluded.
        return {"available": False, "transfers": []}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--receipt-archive-db", type=Path, required=True)
    parser.add_argument("--ledger-archive-db", type=Path, required=True)
    parser.add_argument("--limit", type=int, default=DEFAULT_LIMIT, help="Recent registrations per archive (1–100)")
    args = parser.parse_args()
    if not 1 <= args.limit <= MAX_LIMIT:
        parser.error("--limit must be between 1 and 100")
    print(json.dumps({
        "receipt": summarize_archive(args.receipt_archive_db, args.limit),
        "ledger": summarize_archive(args.ledger_archive_db, args.limit),
    }, separators=(",", ":")))


if __name__ == "__main__":
    main()
