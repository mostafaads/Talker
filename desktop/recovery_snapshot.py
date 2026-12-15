"""Create, verify and restore an offline Talker recovery set."""
import argparse
from contextlib import closing
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
from tempfile import TemporaryDirectory

from .archive import EvidenceArchive, Manifest
from .category_review import verify_assignments
from .category_tree import verify as verify_category_tree
from .bank_alert_review import ReviewError
from .card_posting import verify as verify_card_posting
from .cross_currency_evidence import verify_links
from .receipt_item_learning import verify_category_references
from .receipt_spending_splits import verify_splits

DATABASES = {
    "ledger": ("ledger.sqlite3", {"source_events", "transactions"}),
    "receipts": ("receipts.sqlite3", {"receipt_evidence", "receipt_alias", "receipt_submission", "receipt_link"}),
    "archive": ("archive.sqlite3", {"archive_transfer", "archive_chunk"}),
    "ledger archive": ("ledger-archive.sqlite3", {"archive_transfer", "archive_chunk"}),
}
BASE_ROLES = ("ledger", "receipts", "archive")
FORMATS = {1: BASE_ROLES, 2: (*BASE_ROLES, "ledger archive")}
MANIFEST = "manifest.json"


class SnapshotError(Exception):
    """The recovery set cannot be published or verified."""


def readonly(path: Path, *, immutable: bool = False) -> sqlite3.Connection:
    options = "?mode=ro&immutable=1" if immutable else "?mode=ro"
    return sqlite3.connect(path.resolve().as_uri() + options, uri=True, timeout=5)


def check_ledger_archive(db: sqlite3.Connection) -> None:
    with closing(db.execute(
        "SELECT transfer_id, evidence_id, byte_count, sha256, next_offset, verified_at FROM archive_transfer"
    )) as transfers:
        for transfer, evidence, size, digest, checkpoint, verified_at in transfers:
            manifest = Manifest(transfer, evidence, size, digest)
            if type(checkpoint) is not int or not 0 <= checkpoint <= size:
                raise ValueError("Invalid archive checkpoint")
            if verified_at is not None:
                if (checkpoint != size or not isinstance(verified_at, str)
                        or datetime.fromisoformat(verified_at).tzinfo != timezone.utc):
                    raise ValueError("Invalid verified ledger archive status")
                EvidenceArchive.verify_chunks(db, manifest)
                continue
            length = 0
            with closing(db.execute(
                "SELECT start_offset, length(data) FROM archive_chunk WHERE transfer_id = ? ORDER BY start_offset",
                (transfer,),
            )) as chunks:
                for offset, chunk_size in chunks:
                    if offset != length or type(chunk_size) is not int or chunk_size <= 0:
                        raise ValueError("Invalid interrupted ledger archive chunks")
                    length += chunk_size
            if length != checkpoint:
                raise ValueError("Interrupted ledger archive chunks differ from the checkpoint")


