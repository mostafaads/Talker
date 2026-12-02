"""Exercise the combined backend on a fresh synthetic loopback HTTPS service."""
import argparse
from contextlib import closing
from hashlib import sha256
import http.client
import json
import os
from pathlib import Path
import ssl
from uuid import uuid4


FIXTURES = Path(__file__).resolve().parents[1] / "tests" / "fixtures"


def fixture(name: str) -> dict:
    return json.loads((FIXTURES / name).read_text(encoding="utf-8"))


def require(condition: bool, step: str) -> None:
    if not condition:
        raise RuntimeError(f"Smoke check failed: {step}")


def https_request(port: int, ca_cert: Path, token: str):
    tls = ssl.create_default_context(cafile=str(ca_cert))
    tls.minimum_version = ssl.TLSVersion.TLSv1_2

    def request(method, path, expected, *, body=None, media=None):
        headers = {"Authorization": f"Bearer {token}"}
        if body is not None:
            if media is None:
                body, media = json.dumps(body).encode("utf-8"), "application/json"
            headers["Content-Type"] = media
        with closing(http.client.HTTPSConnection("127.0.0.1", port, context=tls, timeout=10)) as client:
            client.request(method, path, body=body, headers=headers)
            response = client.getresponse()
            data = response.read()
            require(response.status == expected, f"{method} {path.split('?')[0]} returned HTTP {response.status}")
            return json.loads(data) if response.getheader("Content-Type") == "application/json" else data

    return request


def run(port: int, ca_cert: Path, token: str) -> tuple[str, bytes]:
    request = https_request(port, ca_cert, token)
    require(request("GET", "/health", 200) == {"status": "ok"}, "health")
    cash = fixture("manual_cash.json")
    cash.update(event_id=str(uuid4()), occurred_at="2026-11-29T22:15:00Z", merchant="Synthetic HTTPS smoke")
    acknowledgement = request("POST", "/v1/events", 201, body=cash)
    require(acknowledgement == request("POST", "/v1/events", 200, body=cash), "event replay")
    transaction_id = acknowledgement["transaction_id"]
    decision_id = str(uuid4())
    request("PUT", f"/v1/category-decisions/{decision_id}", 201, body={
        "action": "correct", "transaction_id": transaction_id, "expected_revision": None, "category_id": "groceries",
    })
    request("GET", "/v2/transactions?limit=1", 200)
    request("GET", "/v1/assets", 200)
    print("Verified ledger insert, exact replay, category correction, cash-flow and asset routes.")

    evidence_id, transfer_id = str(uuid4()), str(uuid4())
    chunks = [part.encode("utf-8") for part in fixture("archive_transfer.json")["chunks"]]
    chunks[1] += evidence_id.encode("ascii")
    evidence_bytes = b"".join(chunks)
    digest = sha256(evidence_bytes).hexdigest()
    steps = fixture("receipt_http.json")["steps"]
    candidate = next(
        step["request"]["body"]["candidate"] for step in steps
        if step.get("request", {}).get("path") == "/v1/receipt-candidates"
        and step.get("response", {}).get("status") == 201
    )
    candidate.update(evidence_id=evidence_id, sha256=digest)
    require(request("POST", "/v1/receipt-candidates", 201, body={"approved": True, "candidate": candidate})
            == {"evidence_id": evidence_id}, "receipt approval")
    link = {"action": "link_existing", "decision_id": str(uuid4()), "evidence_id": evidence_id,
            "transaction_id": transaction_id, "decided_at": "2026-12-01T00:00:00Z"}
    require(request("POST", "/v1/receipt-decisions", 201, body=link)["transaction_id"] == transaction_id,
            "receipt link")
    print("Verified receipt approval and its canonical link.")

    manifest = {"transfer_id": transfer_id, "evidence_id": evidence_id,
                "byte_count": len(evidence_bytes), "sha256": digest}
    base = "/v1/archive/transfers"
    transfer = f"{base}/{transfer_id}"
    binary = "application/octet-stream"
    request("POST", base, 201, body=manifest)
    first = request("PATCH", transfer + "?offset=0", 200, body=chunks[0], media=binary)
    checkpoint = request("GET", transfer, 200)
    require(first == checkpoint == {"next_offset": len(chunks[0]), "receipt": None}, "resumed offset")
    request("PATCH", f"{transfer}?offset={checkpoint['next_offset']}", 200, body=chunks[1], media=binary)
    receipt = request("POST", transfer + "/finish", 200)["receipt"]
    require(receipt["manifest"] == manifest, "verified archive manifest")
    require(request("GET", transfer + "/restore", 200) == evidence_bytes, "byte-identical restore")
    print("Verified resumed upload across connections and byte-identical restore.")

    results = request("GET", "/v1/ledger/export?format=json&start=2026-11-30&end=2026-11-30", 200)
    matching = [row for row in results["records"] if row["transaction_id"] == transaction_id]
    require(len(matching) == 1, "one canonical export row")
    row = matching[0]
    require((row["cairo_date"], row["category_id"], row["amount_minor"], row["currency"], row["evidence_ids"])
            == ("2026-11-30", "groceries", cash["amount_minor"], "EGP", [evidence_id]), "export fields")
    results = request("GET", "/v1/ledger/export?format=json&start=2026-11-29&end=2026-11-29", 200)
    require(all(row["transaction_id"] != transaction_id for row in results["records"]), "Cairo range exclusion")
    print("Verified filtered export and stable linked evidence over HTTPS.")
    return transfer + "/restore", evidence_bytes


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765, help="Synthetic service on 127.0.0.1")
    parser.add_argument("--ca-cert", type=Path, required=True)
    args = parser.parse_args()
    token = os.environ.get("TALKER_TOKEN", "")
    if not token.isascii() or len(token) < 32 or any(not 33 <= ord(char) <= 126 for char in token):
        parser.error("Set TALKER_TOKEN to the disposable service token")
    run(args.port, args.ca_cert, token)


if __name__ == "__main__":
    main()
