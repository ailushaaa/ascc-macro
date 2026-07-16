import importlib.util
import json
import os
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).with_name("analyze_logs.py")
SPEC = importlib.util.spec_from_file_location("analyze_logs", MODULE_PATH)
analyzer = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(analyzer)


class AnalyzeLogsRewardTests(unittest.TestCase):
    def setUp(self):
        self.temp_jsonl = Path(__file__).with_name(f".test-analyze-logs-{os.getpid()}.jsonl")
        self.temp_csv = Path(__file__).with_name(f".test-rewards-{os.getpid()}.csv")

    def tearDown(self):
        self.temp_jsonl.unlink(missing_ok=True)
        self.temp_csv.unlink(missing_ok=True)

    def write_events(self, events):
        self.temp_jsonl.write_text(
            "".join(json.dumps(event, ensure_ascii=False) + "\n" for event in events),
            encoding="utf-8",
        )

    def build(self, events):
        runs, rows = self.build_all(events)
        return runs, rows[0][0], rows[5]

    def build_all(self, events):
        self.write_events(events)
        runs, _, errors = analyzer.parse_runs(self.temp_jsonl)
        self.assertEqual(errors, [])
        rows = analyzer.build_rows(runs)
        return runs, rows

    @staticmethod
    def run_start(run_id="run-1"):
        return {
            "event": "run_start",
            "run_id": run_id,
            "ts": "2026-07-17 00:00:00",
            "elapsed_ms": 0,
            "target_level": 9,
        }

    @staticmethod
    def run_end(run_id="run-1", claim_source="", reason="claimed_repeat_off", claim_verified="auto"):
        event = {
            "event": "run_end",
            "run_id": run_id,
            "elapsed_ms": 60000,
            "duration_ms": 60000,
            "reason": reason,
        }
        if claim_source:
            event["claim_source"] = claim_source
        if claim_verified == "auto":
            if reason == "claimed_repeat_off":
                event["claim_verified"] = 1
        elif claim_verified is not None:
            event["claim_verified"] = claim_verified
        return event

    def test_reward_parser_preserves_cash_tokens_and_items(self):
        reward = analyzer.parse_reward("$2.5qd 12x Grade Tokens 3x Item Luck Potion")
        self.assertEqual(reward["cash_qd"], 2.5)
        self.assertEqual(reward["grade_tokens"], 12)
        self.assertEqual(reward["items"]["Item Luck Potion"], 3)
        self.assertFalse(reward["ocr_suspect"])

    def test_unrecognized_reward_keeps_raw_and_is_suspect(self):
        raw = "unreadable reward glyphs ???"
        reward = analyzer.parse_reward(raw)
        self.assertEqual(reward["raw"], raw)
        self.assertTrue(reward["ocr_suspect"])
        self.assertIsNone(reward["cash_qd"])

    def test_new_and_legacy_snapshots_remain_compatible(self):
        events = [
            {
                "event": "run_start",
                "run_id": "run-1",
                "ts": "2026-07-17 00:00:00",
                "elapsed_ms": 0,
                "target_level": 9,
                "preset_id": "team2",
                "preset_name": "Stable",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 1000,
                "level": 5,
                "phase": "stable_level",
                "reward_raw": "$1qd 5x Grade Tokens",
                "action_raw": "NEXT BATTLE",
                "team_raw": "HP 10B",
                "enemy_raw": "ATK 2B",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 2000,
                "level": 7,
                "phase": "checkpoint",
                "snapshot_kind": "reward_only",
                "reward_raw": "$2qd 8x Grade Tokens 1x Cash Profit Potion",
                "action_raw": "CHECKPOINT",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 2500,
                "level": 7,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "snapshot_kind": "reward_only",
                "reward_raw": "unreadable final reward",
                "action_raw": "DEFEATED CLAIM",
            },
            {
                "event": "run_end",
                "run_id": "run-1",
                "elapsed_ms": 3000,
                "duration_ms": 3000,
                "reason": "claimed_repeat_off",
                "claim_verified": 1,
            },
        ]
        self.write_events(events)
        runs, _, errors = analyzer.parse_runs(self.temp_jsonl)
        self.assertEqual(errors, [])
        self.assertEqual(runs["run-1"]["preset_id"], "team2")
        self.assertEqual(runs["run-1"]["preset_name"], "Stable")
        self.assertEqual(len(runs["run-1"]["snapshot_events"]), 3)
        self.assertEqual(runs["run-1"]["snapshot_events"][0]["snapshot_kind"], "legacy_full")

        rows = analyzer.build_rows(runs)
        run_rows, milestone_rows, _, _, _, reward_rows, _, _ = rows
        self.assertEqual(run_rows[0]["preset_id"], "team2")
        self.assertEqual(run_rows[0]["cash_qd_actual"], 2.0)
        self.assertEqual(run_rows[0]["cash_qd"], 2.0)
        self.assertEqual(run_rows[0]["claim_status"], "claim_success")
        self.assertEqual(run_rows[0]["reward_actual_basis"], "banked")
        self.assertEqual({row["level"] for row in milestone_rows}, {5, 7})
        self.assertEqual(len(reward_rows), 3)
        checkpoint = next(row for row in reward_rows if row["phase"] == "checkpoint")
        defeat = next(row for row in reward_rows if row["phase"] == "defeat_before_claim")
        legacy = next(row for row in reward_rows if row["phase"] == "stable_level")
        preferred_level_seven = runs["run-1"]["snapshots"][7]
        self.assertEqual(checkpoint["reward_state"], "banked")
        self.assertEqual(preferred_level_seven["reward"]["grade_tokens"], 8)
        self.assertFalse(preferred_level_seven["reward"]["ocr_suspect"])
        self.assertEqual(defeat["reward_state"], "at_risk")
        self.assertEqual(defeat["reward_raw"], "unreadable final reward")
        self.assertEqual(defeat["ocr_suspect"], 1)
        self.assertEqual(legacy["snapshot_kind"], "legacy_full")

        analyzer.write_csv(self.temp_csv, reward_rows)
        self.assertTrue(self.temp_csv.exists())
        self.assertIn("reward_state", self.temp_csv.read_text(encoding="utf-8-sig").splitlines()[0])

    def test_defeat_uses_banked_actual_and_preserves_same_level_at_risk(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 7,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 7,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "$16qd 16x Grade Tokens",
            },
            {"event": "battle_defeated", "run_id": "run-1", "elapsed_ms": 21000},
            self.run_end(claim_source="defeated"),
        ]
        runs, run_row, reward_rows = self.build(events)
        self.assertEqual(run_row["cash_qd_actual"], 10.0)
        self.assertEqual(run_row["claim_status"], "claim_success")
        self.assertEqual(run_row["claim_verified"], 1)
        self.assertEqual(run_row["grade_tokens_actual"], 10)
        self.assertEqual(run_row["cash_qd_banked"], 10.0)
        self.assertEqual(run_row["grade_tokens_banked"], 10)
        self.assertEqual(run_row["cash_qd_at_risk"], 16.0)
        self.assertEqual(run_row["grade_tokens_at_risk"], 16)
        self.assertEqual(run_row["cash_qd_potential"], 16.0)
        self.assertEqual(run_row["cash_qd_lost"], 6.0)
        self.assertEqual(run_row["grade_tokens_lost"], 6)
        self.assertEqual(run_row["cash_qd"], 10.0)
        self.assertEqual(run_row["cash_qd_per_min"], 10.0)
        self.assertEqual(runs["run-1"]["snapshots"][7]["reward_state"], "banked")
        self.assertEqual(len(reward_rows), 2)
        self.assertEqual([row["phase"] for row in reward_rows], ["checkpoint", "defeat_before_claim"])
        self.assertEqual([row["sequence"] for row in reward_rows], [0, 1])
        self.assertEqual([row["elapsed_ms"] for row in reward_rows], [10000, 20000])

    def test_defeat_without_clean_banked_reward_keeps_actual_unknown(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 7,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "$16qd 16x Grade Tokens",
            },
            {"event": "battle_defeated", "run_id": "run-1", "elapsed_ms": 21000},
            self.run_end(claim_source="defeated"),
        ]
        _, run_row, _ = self.build(events)
        self.assertEqual(run_row["reward_actual_basis"], "unknown")
        self.assertEqual(run_row["cash_qd_actual"], "")
        self.assertEqual(run_row["cash_qd"], "")
        self.assertEqual(run_row["cash_qd_per_min"], "")
        self.assertEqual(run_row["cash_qd_at_risk"], 16.0)

    def test_successful_target_claim_promotes_clean_claimable_snapshot(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 7,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens 1x Item Luck Potion",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 9,
                "phase": "target_completed",
                "claim_source": "target_completed",
                "reward_raw": "$16qd 16x Grade Tokens 2x Item Luck Potion",
            },
            self.run_end(claim_source="target_completed"),
        ]
        _, rows = self.build_all(events)
        run_row = rows[0][0]
        self.assertEqual(run_row["reward_actual_basis"], "claimed_at_risk")
        self.assertEqual(run_row["cash_qd_actual"], 16.0)
        self.assertEqual(run_row["cash_qd_banked"], 10.0)
        self.assertEqual(run_row["cash_qd_at_risk"], 16.0)
        self.assertEqual(run_row["cash_qd_per_min"], 16.0)
        self.assertEqual(run_row["cash_qd_lost"], "")
        self.assertEqual(json.loads(run_row["items_actual_json"])["Item Luck Potion"], 2)
        potion_delta = next(row for row in rows[4] if row["item"] == "Item Luck Potion")
        self.assertEqual(potion_delta["amount_delta"], 2)

    def test_suspect_at_risk_does_not_replace_clean_banked_actual(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 7,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 7,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "unreadable final reward",
            },
            self.run_end(claim_source="defeated"),
        ]
        _, run_row, reward_rows = self.build(events)
        self.assertEqual(run_row["cash_qd_actual"], 10.0)
        self.assertEqual(run_row["cash_qd_at_risk"], "")
        self.assertEqual(run_row["cash_qd_lost"], "")
        self.assertEqual(reward_rows[1]["ocr_suspect"], 1)
        self.assertEqual(reward_rows[1]["reward_raw"], "unreadable final reward")

    def test_legacy_snapshot_without_reward_state_remains_actual(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 5,
                "phase": "stable_level",
                "reward_raw": "$4qd 7x Grade Tokens",
            },
            self.run_end(),
        ]
        _, run_row, reward_rows = self.build(events)
        self.assertEqual(run_row["reward_actual_basis"], "legacy")
        self.assertEqual(run_row["cash_qd_actual"], 4.0)
        self.assertEqual(run_row["grade_tokens_actual"], 7)
        self.assertEqual(reward_rows[0]["reward_state"], "unknown")

    def test_defeat_claim_timeout_keeps_banked_but_actual_unknown(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 5000,
                "level": 50,
                "phase": "checkpoint",
                "reward_raw": "$5qd 5x Grade Tokens",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens",
            },
            {"event": "battle_defeated", "run_id": "run-1", "elapsed_ms": 20000},
            self.run_end(claim_source="defeated", reason="abandoned_defeat_claim_timeout"),
        ]
        _, rows = self.build_all(events)
        run_row = rows[0][0]
        self.assertEqual(run_row["claim_status"], "claim_failed")
        self.assertEqual(run_row["cash_qd_banked"], 10.0)
        self.assertEqual(run_row["cash_qd_claimable"], 10.0)
        self.assertEqual(run_row["cash_qd_actual"], "")
        self.assertEqual(run_row["grade_tokens_actual"], "")
        self.assertEqual(run_row["cash_qd_per_min"], "")
        summary = analyzer.aggregate_target(rows[0], rows[2], 1)
        recommendations = analyzer.recommendations(summary, 1)
        self.assertEqual(recommendations["best_cash"], [])
        self.assertEqual(recommendations["best_grade_tokens"], [])

    def test_defeat_without_explicit_claim_result_keeps_actual_unknown(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens",
            },
            {"event": "battle_defeated", "run_id": "run-1", "elapsed_ms": 20000},
        ]
        _, run_row, _ = self.build(events)
        self.assertEqual(run_row["claim_status"], "claim_unknown")
        self.assertEqual(run_row["cash_qd_banked"], 10.0)
        self.assertEqual(run_row["cash_qd_actual"], "")
        self.assertEqual(run_row["cash_qd"], "")

    def test_defeat_items_use_banked_actual_and_at_risk_excess_is_lost(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens 1x Item Luck Potion",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 100,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "$16qd 16x Grade Tokens 2x Item Luck Potion",
            },
            self.run_end(claim_source="defeated"),
        ]
        _, rows = self.build_all(events)
        run_row = rows[0][0]
        self.assertEqual(json.loads(run_row["items_banked_json"])["Item Luck Potion"], 1)
        self.assertEqual(json.loads(run_row["items_at_risk_json"])["Item Luck Potion"], 2)
        self.assertEqual(json.loads(run_row["items_actual_json"])["Item Luck Potion"], 1)
        self.assertEqual(json.loads(run_row["items_lost_json"])["Item Luck Potion"], 1)
        potion_deltas = [row for row in rows[4] if row["item"] == "Item Luck Potion"]
        self.assertEqual(len(potion_deltas), 1)
        self.assertEqual(potion_deltas[0]["amount_delta"], 1)
        potion_summary = next(row for row in analyzer.aggregate_items(rows[4]) if row["item"] == "Item Luck Potion")
        self.assertEqual(potion_summary["avg_delta"], 1.0)

    def test_defeat_claim_timeout_keeps_item_context_without_earned_loot(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens 1x Item Luck Potion",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 100,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "$16qd 16x Grade Tokens 2x Item Luck Potion",
            },
            self.run_end(claim_source="defeated", reason="abandoned_defeat_claim_timeout"),
        ]
        _, rows = self.build_all(events)
        run_row = rows[0][0]
        self.assertEqual(run_row["claim_status"], "claim_failed")
        self.assertEqual(run_row["items_actual_json"], "")
        self.assertEqual(json.loads(run_row["items_banked_json"])["Item Luck Potion"], 1)
        self.assertEqual(json.loads(run_row["items_at_risk_json"])["Item Luck Potion"], 2)
        self.assertFalse(any(row["item"] == "Item Luck Potion" for row in rows[4]))
        self.assertEqual([row["reward_raw"] for row in rows[5]], [
            "$10qd 10x Grade Tokens 1x Item Luck Potion",
            "$16qd 16x Grade Tokens 2x Item Luck Potion",
        ])

    def test_at_risk_item_regression_does_not_create_negative_loss(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens 2x Item Luck Potion",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 100,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "$16qd 16x Grade Tokens 1x Item Luck Potion",
            },
            self.run_end(claim_source="defeated"),
        ]
        _, rows = self.build_all(events)
        run_row = rows[0][0]
        self.assertNotIn("Item Luck Potion", json.loads(run_row["items_lost_json"]))
        at_risk_row = next(row for row in rows[5] if row["reward_state"] == "at_risk")
        self.assertEqual(at_risk_row["items_regression"], 1)

    def test_successful_risk_cashout_promotes_cash_tokens_and_items(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens 1x Item Luck Potion",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 90,
                "phase": "pre_claim",
                "claim_source": "risk_cashout",
                "reward_raw": "$14qd 14x Grade Tokens 3x Item Luck Potion",
            },
            self.run_end(claim_source="risk_cashout", reason="claimed_repeat_on"),
        ]
        _, run_row, _ = self.build(events)
        self.assertEqual(run_row["claim_status"], "claim_success")
        self.assertEqual(run_row["claim_verified"], "")
        self.assertEqual(run_row["cash_qd_actual"], 14.0)
        self.assertEqual(run_row["grade_tokens_actual"], 14)
        self.assertEqual(json.loads(run_row["items_actual_json"])["Item Luck Potion"], 3)

    def test_legacy_without_reliable_claim_end_is_not_actual(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 5,
                "phase": "stable_level",
                "reward_raw": "$4qd 7x Grade Tokens 1x Item Luck Potion",
            },
            self.run_end(reason="legacy_finished"),
        ]
        _, run_row, _ = self.build(events)
        self.assertEqual(run_row["claim_status"], "claim_unknown")
        self.assertEqual(run_row["cash_qd_claimable"], 4.0)
        self.assertEqual(run_row["cash_qd_actual"], "")
        self.assertEqual(run_row["items_actual_json"], "")

    def test_old_repeat_off_without_claim_verified_is_unknown(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens 1x Item Luck Potion",
            },
            {"event": "battle_defeated", "run_id": "run-1", "elapsed_ms": 20000},
            self.run_end(claim_source="defeated", claim_verified=None),
        ]
        _, run_row, _ = self.build(events)
        self.assertEqual(run_row["claim_status"], "claim_unknown")
        self.assertEqual(run_row["claim_verified"], "")
        self.assertEqual(run_row["cash_qd_banked"], 10.0)
        self.assertEqual(run_row["cash_qd_claimable"], 10.0)
        self.assertEqual(run_row["cash_qd_actual"], "")
        self.assertEqual(run_row["items_actual_json"], "")

    def test_partial_banked_snapshot_updates_tokens_without_erasing_cash(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 100,
                "phase": "checkpoint",
                "reward_raw": "20x Grade Tokens",
            },
            self.run_end(claim_source="defeated"),
        ]
        _, run_row, reward_rows = self.build(events)
        self.assertEqual(run_row["cash_qd_actual"], 10.0)
        self.assertEqual(run_row["grade_tokens_actual"], 20)
        self.assertEqual(reward_rows[1]["cash_qd_recognized"], 0)
        self.assertEqual(reward_rows[1]["cash_qd_reliable"], 0)
        self.assertEqual(reward_rows[1]["grade_tokens_reliable"], 1)
        self.assertEqual(reward_rows[1]["ocr_suspect"], 1)

    def test_banked_metric_regression_is_suspect_and_not_selected(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 100,
                "phase": "checkpoint",
                "reward_raw": "$1qd 1x Grade Tokens",
            },
            self.run_end(claim_source="defeated"),
        ]
        _, run_row, reward_rows = self.build(events)
        self.assertEqual(run_row["cash_qd_actual"], 10.0)
        self.assertEqual(run_row["grade_tokens_actual"], 10)
        self.assertEqual(reward_rows[1]["ocr_suspect"], 1)
        self.assertEqual(reward_rows[1]["cash_qd_regression"], 1)
        self.assertEqual(reward_rows[1]["grade_tokens_regression"], 1)
        self.assertEqual(reward_rows[1]["cash_qd_reliable"], 0)
        self.assertEqual(reward_rows[1]["grade_tokens_reliable"], 0)

    def test_at_risk_regression_does_not_reduce_potential(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 100,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "$16qd 16x Grade Tokens",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 101,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "$2qd 2x Grade Tokens",
            },
            self.run_end(claim_source="defeated"),
        ]
        _, run_row, reward_rows = self.build(events)
        self.assertEqual(run_row["cash_qd_at_risk"], 16.0)
        self.assertEqual(run_row["grade_tokens_at_risk"], 16)
        self.assertEqual(run_row["cash_qd_potential"], 16.0)
        self.assertEqual(run_row["grade_tokens_potential"], 16)
        self.assertEqual(reward_rows[1]["cash_qd_regression"], 1)

    def test_at_risk_below_banked_does_not_emit_negative_lost(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 100,
                "phase": "defeat_before_claim",
                "claim_source": "defeated",
                "reward_raw": "$2qd 2x Grade Tokens",
            },
            self.run_end(claim_source="defeated"),
        ]
        _, run_row, reward_rows = self.build(events)
        self.assertEqual(run_row["cash_qd_actual"], 10.0)
        self.assertEqual(run_row["cash_qd_at_risk"], "")
        self.assertEqual(run_row["cash_qd_lost"], "")
        self.assertEqual(run_row["grade_tokens_lost"], "")
        self.assertEqual(reward_rows[1]["ocr_suspect"], 1)

    def test_unreadable_banked_snapshot_does_not_replace_reliable_metrics(self):
        events = [
            self.run_start(),
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 10000,
                "level": 75,
                "phase": "checkpoint",
                "reward_raw": "$10qd 10x Grade Tokens",
            },
            {
                "event": "training_snapshot",
                "run_id": "run-1",
                "elapsed_ms": 20000,
                "level": 100,
                "phase": "checkpoint",
                "reward_raw": "unreadable reward glyphs ???",
            },
            self.run_end(claim_source="defeated"),
        ]
        _, run_row, reward_rows = self.build(events)
        self.assertEqual(run_row["cash_qd_actual"], 10.0)
        self.assertEqual(run_row["grade_tokens_actual"], 10)
        self.assertEqual(reward_rows[1]["ocr_suspect"], 1)
        self.assertEqual(reward_rows[1]["cash_qd_reliable"], 0)
        self.assertEqual(reward_rows[1]["grade_tokens_reliable"], 0)
        self.assertEqual(reward_rows[1]["reward_raw"], "unreadable reward glyphs ???")


if __name__ == "__main__":
    unittest.main()
