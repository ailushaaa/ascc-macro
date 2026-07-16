#Requires AutoHotkey v2.0

BuildBattleItemPlan(settings) {
    selected := []
    if (!settings["UseBattleItems"]) {
        return Map("enabled", false, "selected", selected, "selected_count", 0)
    }

    if (settings["UseItemLuck"]) {
        selected.Push({name: "Item Luck Potion", y: 477, requiresCard: false, keyword: "ITEM"})
    }
    if (settings["UseCashProfit"]) {
        selected.Push({name: "Cash Profit Potion", y: 426, requiresCard: false, keyword: "CASH"})
    }
    if (settings["UseHealthBoost"]) {
        selected.Push({name: "Health Boost Potion", y: 326, requiresCard: true, keyword: ""})
    }
    if (settings["UseAttackBoost"]) {
        selected.Push({name: "Attack Boost Potion", y: 376, requiresCard: true, keyword: ""})
    }
    return Map("enabled", true, "selected", selected, "selected_count", selected.Length)
}

NewBattleItemSetupResult(plan) {
    hasSelectedItems := plan["enabled"] && plan["selected_count"] > 0
    return Map(
        "enabled", plan["enabled"],
        "selected_count", plan["selected_count"],
        "attempted_count", 0,
        "used_count", 0,
        "item_ui_touched", hasSelectedItems,
        "cleanup_required", hasSelectedItems,
        "status", !plan["enabled"] ? "disabled" : (hasSelectedItems ? "pending" : "no_items")
    )
}

FreshTargetBattlePreClickStatus() {
    return Map("state", "blank", "raw", "", "normalized", "")
}

ClassifyShowdownBattleStatus(rawText) {
    raw := Trim(String(rawText))
    normalized := StrUpper(raw)
    normalized := StrReplace(normalized, "0", "O")
    normalized := StrReplace(normalized, "1", "I")
    normalized := StrReplace(normalized, "|", "I")

    state := "blank"
    if (normalized != "") {
        if (InStr(normalized, "VICTORY") || InStr(normalized, "VICTOR")) {
            state := "victory"
        } else if ((InStr(normalized, "CHECKPOINT") || InStr(normalized, "CHECKPOLNT"))
            && (RegExMatch(normalized, "^\s*CHECKPO(?:I|L)NT\s*!")
                || InStr(normalized, "REWARD") || InStr(normalized, "BANKED") || InStr(normalized, "REVIVED"))) {
            state := "checkpoint"
        } else if (InStr(normalized, "ENEMY CARD WAS DEFEATED")) {
            state := "enemy_card_defeated"
        } else {
            state := "activity"
        }
    }
    return Map("state", state, "raw", raw, "normalized", normalized)
}

class TargetCycleTiming {
    __New() {
        this.Active := false
        this.Emitted := false
        this.Marks := Map()
        this.ItemResult := ""
    }

    Reset(startedAt := A_TickCount) {
        this.Active := true
        this.Emitted := false
        this.Marks := Map("cycle_start", startedAt)
        this.ItemResult := ""
    }

    Disable() {
        this.Active := false
        this.Emitted := false
        this.Marks := Map()
        this.ItemResult := ""
    }

    Mark(name, tick := A_TickCount) {
        if (this.Active) {
            this.Marks[String(name)] := tick
        }
    }

    MarkOnce(name, tick := A_TickCount) {
        if (this.Active && !this.Marks.Has(String(name))) {
            this.Marks[String(name)] := tick
        }
    }

    SetItemResult(result) {
        if (this.Active) {
            this.ItemResult := result
        }
    }

