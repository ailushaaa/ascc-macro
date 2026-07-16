#!/usr/bin/env python3
import argparse
import csv
import json
import re
from collections import Counter, defaultdict
from pathlib import Path


MILESTONES = [5, 10, 25, 50, 100, 150, 200]
BANDS = list(zip(MILESTONES, MILESTONES[1:]))
CLAIM_SUCCESS_REASONS = {
    "claimed_load_cards_detected",
    "claimed_repeat_on",
}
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
    cash_qd = money_to_qd(text)
    partial_suspect = cash_qd is None or grade_tokens is None
    return {
        "cash_qd": cash_qd,
        "grade_tokens": grade_tokens,
        "quality_tokens": dict(quality_tokens),
        "potions": potions,
        "items": items,
        "raw": raw or "",
        "cash_qd_recognized": cash_qd is not None,
        "cash_qd_reliable": cash_qd is not None,
        "cash_qd_regression": False,
        "grade_tokens_recognized": grade_tokens is not None,
        "grade_tokens_reliable": grade_tokens is not None,
        "grade_tokens_regression": False,
        "items_recognized": bool(items),
        "items_reliable": bool(items),
        "items_regression": False,
        "item_regressions": {},
        "parse_suspect": partial_suspect,
        "ocr_suspect": partial_suspect,
    }


def reward_state_for_phase(phase, claim_source=""):
    phase = str(phase or "").lower()
    claim_source = str(claim_source or "").lower()
    if "checkpoint" in phase:
        return "banked"
    if "defeat" in phase or claim_source == "defeated":
        return "at_risk"
    if "pre_claim" in phase or "target_completed" in phase:
        return "at_risk"
    return "unknown"


def snapshot_preference(snapshot):
    """Choose one per-level snapshot only for legacy milestone/band reports.

    Run totals and rewards.csv use the full ordered snapshot sequence instead.
    """
    reward = snapshot["reward"]
    clean_score = 100 if not reward.get("ocr_suspect") else 0
    state_score = {"banked": 30, "unknown": 20, "at_risk": 10}.get(snapshot.get("reward_state"), 0)
    return clean_score + state_score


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


