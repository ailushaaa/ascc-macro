#!/usr/bin/env python3
"""Analyze ASCC enemy_wave_snapshot JSONL telemetry without gameplay decisions."""

from __future__ import annotations

import argparse
import csv
import glob
import json
import math
import re
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Iterable, TextIO


BOSS_LEVELS = {5, 10, 25, 50, 100, 150, 200}
SLOTS = ("left", "center", "right")


def expand_paths(patterns: Iterable[str]) -> list[Path]:
    paths: list[Path] = []
    seen: set[Path] = set()
    for pattern in patterns:
        matches = [Path(item) for item in glob.glob(pattern)]
        if not matches and Path(pattern).is_file():
            matches = [Path(pattern)]
        for path in sorted(matches):
            resolved = path.resolve()
            if path.is_file() and resolved not in seen:
                seen.add(resolved)
                paths.append(path)
    return paths


def load_snapshots(paths: Iterable[Path], warning_stream: TextIO | None = None) -> tuple[list[dict], dict]:
    warning_stream = warning_stream or sys.stderr
    snapshots: list[dict] = []
    malformed = 0
    unrelated = 0
    files = list(paths)
    for path in files:
        with path.open("r", encoding="utf-8-sig") as handle:
            for line_number, line in enumerate(handle, 1):
                if not line.strip():
                    continue
                try:
                    event = json.loads(line)
                except (json.JSONDecodeError, TypeError) as exc:
                    malformed += 1
                    print(f"warning: {path}:{line_number}: malformed JSONL: {exc}", file=warning_stream)
                    continue
                if not isinstance(event, dict) or event.get("event") != "enemy_wave_snapshot":
                    unrelated += 1
                    continue
                event = dict(event)
                event["_source_file"] = str(path)
                event["_source_order"] = len(snapshots)
                snapshots.append(event)
    return snapshots, {
        "file_count": len(files),
        "malformed_lines": malformed,
        "unrelated_lines": unrelated,
    }


def percentile_nearest_rank(values: list[float], percentile: float) -> float | None:
    if not values:
        return None
    ordered = sorted(values)
    rank = max(1, math.ceil(percentile * len(ordered)))
    return ordered[rank - 1]


def snapshot_slots(snapshot: dict) -> tuple[str, ...]:
    level = int(snapshot.get("completed_level") or 0)
    if level in BOSS_LEVELS:
        return ("center",)
    return SLOTS


def _stat_text(snapshot: dict, slot: str, stat: str) -> str:
    value = snapshot.get(f"{slot}_{stat}_text", "")
    return str(value).strip()


def slot_confidence(snapshot: dict, slot: str) -> str:
    value = str(snapshot.get(f"{slot}_confidence") or "").strip().lower()
    if value in {"high", "medium", "low", "none"}:
        return value
    if int(snapshot.get("schema_version") or 1) <= 1 and bool(snapshot.get(f"{slot}_complete")):
        return "legacy"
    return "none"


def compact_numeric_value(text: str) -> float | None:
    match = re.fullmatch(r"([0-9]+(?:\.[0-9]+)?)(Qa|K|M|B|T)?", str(text).strip(), re.IGNORECASE)
    if not match:
        return None
    suffix = (match.group(2) or "").lower()
    exponent = {"": 0, "k": 3, "m": 6, "b": 9, "t": 12, "qa": 15}.get(suffix)
    if exponent is None:
        return None
    return float(match.group(1)) * (10**exponent)


def slot_relation_is_valid(snapshot: dict, slot: str) -> bool:
    max_hp = compact_numeric_value(_stat_text(snapshot, slot, "max_hp"))
    atk = compact_numeric_value(_stat_text(snapshot, slot, "atk"))
    if max_hp is None or atk is None or atk <= 0:
        return False
    ratio = max_hp / atk
    level = int(snapshot.get("completed_level") or 0)
    minimum, maximum = (36.0, 54.0) if level in BOSS_LEVELS else (12.0, 18.0)
    return minimum <= ratio <= maximum


def slot_is_valid(snapshot: dict, slot: str) -> bool:
    return (
        bool(snapshot.get(f"{slot}_complete"))
        and slot_confidence(snapshot, slot) in {"high", "medium", "legacy"}
        and slot_relation_is_valid(snapshot, slot)
    )


