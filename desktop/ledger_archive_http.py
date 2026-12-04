"""Authenticated resumable transport for canonical ledger archive bundles."""
from pathlib import Path
from zoneinfo import ZoneInfoNotFoundError

from .archive import EvidenceArchive, Manifest, VerificationFailed
from .archive_http import install_archive_routes
from .ledger_archive import MAX_BUNDLE_BYTES, parse_bundle, verify_records
from .ledger_export import ExportTooLarge


ROOT = "/v1/ledger-archive/transfers"


def install_ledger_archive_routes(server, archive: EvidenceArchive, ledger_db: Path, receipt_db: Path, token: str) -> None:
    ledger_db = ledger_db.resolve()
    receipt_db = receipt_db.resolve()

    def verify(manifest: Manifest, payload: bytes) -> None:
        try:
            verify_records(parse_bundle(payload, manifest), ledger_db, receipt_db)
        except (ValueError, RecursionError, OverflowError, ExportTooLarge) as exc:
            raise VerificationFailed("Invalid or inconsistent canonical ledger bundle") from exc
        except ZoneInfoNotFoundError as exc:
            raise OSError("Canonical time-zone data is unavailable") from exc

    def finish(transfer_id: str):
        return archive.finish(transfer_id, verify_payload=verify, max_bytes=MAX_BUNDLE_BYTES)

    install_archive_routes(server, archive, token, root=ROOT, max_bundle_bytes=MAX_BUNDLE_BYTES,
                           finish=finish, allow_restore=False)
