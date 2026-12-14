"""Verify older copied ledger rows before storing the bundle in the archive."""
import argparse
from contextlib import closing
from dataclasses import asdict
from datetime import date, datetime
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import sqlite3
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from .archive import EvidenceArchive, Manifest, TransferStatus, check_uuid
from .ledger_export import CAIRO, MAX_LINKS, ExportTooLarge, add_evidence_links
from .usb_archive import MAX_MANIFEST_BYTES, folder_entries, parse_manifest, read_copied_bytes, read_json_file, unique_keys


MAX_BUNDLE_BYTES = 4 * 1024 * 1024
MAX_RECORDS = 1024
RECORD_FIELDS = {"transaction_id", "event_id", "kind", "amount_minor", "currency", "cairo_date", "evidence_ids"}


class CanonicalRecordsMissing(ValueError):
    """At least one requested record is absent from the confirmed ledger."""


def parse_bundle(payload: bytes, manifest: Manifest) -> list[dict]:
    if len(payload) != manifest.byte_count or sha256(payload).hexdigest() != manifest.sha256:
        raise ValueError("Ledger bundle bytes differ from the archive manifest")
    bundle = json.loads(payload.decode("utf-8"), object_pairs_hook=unique_keys)
    if not isinstance(bundle, dict) or bundle.keys() != {"type", "bundle_id", "records"}:
        raise ValueError("Invalid ledger bundle fields")
    if bundle["type"] != "talker.ledger.archive.v1" or bundle["bundle_id"] != manifest.evidence_id:
        raise ValueError("Invalid ledger bundle type or identity")
    records = bundle["records"]
    if not isinstance(records, list) or not 1 <= len(records) <= MAX_RECORDS:
        raise ValueError("Invalid ledger bundle record count")

    transaction_ids, event_ids = [], set()
    references = 0
    for record in records:
        if not isinstance(record, dict) or record.keys() != RECORD_FIELDS:
            raise ValueError("Invalid ledger bundle record fields")
        check_uuid(record["transaction_id"])
        check_uuid(record["event_id"])
        transaction_ids.append(record["transaction_id"])
        event_ids.add(record["event_id"])
        if record["kind"] not in ("expense", "income", "refund", "transfer"):
            raise ValueError("Invalid ledger record kind")
        amount, currency, day = record["amount_minor"], record["currency"], record["cairo_date"]
        if type(amount) is not int or not 0 < amount <= 2**63 - 1:
            raise ValueError("Invalid ledger amount")
        if not isinstance(currency, str) or not re.fullmatch(r"[A-Z]{3}", currency):
            raise ValueError("Invalid ledger currency")
        if not isinstance(day, str) or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", day):
            raise ValueError("Invalid Cairo date")
        try:
            date.fromisoformat(day)
        except ValueError:
            raise ValueError("Invalid Cairo date") from None
        evidence = record["evidence_ids"]
        if not isinstance(evidence, list):
            raise ValueError("Invalid evidence references")
        references += len(evidence)
        if references > MAX_LINKS:
            raise ValueError("Too many ledger evidence references")
        for evidence_id in evidence:
            check_uuid(evidence_id)
        if evidence != sorted(set(evidence)):
            raise ValueError("Evidence references must be sorted and unique")
    if transaction_ids != sorted(set(transaction_ids)) or len(event_ids) != len(records):
        raise ValueError("Ledger records must be sorted with unique transaction and event IDs")
    return records


def canonical_records(
    ids: list[str], ledger_db: Path, receipt_db: Path, *, include_receipt_hashes: bool = False,
) -> tuple[list[dict], dict[str, str]]:
    cairo = ZoneInfo(CAIRO)
    canonical = []
    with closing(sqlite3.connect(ledger_db.resolve().as_uri() + "?mode=ro", uri=True)) as db:
        db.execute("ATTACH DATABASE ? AS receipt_store", (receipt_db.resolve().as_uri() + "?mode=ro",))
        db.execute("BEGIN")
        db.row_factory = sqlite3.Row
        for start in range(0, len(ids), 500):
            batch = ids[start:start + 500]
            placeholders = ",".join("?" for _ in batch)
            rows = db.execute(
                f"""SELECT transaction_id, event_id, occurred_at, kind, amount_minor, currency
                    FROM transactions JOIN source_events USING (event_id)
                    WHERE status = 'confirmed' AND transaction_id IN ({placeholders})""",
                batch,
            )
            for row in rows:
                record = dict(row)
                instant = datetime.fromisoformat(record.pop("occurred_at"))
                if instant.tzinfo is None:
                    raise ValueError("Canonical transaction timestamp has no time zone")
                record["cairo_date"] = instant.astimezone(cairo).date().isoformat()
                record["evidence_ids"] = []
                canonical.append(record)
        if len(canonical) != len(ids):
            raise CanonicalRecordsMissing("Ledger bundle contains a missing or unconfirmed record")
        for table in ("bank_alert_decisions", "bank_reconciliation_links", "receipt_store.receipt_link"):
            add_evidence_links(db, canonical, table)
        has_cross_currency = db.execute("PRAGMA user_version").fetchone()[0] >= 15
        if has_cross_currency:
            add_evidence_links(db, canonical, "cross_currency_links")
        canonical.sort(key=lambda record: record["transaction_id"])
        receipt_hashes = {}
        if include_receipt_hashes:
            for start in range(0, len(ids), 500):
                batch = ids[start:start + 500]
                placeholders = ",".join("?" for _ in batch)
                receipt_links = "SELECT transaction_id, evidence_id FROM receipt_store.receipt_link"
                if has_cross_currency:
                    receipt_links += " UNION SELECT transaction_id, evidence_id FROM cross_currency_links"
                rows = db.execute(
                    f"""SELECT DISTINCT evidence_id, sha256 FROM ({receipt_links})
                        LEFT JOIN receipt_store.receipt_evidence USING (evidence_id)
                        WHERE transaction_id IN ({placeholders})""",
                    batch,
                )
                for evidence_id, digest in rows:
                    if digest is None:
                        raise ValueError("Missing canonical receipt checksum")
                    receipt_hashes[evidence_id] = digest
        return canonical, receipt_hashes