def analyze_snapshots(snapshots: Iterable[dict], file_count: int | None = None) -> dict:
    rows = list(snapshots)
    run_rows: dict[str, list[dict]] = defaultdict(list)
    for row in rows:
        run_rows[str(row.get("run_id") or "_no_run")].append(row)

    capture_values = [float(row["capture_ms"]) for row in rows if isinstance(row.get("capture_ms"), (int, float))]
    methods = Counter(str(row.get("capture_method") or "unknown") for row in rows)
    complete_count = sum(bool(row.get("complete")) for row in rows)
    coverage = Counter(int(row.get("completed_level") or 0) for row in rows)
    valid_coverage: Counter[int] = Counter()
    confidence_counts: Counter[str] = Counter()
    repaired_count = 0
    repair_reasons: Counter[str] = Counter()
    result_type_mismatch_count = 0
    parser_reasons: Counter[str] = Counter()
    for row in rows:
        expected = snapshot_slots(row)
        if expected and all(slot_is_valid(row, slot) for slot in expected):
            valid_coverage[int(row.get("completed_level") or 0)] += 1
        for slot in expected:
            confidence_counts[slot_confidence(row, slot)] += 1
            if bool(row.get(f"{slot}_atk_repaired")):
                repaired_count += 1
                repair_reasons[str(row.get(f"{slot}_atk_repair_reason") or "unspecified")] += 1
        observed_result = str(row.get("observed_result_type") or "")
        canonical_result = str(row.get("result_type") or "")
        if bool(row.get("result_type_mismatch")) or (
            observed_result and canonical_result and observed_result != canonical_result
        ):
            result_type_mismatch_count += 1
        reason_text = str(row.get("parser_error") or "").strip()
        if reason_text:
            for reason in reason_text.split(";"):
                if reason.strip():
                    parser_reasons[reason.strip()] += 1

    run_summaries: dict[str, dict] = {}
    duplicate_total = 0
    sequence_issues: list[dict] = []
    for run_id, run_events in sorted(run_rows.items()):
        levels = [int(row.get("completed_level") or 0) for row in run_events if int(row.get("completed_level") or 0) > 0]
        counts = Counter(levels)
        duplicates = {level: count for level, count in counts.items() if count > 1}
        duplicate_total += sum(count - 1 for count in duplicates.values())
        unique_levels = sorted(counts)
        missing = []
        if unique_levels:
            missing = [level for level in range(unique_levels[0], unique_levels[-1] + 1) if level not in counts]
        previous = None
        for level in levels:
            if previous is not None:
                if level < previous:
                    sequence_issues.append({"run_id": run_id, "kind": "regression", "from": previous, "to": level})
                elif level > previous + 1:
                    sequence_issues.append({"run_id": run_id, "kind": "gap", "from": previous, "to": level})
            previous = level
        run_summaries[run_id] = {
            "levels": levels,
            "missing_levels": missing,
            "duplicates": duplicates,
        }

    level_details: dict[int, dict] = {}
    for level in sorted(coverage):
        level_rows = [row for row in rows if int(row.get("completed_level") or 0) == level]
        slot_details: dict[str, dict] = {}
        slots = ("center",) if level in BOSS_LEVELS else SLOTS
        for slot in slots:
            valid_rows = [row for row in level_rows if slot_is_valid(row, slot)]
            max_hp = Counter(filter(None, (_stat_text(row, slot, "max_hp") for row in valid_rows)))
            atk = Counter(filter(None, (_stat_text(row, slot, "atk") for row in valid_rows)))
            slot_details[slot] = {
                "max_hp": max_hp,
                "atk": atk,
                "valid_observations": len(valid_rows),
                "variation": len(max_hp) > 1 or len(atk) > 1,
            }
        level_details[level] = {
            "observations": len(level_rows),
            "slots": slot_details,
            "variation": any(item["variation"] for item in slot_details.values()),
        }

    boss_count = sum(int(row.get("completed_level") or 0) in BOSS_LEVELS for row in rows)
    boss_layout_mismatches = []
    for row in rows:
        level = int(row.get("completed_level") or 0)
        declared = bool(row.get("is_boss_level"))
        expected = level in BOSS_LEVELS
        if declared != expected:
            boss_layout_mismatches.append({"run_id": row.get("run_id") or "_no_run", "level": level, "declared": declared})

    return {
        "file_count": file_count if file_count is not None else len({row.get("_source_file") for row in rows}),
        "run_count": len(run_rows),
        "snapshot_count": len(rows),
        "complete_count": complete_count,
        "incomplete_count": len(rows) - complete_count,
        "methods": methods,
        "aggregate_only_count": methods["aggregate"] + methods["aggregate_retry"],
        "fallback_count": sum(count for method, count in methods.items() if "fallback" in method),
        "capture_average": statistics.fmean(capture_values) if capture_values else None,
        "capture_median": statistics.median(capture_values) if capture_values else None,
        "capture_p95": percentile_nearest_rank(capture_values, 0.95),
        "coverage": coverage,
        "valid_coverage": valid_coverage,
        "confidence_counts": confidence_counts,
        "repaired_count": repaired_count,
        "repair_reasons": repair_reasons,
        "result_type_mismatch_count": result_type_mismatch_count,
        "runs": run_summaries,
        "duplicate_count": duplicate_total,
        "sequence_issues": sequence_issues,
        "normal_count": len(rows) - boss_count,
        "boss_count": boss_count,
        "boss_layout_mismatches": boss_layout_mismatches,
        "parser_reasons": parser_reasons,
        "levels": level_details,
    }