def parse_claim_verified(value):
    text = str(value).strip().lower()
    if value is True or value == 1 or text in ("1", "true", "yes"):
        return True
    if value is False or value == 0 or text in ("0", "false", "no"):
        return False
    return None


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
        "snapshot_events": [],
        "events": Counter(),
        "last_event": None,
        "claim_reason": None,
        "stop_mode": None,
        "speed_profile": None,
        "risk_auto": None,
        "preset_id": None,
        "preset_name": None,
        "claim_source": None,
        "claim_verified": None,
        "defeated": False,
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

        event_claim_source = str(event.get("claim_source") or "").lower()
        if event_claim_source:
            run["claim_source"] = event_claim_source
        if name == "battle_defeated" or event_claim_source == "defeated":
            run["defeated"] = True

        if name == "run_start":
            run["started"] = event.get("ts")
            run["target"] = event.get("target_level")
            run["stop_mode"] = event.get("stop_mode")
            run["speed_profile"] = event.get("speed_profile")
            run["risk_auto"] = event.get("risk_auto")
            run["preset_id"] = event.get("preset_id")
            run["preset_name"] = event.get("preset_name")
        elif name == "run_end":
            run["ended"] = event.get("ts")
            run["end_reason"] = event.get("reason")
            run["duration_ms"] = event.get("duration_ms", event.get("elapsed_ms"))
            run["claim_verified"] = parse_claim_verified(event.get("claim_verified"))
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
            snapshot = {
                "level": level,
                "elapsed_ms": event.get("elapsed_ms"),
                "sequence": len(run["snapshot_events"]),
                "phase": event.get("phase"),
                "claim_source": event.get("claim_source", ""),
                "snapshot_kind": event.get("snapshot_kind", "legacy_full"),
                "reward_state": reward_state_for_phase(event.get("phase"), event.get("claim_source")),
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
            run["snapshot_events"].append(snapshot)
            existing = run["snapshots"].get(level)
            if existing is None or snapshot_preference(snapshot) >= snapshot_preference(existing):
                run["snapshots"][level] = snapshot

    for run in runs.values():
        if run["run_id"] == "_no_run":
            continue
        validate_snapshot_metrics(run)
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
    return {
        level
        for level, snapshot in run["snapshots"].items()
        if snapshot["reward"].get("ocr_suspect")
    }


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


def ordered_snapshot_events(run):
    def sort_key(snapshot):
        elapsed = snapshot.get("elapsed_ms")
        return (elapsed if isinstance(elapsed, int) else float("inf"), snapshot.get("sequence", 0))

    return sorted(run["snapshot_events"], key=sort_key)


def validate_snapshot_metrics(run):
    """Annotate per-metric OCR reliability without discarding raw snapshots."""
    scalar_metrics = ("cash_qd", "grade_tokens")
    state_last = defaultdict(dict)
    global_last = {}
    state_items = defaultdict(dict)
    global_items = {}

    for snapshot in ordered_snapshot_events(run):
        reward = snapshot["reward"]
        state = snapshot.get("reward_state", "unknown")
        any_regression = False

        for metric in scalar_metrics:
            value = reward.get(metric)
            recognized = value is not None
            previous_values = [state_last[state].get(metric), global_last.get(metric)]
            regression = recognized and any(previous is not None and value < previous for previous in previous_values)
            reliable = recognized and not regression
            reward[f"{metric}_recognized"] = recognized
            reward[f"{metric}_regression"] = regression
            reward[f"{metric}_reliable"] = reliable
            any_regression = any_regression or regression
            if reliable:
                state_last[state][metric] = value
                global_last[metric] = value

        item_regressions = {}
        for item, amount in reward.get("items", {}).items():
            previous_values = [state_items[state].get(item), global_items.get(item)]
            regression = any(previous is not None and amount < previous for previous in previous_values)
            if regression:
                item_regressions[item] = True
                any_regression = True
            else:
                state_items[state][item] = amount
                global_items[item] = amount

        reward["item_regressions"] = item_regressions
        reward["items_regression"] = bool(item_regressions)
        reward["items_reliable"] = bool(reward.get("items")) and not item_regressions
        reward["ocr_suspect"] = bool(reward.get("parse_suspect") or any_regression)

    preferred = {}
    for snapshot in ordered_snapshot_events(run):
        level = snapshot["level"]
        existing = preferred.get(level)
        if existing is None or snapshot_preference(snapshot) >= snapshot_preference(existing):
            preferred[level] = snapshot
    run["snapshots"] = preferred


def latest_reliable_metric(snapshots, reward_state, metric):
    for snapshot in reversed(snapshots):
        if snapshot.get("reward_state") != reward_state:
            continue
        reward = snapshot["reward"]
        if reward.get(f"{metric}_reliable", False):
            return reward.get(metric)
    return None


def state_metric_values(snapshots, reward_state):
    return {
        "cash_qd": latest_reliable_metric(snapshots, reward_state, "cash_qd"),
        "grade_tokens": latest_reliable_metric(snapshots, reward_state, "grade_tokens"),
    }


def state_item_values(snapshots, reward_state):
    values = {}
    for snapshot in snapshots:
        if snapshot.get("reward_state") != reward_state:
            continue
        reward = snapshot["reward"]
        regressions = reward.get("item_regressions", {})
        for item, amount in reward.get("items", {}).items():
            if not regressions.get(item):
                values[item] = amount
    return values


def choose_metric_values(primary, fallback=None):
    fallback = fallback or {}
    return {
        metric: primary.get(metric) if primary.get(metric) is not None else fallback.get(metric)
        for metric in ("cash_qd", "grade_tokens")
    }


def choose_item_values(primary, fallback=None):
    values = dict(fallback or {})
    values.update(primary or {})
    return values


def reliable_lost_items(at_risk, banked):
    lost = {}
    for item in sorted(set(at_risk) & set(banked)):
        delta = at_risk[item] - banked[item]
        if delta > 0:
            lost[item] = delta
    return lost


def reliable_lost_value(at_risk, banked, metric):
    at_risk_value = at_risk.get(metric)
    banked_value = banked.get(metric)
    if at_risk_value is None or banked_value is None or at_risk_value < banked_value:
        return None
    return at_risk_value - banked_value


def claim_outcome(run):
    reason = str(run.get("end_reason") or "")
    if reason in CLAIM_SUCCESS_REASONS:
        return "claim_success"
    if reason == "claimed_repeat_off":
        return "claim_success" if run.get("claim_verified") is True else "claim_unknown"
    claim_flow_seen = bool(
        run.get("defeated")
        or run.get("claim_source")
        or run.get("events", {}).get("claim_start", 0)
        or "claim" in reason
    )
    if reason.startswith("abandoned_") and claim_flow_seen:
        return "claim_failed"
    return "claim_unknown"


def select_run_rewards(run):
    """Resolve received versus merely observed cumulative rewards.

    Actual values require an explicit successful Claim run_end. A defeated run
    then receives reliable banked values; a normal target/risk Claim receives
    reliable pre-claim values. Failed or unknown Claim outcomes retain
    claimable/potential observations but have no actual values.
    """
    snapshots = ordered_snapshot_events(run)
    banked = state_metric_values(snapshots, "banked")
    at_risk = state_metric_values(snapshots, "at_risk")
    legacy = state_metric_values(snapshots, "unknown")
    banked_items = state_item_values(snapshots, "banked")
    at_risk_items = state_item_values(snapshots, "at_risk")
    legacy_items = state_item_values(snapshots, "unknown")
    defeated = bool(run.get("defeated") or str(run.get("claim_source") or "").lower() == "defeated")
    outcome = claim_outcome(run)

    if defeated:
        claimable = banked
        claimable_items = banked_items
    else:
        claimable = choose_metric_values(at_risk, choose_metric_values(banked, legacy))
        claimable_items = choose_item_values(at_risk_items, choose_item_values(banked_items, legacy_items))

    if outcome != "claim_success":
        actual = {"cash_qd": None, "grade_tokens": None}
        actual_items = None
        actual_basis = "unknown"
    elif defeated:
        actual = banked
        actual_items = banked_items
        actual_basis = "banked" if any(value is not None for value in banked.values()) else "unknown"
    elif any(value is not None for value in at_risk.values()) or at_risk_items:
        actual = choose_metric_values(at_risk, choose_metric_values(banked, legacy))
        actual_items = choose_item_values(at_risk_items, choose_item_values(banked_items, legacy_items))
        actual_basis = "claimed_at_risk"
    elif any(value is not None for value in banked.values()) or banked_items:
        actual = banked
        actual_items = banked_items
        actual_basis = "banked"
    else:
        actual = legacy
        actual_items = legacy_items
        actual_basis = "legacy" if any(value is not None for value in legacy.values()) or legacy_items else "unknown"

    potential = choose_metric_values(at_risk, claimable)
    potential_items = choose_item_values(at_risk_items, actual_items or claimable_items)
    lost_cash = reliable_lost_value(at_risk, banked, "cash_qd") if defeated else None
    lost_tokens = reliable_lost_value(at_risk, banked, "grade_tokens") if defeated else None
    lost_items = reliable_lost_items(at_risk_items, banked_items) if defeated else {}
    return {
        "claim_status": outcome,
        "actual": actual,
        "actual_items": actual_items,
        "claimable": claimable,
        "claimable_items": claimable_items,
        "banked": banked,
        "banked_items": banked_items,
        "at_risk": at_risk,
        "at_risk_items": at_risk_items,
        "potential": potential,
        "potential_items": potential_items,
        "lost_cash_qd": lost_cash,
        "lost_grade_tokens": lost_tokens,
        "lost_items": lost_items,
        "actual_basis": actual_basis,
    }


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
        selected_rewards = select_run_rewards(run)
        actual_cash = selected_rewards["actual"].get("cash_qd")
        actual_tokens = selected_rewards["actual"].get("grade_tokens")
        banked_cash = selected_rewards["banked"].get("cash_qd")
        banked_tokens = selected_rewards["banked"].get("grade_tokens")
        at_risk_cash = selected_rewards["at_risk"].get("cash_qd")
        at_risk_tokens = selected_rewards["at_risk"].get("grade_tokens")
        potential_cash = selected_rewards["potential"].get("cash_qd")
        potential_tokens = selected_rewards["potential"].get("grade_tokens")
        claimable_cash = selected_rewards["claimable"].get("cash_qd")
        claimable_tokens = selected_rewards["claimable"].get("grade_tokens")
        actual_items = selected_rewards["actual_items"]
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
            "preset_id": run["preset_id"],
            "preset_name": run["preset_name"],
            "claim_source": run["claim_source"] or "",
            "claim_verified": "" if run["claim_verified"] is None else int(run["claim_verified"]),
            "claim_status": selected_rewards["claim_status"],
            "claim_success": int(selected_rewards["claim_status"] == "claim_success"),
            "claim_failed": int(selected_rewards["claim_status"] == "claim_failed"),
            "claim_unknown": int(selected_rewards["claim_status"] == "claim_unknown"),
            "reward_actual_basis": selected_rewards["actual_basis"],
            "broken": int(bool(run["broken"])),
            "max_level": run["max_level"],
            "duration_sec": round(duration_ms / 1000, 3) if isinstance(duration_ms, int) else "",
            "cash_qd_actual": round(actual_cash, 6) if actual_cash is not None else "",
            "grade_tokens_actual": actual_tokens if actual_tokens is not None else "",
            "cash_qd_claimable": round(claimable_cash, 6) if claimable_cash is not None else "",
            "grade_tokens_claimable": claimable_tokens if claimable_tokens is not None else "",
            "cash_qd_banked": round(banked_cash, 6) if banked_cash is not None else "",
            "grade_tokens_banked": banked_tokens if banked_tokens is not None else "",
            "cash_qd_at_risk": round(at_risk_cash, 6) if at_risk_cash is not None else "",
            "grade_tokens_at_risk": at_risk_tokens if at_risk_tokens is not None else "",
            "cash_qd_potential": round(potential_cash, 6) if potential_cash is not None else "",
            "grade_tokens_potential": potential_tokens if potential_tokens is not None else "",
            "cash_qd_lost": round(selected_rewards["lost_cash_qd"], 6) if selected_rewards["lost_cash_qd"] is not None else "",
            "grade_tokens_lost": selected_rewards["lost_grade_tokens"] if selected_rewards["lost_grade_tokens"] is not None else "",
            "items_actual_json": "" if actual_items is None else json.dumps(actual_items, ensure_ascii=False),
            "items_claimable_json": json.dumps(selected_rewards["claimable_items"], ensure_ascii=False),
            "items_banked_json": json.dumps(selected_rewards["banked_items"], ensure_ascii=False),
            "items_at_risk_json": json.dumps(selected_rewards["at_risk_items"], ensure_ascii=False),
            "items_potential_json": json.dumps(selected_rewards["potential_items"], ensure_ascii=False),
            "items_lost_json": json.dumps(selected_rewards["lost_items"], ensure_ascii=False),
            "cash_qd": round(actual_cash, 6) if actual_cash is not None else "",
            "grade_tokens": actual_tokens if actual_tokens is not None else "",
            "cash_qd_per_min": round(rate(actual_cash, duration_ms), 6) if actual_cash is not None and duration_ms else "",
            "grade_tokens_per_min": round(rate(actual_tokens, duration_ms), 6) if actual_tokens is not None and duration_ms else "",
            "items_used_json": json.dumps(dict(run["items_used"]), ensure_ascii=False),
            "item_failures_json": json.dumps(dict(run["item_failures"]), ensure_ascii=False),
            "risk_snapshots": run["risk_snapshots"],
            "event_counts": json.dumps(dict(run["events"]), ensure_ascii=False),
            "last_event": (run["last_event"] or {}).get("event"),
        })

        if actual_items is not None:
            for item, amount in sorted(actual_items.items()):
                item_delta_rows.append({
                    "run_id": run["run_id"],
                    "target": run["target"],
                    "band": "actual_received",
                    "item": item,
                    "category": classify_item(item),
                    "amount_delta": amount,
                    "amount_per_min": round(rate(amount, duration_ms), 6) if duration_ms else "",
                    "ocr_suspect": 0,
                    "reward_state": "actual",
                    "claim_status": selected_rewards["claim_status"],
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

        for snapshot in ordered_snapshot_events(run):
            level = snapshot["level"]
            reward = snapshot["reward"]
            snapshot_rows.append({
                "run_id": run["run_id"],
                "target": run["target"],
                "level": level,
                "sequence": snapshot.get("sequence", 0),
                "elapsed_ms": snapshot.get("elapsed_ms") if isinstance(snapshot.get("elapsed_ms"), int) else "",
                "elapsed_sec": round((snapshot.get("elapsed_ms") or 0) / 1000, 3),
                "phase": snapshot.get("phase"),
                "claim_source": snapshot.get("claim_source", ""),
                "run_claim_status": selected_rewards["claim_status"],
                "snapshot_kind": snapshot.get("snapshot_kind", "legacy_full"),
                "reward_state": snapshot.get("reward_state", "unknown"),
                "ocr_suspect": int(bool(reward.get("ocr_suspect"))),
                "cash_qd_recognized": int(bool(reward.get("cash_qd_recognized"))),
                "cash_qd_reliable": int(bool(reward.get("cash_qd_reliable"))),
                "cash_qd_regression": int(bool(reward.get("cash_qd_regression"))),
                "grade_tokens_recognized": int(bool(reward.get("grade_tokens_recognized"))),
                "grade_tokens_reliable": int(bool(reward.get("grade_tokens_reliable"))),
                "grade_tokens_regression": int(bool(reward.get("grade_tokens_regression"))),
                "items_recognized": int(bool(reward.get("items_recognized"))),
                "items_reliable": int(bool(reward.get("items_reliable"))),
                "items_regression": int(bool(reward.get("items_regression"))),
                "item_regressions_json": json.dumps(reward.get("item_regressions", {}), ensure_ascii=False),
                "next_button": snapshot.get("next_button"),
                "boss_button": snapshot.get("boss_button"),
                "victory": snapshot.get("victory"),
                "cash_qd": round(reward.get("cash_qd"), 6) if reward.get("cash_qd") is not None else "",
                "grade_tokens": reward.get("grade_tokens") if reward.get("grade_tokens") is not None else "",
                "quality_tokens_json": json.dumps(reward.get("quality_tokens", {}), ensure_ascii=False),
                "potions_json": json.dumps(reward.get("potions", {}), ensure_ascii=False),
                "items_json": json.dumps(reward.get("items", {}), ensure_ascii=False),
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
        for level in sorted(run["snapshots"]):
            elapsed = run["milestones"].get(level, run["snapshots"][level].get("elapsed_ms"))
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
                    "ocr_suspect": int(bool(suspect or reward.get("ocr_suspect"))),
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
                        "reward_state": run["snapshots"][level].get("reward_state", "unknown"),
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
                    "claim_status": selected_rewards["claim_status"],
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
        completed = [r for r in rows if not r["broken"] and r.get("claim_status") == "claim_success"]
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
        clean = [r for r in rows if not r["ocr_suspect"] and r.get("claim_status") == "claim_success"]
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
    completed = [r for r in run_rows if not r["broken"] and r.get("claim_status") == "claim_success"]
    broken = [r for r in run_rows if r not in completed]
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
        "- `cash_qd`/`grade_tokens` and their per-minute rates are actual received rewards. Rankings never use at-risk values.",
        "- `claimed_load_cards_detected` and `claimed_repeat_on` confirm success directly; `claimed_repeat_off` additionally requires `claim_verified=1`. Failed/unknown outcomes retain claimable values but actual remains unknown.",
        "- Cash and Grade Tokens are selected independently. Confirmed target/risk Claims promote reliable pre-claim values; confirmed defeat Claims use reliable banked values.",
        "- `loot_deltas.csv` and `loot_summary.csv` contain only actual items from confirmed Claims. Banked, at-risk, potential, and lost item counts remain separate in `runs.csv` and `rewards.csv` context.",
        "- `*_potential` is the latest clean at-risk value (or actual when none exists); `*_lost` is at-risk minus banked for defeated runs when both values are known.",
        "- `ocr_suspect=1` means reward OCR was partial/unrecognized or a cumulative metric regressed. Per-metric `*_reliable` flags show which recognized values remain usable.",
        "- Exact item names depend on OCR quality. Raw text is retained in `rewards.csv`, `battle_snapshots.csv`, and `milestones.csv` for manual review.",
        "- Enemy/team HP and ATK are stored as raw OCR plus best-effort parsed JSON; reliable auto-stop modeling still needs more clean death/stall examples.",
    ]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def print_console(path, event_counts, run_rows, summary_rows, recs, out_dir):
    completed = [r for r in run_rows if not r["broken"] and r.get("claim_status") == "claim_success"]
    broken = [r for r in run_rows if r not in completed]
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
    write_csv(out_dir / "rewards.csv", snapshot_rows)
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
