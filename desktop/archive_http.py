"""Opt-in HTTP transport for the local evidence archive."""
from dataclasses import asdict
import hmac
import json
from pathlib import Path
import re
import shutil
import sqlite3
import tempfile

from .archive import (
    EvidenceArchive, Manifest, MAX_CHUNK_BYTES, OffsetMismatch, TransferConflict,
    TransferNotFound, TransferUnverified, VerificationFailed,
)


ROOT = "/v1/archive/transfers"
ROUTE = re.compile(r"/([0-9a-f-]{36})(?:/(finish|restore))?")


class InvalidRequest(ValueError):
    def __init__(self, status, code):
        self.status = status
        self.code = code


def install_archive_routes(
    server, archive: EvidenceArchive, token: str, *, root: str = ROOT,
    max_bundle_bytes: int | None = None, finish=None, allow_restore: bool = True,
) -> None:
    """Install before starting the server, reusing its existing authenticated transport."""
    original = server.RequestHandlerClass
    expected_auth = f"Bearer {token}".encode("ascii")
    complete = archive.finish if finish is None else finish

    class ArchiveHandler(original):
        def read_archive_body(self, content_type: str, maximum: int) -> bytes:
            if self.headers.get_content_type() != content_type:
                raise InvalidRequest(415, "archive_content_type")
            values = self.headers.get_all("Content-Length", [])
            if len(values) != 1 or not re.fullmatch(r"[0-9]{1,10}", values[0]):
                raise InvalidRequest(400, "archive_invalid_length")
            size = int(values[0])
            if not 0 < size <= maximum:
                raise InvalidRequest(413 if size > maximum else 400, "archive_invalid_length")
            body = self.rfile.read(size)
            if len(body) != size:
                raise InvalidRequest(400, "archive_invalid_length")
            return body

        def archive_restore(self, transfer_id: str) -> None:
            with tempfile.TemporaryDirectory(dir=archive.path.parent, prefix=".talker-http-restore-") as temp:
                verified = Path(temp) / "restore"
                receipt = archive.restore(transfer_id, verified)
                with verified.open("rb") as source:
                    self.send_response(200)
                    self.send_header("Content-Type", "application/octet-stream")
                    self.send_header("Content-Length", str(receipt.manifest.byte_count))
                    self.send_header("Cache-Control", "no-store")
                    self.end_headers()
                    try:
                        shutil.copyfileobj(source, self.wfile, length=MAX_CHUNK_BYTES)
                    except OSError:
                        self.close_connection = True

        def dispatch_archive(self, method: str) -> bool:
            path, separator, query = self.path.partition("?")
            if path != root and not path.startswith(root + "/"):
                return False
            supplied_auth = self.headers.get("Authorization", "").encode("latin-1")
            if not hmac.compare_digest(supplied_auth, expected_auth):
                self.respond(401, {"error": "unauthorized"})
                return True
            try:
                if method == "POST" and path == root and not separator:
                    data = json.loads(self.read_archive_body("application/json", 4096).decode("utf-8"))
                    if not isinstance(data, dict) or data.keys() != {
                        "transfer_id", "evidence_id", "byte_count", "sha256",
                    }:
                        raise InvalidRequest(400, "archive_invalid_manifest")
                    manifest = Manifest(**data)
                    if max_bundle_bytes is not None and manifest.byte_count > max_bundle_bytes:
                        raise InvalidRequest(413, "archive_bundle_too_large")
                    status, created = archive.register(manifest)
                    self.respond(201 if created else 200, asdict(status))
                    return True
                match = ROUTE.fullmatch(path[len(root):])
                if not match:
                    raise InvalidRequest(404, "archive_not_found")
                transfer_id, action = match.groups()
                if method == "GET" and not separator:
                    if action == "restore" and allow_restore:
                        ArchiveHandler.archive_restore(self, transfer_id)
                    elif action is None:
                        self.respond(200, asdict(archive.get_status(transfer_id)))
                    else:
                        raise InvalidRequest(404, "archive_not_found")
                elif method == "POST" and action == "finish" and not separator:
                    receipt = complete(transfer_id)
                    self.respond(200, {"next_offset": receipt.manifest.byte_count, "receipt": asdict(receipt)})
                elif method == "PATCH" and action is None:
                    offset = re.fullmatch(r"offset=(0|[1-9][0-9]{0,18})", query)
                    if offset is None:
                        raise InvalidRequest(400, "archive_invalid_offset")
                    data = self.read_archive_body("application/octet-stream", MAX_CHUNK_BYTES)
                    self.respond(200, asdict(archive.append(transfer_id, int(offset[1]), data)))
                else:
                    raise InvalidRequest(404, "archive_not_found")
            except OffsetMismatch as exc:
                self.respond(409, {"error": "archive_offset_mismatch", "next_offset": exc.next_offset})
            except TransferConflict:
                self.respond(409, {"error": "archive_conflict"})
            except VerificationFailed:
                self.respond(422, {"error": "archive_verification_failed", "receipt": None})
            except TransferUnverified:
                self.respond(409, {"error": "archive_unverified"})
            except TransferNotFound:
                self.respond(404, {"error": "archive_not_found"})
            except InvalidRequest as exc:
                self.respond(exc.status, {"error": exc.code})
            except (ValueError, TimeoutError, RecursionError):
                self.respond(400, {"error": "archive_invalid_request"})
            except (sqlite3.Error, OSError):
                self.respond(503, {"error": "archive_storage_unavailable"})
            return True

        def do_GET(self):
            if not ArchiveHandler.dispatch_archive(self, "GET"):
                super().do_GET()

        def do_POST(self):
            if not ArchiveHandler.dispatch_archive(self, "POST"):
                super().do_POST()

        def do_PATCH(self):
            if not ArchiveHandler.dispatch_archive(self, "PATCH"):
                original_patch = getattr(super(), "do_PATCH", None)
                if original_patch is None:
                    self.respond(404, {"error": "not_found"})
                else:
                    original_patch()

    server.RequestHandlerClass = ArchiveHandler
