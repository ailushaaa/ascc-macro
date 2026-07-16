import csv
import io
import json
import tempfile
import unittest
from pathlib import Path

import analyze_enemy_telemetry as analyzer


def snapshot(level, run_id="run-1", complete=True, boss=False, capture_ms=100):
    row = {
        "event": "enemy_wave_snapshot",
        "run_id": run_id,
        "completed_level": level,
        "result_type": "checkpoint" if boss else "victory",
        "is_boss_level": boss,
        "complete": complete,
        "capture_method": "aggregate" if complete else "aggregate_plus_slot_fallback",
        "capture_ms": capture_ms,
        "parser_error": "" if complete else "center:missing_atk",
    }
    for index, slot in enumerate(("left", "center", "right"), 1):
        slot_complete = complete and (not boss or slot == "center")
        max_hp = 45 * index if boss else 15 * index
        row[f"{slot}_complete"] = slot_complete
        row[f"{slot}_max_hp_text"] = f"{max_hp}B" if slot_complete else ""
        row[f"{slot}_max_hp_mantissa"] = str(max_hp) if slot_complete else ""
        row[f"{slot}_max_hp_suffix"] = "B" if slot_complete else ""
        row[f"{slot}_atk_text"] = f"{index}B" if slot_complete else ""
        row[f"{slot}_atk_mantissa"] = str(index) if slot_complete else ""
        row[f"{slot}_atk_suffix"] = "B" if slot_complete else ""
        row[f"{slot}_raw"] = "raw OCR data" if not slot_complete else ""
    return row


def schema2_snapshot(level=9, confidence="medium", repaired=True):
    row = snapshot(level, complete=confidence in {"high", "medium"})
    row["schema_version"] = 2
    row["result_type"] = "victory"
    row["observed_result_type"] = "checkpoint"
    row["result_type_mismatch"] = True
    for slot in analyzer.snapshot_slots(row):
        row[f"{slot}_confidence"] = confidence
        row[f"{slot}_atk_repaired"] = repaired
        row[f"{slot}_atk_original_text"] = "339B" if repaired else row[f"{slot}_atk_text"]
        row[f"{slot}_atk_repair_reason"] = "missing_decimal" if repaired else ""
        row[f"{slot}_validation_ratio"] = 15.0
    return row


class EnemyTelemetryAnalyzerTests(unittest.TestCase):
    def test_load_valid_unrelated_and_malformed(self):
        warning = io.StringIO()
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "test.jsonl"
            path.write_text(
                json.dumps(snapshot(1)) + "\n"
                + json.dumps({"event": "battle_completed"}) + "\n"
                + "{bad json\n",
                encoding="utf-8",
            )
            rows, stats = analyzer.load_snapshots([path], warning)
        self.assertEqual(len(rows), 1)
        self.assertEqual(stats["unrelated_lines"], 1)
        self.assertEqual(stats["malformed_lines"], 1)
        self.assertIn("warning:", warning.getvalue())

    def test_duplicate_missing_and_capture_statistics(self):
        rows = [snapshot(1, capture_ms=100), snapshot(3, capture_ms=200), snapshot(3, capture_ms=300)]
        analysis = analyzer.analyze_snapshots(rows, file_count=1)
        self.assertEqual(analysis["duplicate_count"], 1)
        self.assertEqual(analysis["runs"]["run-1"]["missing_levels"], [2])
        self.assertEqual(analysis["capture_average"], 200)
        self.assertEqual(analysis["capture_median"], 200)
        self.assertEqual(analysis["capture_p95"], 300)

    def test_csv_normal_three_rows_and_boss_one_row(self):
        rows = [snapshot(4), snapshot(5, boss=True)]
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "out.csv"
            count = analyzer.export_csv(rows, output)
            with output.open(newline="", encoding="utf-8") as handle:
                csv_rows = list(csv.DictReader(handle))
        self.assertEqual(count, 4)
        self.assertEqual(len([row for row in csv_rows if row["completed_level"] == "4"]), 3)
        boss_rows = [row for row in csv_rows if row["completed_level"] == "5"]
        self.assertEqual(len(boss_rows), 1)
        self.assertEqual(boss_rows[0]["slot"], "center")

    def test_show_incomplete_outputs_diagnostics(self):
        row = snapshot(3, complete=False)
        analysis = analyzer.analyze_snapshots([row], file_count=1)
        report = analyzer.format_report([row], analysis, show_incomplete=True, raw_limit=5)
        self.assertIn("Incomplete snapshots:", report)
        self.assertIn("level=3", report)
        self.assertIn("missing=", report)
        self.assertIn("raw O", report)

    def test_level_variation_and_boss_validation(self):
        first = snapshot(5, run_id="a", boss=True)
        second = snapshot(5, run_id="b", boss=True)
        second["center_max_hp_text"] = "180B"
        second["center_atk_text"] = "4B"
        analysis = analyzer.analyze_snapshots([first, second])
        self.assertTrue(analysis["levels"][5]["variation"])
        self.assertEqual(tuple(analysis["levels"][5]["slots"]), ("center",))
        self.assertEqual(analysis["boss_layout_mismatches"], [])

    def test_repaired_medium_exports_metadata(self):
        row = schema2_snapshot(confidence="medium", repaired=True)
        csv_rows = list(analyzer.csv_rows([row]))
        self.assertEqual(len(csv_rows), 3)
        self.assertEqual(csv_rows[0]["confidence"], "medium")
        self.assertTrue(csv_rows[0]["atk_repaired"])
        self.assertEqual(csv_rows[0]["atk_original_text"], "339B")
        self.assertEqual(csv_rows[0]["atk_repair_reason"], "missing_decimal")

    def test_low_confidence_not_valid_coverage(self):
        row = schema2_snapshot(confidence="low", repaired=False)
        for slot in analyzer.snapshot_slots(row):
            row[f"{slot}_complete"] = False
            row[f"{slot}_atk_text"] = "339B"
        analysis = analyzer.analyze_snapshots([row])
        self.assertEqual(analysis["valid_coverage"], {})
        self.assertEqual(analysis["levels"][9]["slots"]["left"]["valid_observations"], 0)
        self.assertEqual(analysis["levels"][9]["slots"]["left"]["atk"], {})

    def test_result_type_mismatch_counted(self):
        analysis = analyzer.analyze_snapshots([schema2_snapshot()])
        self.assertEqual(analysis["result_type_mismatch_count"], 1)

    def test_schema1_legacy_complete_is_valid(self):
        row = snapshot(4)
        analysis = analyzer.analyze_snapshots([row])
        self.assertEqual(analysis["valid_coverage"][4], 1)
        self.assertEqual(analyzer.slot_confidence(row, "left"), "legacy")

        malformed = snapshot(4)
        malformed["left_max_hp_text"] = "50.91B"
        malformed["left_atk_text"] = "339B"
        malformed_analysis = analyzer.analyze_snapshots([malformed])
        self.assertEqual(malformed_analysis["levels"][4]["slots"]["left"]["valid_observations"], 0)
        for bad_atk in ("6", "7", "438B"):
            malformed["left_atk_text"] = bad_atk
            self.assertFalse(analyzer.slot_is_valid(malformed, "left"))

    def test_schema2_confidence_is_read(self):
        row = schema2_snapshot(confidence="high", repaired=False)
        analysis = analyzer.analyze_snapshots([row])
        self.assertEqual(analysis["valid_coverage"][9], 1)
        self.assertEqual(analysis["confidence_counts"]["high"], 3)


if __name__ == "__main__":
    unittest.main()