    BuildSummary(finishedAt := unset) {
        if (IsSet(finishedAt)) {
            this.Mark("cycle_end", finishedAt)
        }
        item := this.ItemResult
        return Map(
            "run_start_to_load_cards_click_ms", this.Duration("cycle_start", "load_cards_click"),
            "card_selection_ms", this.Duration("card_selection_start", "card_selection_end"),
            "enter_showdown_ms", this.Duration("enter_showdown_start", "enter_showdown_end"),
            "item_setup_ms", this.Duration("item_setup_start", "item_setup_end"),
            "item_selected_count", IsObject(item) ? item["selected_count"] : "",
            "item_attempted_count", IsObject(item) ? item["attempted_count"] : "",
            "item_cleanup_required", IsObject(item) ? item["cleanup_required"] : "",
            "progress_reset_to_first_click_ms", this.Duration("progress_reset", "first_battle_started"),
            "first_battle_started_at_ms", this.Relative("first_battle_started"),
            "battle_phase_ms", this.Duration("first_battle_started", "target_completed"),
            "target_completed_to_cashout_ms", this.Duration("target_completed", "cashout_click"),
            "cashout_to_claim_click_ms", this.Duration("cashout_click", "claim_click"),
            "claim_click_to_load_cards_ms", this.Duration("claim_click", "load_cards_visible"),
            "total_cycle_ms", this.Duration("cycle_start", "cycle_end")
        )
    }

    Duration(startName, endName) {
        return this.Marks.Has(startName) && this.Marks.Has(endName)
            ? this.Marks[endName] - this.Marks[startName]
            : ""
    }

    Relative(name) {
        return this.Marks.Has("cycle_start") && this.Marks.Has(name)
            ? this.Marks[name] - this.Marks["cycle_start"]
            : ""
    }
}

class ClaimSession {
    __New() {
        this.ResetAll()
    }

    ResetAll() {
        this.FreshTerminalPending := false
        this.FreshTerminalArmedAt := 0
        this.ResetTiming()
    }

    ArmFreshTerminal(tick := A_TickCount) {
        this.FreshTerminalPending := true
        this.FreshTerminalArmedAt := tick
    }

    ClearFreshTerminal() {
        this.FreshTerminalPending := false
        this.FreshTerminalArmedAt := 0
    }

    ConsumeFreshCashOut(isFarming, windowExists, reconnectActive, macroState) {
        wasPending := this.FreshTerminalPending
        this.ClearFreshTerminal()
        return wasPending
            && isFarming
            && windowExists
            && !reconnectActive
            && macroState == "CLAIMING"
    }

    ResetTiming() {
        this.TimingActive := false
        this.TimingEmitted := false
        this.FreshTerminalFastPath := false
        this.ClaimStartedAt := 0
        this.CashOutClickedAt := 0
        this.ClaimVisibleAt := 0
        this.ClaimClickedAt := 0
        this.LoadCardsVisibleAt := 0
        this.UsedForcedAttempt := false
        this.CashOutClickCount := 0
        this.ConfirmedClaimClickCount := 0
    }

    BeginClaim(startedAt := A_TickCount) {
        this.ResetTiming()
        this.TimingActive := true
        this.ClaimStartedAt := startedAt
    }

    MarkFreshTerminalFastPath() {
        if (this.TimingActive) {
            this.FreshTerminalFastPath := true
        }
    }

    MarkCashOutClick(tick := A_TickCount) {
        if (!this.TimingActive) {
            return
        }
        this.CashOutClickCount++
        if (!this.CashOutClickedAt) {
            this.CashOutClickedAt := tick
        }
    }

    MarkClaimVisible(tick := A_TickCount) {
        if (this.TimingActive && !this.ClaimVisibleAt) {
            this.ClaimVisibleAt := tick
        }
    }

    MarkConfirmedClaimClick(tick := A_TickCount) {
        if (!this.TimingActive) {
            return
        }
        this.ConfirmedClaimClickCount++
        if (!this.ClaimClickedAt) {
            this.ClaimClickedAt := tick
        }
    }

    MarkLoadCardsVisible(tick := A_TickCount) {
        if (this.TimingActive && !this.LoadCardsVisibleAt) {
            this.LoadCardsVisibleAt := tick
        }
    }

