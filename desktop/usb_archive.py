"""Import a copied Talker USB transfer folder without a network connection."""
import argparse
from contextlib import contextmanager
from dataclasses import asdict
import json
import os
from pathlib import Path
import sqlite3
import stat

from .archive import EvidenceArchive, Manifest, TransferStatus, check_uuid


MAX_MANIFEST_BYTES = 4096
MAX_PAYLOAD_BYTES = 256 * 1024 * 1024
MAX_BATCH_INDEX_BYTES = 512 * 1024
MAX_BATCH_MEMBERS = 1024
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
        raise ValueError("Duplicate JSON fields")
    return result


def folder_entries(folder: Path) -> set[str]:
    info = folder.lstat()
    if is_link(info) or not stat.S_ISDIR(info.st_mode):
        raise ValueError("Import folder must be an ordinary directory")
    return {entry.name for entry in folder.iterdir()}


def read_copied_bytes(path: Path, maximum: int) -> bytes:
    with open_copied_file(path) as (source, size):
        raw = source.read(maximum + 1)
        if not 0 < len(raw) == size <= maximum:
            raise ValueError(f"Invalid or changed {path.name} size")
    return raw


def read_json_file(path: Path, maximum: int):
    return json.loads(read_copied_bytes(path, maximum).decode("utf-8"), object_pairs_hook=unique_keys)


def parse_manifest(data) -> Manifest:
    if not isinstance(data, dict) or data.keys() != MANIFEST_FIELDS:
        raise ValueError("Invalid manifest fields")
    manifest = Manifest(**data)
    if manifest.byte_count > MAX_PAYLOAD_BYTES:
        raise ValueError("Payload exceeds the 256 MiB USB import limit")
    return manifest


def import_folder(folder: Path, archive_db: Path, expected: Manifest | None = None) -> TransferStatus:
    if archive_db.resolve().is_relative_to(folder.resolve()):
        raise ValueError("Archive database must be outside the copied folder")
    if folder_entries(folder) != {"manifest.json", "payload.bin"}:
        raise ValueError("Import folder must contain exactly manifest.json and payload.bin")
    manifest = parse_manifest(read_json_file(folder / "manifest.json", MAX_MANIFEST_BYTES))
    if expected is not None and manifest != expected:
        raise ValueError("Transfer manifest differs from its batch index entry")

    with open_copied_file(folder / "payload.bin") as (source, size):
        if size != manifest.byte_count:
            raise ValueError("Payload size differs from the archive manifest")
        receipt = EvidenceArchive(archive_db).import_complete(manifest, source)
    return TransferStatus(manifest.byte_count, receipt)


def import_batch(folder: Path, archive_db: Path, return_directory: Path) -> dict:
    entries = folder_entries(folder)
    copied_root = folder.resolve()
    if archive_db.resolve().is_relative_to(copied_root):
        raise ValueError("Archive database must be outside the copied folder")
    output = return_directory.resolve()
    if return_directory.is_symlink() or output.exists() or not output.parent.is_dir():
        raise ValueError("Batch return directory must be new, with an existing parent directory")
    if output.is_relative_to(copied_root):
        raise ValueError("Batch return directory must be outside the copied folder")
    index = read_json_file(folder / "batch.json", MAX_BATCH_INDEX_BYTES)
    if not isinstance(index, dict) or index.keys() != {"type", "batch_id", "members"}:
        raise ValueError("Invalid batch index fields")
    if index["type"] != "talker.usb.batch.v1":
        raise ValueError("Unsupported batch type")
    check_uuid(index["batch_id"])
    members = index["members"]
    if not isinstance(members, list) or not 1 <= len(members) <= MAX_BATCH_MEMBERS:
        raise ValueError("Invalid batch member count")
    manifests = [parse_manifest(member) for member in members]
    transfer_ids = {manifest.transfer_id for manifest in manifests}
    evidence_ids = {manifest.evidence_id for manifest in manifests}
    if len(transfer_ids) != len(manifests) or len(evidence_ids) != len(manifests):
        raise ValueError("Duplicate batch transfer or evidence ID")
    if entries != {"batch.json", *transfer_ids}:
        raise ValueError("Copied batch does not match the folders listed in its index")
    for manifest in manifests:
        try:
            import_folder(folder / manifest.transfer_id, archive_db, expected=manifest)
        except (OSError, ValueError, sqlite3.Error) as exc:
            raise ValueError(f"Batch transfer {manifest.transfer_id}: {exc}") from exc
    if folder_entries(folder) != entries or read_json_file(folder / "batch.json", MAX_BATCH_INDEX_BYTES) != index:
        raise ValueError("Copied batch index or membership changed during import")
    return {
        "batch_id": index["batch_id"],
        "return_directory": str(output),
        "transfer_ids": [manifest.transfer_id for manifest in manifests],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive-db", required=True, type=Path)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--folder", type=Path, help="Import a copied transfer folder")
    action.add_argument("--batch-folder", type=Path, help="Import a batch for the Windows receipt signer")
    action.add_argument("--receipt-for", help="Reverify an archived transfer and print its receipt")
    parser.add_argument("--return-directory", type=Path, help="New destination for signed batch receipts")
    args = parser.parse_args()
    if (args.batch_folder is None) != (args.return_directory is None):
        parser.error("--batch-folder and --return-directory must be supplied together")
    try:
        if args.folder is not None:
            result = asdict(import_folder(args.folder, args.archive_db))
        elif args.batch_folder is not None:
            result = import_batch(args.batch_folder, args.archive_db, args.return_directory)
        else:
            if not args.archive_db.is_file():
                raise ValueError("Archive database does not exist")
            result = asdict(EvidenceArchive(args.archive_db).verify_receipt(args.receipt_for))
    except (OSError, ValueError, sqlite3.Error) as exc:
        parser.exit(1, f"USB archive operation failed: {exc}\n")
    print(json.dumps(result))


if __name__ == "__main__":
    main()
