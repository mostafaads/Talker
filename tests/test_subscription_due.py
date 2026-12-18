from dataclasses import replace
from datetime import date
import json
from pathlib import Path
import unittest

from desktop.subscription_due import SubscriptionOccurrence, subscription_due


FIXTURE = json.loads(
    (Path(__file__).with_name("fixtures") / "subscription_due.json").read_text(encoding="utf-8")
)


class SubscriptionDueTest(unittest.TestCase):
    def test_confirmed_occurrences_by_cairo_date_and_frequency(self):
        occurrences = [
            SubscriptionOccurrence(**(row | {"due_on": date.fromisoformat(row["due_on"]) if row["due_on"] else None}))
            for row in FIXTURE["occurrences"]
        ]
        for view in FIXTURE["views"]:
            with self.subTest(view=view):
                selected = subscription_due(
                    occurrences, date.fromisoformat(view["start"]), date.fromisoformat(view["end"]),
                    view["frequencies"],
                )
                self.assertEqual([row.occurrence_id for row in selected], view["expected"])
                self.assertEqual(selected, [
                    next(row for row in occurrences if row.occurrence_id == key) for key in view["expected"]
                ])
        day = date(2026, 12, 31)
        with self.assertRaisesRegex(ValueError, "Conflicting confirmed"):
            subscription_due(occurrences + [replace(occurrences[0], amount_minor=1)], day, day)
        with self.assertRaisesRegex(ValueError, "Invalid subscription date range"):
            subscription_due(occurrences, day, date(2026, 12, 30))