    MarkForcedAttempt() {
        if (this.TimingActive) {
            this.UsedForcedAttempt := true
        }
    }

    BuildTiming(finishedAt := A_TickCount) {
        return Map(
            "fresh_terminal_fast_path", this.FreshTerminalFastPath,
            "claim_start_to_cashout_ms", this.Duration(this.ClaimStartedAt, this.CashOutClickedAt),
            "cashout_to_claim_visible_ms", this.Duration(this.CashOutClickedAt, this.ClaimVisibleAt),
            "claim_visible_to_click_ms", this.Duration(this.ClaimVisibleAt, this.ClaimClickedAt),
            "claim_click_to_load_cards_ms", this.Duration(this.ClaimClickedAt, this.LoadCardsVisibleAt),
            "total_claim_ms", this.Duration(this.ClaimStartedAt, finishedAt),
            "used_forced_attempt", this.UsedForcedAttempt,
            "cashout_click_count", this.CashOutClickCount,
            "confirmed_claim_click_count", this.ConfirmedClaimClickCount
        )
    }

    Duration(startedAt, finishedAt) {
        return startedAt && finishedAt ? finishedAt - startedAt : ""
    }
}

ParseResumeBattleLevel(rawText) {
    raw := String(rawText)
    if !RegExMatch(raw, "i)\b(?:Battle|BattIe)\b[^A-Z0-9|]*([A-Z0-9|]+)", &tokenMatch) {
        return Map("candidate", 0, "method", "", "token", "", "raw", raw)
    }

    token := tokenMatch[1]
    if RegExMatch(token, "^\d{1,3}$") {
        candidate := Integer(token)
        return candidate >= 1 && candidate <= 201
            ? Map("candidate", candidate, "method", "exact", "token", token, "raw", raw)
            : Map("candidate", 0, "method", "", "token", token, "raw", raw)
    }

    if RegExMatch(token, "^[Tt]\d{2}$") {
        candidate := Integer("1" . SubStr(token, 2))
        return candidate >= 1 && candidate <= 201
            ? Map("candidate", candidate, "method", "fuzzy", "token", token, "raw", raw)
            : Map("candidate", 0, "method", "", "token", token, "raw", raw)
    }

    if !RegExMatch(token, "\d") {
        return Map("candidate", 0, "method", "", "token", token, "raw", raw)
    }

    normalized := ""
    for char in StrSplit(token) {
        switch char {
            case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9": normalized .= char
            case "O", "o", "Q", "q", "D", "d": normalized .= "0"
            case "I", "i", "L", "l", "|": normalized .= "1"
            case "S", "s": normalized .= "5"
            case "Z", "z": normalized .= "2"
            case "B", "b": normalized .= "8"
            case "G", "g": normalized .= "6"
            default: return Map("candidate", 0, "method", "", "token", token, "raw", raw)
        }
    }

    if !RegExMatch(normalized, "^\d{1,3}$") {
        return Map("candidate", 0, "method", "", "token", token, "raw", raw)
    }
    candidate := Integer(normalized)
    return candidate >= 1 && candidate <= 201
        ? Map("candidate", candidate, "method", "fuzzy", "token", token, "raw", raw)
        : Map("candidate", 0, "method", "", "token", token, "raw", raw)
}

class ResumeLevelConsensus {
    __New() {
        this.ExactRounds := Map()
        this.FuzzyRounds := Map()
        this.ExactRegions := Map()
        this.FuzzyRegions := Map()
        this.RoundCount := 0
    }