def check_database(path: Path, role: str) -> None:
    tables = DATABASES[role][1]
    try:
        with closing(readonly(path, immutable=True)) as db:
            present = {name for (name,) in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
            if not tables <= present:
                raise SnapshotError(f"Invalid {role} database schema")
            if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
                raise SnapshotError(f"SQLite integrity check failed for {role}")
            if db.execute("PRAGMA foreign_key_check").fetchone() is not None:
                raise SnapshotError(f"Foreign-key check failed for {role}")
            if role == "ledger":
                verify_category_tree(db)
                verify_category_references(db)
                verify_assignments(db)
                verify_splits(db)
                verify_card_posting(db)
            elif role == "ledger archive":
                check_ledger_archive(db)
    except (sqlite3.Error, ReviewError, ValueError, KeyError, TypeError, OverflowError) as error:
        raise SnapshotError(f"Cannot verify {role} database") from error


def backup_database(original: Path, staged: Path, role: str) -> None:
    if not original.is_file():
        raise SnapshotError(f"Missing {role} database")

    def check_progress(status: int, _remaining: int, _total: int) -> None:
        if status in (sqlite3.SQLITE_BUSY, sqlite3.SQLITE_LOCKED):
            raise SnapshotError(f"{role.capitalize()} database is busy. Stop the desktop service first.")

    try:
        with closing(readonly(original)) as source, closing(sqlite3.connect(staged)) as target:
            source.backup(target, pages=256, progress=check_progress)
            if target.execute("PRAGMA journal_mode = DELETE").fetchone() != ("delete",):
                raise SnapshotError(f"Could not make the {role} backup self-contained")
    except sqlite3.Error as error:
        raise SnapshotError(f"Cannot back up {role} database") from error


def fingerprint(path: Path) -> dict:
    size = 0
    digest = sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            size += len(chunk)
            digest.update(chunk)
    return {"size_bytes": size, "sha256": digest.hexdigest()}


def manifest_files(directory: Path) -> dict:
    if directory.is_symlink() or not directory.is_dir():
        raise SnapshotError("Recovery set must be a directory")
    items = {path.name: path for path in directory.iterdir()}
    if MANIFEST not in items or any(path.is_symlink() or not path.is_file() for path in items.values()):
        raise SnapshotError("Recovery set is incomplete or contains unexpected files")
    if items[MANIFEST].stat().st_size > 8192:
        raise SnapshotError("Invalid recovery manifest")
    try:
        manifest = json.loads(items[MANIFEST].read_text(encoding="utf-8"))
    except (ValueError, RecursionError) as error:
        raise SnapshotError("Invalid recovery manifest") from error
    if (
        not isinstance(manifest, dict) or manifest.keys() != {"format", "files"}
        or type(manifest["format"]) is not int or manifest["format"] not in FORMATS
        or not isinstance(manifest["files"], dict)
    ):
        raise SnapshotError("Invalid recovery manifest")
    expected = {DATABASES[role][0] for role in FORMATS[manifest["format"]]}
    if items.keys() != expected | {MANIFEST}:
        raise SnapshotError("Recovery set is incomplete or contains unexpected files")
    if manifest["files"].keys() != expected:
        raise SnapshotError("Invalid recovery manifest")
    for entry in manifest["files"].values():
        if (
            not isinstance(entry, dict) or entry.keys() != {"size_bytes", "sha256"}
            or type(entry["size_bytes"]) is not int or entry["size_bytes"] <= 0
            or not isinstance(entry["sha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", entry["sha256"])
        ):
            raise SnapshotError("Invalid recovery manifest")
    return manifest["files"]


def verify_snapshot(snapshot: Path) -> None:
    entries = manifest_files(snapshot)
    for role, (filename, _) in DATABASES.items():
        if filename not in entries:
            continue
        path = snapshot / filename
        if fingerprint(path) != entries[filename]:
            raise SnapshotError(f"Size or SHA-256 mismatch for {role}")
        check_database(path, role)
    check_cross_currency(snapshot)


def check_cross_currency(directory: Path) -> None:
    try:
        with (closing(readonly(directory / "ledger.sqlite3", immutable=True)) as ledger,
              closing(readonly(directory / "receipts.sqlite3", immutable=True)) as receipts):
            verify_links(ledger, receipts)
    except (ReviewError, sqlite3.Error, ValueError, KeyError, TypeError, OverflowError) as error:
        raise SnapshotError("Cannot verify cross-currency evidence") from error


def require_destination(destination: Path) -> None:
    if os.path.lexists(destination):
        raise SnapshotError("Destination already exists")
    if not destination.parent.is_dir():
        raise SnapshotError("Destination parent must already exist")


def publish(staged: Path, destination: Path) -> None:
    for path in staged.iterdir():
        with path.open("rb+") as handle:
            os.fsync(handle.fileno())
    require_destination(destination)
    staged.rename(destination)


def create_snapshot(
    ledger: Path, receipts: Path, archive: Path, destination: Path, *, ledger_archive: Path | None = None,
) -> None:
    require_destination(destination)
    inputs = {"ledger": ledger, "receipts": receipts, "archive": archive}
    version = 1
    if ledger_archive is not None:
        inputs["ledger archive"] = ledger_archive
        version = 2
    paths = [path.resolve() for path in inputs.values()]
    if len(set(paths)) != len(paths) or any(
        left.exists() and right.exists() and left.samefile(right)
        for position, left in enumerate(paths) for right in paths[position + 1:]
    ):
        raise SnapshotError("Supply separate database files for each role")
    with TemporaryDirectory(prefix=".talker-recovery-", dir=destination.parent) as work:
        staged = Path(work)
        entries = {}
        for role, source in inputs.items():
            filename = DATABASES[role][0]
            path = staged / filename
            backup_database(source, path, role)
            check_database(path, role)
            entries[filename] = fingerprint(path)
        (staged / MANIFEST).write_text(
            json.dumps({"format": version, "files": entries}, indent=2) + "\n", encoding="utf-8",
        )
        manifest_files(staged)
        check_cross_currency(staged)
        publish(staged, destination)


def restore_snapshot(snapshot: Path, destination: Path) -> None:
    require_destination(destination)
    files = manifest_files(snapshot)
    if destination.resolve().is_relative_to(snapshot.resolve()):
        raise SnapshotError("Restore destination must be outside the snapshot")
    with TemporaryDirectory(prefix=".talker-recovery-", dir=destination.parent) as work:
        staged = Path(work)
        for filename in (*files, MANIFEST):
            shutil.copyfile(snapshot / filename, staged / filename)
        verify_snapshot(staged)
        publish(staged, destination)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    create = modes.add_parser("create", help="Back up the configured databases with the desktop service stopped")
    for role in BASE_ROLES:
        create.add_argument(f"--{role}", type=Path, required=True)
    create.add_argument("--ledger-archive", type=Path, help="Include the separate wireless ledger archive")
    create.add_argument("--destination", type=Path, required=True)
    verify = modes.add_parser("verify", help="Check the manifest, hashes and SQLite integrity")
    verify.add_argument("snapshot", type=Path)
    restore = modes.add_parser("restore", help="Verify and publish a copy in a fresh directory")
    restore.add_argument("snapshot", type=Path)
    restore.add_argument("--destination", type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.mode == "create":
            create_snapshot(args.ledger, args.receipts, args.archive, args.destination,
                            ledger_archive=args.ledger_archive)
        elif args.mode == "verify":
            verify_snapshot(args.snapshot)
        else:
            restore_snapshot(args.snapshot, args.destination)
    except SnapshotError as error:
        parser.exit(1, f"Recovery snapshot failed: {error}\n")
    except OSError:
        parser.exit(1, "Recovery snapshot failed: unable to read or write recovery files\n")
    print("Recovery snapshot created." if args.mode == "create" else
          "Recovery snapshot verified." if args.mode == "verify" else "Recovery snapshot restored.")


if __name__ == "__main__":
    main()