def verify_records(
    records: list[dict], ledger_db: Path, receipt_db: Path, *, include_receipt_hashes: bool = False,
) -> dict[str, str]:
    ids = [record["transaction_id"] for record in records]
    canonical, receipt_hashes = canonical_records(ids, ledger_db, receipt_db,
                                                  include_receipt_hashes=include_receipt_hashes)
    if canonical != records:
        raise ValueError("Ledger bundle differs from the confirmed records or canonical evidence")
    return receipt_hashes


def store_paths(ledger_db: Path, receipt_db: Path, archive_db: Path) -> tuple[Path, Path, Path]:
    ledger, receipts = ledger_db.resolve(strict=True), receipt_db.resolve(strict=True)
    archive = archive_db.resolve()
    if archive.exists() and any(archive.samefile(source) for source in (ledger, receipts)):
        raise ValueError("Archive database must be separate from the canonical stores")
    return ledger, receipts, archive


def import_bundle(folder: Path, ledger_db: Path, receipt_db: Path, archive_db: Path) -> TransferStatus:
    if folder_entries(folder) != {"manifest.json", "ledger-bundle.json"}:
        raise ValueError("Ledger folder must contain exactly manifest.json and ledger-bundle.json")
    ledger, receipts, archive = store_paths(ledger_db, receipt_db, archive_db)
    if archive.is_relative_to(folder.resolve()):
        raise ValueError("Archive database must be outside the copied folder")
    manifest = parse_manifest(read_json_file(folder / "manifest.json", MAX_MANIFEST_BYTES))
    payload = read_copied_bytes(folder / "ledger-bundle.json", MAX_BUNDLE_BYTES)
    records = parse_bundle(payload, manifest)
    verify_records(records, ledger, receipts)
    receipt = EvidenceArchive(archive).import_complete(manifest, BytesIO(payload))
    return TransferStatus(manifest.byte_count, receipt)


def acknowledgement(
    transfer_id: str, key_id: str, ledger_db: Path, receipt_db: Path, archive_db: Path,
) -> dict:
    if not re.fullmatch(r"[0-9a-f]{64}", key_id):
        raise ValueError("Invalid desktop key ID")
    ledger, receipts, archive = store_paths(ledger_db, receipt_db, archive_db)
    if not archive.is_file():
        raise ValueError("Archive database does not exist")
    receipt, payload = EvidenceArchive(archive).read_verified(transfer_id, max_bytes=MAX_BUNDLE_BYTES)
    records = parse_bundle(payload, receipt.manifest)
    verify_records(records, ledger, receipts)
    return {
        "type": "talker.usb.ledger.ack.v1",
        "key_id": key_id,
        "bundle_id": receipt.manifest.evidence_id,
        "transaction_ids": [record["transaction_id"] for record in records],
        "receipt": asdict(receipt),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--folder", type=Path, help="Import a copied ledger bundle")
    action.add_argument("--acknowledge-transfer", help="Prepare signed claims for a verified ledger bundle")
    parser.add_argument("--key-id", help="Paired signing key fingerprint for the acknowledgement")
    parser.add_argument("--ledger-db", type=Path, required=True)
    parser.add_argument("--receipt-db", type=Path, required=True)
    parser.add_argument("--archive-db", type=Path, required=True)
    args = parser.parse_args()
    if (args.acknowledge_transfer is None) != (args.key_id is None):
        parser.error("--acknowledge-transfer and --key-id must be used together")
    try:
        if args.folder is not None:
            result = asdict(import_bundle(args.folder, args.ledger_db, args.receipt_db, args.archive_db))
        else:
            result = acknowledgement(args.acknowledge_transfer, args.key_id, args.ledger_db, args.receipt_db,
                                     args.archive_db)
    except ExportTooLarge:
        parser.exit(1, "Ledger archive import failed: too many canonical evidence references\n")
    except (OSError, ValueError, OverflowError, RecursionError, ZoneInfoNotFoundError, sqlite3.Error):
        # Paths and database exceptions can contain private local details.
        parser.exit(1, "Ledger archive import failed: invalid bundle, canonical records, or storage\n")
    print(json.dumps(result, separators=(",", ":")))


if __name__ == "__main__":
    main()