    ObserveRound(observations) {
        this.RoundCount++
        exactSeen := Map()
        fuzzySeen := Map()

        for observation in observations {
            candidate := observation["candidate"]
            method := observation["method"]
            if (candidate < 1 || candidate > 201 || (method != "exact" && method != "fuzzy")) {
                continue
            }

            seen := method == "exact" ? exactSeen : fuzzySeen
            rounds := method == "exact" ? this.ExactRounds : this.FuzzyRounds
            regions := method == "exact" ? this.ExactRegions : this.FuzzyRegions
            if (!seen.Has(candidate)) {
                seen[candidate] := true
                rounds[candidate] := rounds.Has(candidate) ? rounds[candidate] + 1 : 1
            }
            if (!regions.Has(candidate)) {
                regions[candidate] := Map()
            }
            regions[candidate][observation["region_index"]] := true
        }
    }

    Resolve() {
        exactEligible := []
        for candidate, rounds in this.ExactRounds {
            if (rounds >= 3 && this.RegionCount(this.ExactRegions, candidate) >= 2) {
                exactEligible.Push(candidate)
            }
        }

        if (exactEligible.Length == 1 && !this.HasCompetingSignificantExact(exactEligible[1])) {
            candidate := exactEligible[1]
            return this.ResolvedResult(candidate, "exact")
        }

        if (exactEligible.Length > 1 || this.HasAnySignificantExact()) {
            return this.UnresolvedResult()
        }

        fuzzyEligible := []
        for candidate, rounds in this.FuzzyRounds {
            if (rounds >= 5 && this.RegionCount(this.FuzzyRegions, candidate) >= 2) {
                fuzzyEligible.Push(candidate)
            }
        }
        if (fuzzyEligible.Length != 1) {
            return this.UnresolvedResult()
        }

        candidate := fuzzyEligible[1]
        candidateRounds := this.FuzzyRounds[candidate]
        for otherCandidate, otherRounds in this.FuzzyRounds {
            if (otherCandidate != candidate && otherRounds >= candidateRounds - 1) {
                return this.UnresolvedResult()
            }
        }
        return this.ResolvedResult(candidate, "fuzzy")
    }

    HasCompetingSignificantExact(selectedCandidate) {
        for candidate, rounds in this.ExactRounds {
            if (candidate != selectedCandidate
                && rounds >= 2
                && this.RegionCount(this.ExactRegions, candidate) >= 2) {
                return true
            }
        }
        return false
    }

    HasAnySignificantExact() {
        for candidate, rounds in this.ExactRounds {
            if (rounds >= 2 && this.RegionCount(this.ExactRegions, candidate) >= 2) {
                return true
            }
        }
        return false
    }

    ResolvedResult(candidate, method) {
        return Map(
            "resolved", true,
            "candidate", candidate,
            "method", method,
            "exact_rounds", this.ExactRounds.Has(candidate) ? this.ExactRounds[candidate] : 0,
            "fuzzy_rounds", this.FuzzyRounds.Has(candidate) ? this.FuzzyRounds[candidate] : 0,
            "distinct_regions", method == "exact"
                ? this.RegionCount(this.ExactRegions, candidate)
                : this.RegionCount(this.FuzzyRegions, candidate),
            "observed_candidates", this.DescribeCandidates()
        )
    }

    UnresolvedResult() {
        return Map(
            "resolved", false,
            "candidate", 0,
            "method", "",
            "exact_rounds", 0,
            "fuzzy_rounds", 0,
            "distinct_regions", 0,
            "observed_candidates", this.DescribeCandidates()
        )
    }

    RegionCount(regionMaps, candidate) {
        return regionMaps.Has(candidate) ? regionMaps[candidate].Count : 0
    }

    DescribeCandidates() {
        summary := ""
        for candidate, rounds in this.ExactRounds {
            summary .= (summary == "" ? "" : ", ") . "exact:" . candidate . "=" . rounds
        }
        for candidate, rounds in this.FuzzyRounds {
            summary .= (summary == "" ? "" : ", ") . "fuzzy:" . candidate . "=" . rounds
        }
        return summary
    }
}

class ShowdownProgress {
    __New() {
        this.Initialized := false
        this.LogicalLevel := 0
        this.ClearBattleState()
        this.ClearFinalOutcome()
        this.LastStaleLogAt := 0
        this.LastStallLogAt := 0
    }

