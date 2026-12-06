"""Verify a real combined desktop database upgrade with synthetic bank data."""
import argparse
from contextlib import closing, contextmanager
from io import BytesIO
import json
import os
from pathlib import Path
from queue import Queue
import secrets
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
from uuid import uuid4
from zipfile import ZipFile

from desktop.recovery_snapshot import create_snapshot, restore_snapshot, verify_snapshot
from tools.smoke_desktop import fixture, https_request, require, run as combined_smoke


ROOT = Path(__file__).resolve().parents[1]
DAY_QUERY = "/v1/ledger/export?format=json&start=2026-11-30&end=2026-11-30"
FLAGS = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def server_command(work: Path, cert: Path, key: Path, *, enroll: bool = False) -> list[str]:
    command = [
        sys.executable, "-m", "desktop.server", "--host", "127.0.0.1", "--port", "0",
        "--tls-cert", str(cert), "--tls-key", str(key),
        "--db", str(work / "ledger.sqlite3"), "--receipt-db", str(work / "receipts.sqlite3"),
        "--archive-db", str(work / "archive.sqlite3"),
    ]
    if enroll:
        command.append("--enable-bank-enrollment")
    return command


@contextmanager
def running(code: Path, work: Path, cert: Path, key: Path, env: dict, *, enroll: bool = False):
    command = server_command(work, cert, key, enroll=enroll)
    with subprocess.Popen(command, cwd=code, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, creationflags=FLAGS) as server:
        try:
            startup = Queue(maxsize=1)
            Thread(target=lambda: startup.put(server.stdout.readline().strip()), daemon=True).start()
            ready = startup.get(timeout=20)
            require(ready.startswith("Talker listening on 127.0.0.1:"), "combined CLI startup")
            yield int(ready.rsplit(":", 1)[1])
        finally:
            if server.poll() is None:
                server.terminate()
                try:
                    server.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait(timeout=5)


def database_version(path: Path) -> int:
    with closing(sqlite3.connect(path)) as db:
        require(db.execute("PRAGMA foreign_key_check").fetchall() == [], "database foreign keys")
        return db.execute("PRAGMA user_version").fetchone()[0]


def owner(work: Path, env: dict, action: str, enrollment_id: str, decision_id: str) -> dict:
    result = subprocess.run(
        [sys.executable, "-m", "desktop.bank_source_admin", "--db", str(work / "ledger.sqlite3"),
         action, enrollment_id, "--decision-id", decision_id],
        cwd=ROOT, env=env, capture_output=True, text=True, timeout=15, creationflags=FLAGS,
    )
    require(result.returncode == 0, f"owner {action}")
    return json.loads(result.stdout)


def confirm_income(request) -> None:
    cashflow = fixture("cashflow_contract.json")
    income = next(case["request"] for case in cashflow["event_cases"] if case["name"] == "salary_offline_replay")
    source_id = income["income_source_id"]
    request("PUT", f"/v1/income-sources/{source_id}", 201, body={"label": income["label"]})
    saved = request("POST", "/v1/events", 201, body=income)
    require(request("POST", "/v1/events", 200, body=income) == saved, "confirmed income replay")
    rows = request("GET", "/v2/transactions", 200)["records"]
    matching = [row for row in rows if row["transaction_id"] == saved["transaction_id"]]
    require(len(matching) == 1, "one confirmed income row")
    row = matching[0]
    require((row["kind"], row["status"], row["amount_minor"], row["currency"], row["income_source_id"])
            == ("income", "confirmed", income["amount_minor"], income["currency"], source_id),
            "confirmed income and source fields")


