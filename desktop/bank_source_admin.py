"""Inspect and decide synthetic enrollment requests on the desktop host."""
import argparse
from contextlib import closing
import json
from pathlib import Path
import sqlite3

from desktop.bank_alert_review import ReviewError, validate_id
from desktop.bank_source_enrollment import describe, owner_decision
from desktop.server import connect


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, required=True, help="The running service's initialized ledger")
    commands = parser.add_subparsers(dest="action", required=True)
    for action in ("show", "activate", "revoke"):
        command = commands.add_parser(action)
        command.add_argument("enrollment_id")
        if action != "show":
            command.add_argument("--decision-id", required=True)
        if action == "activate":
            command.add_argument("--account-id")
    args = parser.parse_args()
    if not args.db.is_file():
        parser.error("Supply the existing ledger database")
    try:
        enrollment_id = validate_id(args.enrollment_id)
        with closing(connect(args.db)) as db, db:
            if args.action == "show":
                db.execute("BEGIN")
                result = describe(db, enrollment_id)
            else:
                decision_id = validate_id(args.decision_id)
                account_id = getattr(args, "account_id", None)
                if account_id is not None:
                    validate_id(account_id)
                db.execute("BEGIN IMMEDIATE")
                result, _ = owner_decision(db, enrollment_id, decision_id, args.action, account_id)
    except ValueError:
        parser.error("Expected lowercase UUIDv4 identifiers")
    except ReviewError as error:
        parser.exit(1, f"{error.code}\n")
    except sqlite3.Error:
        parser.exit(1, "bank_enrollment_storage_unavailable\n")
    print(json.dumps(result))


if __name__ == "__main__":
    main()
