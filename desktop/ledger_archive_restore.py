"""Recover one verified ledger bundle and its receipt files to a fresh local folder."""
import argparse
from dataclasses import asdict
import json
import os
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
from zoneinfo import ZoneInfoNotFoundError

from .archive import EvidenceArchive, Receipt, VerificationFailed
from .ledger_archive import MAX_BUNDLE_BYTES, parse_bundle, store_paths, verify_records
from .ledger_export import ExportTooLarge
from .recovery_snapshot import SnapshotError, fingerprint, require_destination
from .usb_archive import folder_entries, is_link, read_copied_bytes


def verify_destination(destination: Path) -> None:
    if ".." in destination.parts:
        raise ValueError("Recovery destination cannot traverse a parent directory")
    require_destination(destination)
    if any(is_link(parent.lstat()) for parent in destination.parents):
        raise ValueError("Recovery destination cannot use linked directories")


def write_synced(path: Path, payload: bytes) -> None:
    with path.open("xb") as output:
        output.write(payload)
        output.flush()
        os.fsync(output.fileno())


def json_bytes(value: dict) -> bytes:
    return json.dumps(value, separators=(",", ":")).encode("utf-8")


def restore_payloads(
    archive: EvidenceArchive, hashes: dict[str, str], directory: Path,
) -> list[Receipt]:
    receipts = []
    for evidence_id, digest in sorted(hashes.items()):
        status = archive.get_status_by_evidence(evidence_id)
        if status.receipt is None or status.receipt.manifest.sha256 != digest:
            raise VerificationFailed("A linked receipt has no matching verified archive payload")
        file = directory / f"{evidence_id}.bin"
        receipt = archive.restore(status.receipt.manifest.transfer_id, file)
        expected = {"size_bytes": status.receipt.manifest.byte_count, "sha256": digest}
        if receipt != status.receipt or fingerprint(file) != expected:
            raise VerificationFailed("A restored receipt payload differs from its archive")
        receipts.append(receipt)
    if folder_entries(directory) != {f"{evidence_id}.bin" for evidence_id in hashes}:
        raise VerificationFailed("Restored receipt membership differs from the ledger bundle")
    return receipts


def recover_bundle(
    transfer_id: str, ledger_db: Path, receipt_db: Path, archive_db: Path, destination: Path,
    *, evidence_archive_db: Path | None = None,
) -> int:
    destination = destination.absolute()
    verify_destination(destination)
    ledger, receipts, archive_path = store_paths(ledger_db, receipt_db, archive_db)
    archive = EvidenceArchive(archive_path, read_only=True)
    evidence_archive = archive
    if evidence_archive_db is not None:
        _, _, evidence_path = store_paths(ledger_db, receipt_db, evidence_archive_db)
        evidence_archive = EvidenceArchive(evidence_path, read_only=True)
    bundle, payload = archive.read_verified(transfer_id, max_bytes=MAX_BUNDLE_BYTES)
    records = parse_bundle(payload, bundle.manifest)
    hashes = verify_records(records, ledger, receipts, include_receipt_hashes=True)
    with TemporaryDirectory(prefix=".talker-ledger-", dir=destination.parent) as work:
        staged = Path(work)
        evidence_dir = staged / "evidence"
        evidence_dir.mkdir()
        evidence = restore_payloads(evidence_archive, hashes, evidence_dir)
        index = {
            "type": "talker.ledger.recovery.v1",
            "ledger_receipt": asdict(bundle),
            "transaction_ids": [record["transaction_id"] for record in records],
            "evidence_receipts": [asdict(receipt) for receipt in evidence],
        }
        manifest_file = staged / "manifest.json"
        bundle_file = staged / "ledger-bundle.json"
        index_file = staged / "index.json"
        for path, data in ((manifest_file, json_bytes(asdict(bundle.manifest))),
                           (bundle_file, payload), (index_file, json_bytes(index))):
            write_synced(path, data)
        if (json.loads(manifest_file.read_bytes()) != asdict(bundle.manifest)
                or json.loads(index_file.read_bytes()) != index
                or parse_bundle(read_copied_bytes(bundle_file, MAX_BUNDLE_BYTES), bundle.manifest) != records):
            raise VerificationFailed("Staged ledger recovery differs from the verified bundle")
        verify_destination(destination)
        staged.rename(destination)
    return len(evidence)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--transfer-id", required=True)
    parser.add_argument("--ledger-db", type=Path, required=True)
    parser.add_argument("--receipt-db", type=Path, required=True)
    parser.add_argument("--archive-db", type=Path, required=True)
    parser.add_argument("--evidence-archive-db", type=Path, help="Optional separate archive for linked receipt files")
    parser.add_argument("--destination", type=Path, required=True)
    args = parser.parse_args()
    try:
        count = recover_bundle(args.transfer_id, args.ledger_db, args.receipt_db, args.archive_db, args.destination,
                               evidence_archive_db=args.evidence_archive_db)
    except (SnapshotError, FileExistsError):
        parser.exit(1, "Ledger recovery requires a new destination with an existing parent\n")
    except (OSError, ValueError, OverflowError, RecursionError, sqlite3.Error, ZoneInfoNotFoundError, ExportTooLarge):
        parser.exit(1, "Ledger recovery failed: unsafe destination or incomplete or inconsistent archive\n")
    print(json.dumps({"restored": True, "evidence_count": count}))


if __name__ == "__main__":
    main()
