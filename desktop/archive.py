"""Durable local archive staging for approved evidence and verified restore."""
from contextlib import closing
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
from io import BytesIO
import os
from pathlib import Path
import re
import sqlite3
import tempfile
from typing import BinaryIO, Callable
from uuid import UUID


MAX_CHUNK_BYTES = 1024 * 1024


class TransferNotFound(ValueError):
    """The transfer ID is not registered."""


class TransferUnverified(ValueError):
    """The transfer does not have a verified receipt."""


class TransferConflict(ValueError):
    """A stable identity was reused for different contents."""


class OffsetMismatch(ValueError):
    def __init__(self, next_offset: int):
        super().__init__("Resume at the accepted offset")
        self.next_offset = next_offset


class VerificationFailed(ValueError):
    """The stored byte count or hash did not match the manifest."""


@dataclass(frozen=True)
class Manifest:
    transfer_id: str
    evidence_id: str
    byte_count: int
    sha256: str

    def __post_init__(self):
        for value in (self.transfer_id, self.evidence_id):
            check_uuid(value)
        if type(self.byte_count) is not int or not 0 < self.byte_count <= 2**63 - 1:
            raise ValueError("Invalid archive byte count")
        if not isinstance(self.sha256, str) or not re.fullmatch(r"[0-9a-f]{64}", self.sha256):
            raise ValueError("Invalid SHA-256")


@dataclass(frozen=True)
class Receipt:
    manifest: Manifest
    verified_at: str


@dataclass(frozen=True)
class TransferStatus:
    next_offset: int
    receipt: Receipt | None


def check_uuid(value: str) -> None:
    if not isinstance(value, str) or (identifier := UUID(value)).version != 4 or str(identifier) != value:
        raise ValueError("Expected a lowercase UUIDv4")


