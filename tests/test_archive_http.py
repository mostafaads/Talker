from contextlib import closing, contextmanager
from datetime import datetime
import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import patch

from desktop.archive import EvidenceArchive
from desktop.archive_http import install_archive_routes
from desktop.server import create_server


FIXTURE = json.loads(
    (Path(__file__).with_name("fixtures") / "archive_transfer.json").read_text(encoding="utf-8")
)
TOKEN = "synthetic-archive-token-aaaaaaaaaaaaaaaa"
ROOT = "/v1/archive/transfers"
TRANSFER = ROOT + "/" + FIXTURE["manifest"]["transfer_id"]


@contextmanager
def running(work, enabled=True):
    with create_server("127.0.0.1", 0, work / "ledger.sqlite3", TOKEN) as server:
        if enabled:
            install_archive_routes(server, EvidenceArchive(work / "archive.sqlite3"), TOKEN)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield server.server_port
        finally:
            server.shutdown()
            thread.join()


def send(port, request, token=TOKEN):
    headers = {}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    body = None
    if "json" in request:
        headers["Content-Type"] = "application/json"
        body = json.dumps(request["json"])
    elif "synthetic_utf8" in request:
        headers["Content-Type"] = request["content_type"]
        body = request["synthetic_utf8"].encode()
    with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=10)) as client:
        client.request(request["method"], request["path"], body, headers)
        response = client.getresponse()
        contents = response.read()
        if response.getheader("Content-Type") == "application/octet-stream":
            return {"status": response.status, "content_type": "application/octet-stream",
                    "synthetic_utf8": contents.decode()}
        return {"status": response.status, "json": json.loads(contents)}


class ArchiveHTTPTest(unittest.TestCase):
    def test_authenticated_fixture_through_server_restart(self):
        cases = FIXTURE["http_exchanges"]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            with running(work) as port:
                self.assertEqual(send(port, cases["start"]["request"], None)["status"], 401)
                for step in ("start", "first_chunk"):
                    self.assertEqual(send(port, cases[step]["request"]), cases[step]["response"])
                status = send(port, {"method": "GET", "path": TRANSFER + "/restore"})
                self.assertEqual(status, {"status": 409, "json": {"error": "archive_unverified"}})
            with running(work) as port:
                for step in ("status_after_reconnect", "replay_first_chunk", "wrong_offset", "second_chunk"):
                    self.assertEqual(send(port, cases[step]["request"]), cases[step]["response"])
                verified_at = cases["finish"]["response"]["json"]["receipt"]["verified_at"]
                with patch("desktop.archive.datetime", wraps=datetime) as clock:
                    clock.now.return_value = datetime.fromisoformat(verified_at)
                    self.assertEqual(send(port, cases["finish"]["request"]), cases["finish"]["response"])
            with running(work) as port:
                for step in ("finish_replay", "restore"):
                    self.assertEqual(send(port, cases[step]["request"]), cases[step]["response"])

    def test_invalid_and_damaged_bytes_never_produce_receipt(self):
        cases = FIXTURE["http_exchanges"]
        with tempfile.TemporaryDirectory() as temp, running(Path(temp)) as port:
            invalid = {"method": "PATCH", "path": TRANSFER + "?offset=0", "json": {"data": "x"}}
            self.assertEqual(send(port, invalid)["status"], 415)
            self.assertEqual(send(port, cases["start"]["request"])["status"], 201)
            request = dict(cases["first_chunk"]["request"],
                           synthetic_utf8="!" * FIXTURE["manifest"]["byte_count"])
            self.assertEqual(send(port, request)["status"], 200)
            case = cases["finish_hash_mismatch_alternative"]
            self.assertEqual(send(port, case["request"]), case["response"])
            self.assertIsNone(send(port, {"method": "GET", "path": TRANSFER})["json"]["receipt"])

    def test_archive_route_is_disabled_without_configuration(self):
        with tempfile.TemporaryDirectory() as temp, running(Path(temp), enabled=False) as port:
            result = send(port, {"method": "GET", "path": TRANSFER})
            self.assertEqual(result, {"status": 404, "json": {"error": "not_found"}})
