from dataclasses import replace
import json
from pathlib import Path
import unittest

from desktop.instalment_due_settlement import VerifiedDueAllocation, settled_due_ids


FIXTURE = json.loads(
    (Path(__file__).with_name("fixtures") / "instalment_due_reminders.json").read_text(encoding="utf-8")
)


class InstalmentDueSettlementTest(unittest.TestCase):
    def test_shared_deliveries_only_settle_the_exact_due(self):
        dues = {
            row["due_instance_id"]: (row["currency"], row["amount_due_minor"])
            for row in FIXTURE["due_instances"]
        }
        history = []
        for step in FIXTURE["deliveries"]:
            with self.subTest(step=step["name"]):
                for row in step["observations"]:
                    link = row["approved_allocation"]
                    if link is not None:
                        history.append(VerifiedDueAllocation(
                            row["payment_id"], row["status"], link["due_instance_id"],
                            row["currency"], row["debit_minor"], link["applied_minor"],
                        ))
                self.assertEqual(settled_due_ids(dues, history), set(step["expected_settled_due_ids"]))

    def test_incomplete_mismatched_and_conflicting_proof(self):
        full = VerifiedDueAllocation("synthetic-payment", "confirmed", "due-a", "EGP", 40000, 40000)
        dues = {"due-a": ("EGP", 40000), "due-b": ("EGP", 40000)}
        self.assertEqual(settled_due_ids(dues, [full, full]), {"due-a"})
        for change in (
            {"applied_minor": None}, {"applied_minor": 41000}, {"currency": "USD"},
            {"payment_status": "pending"}, {"payment_status": "declined"},
            {"payment_status": "ambiguous"},
        ):
            with self.subTest(change=change):
                self.assertEqual(settled_due_ids(dues, [replace(full, **change)]), set())
        self.assertEqual(settled_due_ids({"due-a": ("EGP", None)}, [full]), set())
        extra = replace(full, payment_id="synthetic-extra", applied_minor=1000)
        self.assertEqual(settled_due_ids(dues, [full, extra]), set())
        with self.assertRaisesRegex(ValueError, "Conflicting allocation"):
            settled_due_ids(dues, [full, replace(full, due_instance_id="due-b")])
