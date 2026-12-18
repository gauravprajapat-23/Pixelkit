"""Check source-level completeness of the PixelKit PRD tracker, not device QA."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PHASE = re.compile(r"PK-P\d{2}")
ENGINEERING = re.compile(r"PK-P\d{2}-\d{2}")
TOOL = re.compile(r"PK-T\d{2}")
QA = re.compile(r"QA-\d{2}")


def rows(text, pattern, fields):
    found = {}
    for line in text.splitlines():
        if not line.startswith("| "):
            continue
        columns = tuple(x.strip() for x in line.strip("|").split("|"))
        ident = columns[0]
        if not pattern.fullmatch(ident):
            continue
        if ident in found:
            raise ValueError(f"duplicate row: {ident}")
        if len(columns) != fields or any(not value for value in columns):
            raise ValueError(f"incomplete row: {ident} expected {fields} fields")
        found[ident] = columns[1:]
    return found


class PixelKitTraceability(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.prd = (ROOT / "docs" / "PixelKit_PRD.md").read_text(encoding="utf-8")
        cls.tracker = (ROOT / "DEVELOPMENT_TRACKER.md").read_text(encoding="utf-8")

    def test_every_roadmap_phase_has_acceptance_gate_and_tracked_work(self):
        spec = rows(self.prd, PHASE, 3)
        actual = rows(self.tracker, PHASE, 5)
        expected = {f"PK-P{index:02}" for index in range(13)}
        self.assertEqual(set(spec), expected)
        self.assertEqual(set(actual), expected)
        self.assertEqual({ident.rsplit("-", 1)[0] for ident in rows(self.tracker, ENGINEERING, 5)}, expected)
        for ident, (_, expected_gate) in spec.items():
            with self.subTest(phase=ident):
                self.assertEqual(actual[ident][2], expected_gate)

    def test_all_tool_specs_keep_acceptance_and_expected_phase_dependency(self):
        spec = rows(self.prd, TOOL, 4)
        actual = rows(self.tracker, TOOL, 5)
        expected = {f"PK-T{index:02}" for index in range(1, 57)}
        self.assertEqual(set(spec), expected)
        self.assertEqual(set(actual), expected)
        for ident, (launch_phase, _, expected_acceptance) in spec.items():
            index = int(ident.removeprefix("PK-T"))
            phase = {
                "A": "PK-P03" if index <= 8 else "PK-P04" if index <= 11 else "PK-P05",
                "B": "PK-P08", "C": "PK-P09", "D": "PK-P10", "E": "PK-P11",
            }[launch_phase]
            with self.subTest(tool=ident):
                _, dependencies, acceptance, _ = actual[ident]
                self.assertIn("PK-P02", dependencies)
                self.assertIn(phase, dependencies)
                self.assertEqual(acceptance, expected_acceptance)

    def test_all_device_scenarios_have_separate_tracking(self):
        spec = rows(self.prd, QA, 3)
        actual = rows(self.tracker, QA, 5)
        expected = {f"QA-{index:02}" for index in range(1, 16)}
        self.assertEqual(set(spec), expected)
        self.assertEqual(set(actual), expected)

    def test_malformed_or_duplicate_row_cannot_mask_dropped_evidence(self):
        with self.assertRaisesRegex(ValueError, "duplicate"):
            rows("| PK-P01 | one | two |\n| PK-P01 | one | two |", PHASE, 3)
        with self.assertRaisesRegex(ValueError, "incomplete"):
            rows("| PK-P01 | missing last |", PHASE, 3)
        with self.assertRaisesRegex(ValueError, "incomplete"):
            rows("| PK-P01 | | blank |", PHASE, 3)


if __name__ == "__main__":
    unittest.main()