    ResetForNewRun() {
        this.Initialized := true
        this.LogicalLevel := 1
        this.ClearBattleState()
        this.ClearFinalOutcome()
        this.LastStaleLogAt := 0
        this.LastStallLogAt := 0
    }

    InitializeFromExistingRun(candidate, status, raw := "", targetLevel := 0) {
        if (this.Initialized || candidate < 1 || candidate > 201) {
            return Map("action", "ignored", "logical_level", this.LogicalLevel, "last_completed_level", 0)
        }

        state := String(status)
        rawText := String(raw)
        this.Initialized := true
        this.LogicalLevel := candidate
        this.ClearBattleState()

        if (state == "victory" || state == "checkpoint") {
            lastCompletedLevel := candidate - 1
            this.NextBattleRequiresResultReset := true
            if (targetLevel > 0 && lastCompletedLevel >= targetLevel) {
                this.SetFinalOutcome("target_completed", lastCompletedLevel, state, rawText)
                return Map("action", "target_completed", "logical_level", candidate, "last_completed_level", lastCompletedLevel)
            }
            return Map("action", "ready_to_start", "logical_level", candidate, "last_completed_level", lastCompletedLevel)
        }

        if (state == "defeat") {
            this.ActiveBattleLevel := candidate
            this.BattleInProgress := true
            this.SetFinalOutcome("defeated", candidate, "defeat", rawText)
            return Map("action", "defeated", "logical_level", candidate, "last_completed_level", 0)
        }

        if (state == "enemy_card_defeated") {
            this.ActiveBattleLevel := candidate
            this.BattleInProgress := true
            this.ResultArmed := true
            this.BattleStartedAt := A_TickCount
            this.LastStatus := state
            return Map("action", "battle_in_progress", "logical_level", candidate, "last_completed_level", 0)
        }

        if ((state == "activity" || state == "blank") && targetLevel > 0 && candidate > targetLevel) {
            lastCompletedLevel := candidate - 1
            this.SetFinalOutcome("target_completed", lastCompletedLevel, "resume_target_already_reached", rawText)
            return Map("action", "target_completed", "logical_level", candidate, "last_completed_level", lastCompletedLevel)
        }

        return Map("action", "ready_to_start", "logical_level", candidate, "last_completed_level", 0)
    }

    BeginBattle(preClickState := "blank", preClickRaw := "") {
        if (!this.Initialized || this.BattleInProgress || this.FinalOutcome != "") {
            return Map(
                "started", false,
                "level", this.ActiveBattleLevel,
                "result_armed", this.ResultArmed,
                "pre_click_status", String(preClickState),
                "raw", String(preClickRaw)
            )
        }

        state := String(preClickState)
        this.ActiveBattleLevel := this.LogicalLevel
        this.BattleInProgress := true
        this.ResultArmed := this.NextBattleRequiresResultReset
            ? false
            : (state == "activity" || state == "enemy_card_defeated")
        this.ResultResetEvidenceCount := 0
        this.PendingTerminalState := ""
        this.PendingTerminalCount := 0
        this.BattleStartedAt := A_TickCount
        this.LastStatus := state

        return Map(
            "started", true,
            "level", this.ActiveBattleLevel,
            "result_armed", this.ResultArmed,
            "pre_click_status", state,
            "raw", String(preClickRaw)
        )
    }

    CancelBattleStart() {
        this.ActiveBattleLevel := 0
        this.BattleInProgress := false
        this.ResultArmed := false
        this.ResultResetEvidenceCount := 0
        this.PendingTerminalState := ""
        this.PendingTerminalCount := 0
        this.BattleStartedAt := 0
    }