def _format_counter(values: Counter) -> str:
    if not values:
        return "-"
    return ", ".join(f"{key}×{count}" for key, count in values.most_common())


def _format_ms(value: float | None) -> str:
    return "n/a" if value is None else f"{value:.1f}"


def format_report(snapshots: Iterable[dict], analysis: dict, show_incomplete: bool = False, raw_limit: int = 160) -> str:
    rows = list(snapshots)
    lines = [
        "Enemy telemetry summary",
        f"files={analysis['file_count']} runs={analysis['run_count']} snapshots={analysis['snapshot_count']}",
        f"complete={analysis['complete_count']} incomplete={analysis['incomplete_count']}",
        f"aggregate_only={analysis['aggregate_only_count']} fallback={analysis['fallback_count']} methods={_format_counter(analysis['methods'])}",
        "capture_ms avg={} median={} p95={}".format(
            _format_ms(analysis["capture_average"]),
            _format_ms(analysis["capture_median"]),
            _format_ms(analysis["capture_p95"]),
        ),
        f"normal={analysis['normal_count']} boss={analysis['boss_count']} duplicates={analysis['duplicate_count']}",
        f"coverage={_format_counter(analysis['coverage'])}",
        f"valid_coverage={_format_counter(analysis['valid_coverage'])}",
        f"slot_confidence={_format_counter(analysis['confidence_counts'])}",
        f"repaired={analysis['repaired_count']} repair_reasons={_format_counter(analysis['repair_reasons'])}",
        f"result_type_mismatches={analysis['result_type_mismatch_count']}",
    ]
    if analysis["parser_reasons"]:
        lines.append(f"parser_failures={_format_counter(analysis['parser_reasons'])}")
    if analysis["boss_layout_mismatches"]:
        lines.append(
            "boss_layout_mismatches="
            + ", ".join(
                f"{item['run_id']}:level{item['level']}:declared={item['declared']}"
                for item in analysis["boss_layout_mismatches"]
            )
        )
    if analysis["sequence_issues"]:
        lines.append(
            "sequence_issues="
            + ", ".join(
                f"{item['run_id']}:{item['kind']}:{item['from']}->{item['to']}"
                for item in analysis["sequence_issues"]
            )
        )

    lines.append("Runs:")
    for run_id, run in analysis["runs"].items():
        lines.append(
            f"  {run_id}: levels={run['levels']} missing={run['missing_levels']} duplicates={run['duplicates']}"
        )

    lines.append("Levels:")
    for level, details in analysis["levels"].items():
        lines.append(f"  level {level}: observations={details['observations']} variation={details['variation']}")
        for slot, slot_details in details["slots"].items():
            lines.append(
                f"    {slot}: valid={slot_details['valid_observations']}; max_hp={_format_counter(slot_details['max_hp'])}; "
                f"atk={_format_counter(slot_details['atk'])}; variation={slot_details['variation']}"
            )

    if show_incomplete:
        lines.append("Incomplete snapshots:")
        for row in rows:
            if bool(row.get("complete")):
                continue
            slots = snapshot_slots(row)
            missing = []
            for slot in slots:
                if not slot_is_valid(row, slot):
                    missing.append(f"{slot}_{slot_confidence(row, slot)}")
                if not _stat_text(row, slot, "max_hp"):
                    missing.append(f"{slot}_max_hp")
                if not _stat_text(row, slot, "atk"):
                    missing.append(f"{slot}_atk")
            raw_parts = []
            for slot in slots:
                raw = str(row.get(f"{slot}_raw") or "").replace("\n", " ")
                if raw:
                    raw_parts.append(f"{slot}={raw[:raw_limit]}")
            if not raw_parts:
                raw_parts.append(str(row.get("aggregate_raw") or "")[:raw_limit])
            lines.append(
                "  level={} run={} missing={} method={} raw={}".format(
                    row.get("completed_level"),
                    row.get("run_id") or "_no_run",
                    ",".join(missing) or row.get("incomplete_fields") or "unknown",
                    row.get("capture_method") or "unknown",
                    " | ".join(raw_parts),
                )
            )
    return "\n".join(lines)