def exercise_bank(work: Path, cert: Path, key: Path, ca_cert: Path, env: dict, old: dict) -> None:
    token = env["TALKER_TOKEN"]
    enrollment_data = fixture("bank_source_enrollment.json")
    alert_data = fixture("bank_alert_review.json")["exchanges"]["submit"]["request"]
    enroll_id = str(uuid4())
    enroll_path = f"/v1/bank-source-enrollments/{enroll_id}"
    alert = {"schema_version": alert_data["schema_version"], "amount_minor": old["amount_minor"],
             "merchant": old["label"], "occurred_on": old["cairo_date"], "currency": old["currency"],
             "kind": "purchase", "transfer_direction": None, **enrollment_data["request"]}
    with running(ROOT, work, cert, key, env, enroll=True) as port:
        request = https_request(port, ca_cert, token)
        submitted = request("PUT", enroll_path, 201, body=enrollment_data["request"])
        require(submitted == {"enrollment_id": enroll_id, "status": "pending"}, "pending enrollment")
        pending = request("GET", enroll_path, 200)
        require(pending["binding"] is None and pending["status"] == "pending", "no binding before owner approval")
        activation_id = str(uuid4())
        active = owner(work, env, "activate", enroll_id, activation_id)
        require(active == owner(work, env, "activate", enroll_id, activation_id), "owner approval replay")
        binding = active["binding"]
        require(binding == request("GET", enroll_path, 200)["binding"], "opaque active binding discovery")

        purchase_id, refund_id = str(uuid4()), str(uuid4())
        purchase_path = f"/v1/bank-alerts/{purchase_id}"
        refund_path = f"/v1/bank-alerts/{refund_id}"
        request("PUT", purchase_path, 201, body={**alert, **binding})
        link = {"action": "link_existing", "evidence_id": purchase_id,
                "transaction_id": old["transaction_id"]}
        request("PUT", "/v1/bank-alert-decisions/" + str(uuid4()), 201, body=link)
        request("PUT", refund_path, 201, body={**alert, **binding, "kind": "refund", "amount_minor": 5000})
        before = request("GET", "/v2/transactions", 200)
        require(all(row["kind"] != "refund" for row in before["records"]), "pending refund stays out of ledger")
        decision = fixture("bank_reconciliation.json")["exchanges"]["refund"]["request"]
        review = {**decision, "original_transaction_id": old["transaction_id"],
                  "evidence_id": refund_id, "occurred_at": "2026-11-30T10:00:00Z"}
        decision_path = "/v1/bank-reconciliation/" + str(uuid4())
        saved = request("PUT", decision_path, 201, body=review)
        require(saved == request("PUT", decision_path, 200, body=review), "duplicate-safe reconciliation")
        page = request("GET", f"/v2/transactions?after={before['next_cursor']}", 200)
        require([row["transaction_id"] for row in page["records"]] == [saved["transaction_id"]], "one ledger change")
        revoked = owner(work, env, "revoke", enroll_id, str(uuid4()))
        require(revoked["status"] == "revoked", "local owner revocation")
        request("PUT", purchase_path, 403, body={**alert, **binding})

    with running(ROOT, work, cert, key, env, enroll=True) as port:
        request = https_request(port, ca_cert, token)
        require(request("GET", enroll_path, 200)["status"] == "revoked", "persistent revocation")
        request("PUT", purchase_path, 403, body={**alert, **binding})
        request("PUT", decision_path, 403, body=review)
        report = request("GET", DAY_QUERY, 200)["records"]
        by_id = {record["transaction_id"]: record for record in report}
        require(len(by_id) == len(report), "one export row per transaction")
        original = by_id[old["transaction_id"]]
        require(original["amount_minor"] == old["amount_minor"], "original expense amount retained")
        require(set(original["evidence_ids"]) == {*old["evidence_ids"], purchase_id}, "previous and bank evidence retained")
        refund = by_id[saved["transaction_id"]]
        require(refund["evidence_ids"] == [refund_id] and refund["spending_minor"] == -5_000, "refund evidence and offset")
    print("Verified approval, one reconciled refund, restart-safe revocation and preserved export evidence.")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default="8424c27", help="Combined desktop commit at schema 5")
    parser.add_argument("--cert", type=Path, required=True)
    parser.add_argument("--key", type=Path, required=True)
    parser.add_argument("--ca-cert", type=Path, required=True)
    args = parser.parse_args()
    cert, key, ca_cert = (path.resolve(strict=True) for path in (args.cert, args.key, args.ca_cert))
    token = secrets.token_hex(32)
    env = {**os.environ, "TALKER_TOKEN": token, "PYTHONUNBUFFERED": "1"}
    with TemporaryDirectory(prefix="talker-bank-upgrade-") as name:
        base = Path(name)
        baseline, original, snapshot, upgraded, restored = (
            base / part for part in ("baseline", "original", "snapshot", "upgraded", "restored")
        )
        for directory in (baseline, original):
            directory.mkdir()
        revision = subprocess.check_output(
            ["git", "rev-parse", "--verify", "--end-of-options", args.baseline + "^{commit}"], cwd=ROOT, text=True,
        ).strip()
        archive = subprocess.check_output(["git", "archive", "--format=zip", revision, "desktop"], cwd=ROOT)
        with ZipFile(BytesIO(archive)) as files:
            files.extractall(baseline)
        with running(baseline, original, cert, key, env) as port:
            combined_smoke(port, ca_cert, token)
            request = https_request(port, ca_cert, token)
            old_export = request("GET", DAY_QUERY, 200)
            old_page = request("GET", "/v2/transactions", 200)
            old_legacy = request("GET", "/v1/transactions", 200)
            with closing(sqlite3.connect(original / "archive.sqlite3")) as db:
                transfer_id = db.execute("SELECT transfer_id FROM archive_transfer WHERE verified_at IS NOT NULL").fetchone()[0]
            restore_route = f"/v1/archive/transfers/{transfer_id}/restore"
            old_archive = request("GET", restore_route, 200)
            require(database_version(original / "ledger.sqlite3") == 5, "prior schema is version 5")
        create_snapshot(original / "ledger.sqlite3", original / "receipts.sqlite3",
                        original / "archive.sqlite3", snapshot)
        verify_snapshot(snapshot)
        restore_snapshot(snapshot, upgraded)
        with running(ROOT, upgraded, cert, key, env) as port:
            request = https_request(port, ca_cert, token)
            require(database_version(upgraded / "ledger.sqlite3") == 11, "upgraded schema is version 11")
            require(request("GET", DAY_QUERY, 200) == old_export, "prior export preserved after migration")
            require(request("GET", restore_route, 200) == old_archive, "prior archive bytes preserved")
            require(request("GET", "/v1/transactions", 200) == old_legacy, "prior expense feed preserved")
            require(request("GET", f"/v2/transactions?after={old_page['next_cursor']}", 200)["records"] == [],
                    "prior checkpoint remains valid")
            request("GET", "/v1/bank-source-enrollments/" + str(uuid4()), 404)
            request("GET", "/v1/bank-alerts/" + str(uuid4()), 404)
            upgraded_archive_route, upgraded_archive_bytes = combined_smoke(port, ca_cert, token)
            confirm_income(request)
            upgraded_page = request("GET", "/v2/transactions", 200)
            upgraded_export = request("GET", DAY_QUERY, 200)
            upgraded_sources = request("GET", "/v1/income-sources", 200)
        print("Verified schema 5 to 11, preserved export and checkpoint, and combined HTTPS with enrollment off.")

        upgraded_snapshot, recovered = base / "upgraded-snapshot", base / "recovered"
        create_snapshot(upgraded / "ledger.sqlite3", upgraded / "receipts.sqlite3",
                        upgraded / "archive.sqlite3", upgraded_snapshot)
        verify_snapshot(upgraded_snapshot)
        restore_snapshot(upgraded_snapshot, recovered)
        with running(ROOT, recovered, cert, key, env) as port:
            request = https_request(port, ca_cert, token)
            require(database_version(recovered / "ledger.sqlite3") == 11, "recovered schema 11")
            require(request("GET", "/v2/transactions", 200) == upgraded_page, "recovered confirmed cash flow")
            require(request("GET", "/v1/income-sources", 200) == upgraded_sources, "recovered income source")
            require(request("GET", DAY_QUERY, 200) == upgraded_export, "recovered linked evidence export")
            require(request("GET", upgraded_archive_route, 200) == upgraded_archive_bytes,
                    "recovered post-upgrade archive bytes")
            require(request("GET", restore_route, 200) == old_archive, "recovered pre-upgrade archive bytes")
        print("Verified fresh restore of the upgraded income, linked export, and original and new archive bytes.")
        exercise_bank(upgraded, cert, key, ca_cert, env, old_export["records"][0])

        rejected = subprocess.run(
            server_command(upgraded, cert, key), cwd=baseline, env=env,
            capture_output=True, text=True, timeout=20, creationflags=FLAGS,
        )
        require(rejected.returncode != 0 and "Database schema is newer than this Talker server" in rejected.stderr,
                "old executable refuses the upgraded database")
        require(database_version(upgraded / "ledger.sqlite3") == 11, "failed downgrade leaves schema intact")

        restore_snapshot(snapshot, restored)
        with running(baseline, restored, cert, key, env) as port:
            request = https_request(port, ca_cert, token)
            require(database_version(restored / "ledger.sqlite3") == 5, "restored schema 5")
            require(request("GET", "/v1/transactions", 200) == old_legacy, "restored expense feed")
            require(request("GET", "/v2/transactions", 200) == old_page, "restored cash-flow feed and checkpoint")
            require(request("GET", DAY_QUERY, 200) == old_export, "restored expense and evidence export")
            require(request("GET", restore_route, 200) == old_archive, "restored original archive bytes")
        print("Verified rollback by restoring all three schema-5-era databases to a separate directory.")


if __name__ == "__main__":
    main()
