import json
from pathlib import Path
import re
import unittest
from datetime import date, datetime
from uuid import UUID


FIXTURE = json.loads(
    (Path(__file__).with_name("fixtures") / "receipt_candidates.json").read_text(encoding="utf-8")
)
SOURCES = {"camera_photo", "screenshot", "manual_share"}
MONEY = {"total_minor", "tax_minor", "discount_minor", "fees_minor"}


class ReceiptContractTest(unittest.TestCase):
    def test_three_capture_sources_share_one_envelope(self):
        candidates = [case["candidate"] for case in FIXTURE["cases"].values() if case["candidate"]]
        self.assertEqual({candidate["source"] for candidate in candidates}, SOURCES)
        self.assertEqual(len({candidate["evidence_id"] for candidate in candidates}), len(candidates))
        for candidate in candidates:
            with self.subTest(source=candidate["source"]):
                self.assertEqual(set(candidate), {
                    "schema_version", "evidence_id", "sha256", "source",
                    "captured_at", "staged_at", "assessment", "extraction",
                })
                self.assertEqual(candidate["schema_version"], 1)
                identifier = UUID(candidate["evidence_id"])
                self.assertEqual((identifier.version, str(identifier)), (4, candidate["evidence_id"]))
                self.assertRegex(candidate["sha256"], r"^[0-9a-f]{64}$")
                self.assertTrue(candidate["staged_at"].endswith("Z"))
                staged = datetime.fromisoformat(candidate["staged_at"])
                if candidate["captured_at"] is not None:
                    self.assertTrue(candidate["captured_at"].endswith("Z"))
                    self.assertLessEqual(datetime.fromisoformat(candidate["captured_at"]), staged)
                extraction = candidate["extraction"]
                self.assertEqual(set(extraction), MONEY | {
                    "merchant", "receipt_date", "currency", "line_items", "payment_hint",
                })
                if extraction["receipt_date"] is not None:
                    self.assertEqual(date.fromisoformat(extraction["receipt_date"]).isoformat(),
                                     extraction["receipt_date"])
                if extraction["currency"] is not None:
                    self.assertRegex(extraction["currency"], r"^[A-Z]{3}$")
                for key in MONEY:
                    if extraction[key] is not None:
                        self.assertIsNotNone(extraction["currency"])
                        self.assertIs(type(extraction[key]), int)
                        self.assertGreaterEqual(extraction[key], 0)
                confidence = candidate["assessment"]["confidence"]
                self.assertIs(type(confidence), int)
                self.assertIn(confidence, range(101))
                hint = extraction["payment_hint"]
                if hint is not None:
                    self.assertLessEqual(set(hint), {"method", "last_four"})
                    if "last_four" in hint:
                        self.assertIsNotNone(re.fullmatch(r"[0-9]{4}", hint["last_four"]))

    def test_unreadable_fields_and_missing_capture_time_stay_unknown(self):
        blurry = FIXTURE["cases"]["blurry_camera"]
        self.assertTrue(blurry["enters_review"])
        candidate = blurry["candidate"]
        self.assertEqual(candidate["assessment"]["classification"], "needs_review")
        self.assertEqual(candidate["assessment"]["quality_flags"], ["blurred"])
        self.assertTrue(all(value is None for value in candidate["extraction"].values()))
        rotated = FIXTURE["cases"]["rotated_share"]["candidate"]
        self.assertEqual(rotated["assessment"]["quality_flags"], ["rotated"])
        self.assertIsNone(rotated["captured_at"])
        self.assertIsNone(rotated["extraction"]["receipt_date"])
        self.assertEqual((rotated["extraction"]["currency"], rotated["extraction"]["total_minor"]),
                         ("USD", 1250))
        self.assertEqual(FIXTURE["cases"]["camera_receipt"]["candidate"]["extraction"]["tax_minor"], 0)

    def test_ordinary_photo_remains_local_and_silent(self):
        ordinary = FIXTURE["cases"]["ordinary_camera_photo"]
        self.assertIsNone(ordinary["candidate"])
        for action in ("enters_review", "notification", "move_original"):
            self.assertIs(ordinary[action], False)

    def test_byte_replay_and_two_sources_of_one_purchase_are_distinct(self):
        camera = FIXTURE["cases"]["camera_receipt"]["candidate"]
        screenshot = FIXTURE["cases"]["screenshot_same_purchase"]["candidate"]
        self.assertNotEqual(camera["sha256"], screenshot["sha256"])
        self.assertEqual(camera["extraction"]["total_minor"], screenshot["extraction"]["total_minor"])
        self.assertEqual(camera["extraction"]["currency"], screenshot["extraction"]["currency"])
        replay = FIXTURE["exact_image_replay"]
        self.assertEqual((replay["sha256"], replay["existing_evidence_id"]),
                         (camera["sha256"], camera["evidence_id"]))
        self.assertIs(replay["adds_evidence"], False)
        links = FIXTURE["confirmed_links"]
        self.assertEqual(set(links["evidence_ids"]), {camera["evidence_id"], screenshot["evidence_id"]})
        self.assertEqual(UUID(links["transaction_id"]).version, 4)
        self.assertEqual({UUID(d["decision_id"]).version for d in links["decisions"]}, {4})
        self.assertEqual((links["existing_transactions"], links["transactions_after_review"]), (1, 1))
