#!/usr/bin/env python3
import argparse
import csv
import json
import re
from collections import Counter, defaultdict
from pathlib import Path


MILESTONES = [5, 10, 25, 50, 100, 150, 200]
BANDS = list(zip(MILESTONES, MILESTONES[1:]))
UNITS = {
    "": 1.0,
    "k": 1e3,
    "m": 1e6,
    "b": 1e9,
    "t": 1e12,
    "qd": 1e15,
    "qn": 1e18,
    "sx": 1e21,
}
TOKEN_X = r"(?:x|X|\u00d7|\u0445|\u0425)"
CYR_ATK = "\u0410\u0422\u041a"


def safe_float(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def clean_text(value):
    text = str(value or "")
    text = text.replace(",", ".")
    text = text.replace("\u2022", "")
    text = text.replace("\u0410", "A")
    text = text.replace("\u0430", "a")
    text = text.replace("\u041a", "K")
    text = text.replace("\u043a", "k")
    text = text.replace("В", "B")
    text = text.replace("О", "O")
    text = text.replace("Т", "T")
    text = text.replace("Н", "H")
    text = re.sub(r"\s+", " ", text).strip()
    return text


def parse_compact_number(text):
    if not text:
        return None
    normalized = clean_text(text)
    normalized = normalized.replace("O", "0").replace("o", "0")
    normalized = normalized.replace("I", "1").replace("l", "1")
    normalized = normalized.replace("BB", "88")
    match = re.search(r"([0-9]+(?:\.[0-9]+)?)\s*([A-Za-z]{0,3})", normalized)
    if not match:
        return None
    value = safe_float(match.group(1))
    unit = match.group(2).lower()
    if value is None or unit not in UNITS:
        return None
    return value * UNITS[unit]


def money_to_qd(raw):
    text = clean_text(raw)
    match = re.search(r"\$?\s*([0-9OBIl]+(?:\.[0-9OBIl]+)?)\s*([A-Za-z]{1,3})", text)
    if not match:
        return None
    absolute = parse_compact_number(match.group(1) + match.group(2))
    return None if absolute is None else absolute / UNITS["qd"]


def normalize_item_name(name):
    text = clean_text(name)
    text = text.strip(" .,:;|-_")
    replacements = {
        "CradeTokens": "Grade Tokens",
        "GradeTokens": "Grade Tokens",
        "Crade Tokens": "Grade Tokens",
        "CndeTokens": "Grade Tokens",
        "GndeTokens": "Grade Tokens",
        "Gnde Tokens": "Grade Tokens",
        "HeaIth Boost Potion": "Health Boost Potion",
        "Cash ProfTt Potion": "Cash Profit Potion",
        "Cash PT0fTt Potion": "Cash Profit Potion",
        "ltem Luck Potion": "Item Luck Potion",
        "pet wek potion": "Item Luck Potion",
    }
    for bad, good in replacements.items():
        if bad.lower() in text.lower():
            return good
    if re.search(r"\bGrade\s+Tokens?\b", text, re.I):
        return "Grade Tokens"
    text = re.sub(r"\bCrade\b|\bCnde\b|\bGnde\b", "Grade", text, flags=re.I)
    text = re.sub(r"\bT0k(?:en)?\b|\bToke?еп\b", "Token", text, flags=re.I)
    text = re.sub(r"\s+", " ", text).strip()
    return text


def classify_item(name):
    lowered = name.lower()
    if "grade tokens" in lowered:
        return "base_token"
    if "token" in lowered:
        return "quality_token"
    if "potion" in lowered:
        return "potion"
    return "item"


def extract_items(raw):
    text = clean_text(raw)
    if not text:
        return {}

    items = Counter()
    pattern = re.compile(rf"(\d+)\s*{TOKEN_X}\s*([^$]+?)(?=(?:\d+\s*{TOKEN_X})|\$|$)", re.I)
    for amount, name in pattern.findall(text):
        item_name = normalize_item_name(name)
        if not item_name or len(item_name) > 80:
            continue
        items[item_name] += int(amount)
    return dict(items)


def parse_reward(raw):
    text = clean_text(raw)
    items = extract_items(text)
    grade_tokens = None
    for name, amount in items.items():
        if classify_item(name) == "base_token":
            grade_tokens = max(grade_tokens or 0, amount)

    quality_tokens = Counter()
    for name, amount in items.items():
        if classify_item(name) != "quality_token":
            continue
        quality_match = re.search(r"\b([A-Z]{1,3})\s+Token\b", name, re.I)
        if quality_match:
            quality_tokens[quality_match.group(1).upper()] += amount

    potions = {name: amount for name, amount in items.items() if classify_item(name) == "potion"}
    return {
        "cash_qd": money_to_qd(text),
        "grade_tokens": grade_tokens,
        "quality_tokens": dict(quality_tokens),
        "potions": potions,
        "items": items,
        "raw": raw or "",
    }


def parse_stat_values(raw):
    text = clean_text(raw)
    values = []
    for label, number, unit in re.findall(rf"(HP|ATK|{CYR_ATK})\s*([0-9OBIl]+(?:\.[0-9OBIl]+)?)\s*([A-Za-z]{{0,3}})", text, re.I):
        parsed = parse_compact_number(number + unit)
        if parsed is not None:
            values.append({"label": "ATK" if label.upper() in ("ATK", CYR_ATK) else "HP", "value": parsed, "raw": number + unit})
    return values


def load_events(path):
    with path.open("r", encoding="utf-8-sig") as fh:
        for line_no, line in enumerate(fh, 1):
            line = line.strip()
            if not line:
                continue
            try:
                yield json.loads(line)
            except json.JSONDecodeError as exc:
                yield {"event": "json_error", "line_no": line_no, "error": str(exc), "raw": line[:200]}


def empty_run(run_id):
    return {
        "run_id": run_id,
        "target": None,
        "started": None,
        "ended": None,
        "end_reason": None,
        "duration_ms": None,
        "max_level": 0,
        "levels": {},
        "milestones": {},
        "snapshots": {},
        "events": Counter(),
        "last_event": None,
        "claim_reason": None,
        "stop_mode": None,
        "speed_profile": None,
        "risk_auto": None,
        "items_used": Counter(),
        "item_failures": Counter(),
        "risk_snapshots": 0,
        "risk_events": [],
        "broken": False,
    }


def parse_runs(path):
    runs = {}
    event_counts = Counter()
    errors = []

    for event in load_events(path):
        name = event.get("event")
        event_counts[name] += 1
        if name == "json_error":
            errors.append(event)
            continue

        run_id = event.get("run_id") or "_no_run"
        run = runs.setdefault(run_id, empty_run(run_id))
        run["events"][name] += 1
        run["last_event"] = event

        if name == "run_start":
            run["started"] = event.get("ts")
            run["target"] = event.get("target_level")
            run["stop_mode"] = event.get("stop_mode")
            run["speed_profile"] = event.get("speed_profile")
            run["risk_auto"] = event.get("risk_auto")
        elif name == "run_end":
            run["ended"] = event.get("ts")
            run["end_reason"] = event.get("reason")
            run["duration_ms"] = event.get("duration_ms", event.get("elapsed_ms"))
            run["broken"] = str(run["end_reason"] or "").startswith("abandoned")
        elif name == "claim_reason":
            run["claim_reason"] = event.get("reason")
        elif name == "item_use_success":
            run["items_used"][event.get("item", "unknown")] += 1
        elif name == "item_missing_or_failed":
            run["item_failures"][event.get("item", "unknown")] += 1
        elif name == "risk_snapshot":
            run["risk_snapshots"] += 1
            run["risk_events"].append(event)

        level = event.get("level")
        if isinstance(level, int):
            elapsed = event.get("elapsed_ms")
            run["max_level"] = max(run["max_level"], level)
            run["levels"].setdefault(level, elapsed)
            if level in MILESTONES:
                run["milestones"].setdefault(level, elapsed)

        if name == "training_snapshot" and isinstance(level, int):
            reward = parse_reward(event.get("reward_raw", ""))
            run["snapshots"][level] = {
                "elapsed_ms": event.get("elapsed_ms"),
                "phase": event.get("phase"),
                "reward": reward,
                "battle_raw": event.get("battle_raw", ""),
                "team_raw": event.get("team_raw", ""),
                "enemy_raw": event.get("enemy_raw", ""),
                "reward_raw": event.get("reward_raw", ""),
                "action_raw": event.get("action_raw", ""),
                "next_button": event.get("next_button"),
                "boss_button": event.get("boss_button"),
                "victory": event.get("victory"),
                "team_stats": parse_stat_values(event.get("team_raw", "")),
                "enemy_stats": parse_stat_values(event.get("enemy_raw", "")),
            }

    for run in runs.values():
        if run["run_id"] == "_no_run":
            continue
        if not run["ended"]:
            run["broken"] = True
            run["end_reason"] = run["end_reason"] or "open_or_missing_run_end"

    return runs, event_counts, errors


def rate(value, duration_ms):
    if value is None or not duration_ms:
        return None
    minutes = duration_ms / 60000
    return None if minutes <= 0 else value / minutes


def reward_at(run, level):
    snapshot = run["snapshots"].get(level)
    return snapshot["reward"] if snapshot else None


def suspicious_reward_levels(run):
    suspect = set()
    previous_level = None
    previous_reward = None
    keys = ["cash_qd", "grade_tokens"]

    for level in MILESTONES:
        reward = reward_at(run, level)
        if not reward:
            continue
        if previous_reward:
            for key in keys:
                current_value = reward.get(key)
                previous_value = previous_reward.get(key)
                if current_value is not None and previous_value is not None and current_value < previous_value:
                    suspect.add(previous_level)
                    suspect.add(level)
            all_items = set(previous_reward.get("items", {})) | set(reward.get("items", {}))
            for item in all_items:
                old = previous_reward.get("items", {}).get(item)
                new = reward.get("items", {}).get(item)
                if old is not None and new is not None and new < old:
                    suspect.add(previous_level)
                    suspect.add(level)
        previous_level = level
        previous_reward = reward
    return suspect


def delta_value(left, right, key):
    if not left or not right:
        return None
    lv = left.get(key)
    rv = right.get(key)
    if lv is None or rv is None:
        return None
    return rv - lv


def delta_items(left, right):
    if not left or not right:
        return {}
    items = set(left.get("items", {})) | set(right.get("items", {}))
    result = {}
    for item in sorted(items):
        lv = left.get("items", {}).get(item)
        rv = right.get("items", {}).get(item)
        if lv is None or rv is None:
            continue
        result[item] = rv - lv
    return result


def build_rows(runs):
    run_rows = []
    milestone_rows = []
    band_rows = []
    item_rows = []
    item_delta_rows = []
    snapshot_rows = []
    item_usage_rows = []
    risk_rows = []

    for run in sorted([r for r in runs.values() if r["run_id"] != "_no_run"], key=lambda r: r["run_id"]):
        suspect_levels = suspicious_reward_levels(run)
        final_reward = None
        for level in MILESTONES:
            if level in run["snapshots"] and level not in suspect_levels:
                final_reward = run["snapshots"][level]["reward"]

        final_cash = final_reward.get("cash_qd") if final_reward else None
        final_tokens = final_reward.get("grade_tokens") if final_reward else None
        duration_ms = run["duration_ms"]

        run_rows.append({
            "run_id": run["run_id"],
            "target": run["target"],
            "started": run["started"],
            "ended": run["ended"],
            "end_reason": run["end_reason"],
            "claim_reason": run["claim_reason"],
            "stop_mode": run["stop_mode"],
            "speed_profile": run["speed_profile"],
            "risk_auto": run["risk_auto"],
            "broken": int(bool(run["broken"])),
            "max_level": run["max_level"],
            "duration_sec": round(duration_ms / 1000, 3) if isinstance(duration_ms, int) else "",
            "cash_qd": round(final_cash, 6) if final_cash is not None else "",
            "grade_tokens": final_tokens if final_tokens is not None else "",
            "cash_qd_per_min": round(rate(final_cash, duration_ms), 6) if final_cash is not None and duration_ms else "",
            "grade_tokens_per_min": round(rate(final_tokens, duration_ms), 6) if final_tokens is not None and duration_ms else "",
            "items_used_json": json.dumps(dict(run["items_used"]), ensure_ascii=False),
            "item_failures_json": json.dumps(dict(run["item_failures"]), ensure_ascii=False),
            "risk_snapshots": run["risk_snapshots"],
            "event_counts": json.dumps(dict(run["events"]), ensure_ascii=False),
            "last_event": (run["last_event"] or {}).get("event"),
        })

        for item, amount in sorted(run["items_used"].items()):
            item_usage_rows.append({
                "run_id": run["run_id"],
                "target": run["target"],
                "item": item,
                "uses": amount,
                "failed": run["item_failures"].get(item, 0),
            })
        for item, amount in sorted(run["item_failures"].items()):
            if item not in run["items_used"]:
                item_usage_rows.append({
                    "run_id": run["run_id"],
                    "target": run["target"],
                    "item": item,
                    "uses": 0,
                    "failed": amount,
                })

        for event in run["risk_events"]:
            risk_rows.append({
                "run_id": run["run_id"],
                "target": run["target"],
                "level": event.get("level"),
                "elapsed_sec": round((event.get("elapsed_ms") or 0) / 1000, 3),
                "strong_hp_ratio": event.get("strong_hp_ratio"),
                "strong_hp_max": event.get("strong_hp_max"),
                "enemy_atk_sum": event.get("enemy_atk_sum"),
                "enemy_atk_max": event.get("enemy_atk_max"),
                "last_defeat_level": event.get("last_defeat_level"),
                "hp_pixel_low": event.get("hp_pixel_low"),
                "hp_pixel_ratio": event.get("hp_pixel_ratio"),
                "hp_pixel_x": event.get("hp_pixel_x"),
                "hp_pixel_y": event.get("hp_pixel_y"),
                "hp_pixel_filled_hits": event.get("hp_pixel_filled_hits"),
                "hp_pixel_colors": event.get("hp_pixel_colors"),
                "team_raw": event.get("team_raw", ""),
                "enemy_raw": event.get("enemy_raw", ""),
            })

        for level, snapshot in sorted(run["snapshots"].items()):
            reward = snapshot["reward"]
            snapshot_rows.append({
                "run_id": run["run_id"],
                "target": run["target"],
                "level": level,
                "elapsed_sec": round((snapshot.get("elapsed_ms") or 0) / 1000, 3),
                "phase": snapshot.get("phase"),
                "next_button": snapshot.get("next_button"),
                "boss_button": snapshot.get("boss_button"),
                "victory": snapshot.get("victory"),
                "cash_qd": round(reward.get("cash_qd"), 6) if reward.get("cash_qd") is not None else "",
                "grade_tokens": reward.get("grade_tokens") if reward.get("grade_tokens") is not None else "",
                "team_stats_json": json.dumps(snapshot.get("team_stats", []), ensure_ascii=False),
                "enemy_stats_json": json.dumps(snapshot.get("enemy_stats", []), ensure_ascii=False),
                "battle_raw": snapshot.get("battle_raw", ""),
                "team_raw": snapshot.get("team_raw", ""),
                "enemy_raw": snapshot.get("enemy_raw", ""),
                "reward_raw": snapshot.get("reward_raw", ""),
                "action_raw": snapshot.get("action_raw", ""),
            })

        previous_level = None
        previous_elapsed = None
        previous_reward = None
        for level in MILESTONES:
            elapsed = run["milestones"].get(level)
            reward = reward_at(run, level)
            if reward:
                suspect = int(level in suspect_levels)
                milestone_rows.append({
                    "run_id": run["run_id"],
                    "target": run["target"],
                    "level": level,
                    "elapsed_sec": round((elapsed or 0) / 1000, 3) if elapsed is not None else "",
                    "cash_qd": round(reward.get("cash_qd"), 6) if reward.get("cash_qd") is not None else "",
                    "grade_tokens": reward.get("grade_tokens") if reward.get("grade_tokens") is not None else "",
                    "quality_tokens_json": json.dumps(reward.get("quality_tokens", {}), ensure_ascii=False),
                    "potions_json": json.dumps(reward.get("potions", {}), ensure_ascii=False),
                    "items_json": json.dumps(reward.get("items", {}), ensure_ascii=False),
                    "ocr_suspect": suspect,
                    "raw": reward.get("raw", ""),
                })
                for item, amount in sorted(reward.get("items", {}).items()):
                    item_rows.append({
                        "run_id": run["run_id"],
                        "target": run["target"],
                        "level": level,
                        "item": item,
                        "category": classify_item(item),
                        "amount": amount,
                        "ocr_suspect": suspect,
                    })

            if previous_level is not None and elapsed is not None and previous_elapsed is not None:
                cash_delta = delta_value(previous_reward, reward, "cash_qd")
                token_delta = delta_value(previous_reward, reward, "grade_tokens")
                items_delta = delta_items(previous_reward, reward)
                band_ms = elapsed - previous_elapsed
                suspect = int(
                    previous_level in suspect_levels
                    or level in suspect_levels
                    or (cash_delta is not None and cash_delta < 0)
                    or (token_delta is not None and token_delta < 0)
                    or any(value < 0 for value in items_delta.values())
                )
                band_name = f"{previous_level}-{level}"
                band_rows.append({
                    "run_id": run["run_id"],
                    "target": run["target"],
                    "band": band_name,
                    "from_level": previous_level,
                    "to_level": level,
                    "duration_sec": round(band_ms / 1000, 3),
                    "cash_qd_delta": round(cash_delta, 6) if cash_delta is not None else "",
                    "grade_tokens_delta": token_delta if token_delta is not None else "",
                    "cash_qd_per_min": round(rate(cash_delta, band_ms), 6) if cash_delta is not None else "",
                    "grade_tokens_per_min": round(rate(token_delta, band_ms), 6) if token_delta is not None else "",
                    "items_delta_json": json.dumps(items_delta, ensure_ascii=False),
                    "ocr_suspect": suspect,
                })
                for item, amount in sorted(items_delta.items()):
                    item_delta_rows.append({
                        "run_id": run["run_id"],
                        "target": run["target"],
                        "band": band_name,
                        "item": item,
                        "category": classify_item(item),
                        "amount_delta": amount,
                        "amount_per_min": round(rate(amount, band_ms), 6) if amount is not None else "",
                        "ocr_suspect": suspect,
                    })

            if elapsed is not None:
                previous_level = level
                previous_elapsed = elapsed
                previous_reward = reward

    return run_rows, milestone_rows, band_rows, item_rows, item_delta_rows, snapshot_rows, item_usage_rows, risk_rows


def average(values):
    values = [v for v in values if v is not None]
    return None if not values else sum(values) / len(values)


def aggregate_target(run_rows, band_rows, min_samples):
    summary_rows = []
    by_target = defaultdict(list)
    for row in run_rows:
        by_target[row["target"]].append(row)

    for target, rows in sorted(by_target.items(), key=lambda kv: (kv[0] in ("", None), kv[0] or 0)):
        completed = [r for r in rows if not r["broken"]]
        durations = [safe_float(r["duration_sec"]) for r in completed]
        cash_rates = [safe_float(r["cash_qd_per_min"]) for r in completed]
        token_rates = [safe_float(r["grade_tokens_per_min"]) for r in completed]
        reasons = Counter(r["end_reason"] for r in rows)
        summary_rows.append({
            "scope": "target",
            "target": target,
            "band": "",
            "runs": len(rows),
            "clean_samples": len(completed),
            "broken": len(rows) - len(completed),
            "avg_duration_sec": round(average(durations), 3) if average(durations) is not None else "",
            "avg_cash_qd_per_min": round(average(cash_rates), 6) if average(cash_rates) is not None else "",
            "avg_grade_tokens_per_min": round(average(token_rates), 6) if average(token_rates) is not None else "",
            "confidence": confidence_label(len(completed), len(rows) - len(completed), min_samples),
            "notes": json.dumps(dict(reasons), ensure_ascii=False),
        })

    by_target_band = defaultdict(list)
    for row in band_rows:
        by_target_band[(row["target"], row["band"])].append(row)

    for (target, band), rows in sorted(by_target_band.items(), key=lambda kv: (kv[0][0] or 0, kv[0][1])):
        clean = [r for r in rows if not r["ocr_suspect"]]
        durations = [safe_float(r["duration_sec"]) for r in clean]
        cash_rates = [safe_float(r["cash_qd_per_min"]) for r in clean]
        token_rates = [safe_float(r["grade_tokens_per_min"]) for r in clean]
        summary_rows.append({
            "scope": "band",
            "target": target,
            "band": band,
            "runs": len(rows),
            "clean_samples": len(clean),
            "broken": len(rows) - len(clean),
            "avg_duration_sec": round(average(durations), 3) if average(durations) is not None else "",
            "avg_cash_qd_per_min": round(average(cash_rates), 6) if average(cash_rates) is not None else "",
            "avg_grade_tokens_per_min": round(average(token_rates), 6) if average(token_rates) is not None else "",
            "confidence": confidence_label(len(clean), len(rows) - len(clean), min_samples),
            "notes": "ocr_suspect rows excluded from averages",
        })

    return summary_rows


def aggregate_items(item_delta_rows):
    grouped = defaultdict(list)
    for row in item_delta_rows:
        if row["ocr_suspect"]:
            continue
        grouped[(row["target"], row["band"], row["item"], row["category"])].append(row)

    rows = []
    for (target, band, item, category), items in sorted(grouped.items(), key=lambda kv: (kv[0][0] or 0, kv[0][1], kv[0][2])):
        deltas = [safe_float(r["amount_delta"]) for r in items]
        rates = [safe_float(r["amount_per_min"]) for r in items]
        rows.append({
            "target": target,
            "band": band,
            "item": item,
            "category": category,
            "samples": len(items),
            "avg_delta": round(average(deltas), 6) if average(deltas) is not None else "",
            "avg_per_min": round(average(rates), 6) if average(rates) is not None else "",
        })
    return rows


def confidence_label(clean_samples, bad_samples, min_samples):
    if clean_samples < min_samples:
        return "low_sample"
    if bad_samples:
        return "mixed_ocr"
    if clean_samples < 5:
        return "medium"
    return "high"


def recommendations(summary_rows, min_samples):
    candidates = [r for r in summary_rows if r["clean_samples"] >= min_samples]
    cash_candidates = [r for r in candidates if safe_float(r["avg_cash_qd_per_min"]) is not None]
    token_candidates = [r for r in candidates if safe_float(r["avg_grade_tokens_per_min"]) is not None]
    cash_candidates.sort(key=lambda r: safe_float(r["avg_cash_qd_per_min"]) or -1, reverse=True)
    token_candidates.sort(key=lambda r: safe_float(r["avg_grade_tokens_per_min"]) or -1, reverse=True)
    return {
        "best_cash": cash_candidates[:5],
        "best_grade_tokens": token_candidates[:5],
        "min_samples": min_samples,
    }


def write_csv(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fieldnames = []
    for row in rows:
        for key in row:
            if key not in fieldnames:
                fieldnames.append(key)
    with path.open("w", newline="", encoding="utf-8-sig") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def write_report_md(path, source_log, event_counts, run_rows, summary_rows, recs, item_summary_rows):
    completed = [r for r in run_rows if not r["broken"]]
    broken = [r for r in run_rows if r["broken"]]
    lines = [
        "# ASCC Showdown Analytics Report",
        "",
        f"Source log: `{source_log}`",
        f"Runs: completed={len(completed)}, broken/open={len(broken)}",
        f"Events: {sum(event_counts.values())}",
        "",
        "## Best Cash Candidates",
    ]
    for row in recs["best_cash"]:
        label = f"target {row['target']}" if row["scope"] == "target" else f"target {row['target']} band {row['band']}"
        lines.append(f"- {label}: {row['avg_cash_qd_per_min']} Qd/min, samples={row['clean_samples']}, confidence={row['confidence']}")
    lines += ["", "## Best Grade Token Candidates"]
    for row in recs["best_grade_tokens"]:
        label = f"target {row['target']}" if row["scope"] == "target" else f"target {row['target']} band {row['band']}"
        lines.append(f"- {label}: {row['avg_grade_tokens_per_min']} tokens/min, samples={row['clean_samples']}, confidence={row['confidence']}")
    lines += ["", "## Target Summary"]
    for row in summary_rows:
        if row["scope"] != "target":
            continue
        lines.append(
            f"- target {row['target']}: runs={row['runs']}, clean={row['clean_samples']}, broken={row['broken']}, "
            f"cash={row['avg_cash_qd_per_min']} Qd/min, tokens={row['avg_grade_tokens_per_min']}/min, confidence={row['confidence']}"
        )
    lines += ["", "## Item Highlights"]
    for row in sorted(item_summary_rows, key=lambda r: safe_float(r["avg_per_min"]) or -1, reverse=True)[:20]:
        lines.append(f"- target {row['target']} {row['band']} {row['item']}: {row['avg_per_min']}/min, samples={row['samples']}")
    lines += [
        "",
        "## Data Quality Notes",
        "- `ocr_suspect=1` means cumulative rewards decreased or item counts decreased between milestones; those rows are excluded from clean averages.",
        "- Exact item names depend on OCR quality. Raw text is retained in `battle_snapshots.csv` and `milestones.csv` for manual review.",
        "- Enemy/team HP and ATK are stored as raw OCR plus best-effort parsed JSON; reliable auto-stop modeling still needs more clean death/stall examples.",
    ]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def print_console(path, event_counts, run_rows, summary_rows, recs, out_dir):
    completed = [r for r in run_rows if not r["broken"]]
    broken = [r for r in run_rows if r["broken"]]
    print(f"Log: {path}")
    print(f"Events: {sum(event_counts.values())}")
    print(f"Runs: completed={len(completed)}, broken/open={len(broken)}")
    print("Top events: " + ", ".join(f"{k}={v}" for k, v in event_counts.most_common(12)))
    print()
    print("Best cash:")
    for row in recs["best_cash"][:5]:
        label = f"target {row['target']}" if row["scope"] == "target" else f"target {row['target']} {row['band']}"
        print(f"- {label}: {row['avg_cash_qd_per_min']} Qd/min, samples={row['clean_samples']}, {row['confidence']}")
    print()
    print("Best grade tokens:")
    for row in recs["best_grade_tokens"][:5]:
        label = f"target {row['target']}" if row["scope"] == "target" else f"target {row['target']} {row['band']}"
        print(f"- {label}: {row['avg_grade_tokens_per_min']}/min, samples={row['clean_samples']}, {row['confidence']}")
    if broken:
        print()
        print("Broken/open runs:")
        for row in broken:
            print(f"- {row['run_id']} target={row['target']} max={row['max_level']} reason={row['end_reason']} last={row['last_event']}")
    print()
    print(f"Report files: {out_dir}")


def main():
    default_log = Path(__file__).resolve().parents[1] / "logs" / "ascc-showdown-20260712.jsonl"
    parser = argparse.ArgumentParser(description="Build full ASCC Showdown analytics reports from JSONL logs.")
    parser.add_argument("log", nargs="?", default=str(default_log))
    parser.add_argument("--out", default=None)
    parser.add_argument("--min-samples", type=int, default=2)
    args = parser.parse_args()

    log_path = Path(args.log)
    out_dir = Path(args.out) if args.out else log_path.parents[1] / "reports" / log_path.stem
    out_dir.mkdir(parents=True, exist_ok=True)

    runs, event_counts, errors = parse_runs(log_path)
    run_rows, milestone_rows, band_rows, item_rows, item_delta_rows, snapshot_rows, item_usage_rows, risk_rows = build_rows(runs)
    summary_rows = aggregate_target(run_rows, band_rows, args.min_samples)
    item_summary_rows = aggregate_items(item_delta_rows)
    recs = recommendations(summary_rows, args.min_samples)

    write_csv(out_dir / "runs.csv", run_rows)
    write_csv(out_dir / "milestones.csv", milestone_rows)
    write_csv(out_dir / "bands.csv", band_rows)
    write_csv(out_dir / "loot_items.csv", item_rows)
    write_csv(out_dir / "loot_deltas.csv", item_delta_rows)
    write_csv(out_dir / "loot_summary.csv", item_summary_rows)
    write_csv(out_dir / "item_usage.csv", item_usage_rows)
    write_csv(out_dir / "risk_snapshots.csv", risk_rows)
    write_csv(out_dir / "battle_snapshots.csv", snapshot_rows)
    write_csv(out_dir / "target_summary.csv", summary_rows)

    summary_json = {
        "log": str(log_path),
        "event_counts": dict(event_counts),
        "errors": errors,
        "recommendations": recs,
        "target_summary": summary_rows,
    }
    (out_dir / "summary.json").write_text(json.dumps(summary_json, ensure_ascii=False, indent=2), encoding="utf-8")
    write_report_md(out_dir / "report.md", log_path, event_counts, run_rows, summary_rows, recs, item_summary_rows)

    print_console(log_path, event_counts, run_rows, summary_rows, recs, out_dir)


if __name__ == "__main__":
    main()
