from dataclasses import replace
from datetime import date
import json
from pathlib import Path
import unittest

from desktop.subscription_due import SubscriptionDueCorrection, SubscriptionOccurrence, subscription_due


FIXTURE = json.loads(
    (Path(__file__).with_name("fixtures") / "subscription_date_corrections.json").read_text(encoding="utf-8")
)


def with_cairo_date(row):
    due_on = row["due_on"]
    return row | {"due_on": date.fromisoformat(due_on) if due_on is not None else None}


class SubscriptionDateCorrectionTest(unittest.TestCase):
    def test_latest_confirmed_correction_replaces_prior_date_in_the_existing_filter(self):
        occurrences = [SubscriptionOccurrence(**with_cairo_date(row)) for row in FIXTURE["occurrences"]]
        corrections = [SubscriptionDueCorrection(**with_cairo_date(row)) for row in FIXTURE["corrections"]]
        december_end = date(2026, 12, 31)
        self.assertEqual(subscription_due(occurrences, december_end, december_end), [occurrences[0]])

        for view in FIXTURE["windows"]:
            with self.subTest(view=view):
                start, end = date.fromisoformat(view["start"]), date.fromisoformat(view["end"])
                selected = subscription_due(occurrences, start, end, view["frequencies"], corrections=corrections)
                self.assertEqual([row.occurrence_id for row in selected], view["ids"])
                self.assertEqual(selected, subscription_due(
                    occurrences, start, end, view["frequencies"], corrections=reversed(corrections),
                ))
        january_start = date(2027, 1, 1)
        self.assertEqual(subscription_due(occurrences, january_start, january_start, corrections=corrections),
                         [replace(occurrences[0], due_on=january_start)])
        with self.assertRaisesRegex(ValueError, "Conflicting confirmed subscription date correction"):
            subscription_due(occurrences, january_start, january_start,
                             corrections=[corrections[0], replace(corrections[0], due_on=december_end)])