class EvidenceArchive:
    """Persist manifest, chunks and verification receipt in a dedicated SQLite database."""

    def __init__(self, path: Path, *, read_only: bool = False):
        self.path = path
        self.read_only = read_only
        if read_only:
            return
        path.parent.mkdir(parents=True, exist_ok=True)
        with closing(self.connect()) as db, db:
            db.execute("PRAGMA journal_mode = WAL")
            db.executescript("""
                CREATE TABLE IF NOT EXISTS archive_transfer (
                    transfer_id TEXT PRIMARY KEY,
                    evidence_id TEXT NOT NULL UNIQUE,
                    byte_count INTEGER NOT NULL CHECK (byte_count > 0),
                    sha256 TEXT NOT NULL,
                    next_offset INTEGER NOT NULL DEFAULT 0 CHECK (next_offset BETWEEN 0 AND byte_count),
                    verified_at TEXT
                ) STRICT;
                CREATE TABLE IF NOT EXISTS archive_chunk (
                    transfer_id TEXT NOT NULL REFERENCES archive_transfer(transfer_id),
                    start_offset INTEGER NOT NULL CHECK (start_offset >= 0),
                    data BLOB NOT NULL CHECK (length(data) > 0),
                    PRIMARY KEY (transfer_id, start_offset)
                ) STRICT;
            """)

    def connect(self) -> sqlite3.Connection:
        if self.read_only:
            db = sqlite3.connect(self.path.resolve().as_uri() + "?mode=ro", uri=True, timeout=10)
            db.row_factory = sqlite3.Row
            return db
        db = sqlite3.connect(self.path, timeout=10)
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA foreign_keys = ON")
        db.execute("PRAGMA synchronous = FULL")
        return db

    @staticmethod
    def find(db: sqlite3.Connection, transfer_id: str) -> sqlite3.Row:
        check_uuid(transfer_id)
        row = db.execute(
            "SELECT * FROM archive_transfer WHERE transfer_id = ?", (transfer_id,),
        ).fetchone()
        if row is None:
            raise TransferNotFound("Unknown archive transfer")
        return row

    @staticmethod
    def manifest(row: sqlite3.Row) -> Manifest:
        return Manifest(row["transfer_id"], row["evidence_id"], row["byte_count"], row["sha256"])

    def status(self, row: sqlite3.Row) -> TransferStatus:
        verified_at = row["verified_at"]
        receipt = Receipt(self.manifest(row), verified_at) if verified_at is not None else None
        return TransferStatus(row["next_offset"], receipt)

    def get_status(self, transfer_id: str) -> TransferStatus:
        with closing(self.connect()) as db:
            return self.status(self.find(db, transfer_id))

    def get_status_by_evidence(self, evidence_id: str) -> TransferStatus:
        check_uuid(evidence_id)
        with closing(self.connect()) as db:
            row = db.execute(
                "SELECT * FROM archive_transfer WHERE evidence_id = ?", (evidence_id,),
            ).fetchone()
            if row is None:
                raise TransferNotFound("Evidence has no archive transfer")
            return self.status(row)

    def start(self, manifest: Manifest) -> TransferStatus:
        return self.register(manifest)[0]

    def register(self, manifest: Manifest) -> tuple[TransferStatus, bool]:
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            return self._register(db, manifest)

    def _register(self, db: sqlite3.Connection, manifest: Manifest) -> tuple[TransferStatus, bool]:
        ids = (manifest.transfer_id, manifest.evidence_id)
        rows = db.execute(
            "SELECT * FROM archive_transfer WHERE transfer_id = ? OR evidence_id = ?", ids,
        ).fetchall()
        if rows:
            if len(rows) != 1 or self.manifest(rows[0]) != manifest:
                raise TransferConflict("Archive transfer or evidence already has a different manifest")
            return self.status(rows[0]), False
        db.execute(
            "INSERT INTO archive_transfer (transfer_id, evidence_id, byte_count, sha256) VALUES (?, ?, ?, ?)",
            (*ids, manifest.byte_count, manifest.sha256),
        )
        return TransferStatus(0, None), True

    def append(self, transfer_id: str, offset: int, data: bytes) -> TransferStatus:
        if type(offset) is not int or not 0 <= offset <= 2**63 - 1:
            raise ValueError("Invalid chunk offset")
        if not isinstance(data, bytes) or not 0 < len(data) <= MAX_CHUNK_BYTES:
            raise ValueError("Invalid chunk size")
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            row = self.find(db, transfer_id)
            next_offset = row["next_offset"]
            if offset != next_offset:
                previous = db.execute(
                    "SELECT data FROM archive_chunk WHERE transfer_id = ? AND start_offset = ?",
                    (transfer_id, offset),
                ).fetchone()
                if previous is not None and previous["data"] == data:
                    return self.status(row)
                raise OffsetMismatch(next_offset)
            end = offset + len(data)
            if end > row["byte_count"]:
                raise ValueError("Chunk runs past the manifest byte count")
            db.execute("INSERT INTO archive_chunk VALUES (?, ?, ?)", (transfer_id, offset, data))
            db.execute("UPDATE archive_transfer SET next_offset = ? WHERE transfer_id = ?",
                       (end, transfer_id))
            return TransferStatus(end, None)

    @staticmethod
    def verify_chunks(db: sqlite3.Connection, manifest: Manifest, output=None) -> None:
        digest = hashlib.sha256()
        length = 0
        with closing(db.execute(
            "SELECT start_offset, data FROM archive_chunk WHERE transfer_id = ? ORDER BY start_offset",
            (manifest.transfer_id,),
        )) as chunks:
            for offset, data in chunks:
                if offset != length:
                    raise VerificationFailed("Stored chunks are not contiguous")
                length += len(data)
                if length > manifest.byte_count:
                    raise VerificationFailed("Stored bytes differ from the archive manifest")
                digest.update(data)
                if output is not None:
                    output.write(data)
        if length != manifest.byte_count or digest.hexdigest() != manifest.sha256:
            raise VerificationFailed("Stored bytes differ from the archive manifest")

    def finish(
        self, transfer_id: str, *, verify_payload: Callable[[Manifest, bytes], None] | None = None,
        max_bytes: int | None = None,
    ) -> Receipt:
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            row = self.find(db, transfer_id)
            previous = self.status(row).receipt
            if previous is not None:
                return previous
            manifest = self.manifest(row)
            if row["next_offset"] != manifest.byte_count:
                raise OffsetMismatch(row["next_offset"])
            if max_bytes is not None and manifest.byte_count > max_bytes:
                raise VerificationFailed("Archive payload exceeds the read limit")
            output = BytesIO() if verify_payload is not None else None
            self.verify_chunks(db, manifest, output)
            if verify_payload is not None:
                verify_payload(manifest, output.getvalue())
            return self._record_receipt(db, manifest)

    @staticmethod
    def _record_receipt(db: sqlite3.Connection, manifest: Manifest) -> Receipt:
        verified_at = datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")
        db.execute(
            "UPDATE archive_transfer SET next_offset = ?, verified_at = ? WHERE transfer_id = ?",
            (manifest.byte_count, verified_at, manifest.transfer_id),
        )
        return Receipt(manifest, verified_at)

    def import_complete(self, manifest: Manifest, source: BinaryIO) -> Receipt:
        """Verify and commit a complete offline copy as one archive transaction."""
        transfer_id = manifest.transfer_id
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            status, _ = self._register(db, manifest)
            if status.receipt is None:
                db.execute("DELETE FROM archive_chunk WHERE transfer_id = ?", (transfer_id,))
            length = 0
            digest = hashlib.sha256()
            while chunk := source.read(min(MAX_CHUNK_BYTES, manifest.byte_count - length + 1)):
                offset = length
                length += len(chunk)
                if length > manifest.byte_count:
                    raise VerificationFailed("Copied bytes exceed the archive manifest")
                digest.update(chunk)
                if status.receipt is None:
                    db.execute("INSERT INTO archive_chunk VALUES (?, ?, ?)", (transfer_id, offset, chunk))
            if length != manifest.byte_count or digest.hexdigest() != manifest.sha256:
                raise VerificationFailed("Copied bytes differ from the archive manifest")
            if status.receipt is not None:
                self.verify_chunks(db, manifest)
                return status.receipt
            return self._record_receipt(db, manifest)

    def reset_unverified(self, transfer_id: str) -> TransferStatus:
        """Discard failed staging bytes while retaining the original manifest."""
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            row = self.find(db, transfer_id)
            if row["verified_at"] is not None:
                raise TransferConflict("A verified transfer cannot be reset")
            db.execute("DELETE FROM archive_chunk WHERE transfer_id = ?", (transfer_id,))
            db.execute("UPDATE archive_transfer SET next_offset = 0 WHERE transfer_id = ?", (transfer_id,))
            return TransferStatus(0, None)

    def _require_receipt(self, db: sqlite3.Connection, transfer_id: str) -> Receipt:
        status = self.status(self.find(db, transfer_id))
        if status.receipt is None:
            raise TransferUnverified("Archive transfer has no verified receipt")
        if status.next_offset != status.receipt.manifest.byte_count:
            raise VerificationFailed("Verified transfer has an incomplete checkpoint")
        return status.receipt

    def verify_receipt(self, transfer_id: str) -> Receipt:
        """Return a receipt only after rechecking the archived bytes."""
        with closing(self.connect()) as db:
            db.execute("BEGIN")
            receipt = self._require_receipt(db, transfer_id)
            self.verify_chunks(db, receipt.manifest)
            return receipt

    def read_verified(self, transfer_id: str, *, max_bytes: int) -> tuple[Receipt, bytes]:
        """Read a bounded payload with its receipt from one verified archive snapshot."""
        with closing(self.connect()) as db:
            db.execute("BEGIN")
            receipt = self._require_receipt(db, transfer_id)
            if receipt.manifest.byte_count > max_bytes:
                raise VerificationFailed("Archive payload exceeds the read limit")
            output = BytesIO()
            self.verify_chunks(db, receipt.manifest, output)
            return receipt, output.getvalue()

    def restore(self, transfer_id: str, destination: Path) -> Receipt:
        """Verify again, then publish to a new local filename without overwriting a file."""
        with closing(self.connect()) as db:
            db.execute("BEGIN")
            receipt = self._require_receipt(db, transfer_id)
            with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".talker-restore-") as work:
                staged = Path(work) / "verified-bytes"
                with staged.open("wb") as output:
                    self.verify_chunks(db, receipt.manifest, output)
                    output.flush()
                    os.fsync(output.fileno())
                os.link(staged, destination)
            return receipt
