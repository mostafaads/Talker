"""Import a copied Talker USB transfer folder without a network connection."""
import argparse
from contextlib import contextmanager
from dataclasses import asdict
import json
import os
from pathlib import Path
import sqlite3
import stat

from .archive import EvidenceArchive, Manifest, TransferStatus


MAX_MANIFEST_BYTES = 4096
MAX_PAYLOAD_BYTES = 256 * 1024 * 1024
MANIFEST_FIELDS = {"transfer_id", "evidence_id", "byte_count", "sha256"}


def is_link(info: os.stat_result) -> bool:
    return stat.S_ISLNK(info.st_mode) or bool(
        getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    )


@contextmanager
def open_copied_file(path: Path):
    info = path.lstat()
    if is_link(info) or not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        raise ValueError(f"{path.name} must be an ordinary file with a single link")
    flags = os.O_RDONLY | getattr(os, "O_BINARY", 0)
    flags |= getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    with os.fdopen(os.open(path, flags), "rb") as source:
        opened = os.fstat(source.fileno())
        current = path.lstat()
        if (
            is_link(opened) or is_link(current) or not stat.S_ISREG(opened.st_mode)
            or opened.st_nlink != 1 or current.st_nlink != 1
            or not os.path.samestat(info, opened) or not os.path.samestat(info, current)
        ):
            raise ValueError(f"{path.name} changed while opening")
        yield source, opened.st_size


def unique_keys(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate manifest fields")
    return result


def import_folder(folder: Path, archive_db: Path) -> TransferStatus:
    info = folder.lstat()
    if is_link(info) or not stat.S_ISDIR(info.st_mode):
        raise ValueError("Import folder must be an ordinary directory")
    if archive_db.resolve().is_relative_to(folder.resolve()):
        raise ValueError("Archive database must be outside the copied folder")
    if {entry.name for entry in folder.iterdir()} != {"manifest.json", "payload.bin"}:
        raise ValueError("Import folder must contain exactly manifest.json and payload.bin")

    with open_copied_file(folder / "manifest.json") as (source, size):
        raw = source.read(MAX_MANIFEST_BYTES + 1)
        if not 0 < len(raw) == size <= MAX_MANIFEST_BYTES:
            raise ValueError("Invalid or changed manifest size")
    data = json.loads(raw.decode("utf-8"), object_pairs_hook=unique_keys)
    if not isinstance(data, dict) or data.keys() != MANIFEST_FIELDS:
        raise ValueError("Invalid manifest fields")
    manifest = Manifest(**data)
    if manifest.byte_count > MAX_PAYLOAD_BYTES:
        raise ValueError("Payload exceeds the 256 MiB USB import limit")

    with open_copied_file(folder / "payload.bin") as (source, size):
        if size != manifest.byte_count:
            raise ValueError("Payload size differs from the archive manifest")
        receipt = EvidenceArchive(archive_db).import_complete(manifest, source)
    return TransferStatus(manifest.byte_count, receipt)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive-db", required=True, type=Path)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--folder", type=Path, help="Import a copied transfer folder")
    action.add_argument("--receipt-for", help="Reverify an archived transfer and print its receipt")
    args = parser.parse_args()
    try:
        if args.folder is not None:
            result = import_folder(args.folder, args.archive_db)
        else:
            if not args.archive_db.is_file():
                raise ValueError("Archive database does not exist")
            result = EvidenceArchive(args.archive_db).verify_receipt(args.receipt_for)
    except (OSError, ValueError, sqlite3.Error) as exc:
        parser.exit(1, f"USB archive operation failed: {exc}\n")
    print(json.dumps(asdict(result)))


if __name__ == "__main__":
    main()
