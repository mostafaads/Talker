from contextlib import contextmanager
from hashlib import sha256
import http.client
from io import BytesIO
import json
import os
from pathlib import Path
from queue import Queue
import shutil
import socket
import ssl
import subprocess
import sys
from threading import Thread
import unittest
from uuid import uuid4

from desktop.archive import EvidenceArchive, Manifest
from desktop.ledger_archive_restore import recover_bundle
from test_ledger_archive import LedgerArchiveFixture


WIRE = json.loads((Path(__file__).with_name("fixtures") / "ledger_archive_wireless.json").read_text(encoding="utf-8"))
TOKEN = "synthetic-ledger-upload-token-12345678"
PHOTO_ROOT = "/v1/archive/transfers"


class LedgerArchiveWirelessTest(LedgerArchiveFixture, unittest.TestCase):
    tls_context = None

    @contextmanager
    def running(self, wireless=True):
        command = [
            sys.executable, "-m", "desktop.server", "--host", "127.0.0.1", "--port", "0",
            "--db", str(self.ledger), "--receipt-db", str(self.receipts),
            "--archive-db", str(self.root / "photo.sqlite3"),
        ]
        if wireless:
            command += ["--ledger-archive-db", str(self.archive)]
        if self.tls_context is not None:
            command += ["--tls-cert", os.environ["TALKER_TEST_TLS_CERT"], "--tls-key", os.environ["TALKER_TEST_TLS_KEY"]]
        env = {**os.environ, "TALKER_TOKEN": TOKEN}
        with subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) as server:
            try:
                startup = Queue(maxsize=1)
                Thread(target=lambda: startup.put(server.stdout.readline().strip()), daemon=True).start()
                ready = startup.get(timeout=15)
                self.assertTrue(ready.startswith("Talker listening on 127.0.0.1:"), ready)
                yield int(ready.rsplit(":", 1)[1])
            finally:
                if server.poll() is None:
                    server.terminate()
                    server.wait(timeout=10)

    def connection(self, port):
        if self.tls_context is not None:
            return http.client.HTTPSConnection("127.0.0.1", port, timeout=10, context=self.tls_context)
        return http.client.HTTPConnection("127.0.0.1", port, timeout=10)

    def send(self, port, method, route, body=None, authenticated=True, *, token=TOKEN):
        headers = {"Authorization": "Bearer " + token} if authenticated else {}
        if isinstance(body, dict):
            headers["Content-Type"] = "application/json"
            body = json.dumps(body).encode()
        elif body is not None:
            headers["Content-Type"] = "application/octet-stream"
        client = self.connection(port)
        try:
            client.request(method, route, body, headers)
            result = client.getresponse()
            data = result.read()
            if result.getheader("Content-Type") == "application/json":
                data = json.loads(data)
            return result.status, data
        finally:
            client.close()

    def interrupted_write(self, port, route, total, partial):
        client = self.connection(port)
        try:
            client.putrequest("PATCH", route)
            client.putheader("Authorization", "Bearer " + TOKEN)
            client.putheader("Content-Type", "application/octet-stream")
            client.putheader("Content-Length", str(total))
            client.endheaders(partial)
            if self.tls_context is not None:
                # Closing the TLS connection simulates a client that never sends the rest of the chunk.
                return None
            client.sock.shutdown(socket.SHUT_WR)
            result = client.getresponse()
            return result.status, json.loads(result.read())
        finally:
            client.close()

    def test_partial_request_restart_retry_and_durable_receipt(self):
        self.rehearse_wireless_upload()

    def rehearse_wireless_upload(self, *, select_candidates=False):
        root = WIRE["root"]
        photo_store = self.root / "photo.sqlite3"
        transfer = f"{root}/{self.manifest['transfer_id']}"
        checkpoint = WIRE["checkpoint"]
        first, second = self.payload[:checkpoint], self.payload[checkpoint:]
        with self.running() as port:
            if select_candidates:
                status, body = self.send(port, "POST", "/v1/ledger-archive/candidates", {
                    "transaction_ids": [record["transaction_id"] for record in self.bundle["records"][::-1]],
                })
                self.assertEqual(status, 200)
                self.assertEqual(body["records"], self.bundle["records"])
                selected_bytes = self.stage({**self.bundle, "records": body["records"]})
                self.assertEqual(selected_bytes, first + second)
            self.assertEqual(self.send(port, "POST", root, self.manifest, False)[0], 401)
            self.assertEqual(self.send(port, "POST", root, self.manifest), (201, WIRE["registered"]))
            self.assertEqual(self.send(port, "PATCH", transfer + "?offset=0", first),
                             (200, WIRE["first_chunk_committed"]))
            interrupted = self.interrupted_write(port, transfer + f"?offset={checkpoint}", len(second), second[:20])
            if self.tls_context is None:
                self.assertEqual(interrupted, (400, {"error": "archive_invalid_length"}))
        with self.running() as port:
            self.assertEqual(self.send(port, "GET", transfer), (200, WIRE["first_chunk_committed"]))
            status = self.read_status(photo_store)
            self.assertEqual(status["ledger"], {"available": True, "transfers": [{
                "transfer_id": self.manifest["transfer_id"], "bytes_received": checkpoint,
                "bytes_total": len(self.payload), "state": "incomplete", "verified_at": None,
            }]})
            self.assertEqual(status["receipt"], {"available": True, "transfers": []})
            self.assertEqual(self.send(port, "POST", root, self.manifest), (200, WIRE["first_chunk_committed"]))
            self.assertEqual(self.send(port, "POST", transfer + "/finish"), (409, WIRE["offset_conflict"]))
            self.assertEqual(self.send(port, "PATCH", transfer + "?offset=0", first),
                             (200, WIRE["first_chunk_committed"]))
            self.assertEqual(self.send(port, "PATCH", transfer + "?offset=0", b"?" * len(first)),
                             (409, WIRE["offset_conflict"]))
            self.assertEqual(self.send(port, "PATCH", transfer + f"?offset={checkpoint}", second),
                             (200, {"next_offset": len(self.payload), "receipt": None}))
            code, completed = self.send(port, "POST", transfer + "/finish")
            self.assertEqual(code, 200)
            self.assertEqual(completed["receipt"]["manifest"], WIRE["verified"]["receipt"]["manifest"])
            self.assertEqual(completed["next_offset"], WIRE["verified"]["next_offset"])
        with self.running() as port:
            self.assertEqual(self.send(port, "POST", transfer + "/finish"), (200, completed))
            self.assertEqual(self.send(port, "GET", transfer), (200, completed))
            self.assertEqual(self.send(port, "GET", transfer + "/restore")[0], 404)
            status = self.read_status(photo_store)
            self.assertEqual(status["ledger"]["transfers"][0]["state"], "verified")
            self.assertEqual(status["ledger"]["transfers"][0]["verified_at"], completed["receipt"]["verified_at"])
        evidence = b"synthetic payload"
        manifest = Manifest(str(uuid4()), self.first["evidence_ids"][0], len(evidence), sha256(evidence).hexdigest())
        EvidenceArchive(photo_store).import_complete(manifest, BytesIO(evidence))
        destination = self.root / "restored"
        self.assertEqual(recover_bundle(self.manifest["transfer_id"], self.ledger, self.receipts,
                                        self.archive, destination, evidence_archive_db=photo_store), 1)
        self.assertEqual((destination / "ledger-bundle.json").read_bytes(), self.payload)
        self.assertEqual((destination / "evidence" / (manifest.evidence_id + ".bin")).read_bytes(), evidence)
        return destination

    @unittest.skipUnless(os.name == "nt" and shutil.which("pwsh"), "Windows PowerShell 7.2 required")
    def test_windows_archive_rehearsal(self):
        wireless_copy = self.rehearse_wireless_upload(select_candidates=True)
        cable_archive = self.root / "photo.sqlite3"
        copied_folder = self.root / "copied-over-cable"
        shutil.copytree(self.folder, copied_folder)
        canonical = ["--ledger-db", str(self.ledger), "--receipt-db", str(self.receipts),
                     "--archive-db", str(cable_archive)]
        import_command = [sys.executable, "-m", "desktop.ledger_archive", "--folder", str(copied_folder), *canonical]
        copied_payload = copied_folder / "ledger-bundle.json"
        original = copied_payload.read_bytes()
        copied_payload.write_bytes(original + b" ")
        rejected = subprocess.run(import_command, capture_output=True, text=True, timeout=20)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertEqual(rejected.stdout, "")
        existing = self.read_status(cable_archive)["receipt"]["transfers"]
        self.assertEqual([row["state"] for row in existing], ["verified"])
        self.assertNotEqual(existing[0]["transfer_id"], self.manifest["transfer_id"])

        copied_payload.write_bytes(original)
        imported = json.loads(subprocess.check_output(import_command, text=True, timeout=20))
        self.assertEqual(imported["receipt"]["manifest"], self.manifest)
        self.assertEqual(json.loads(subprocess.check_output(import_command, text=True, timeout=20)), imported)
        signing_smoke = Path(__file__).with_name("smoke_usb_ledger_acknowledgement_windows.ps1")
        signed = subprocess.run(
            ["pwsh", "-NoProfile", "-File", str(signing_smoke), "-LedgerDb", str(self.ledger),
             "-ReceiptDb", str(self.receipts), "-ArchiveDb", str(cable_archive)],
            capture_output=True, text=True, timeout=30,
        )
        self.assertEqual(signed.returncode, 0, signed.stdout + signed.stderr)

        cable_copy = self.root / "cable-restored"
        restored = subprocess.check_output(
            [sys.executable, "-m", "desktop.ledger_archive_restore", *canonical,
             "--transfer-id", self.manifest["transfer_id"], "--destination", str(cable_copy)],
            text=True, timeout=20,
        )
        self.assertEqual(json.loads(restored), {"restored": True, "evidence_count": 1})
        self.assertEqual((cable_copy / "ledger-bundle.json").read_bytes(), original)
        self.assertEqual(copied_payload.read_bytes(), original)
        self.assertEqual(json.loads((cable_copy / "index.json").read_bytes())["ledger_receipt"], imported["receipt"])
        for recovered in (cable_copy / "evidence").iterdir():
            self.assertEqual(recovered.read_bytes(), (wireless_copy / "evidence" / recovered.name).read_bytes())

    def read_status(self, receipt_archive):
        command = [
            sys.executable, "-m", "desktop.archive_status", "--receipt-archive-db", str(receipt_archive),
            "--ledger-archive-db", str(self.archive),
        ]
        return json.loads(subprocess.check_output(command, text=True, timeout=20))

    @unittest.skipUnless(os.name == "nt" and os.environ.get("TALKER_TEST_TLS_CERT")
                         and os.environ.get("TALKER_TEST_TLS_KEY"), "Run the Windows disposable-certificate smoke")
    def test_windows_archive_tls(self):
        self.tls_context = ssl.create_default_context(cafile=os.environ["TALKER_TEST_TLS_CERT"])
        self.tls_context.minimum_version = ssl.TLSVersion.TLSv1_2
        self.rehearse_wireless_upload(select_candidates=True)

        route = f"{WIRE['root']}/{self.manifest['transfer_id']}"
        with self.running() as port:
            self.assertEqual(self.send(port, "GET", route, token="synthetic-wrong-token"),
                             (401, {"error": "unauthorized"}))
            self.assertEqual(self.send(port, "POST", route + "/finish", token="synthetic-wrong-token"),
                             (401, {"error": "unauthorized"}))
            for context, hostname in (
                (self.tls_context, "wrong-name.invalid"),
                (ssl.create_default_context(), "127.0.0.1"),
            ):
                with self.subTest(hostname=hostname), socket.create_connection(("127.0.0.1", port), timeout=10) as stream:
                    with self.assertRaises(ssl.SSLCertVerificationError):
                        context.wrap_socket(stream, server_hostname=hostname)

    def test_invalid_hash_and_changed_canonical_bundle_do_not_get_receipts(self):
        root = WIRE["root"]
        with self.running() as port:
            transfer = f"{root}/{self.manifest['transfer_id']}"
            self.assertEqual(self.send(port, "POST", root, self.manifest)[0], 201)
            wrong = self.payload[:-1] + b" "
            self.assertEqual(self.send(port, "PATCH", transfer + "?offset=0", wrong)[0], 200)
            self.assertEqual(self.send(port, "POST", transfer + "/finish"), (422, WIRE["verification_failure"]))
            self.first["amount_minor"] += 1
            self.manifest.update(transfer_id="e69d6329-87c0-4759-8057-c0f0e7a4665e",
                                 evidence_id="bfeddb67-f093-48eb-ad51-dbfcd70a2456")
            self.bundle["bundle_id"] = self.manifest["evidence_id"]
            changed = self.stage(self.bundle)
            transfer = f"{root}/{self.manifest['transfer_id']}"
            self.assertEqual(self.send(port, "POST", root, self.manifest)[0], 201)
            self.assertEqual(self.send(port, "PATCH", transfer + "?offset=0", changed)[0], 200)
            self.assertEqual(self.send(port, "POST", transfer + "/finish"), (422, WIRE["verification_failure"]))
            self.assertEqual(self.send(port, "GET", transfer), (200, {"next_offset": len(changed), "receipt": None}))

    def test_photo_route_is_independent_and_wireless_is_opt_in(self):
        root = WIRE["root"]
        photo = f"{PHOTO_ROOT}/{self.manifest['transfer_id']}"
        ledger = f"{root}/{self.manifest['transfer_id']}"
        with self.running(wireless=False) as port:
            self.assertEqual(self.send(port, "POST", root, self.manifest)[0], 404)
        with self.running() as port:
            self.assertEqual(self.send(port, "POST", root, dict(self.manifest, byte_count=4 * 1024 * 1024 + 1)),
                             (413, {"error": "archive_bundle_too_large"}))
            self.assertEqual(self.send(port, "POST", PHOTO_ROOT, self.manifest)[0], 201)
            self.assertEqual(self.send(port, "PATCH", photo + "?offset=0", self.payload)[0], 200)
            self.assertEqual(self.send(port, "POST", photo + "/finish")[0], 200)
            self.assertEqual(self.send(port, "GET", photo + "/restore"), (200, self.payload))
            self.assertEqual(self.send(port, "GET", ledger)[0], 404)
            self.assertEqual(self.send(port, "POST", root, self.manifest), (201, WIRE["registered"]))
