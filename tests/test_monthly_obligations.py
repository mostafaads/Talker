from datetime import date
import unittest

from desktop.monthly_obligations import InstalmentDue, monthly_obligations
from desktop.subscription_due import SubscriptionDueCorrection, SubscriptionOccurrence


class MonthlyObligationsTest(unittest.TestCase):
    def test_due_month_segments_keep_unknowns_currencies_and_replays_separate(self):
        def sub(key, frequency, day, amount, currency="EGP", confirmed=True):
            return SubscriptionOccurrence(key, key, frequency, day, confirmed, amount, currency)

        december = date(2026, 12, 31)
        january = date(2027, 1, 1)
        march = date(2027, 3, 1)
        instalment = InstalmentDue("dec-installment", december, True, 40000, "EGP")
        instalments = [
            instalment, instalment, InstalmentDue("jan-installment", january, True, 12000, "EGP"),
            InstalmentDue("missing", None, True, 90000, "EGP"),
            InstalmentDue("unconfirmed", january, False, 90000, "EGP"),
            InstalmentDue("unknown-currency", january, True),
        ]
        monthly = sub("monthly", "monthly", january, 5000)
        subscriptions = [
            monthly, monthly, sub("weekly", "weekly", december, None),
            sub("zero", "weekly", december, 0, "USD"),
            sub("annual", "yearly", january, 60000), sub("biennial", "multi_year", march, 150000),
            sub("hint", "monthly", march, 50000, confirmed=False),
        ]
        correction = SubscriptionDueCorrection("monthly", 1, december, True)

        def totals(known, unknown=0):
            return {"known_minor": known, "unknown_count": unknown, "total_minor": None if unknown else known}

        result = monthly_obligations(instalments, subscriptions, december, march,
                                     corrections=[correction, correction])
        self.assertEqual(result, [
            {"month": "2026-12", "currencies": {
                "EGP": totals(45000, 1) | {"segments": {
                    "installments": totals(40000), "monthly": totals(5000), "weekly": totals(0, 1),
                }},
                "USD": totals(0) | {"segments": {"weekly": totals(0)}},
            }, "unknown_currency_counts": {}},
            {"month": "2027-01", "currencies": {
                "EGP": totals(72000) | {"segments": {
                    "installments": totals(12000), "yearly": totals(60000),
                }},
            }, "unknown_currency_counts": {"installments": 1}},
            {"month": "2027-02", "currencies": {}, "unknown_currency_counts": {}},
            {"month": "2027-03", "currencies": {
                "EGP": totals(150000) | {"segments": {"multi_year": totals(150000)}},
            }, "unknown_currency_counts": {}},
        ])
