from dataclasses import asdict
import json
from pathlib import Path
import unittest

from desktop.bank_alerts import parse_alert


FIXTURE = json.loads(
    (Path(__file__).with_name("fixtures") / "synthetic_bank_alerts.json").read_text(encoding="utf-8")
)


class SyntheticBankAlertTest(unittest.TestCase):
    def test_synthetic_provider_examples(self):
        for index, case in enumerate(FIXTURE):
            with self.subTest(index=index, provider=case["provider"]):
                parsed = parse_alert(case["provider"], case["text"])
                self.assertEqual(asdict(parsed) if parsed is not None else None, case["expected"])

    def test_transfer_pair_keeps_two_opposing_legs(self):
        outgoing = parse_alert(FIXTURE[4]["provider"], FIXTURE[4]["text"])
        incoming = parse_alert(FIXTURE[5]["provider"], FIXTURE[5]["text"])
        self.assertEqual(outgoing.reference, incoming.reference)
        self.assertEqual(outgoing.amount_minor, incoming.amount_minor)
        self.assertEqual((outgoing.transfer_direction, incoming.transfer_direction), ("out", "in"))
        self.assertEqual((outgoing.kind, incoming.kind), ("transfer_leg", "transfer_leg"))