    ObserveStatus(observedState, raw := "", targetLevel := 0) {
        state := String(observedState)
        rawText := String(raw)
        this.LastStatus := state
        result := Map(
            "action", "none",
            "state", state,
            "raw", rawText,
            "active_level", this.ActiveBattleLevel,
            "confirmation_count", 0,
            "completed_level", 0,
            "next_logical_level", this.LogicalLevel
        )

        if (!this.Initialized || !this.BattleInProgress || this.FinalOutcome != "") {
            return result
        }

        if (!this.ResultArmed) {
            if (state == "activity" || state == "enemy_card_defeated") {
                if (this.NextBattleRequiresResultReset) {
                    this.ResultResetEvidenceCount++
                    if (this.ResultResetEvidenceCount < 3) {
                        return result
                    }
                    this.NextBattleRequiresResultReset := false
                    this.ResultResetEvidenceCount := 0
                }
                this.ResultArmed := true
                this.PendingTerminalState := ""
                this.PendingTerminalCount := 0
                result["action"] := "armed"
            } else {
                this.ResultResetEvidenceCount := 0
                if (this.IsTerminalState(state)) {
                    result["action"] := "stale_terminal"
                }
            }
            return result
        }

        if (!this.IsTerminalState(state)) {
            this.PendingTerminalState := ""
            this.PendingTerminalCount := 0
            return result
        }

        if (state == this.PendingTerminalState) {
            this.PendingTerminalCount++
        } else {
            this.PendingTerminalState := state
            this.PendingTerminalCount := 1
        }
        result["confirmation_count"] := this.PendingTerminalCount

        if (this.PendingTerminalCount < 2) {
            result["action"] := "terminal_pending"
            return result
        }

        this.PendingTerminalState := ""
        this.PendingTerminalCount := 0
        this.ResultArmed := false

        if (state == "defeat") {
            this.SetFinalOutcome("defeated", this.ActiveBattleLevel, "defeat", rawText)
            result["action"] := "defeated"
            result["next_logical_level"] := this.LogicalLevel
            return result
        }

        completedLevel := this.ActiveBattleLevel
        result["completed_level"] := completedLevel
        if (targetLevel > 0 && completedLevel >= targetLevel) {
            this.LogicalLevel := completedLevel
            this.SetFinalOutcome("target_completed", completedLevel, state, rawText)
            result["action"] := "target_completed"
            result["next_logical_level"] := completedLevel
            return result
        }

        this.LogicalLevel := completedLevel + 1
        this.ActiveBattleLevel := 0
        this.BattleInProgress := false
        this.BattleStartedAt := 0
        this.NextBattleRequiresResultReset := true
        this.ResultResetEvidenceCount := 0
        result["action"] := "completed"
        result["next_logical_level"] := this.LogicalLevel
        return result
    }

    SetFinalOutcome(outcome, level, resultType, raw) {
        this.FinalOutcome := String(outcome)
        this.FinalLevel := Integer(level)
        this.FinalResultType := String(resultType)
        this.FinalRaw := String(raw)
    }

    ClearFinalOutcome() {
        this.FinalOutcome := ""
        this.FinalLevel := 0
        this.FinalResultType := ""
        this.FinalRaw := ""
    }

    ClearBattleState() {
        this.ActiveBattleLevel := 0
        this.BattleInProgress := false
        this.ResultArmed := false
        this.PendingTerminalState := ""
        this.PendingTerminalCount := 0
        this.NextBattleRequiresResultReset := false
        this.ResultResetEvidenceCount := 0
        this.BattleStartedAt := 0
        this.LastStatus := "blank"
    }

    IsTerminalState(state) {
        return state == "victory" || state == "checkpoint" || state == "defeat"
    }

    ShouldLogStale(intervalMs := 10000) {
        if (A_TickCount - this.LastStaleLogAt < intervalMs) {
            return false
        }
        this.LastStaleLogAt := A_TickCount
        return true
    }

    ShouldLogStall(intervalMs := 10000) {
        if (A_TickCount - this.LastStallLogAt < intervalMs) {
            return false
        }
        this.LastStallLogAt := A_TickCount
        return true
    }
}