CSV_FIELDS = (
    "source_file",
    "run_id",
    "completed_level",
    "result_type",
    "observed_result_type",
    "result_type_mismatch",
    "is_boss_level",
    "slot",
    "max_hp_text",
    "max_hp_mantissa",
    "max_hp_suffix",
    "atk_text",
    "atk_mantissa",
    "atk_suffix",
    "atk_original_text",
    "atk_repaired",
    "atk_repair_reason",
    "validation_ratio",
    "confidence",
    "complete",
    "capture_method",
    "capture_ms",
)


def csv_rows(snapshots: Iterable[dict]) -> Iterable[dict]:
    for snapshot in snapshots:
        for slot in snapshot_slots(snapshot):
            yield {
                "source_file": snapshot.get("_source_file", ""),
                "run_id": snapshot.get("run_id", ""),
                "completed_level": snapshot.get("completed_level", ""),
                "result_type": snapshot.get("result_type", ""),
                "observed_result_type": snapshot.get("observed_result_type", snapshot.get("result_type", "")),
                "result_type_mismatch": snapshot.get("result_type_mismatch", False),
                "is_boss_level": snapshot.get("is_boss_level", False),
                "slot": slot,
                "max_hp_text": snapshot.get(f"{slot}_max_hp_text", ""),
                "max_hp_mantissa": snapshot.get(f"{slot}_max_hp_mantissa", ""),
                "max_hp_suffix": snapshot.get(f"{slot}_max_hp_suffix", ""),
                "atk_text": snapshot.get(f"{slot}_atk_text", ""),
                "atk_mantissa": snapshot.get(f"{slot}_atk_mantissa", ""),
                "atk_suffix": snapshot.get(f"{slot}_atk_suffix", ""),
                "atk_original_text": snapshot.get(f"{slot}_atk_original_text", snapshot.get(f"{slot}_atk_text", "")),
                "atk_repaired": snapshot.get(f"{slot}_atk_repaired", False),
                "atk_repair_reason": snapshot.get(f"{slot}_atk_repair_reason", ""),
                "validation_ratio": snapshot.get(f"{slot}_validation_ratio", ""),
                "confidence": slot_confidence(snapshot, slot),
                "complete": snapshot.get(f"{slot}_complete", False),
                "capture_method": snapshot.get("capture_method", ""),
                "capture_ms": snapshot.get("capture_ms", ""),
            }


def export_csv(snapshots: Iterable[dict], output_path: Path) -> int:
    rows = list(csv_rows(snapshots))
    with output_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=CSV_FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    return len(rows)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Analyze ASCC enemy_wave_snapshot JSONL events.")
    parser.add_argument("logs", nargs="+", help="JSONL paths or glob patterns")
    parser.add_argument("--csv", dest="csv_output", help="write one CSV row per expected enemy slot")
    parser.add_argument("--show-incomplete", action="store_true", help="print incomplete snapshot diagnostics")
    parser.add_argument("--level", type=int, help="filter completed_level")
    parser.add_argument("--run-id", help="filter run_id")
    parser.add_argument("--raw-limit", type=int, default=160, help="maximum raw OCR characters per incomplete slot")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    paths = expand_paths(args.logs)
    if not paths:
        print("error: no input log files matched", file=sys.stderr)
        return 2
    snapshots, load_stats = load_snapshots(paths)
    if args.level is not None:
        snapshots = [row for row in snapshots if int(row.get("completed_level") or 0) == args.level]
    if args.run_id is not None:
        snapshots = [row for row in snapshots if str(row.get("run_id") or "") == args.run_id]
    analysis = analyze_snapshots(snapshots, file_count=load_stats["file_count"])
    print(format_report(snapshots, analysis, args.show_incomplete, max(0, args.raw_limit)))
    if args.csv_output:
        count = export_csv(snapshots, Path(args.csv_output))
        print(f"csv_rows={count} output={args.csv_output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
