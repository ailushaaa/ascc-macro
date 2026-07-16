#Requires AutoHotkey v2.0
global CurrentLevel, LevelToStop, MACRO_STATE, IsFarming
global ShowdownTargetProgress := ShowdownProgress()
global TargetCycleMetrics := TargetCycleTiming()
global ClaimSessionState := ClaimSession()
global ClaimLifecycleListenerRegistered := RegisterClaimLifecycleListener()

ResolveClaimSource(reason) {
    reason := StrLower(String(reason))
    if (InStr(reason, "defeat")) {
        return "defeated"
    }
    if (InStr(reason, "risk")) {
        return "risk_cashout"
    }
    return "target_completed"
}

ClaimSourceAllowsFreshCashOut(claimSource) {
    return claimSource != "defeated"
}

ClaimClearWaitDecision(loadCardsVisible, repeatEnabled, timedOut) {
    if (loadCardsVisible) {
        return Map(
            "action", repeatEnabled ? "repeat_on_verified" : "repeat_off_verified",
            "end_reason", repeatEnabled ? "claimed_repeat_on" : "claimed_repeat_off",
            "claim_verified", 1,
            "next_state", repeatEnabled ? "LOADING_CARDS" : "IDLE"
        )
    }
    if (timedOut) {
        return Map(
            "action", "timeout",
            "end_reason", "abandoned_claim_clear_timeout",
            "claim_verified", 0,
            "next_state", "PREPARATION"
        )
    }
    return Map("action", "wait", "end_reason", "", "claim_verified", 0, "next_state", "CLAIMING")
}

TargetMissingUiDecision(defeatAction, loadCardsVisible, missingCount, missingLimit := 10) {
    if (defeatAction == "defeated") {
        return "claiming"
    }
    if (defeatAction == "terminal_pending") {
        return "defeat_pending"
    }
    if (loadCardsVisible) {
        return "loading_cards"
    }
    return missingCount >= missingLimit ? "recovery" : "wait"
}

RegisterClaimLifecycleListener() {
    MacroEventManager.Listen("FarmingStopped", ClearFreshTerminalClaim)
    MacroEventManager.Listen("FarmingStopped", ClearEnemyTelemetryRun)
    return true
}

ArmFreshTerminalClaim() {
    global ClaimSessionState
    ClaimSessionState.ArmFreshTerminal()
}

ClearFreshTerminalClaim(*) {
    global ClaimSessionState
    ClaimSessionState.ClearFreshTerminal()
}

ResetClaimSessionForNewRun() {
    global ClaimSessionState
    ClaimSessionState.ResetAll()
}

EmitClaimPhaseTiming() {
    global ClaimSessionState
    if (!ClaimSessionState.TimingActive || ClaimSessionState.TimingEmitted) {
        return
    }
    ClaimSessionState.TimingEmitted := true
    RunLogger.Event("claim_phase_timing", ClaimSessionState.BuildTiming())
}

BeginTargetCycleTiming() {
    global IsAutoStop, IsRiskAutoStop, TargetCycleMetrics
    ClearFreshTerminalClaim()
    if (!IsAutoStop && !IsRiskAutoStop) {
        TargetCycleMetrics.Reset()
    } else {
        TargetCycleMetrics.Disable()
    }
}

MarkTargetCycleTiming(name, once := false) {
    global TargetCycleMetrics
    if (!TargetCycleMetrics.Active) {
        return
    }
    if (once) {
        TargetCycleMetrics.MarkOnce(name)
    } else {
        TargetCycleMetrics.Mark(name)
    }
}

SetTargetCycleItemResult(result) {
    global TargetCycleMetrics
    TargetCycleMetrics.SetItemResult(result)
}

EmitTargetCycleTiming() {
    global TargetCycleMetrics
    if (!TargetCycleMetrics.Active || TargetCycleMetrics.Emitted) {
        return
    }
    TargetCycleMetrics.Emitted := true
    RunLogger.Event("target_cycle_timing", TargetCycleMetrics.BuildSummary(A_TickCount))
}

LoadCards() {
    ClearFreshTerminalClaim()
    ResetEnemyTelemetryRun()
    MarkTargetCycleTiming("card_selection_start")
    global IniFilePath
    if (CheckIfDisconnected()) {
        HandleDisconnect()
    }

    preset := TeamPresetRepository.GetActive(IniFilePath)
    if (!preset) {
        errorMessage := "No team preset is configured. Create one in the main window first."
        RunLogger.Event("card_selection_failed", Map("reason", errorMessage, "preset_id", ""))
        MarkTargetCycleTiming("card_selection_end")
        MsgBox(errorMessage, "Team Preset", "Icon!")
        return Map("success", false, "status", "missing", "error", errorMessage)
    }
    if (!preset["valid"]) {
        errorMessage := "Team preset '" preset["name"] "' is damaged: " preset["error"]
        RunLogger.Event("card_selection_failed", Map("reason", preset["error"], "preset_id", preset["id"]))
        MarkTargetCycleTiming("card_selection_end")
        MsgBox(errorMessage, "Team Preset", "Icon!")
        return Map("success", false, "status", "invalid", "error", errorMessage)
    }

    RunLogger.Event("card_selection_start", Map("source", "load_cards", "preset_id", preset["id"]))
    callbacks := Map(
        "prepare_origin", TeamPresetRuntimePrepareOrigin,
        "prepare_scroll", TeamPresetRuntimePrepareScroll,
        "scroll_down", TeamPresetRuntimeScrollDown,
        "scroll_up", TeamPresetRuntimeScrollUp,
        "click", TeamPresetRuntimeClick,
        "read_team_count", ReadLoadCardsSelectedCount,
        "sleep", TeamPresetRuntimeSleep,
        "stop", TeamPresetRuntimeShouldStop,
        "log", TeamPresetRuntimeLogAction.Bind(preset["id"]),
        "origin_event", TeamPresetRuntimeOriginEvent.Bind(preset["id"]),
        "scroll_batch", TeamPresetRuntimeScrollBatch.Bind(preset["id"]),
        "slot_event", TeamPresetRuntimeSlotEvent.Bind(preset["id"]),
        "retry_event", TeamPresetRuntimeRetryEvent.Bind(preset["id"])
    )
    result := TeamPresetExecutor.ExecuteVerified(preset["actions"], callbacks)
    result["preset_id"] := preset["id"]
    result["preset_name"] := preset["name"]
    MarkTargetCycleTiming("card_selection_end")
    if (!result["success"]) {
        RunLogger.Event("card_selection_failed", Map(
            "reason", result["error"],
            "status", result["status"],
            "preset_id", preset["id"]
        ))
        return result
    }
    RunLogger.Event("card_selection_complete", Map(
        "source", "load_cards",
        "preset_id", preset["id"],
        "action_count", result["actions_executed"]
    ))
    return result
} ; loads the cards

TeamPresetRuntimePrepareOrigin() {
    TeamPresetRuntimePrepareScroll(660, 304)
}

TeamPresetRuntimePrepareScroll(referenceX, referenceY) {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    targetHwnd := WinExist(targetWindow)
    if (!targetHwnd) {
        throw Error("Roblox client closed during card selection.")
    }
    if (WinGetID("A") != targetHwnd) {
        WinActivate(targetWindow)
        if (!WinWaitActive(targetWindow, , 1)) {
            throw Error("Could not focus Roblox before scrolling cards.")
        }
    }
    WinGetClientPos(, , &clientWidth, &clientHeight, targetWindow)
    if (clientWidth <= 0 || clientHeight <= 0) {
        throw Error("Roblox client size is invalid.")
    }
    point := ScaleClientPoint(referenceX, referenceY, clientWidth, clientHeight)
    MouseMove(point["x"], point["y"], 1)
}

TeamPresetRuntimeScrollDown(count) {
    Send("{WheelDown " count "}")
}

TeamPresetRuntimeScrollUp(count) {
    Send("{WheelUp " count "}")
}

TeamPresetRuntimeClick(referenceX, referenceY) {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if (!WinExist(targetWindow)) {
        throw Error("Roblox client closed during card selection.")
    }
    WinGetClientPos(, , &clientWidth, &clientHeight, targetWindow)
    if (clientWidth <= 0 || clientHeight <= 0) {
        throw Error("Roblox client size is invalid.")
    }
    point := ScaleClientPoint(referenceX, referenceY, clientWidth, clientHeight)
    CustomClick(point["x"], point["y"])
    MarkTargetCycleTiming("load_cards_click", true)
}

TeamPresetRuntimeSleep(milliseconds) {
    Sleep(milliseconds)
}

TeamPresetRuntimeShouldStop() {
    global IsFarming
    return !IsFarming
}

TeamPresetRuntimeLogAction(presetId, action, index) {
    fields := Map("source", "load_cards", "preset_id", presetId, "action_index", index, "type", action["type"])
    if (action["type"] == "wheel") {
        fields["direction"] := action["direction"]
        fields["count"] := action["count"]
    } else {
        fields["x"] := action["x"]
        fields["y"] := action["y"]
    }
    RunLogger.Event("card_selection_action", fields)
}

ReadLoadCardsSelectedCount() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if (!WinExist(targetWindow) || !CheckLoadCardsUI()) {
        return -1
    }
    try {
        ; The count is read from the Load Cards right panel; unparseable OCR is
        ; deliberately a hard failure so replay never proceeds over a dirty team.
        result := GameOCR.FromWindow(targetWindow, {x: 650, y: 70, w: 540, h: 430, scale: 2})
        return TeamPresetParseSelectedCount(result.Text)
    } catch Error as err {
        RunLogger.Event("team_slot_count_error", Map("error", err.Message))
        return -1
    }
}

TeamPresetRuntimeOriginEvent(presetId, status, notches) {
    RunLogger.Event("team_preset_scroll_origin", Map(
        "source", "replay",
        "preset_id", presetId,
        "status", status,
        "notches", notches
    ))
}

TeamPresetRuntimeScrollBatch(presetId, direction, count, batchIndex, remaining) {
    if (remaining > 0) {
        return
    }
    RunLogger.Event("team_preset_scroll_batch", Map(
        "preset_id", presetId,
        "direction", direction,
        "final_batch_count", count,
        "batch_count", batchIndex
    ))
}

TeamPresetRuntimeSlotEvent(presetId, phase, beforeCount, afterCount, attempt) {
    accepted := phase == "select" ? afterCount == beforeCount + 1 : afterCount == beforeCount - 1
    RunLogger.Event("team_preset_slot_transition", Map(
        "preset_id", presetId,
        "phase", phase,
        "before_count", beforeCount,
        "after_count", afterCount,
        "attempt", attempt,
        "accepted", accepted
    ))
}

TeamPresetRuntimeRetryEvent(presetId, reason, selectedCount) {
    RunLogger.Event("team_preset_clean_retry", Map(
        "preset_id", presetId,
        "reason", reason,
        "selected_count", selectedCount
    ))
}

WaitForShowdownReadyAfterEntry(loadCardsTimeoutMs := 700, showdownReadyTimeoutMs := 3000, pollIntervalMs := 60, loadCardsAlreadyGone := false) {
    global IsFarming
    startedAt := A_TickCount
    transitionStartedAt := loadCardsAlreadyGone ? startedAt : 0
    consecutiveShowdownReady := 0
    lastDisconnectCheck := 0
    Loop {
        if (!IsFarming) {
            return Map("status", "stopped", "ready", false)
        }
        if (A_TickCount - lastDisconnectCheck >= 250) {
            lastDisconnectCheck := A_TickCount
            if (CheckIfDisconnected()) {
                HandleDisconnect()
            }
        }

        if (!transitionStartedAt) {
            loadCardsVisible := CheckLoadCardsUI()
            if (!IsFarming) {
                return Map("status", "stopped", "ready", false)
            }
            if (!loadCardsVisible) {
                transitionStartedAt := A_TickCount
            } else if (A_TickCount - startedAt >= loadCardsTimeoutMs) {
                return Map("status", "load_cards_visible", "ready", false)
            }
        }

        if (transitionStartedAt) {
            showdownReady := CheckShowdownUI()
            if (!IsFarming) {
                return Map("status", "stopped", "ready", false)
            }
            if (showdownReady) {
                consecutiveShowdownReady++
                if (consecutiveShowdownReady >= 2) {
                    return Map("status", "ready", "ready", true)
                }
            } else {
                consecutiveShowdownReady := 0
            }
            if (A_TickCount - transitionStartedAt >= showdownReadyTimeoutMs) {
                return Map("status", "showdown_timeout", "ready", false)
            }
        }
        Sleep(pollIntervalMs)
    }
}

EnterShowdownBattle() {
    global IsFarming
    MarkTargetCycleTiming("enter_showdown_start")
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow) {
        return false
    }

    Loop 4 {
        if (!IsFarming) {
            return false
        }
        if (CheckIfDisconnected()) {
            HandleDisconnect()
        }
        loadCardsVisible := CheckLoadCardsUI()
        if (!IsFarming) {
            return false
        }
        if (!loadCardsVisible) {
            readiness := WaitForShowdownReadyAfterEntry(700, 3000, 60, true)
            if (readiness["ready"]) {
                ConfirmTargetProgressNewRun()
                MarkTargetCycleTiming("enter_showdown_end")
                return true
            }
            return false
        }

        WinGetClientPos(&clientX, &clientY, &clientWidth, &clientHeight, targetWindow)
        if (clientHeight / clientWidth >= 0.55) {
            battleX := Round(970 * clientWidth / 1280)
            battleY := Round(576 * clientHeight / 720)
        } else {
            battleX := Round(930 * clientWidth / 1264)
            battleY := Round(545 * clientHeight / 681)
        }

        CustomClick(battleX, battleY)
        RunLogger.Event("load_cards_battle_click", Map(
            "attempt", A_Index,
            "x", battleX,
            "y", battleY,
            "client_width", clientWidth,
            "client_height", clientHeight
        ))
        readiness := WaitForShowdownReadyAfterEntry()
        if (readiness["ready"]) {
            ConfirmTargetProgressNewRun()
            MarkTargetCycleTiming("enter_showdown_end")
            return true
        }
        if (readiness["status"] != "load_cards_visible") {
            return false
        }
    }

    return false
}

GetBattleItemSettings() {
    global IniFilePath
    return Map(
        "UseBattleItems", Integer(IniRead(IniFilePath, "BattleItems", "UseBattleItems", "0")),
        "UseHealthBoost", Integer(IniRead(IniFilePath, "BattleItems", "UseHealthBoost", "0")),
        "UseAttackBoost", Integer(IniRead(IniFilePath, "BattleItems", "UseAttackBoost", "0")),
        "UseCashProfit", Integer(IniRead(IniFilePath, "BattleItems", "UseCashProfit", "0")),
        "UseItemLuck", Integer(IniRead(IniFilePath, "BattleItems", "UseItemLuck", "0"))
    )
}

CheckBattleItemsMenu() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow) {
        return false
    }

    FocusRoblox()

    try {
        menuText := GameOCR.FromWindow(targetWindow, {x: 680, y: 215, w: 340, h: 310, scale: 2}).Text
        menuText := StrUpper(menuText)
        menuText := StrReplace(menuText, "1", "I")
        menuText := StrReplace(menuText, "|", "I")
        return InStr(menuText, "BATTLE ITEMS")
            || InStr(menuText, "HEALTH BOOST")
            || InStr(menuText, "ATTACK BOOST")
            || InStr(menuText, "CASH PROFIT")
            || InStr(menuText, "ITEM LUCK")
    } catch {
        return false
    }
}

CheckBattleItemConfirmPopup(expectedText := "") {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow) {
        return false
    }

    FocusRoblox()

    try {
        popupText := GameOCR.FromWindow(targetWindow, {x: 450, y: 290, w: 360, h: 160, scale: 2}).Text
        popupText := StrUpper(popupText)
        popupText := StrReplace(popupText, "0", "O")
        popupText := StrReplace(popupText, "1", "I")
        popupText := StrReplace(popupText, "|", "I")

        if (expectedText != "" && !InStr(popupText, StrUpper(expectedText))) {
            return false
        }

        return InStr(popupText, "USE THE")
            || InStr(popupText, "YES")
            || InStr(popupText, "POTION")
    } catch {
        return false
    }
}

ClickBattleItemConfirmYes(itemName) {
    Loop 8 {
        if (CheckBattleItemConfirmPopup()) {
            CustomClick(560, 421)
            RunLogger.Event("item_confirm_yes", Map("item", itemName, "attempt", A_Index))
            Sleep(700)
            return true
        }
        Sleep(250)
    }

    RunLogger.Event("item_missing_or_failed", Map("item", itemName, "reason", "confirm_not_detected"))
    return false
}

DenyStaleBattleItemConfirms(reason := "stale_confirm") {
    Loop 6 {
        if (!CheckBattleItemConfirmPopup()) {
            return
        }

        CustomClick(710, 421)
        RunLogger.Event("item_confirm_no", Map("reason", reason, "attempt", A_Index))
        Sleep(450)
    }
}

OpenBattleItemsMenu() {
    Loop 5 {
        if (CheckBattleItemsMenu()) {
            return true
        }

        CustomClick(950, 540)
        RunLogger.Event("item_menu_open", Map("attempt", A_Index))
        Sleep(600)
    }

    return CheckBattleItemsMenu()
}

CloseBattleItemsMenuIfOpen() {
    if (CheckBattleItemsMenu()) {
        CustomClick(950, 540)
        RunLogger.Event("item_menu_close")
        Sleep(500)
    }
}

UseSingleBattleItem(itemName, rowY, requiresCardSelect := false, confirmKeyword := "") {
    strongBattleX := 320
    strongBattleY := 335

    if (!OpenBattleItemsMenu()) {
        RunLogger.Event("item_missing_or_failed", Map("item", itemName, "reason", "menu_not_detected"))
        return false
    }

    RunLogger.Event("item_use_attempt", Map("item", itemName, "row_y", rowY))
    rowClickX := 850

    if (requiresCardSelect) {
        CustomClick(rowClickX, rowY)
        RunLogger.Event("item_row_click", Map("item", itemName, "x", rowClickX, "y", rowY, "attempt", 1))
        Sleep(700)
        RunLogger.Event("item_card_select_requested", Map("item", itemName))
        CustomClick(strongBattleX, strongBattleY)
        RunLogger.Event("item_card_selected", Map("item", itemName, "x", strongBattleX, "y", strongBattleY))
        Sleep(700)
        if (ClickBattleItemConfirmYes(itemName)) {
            RunLogger.Event("item_use_success", Map("item", itemName, "method", "card_select_confirm"))
            return true
        }
        return false
    }

    CustomClick(rowClickX, rowY)
    RunLogger.Event("item_row_click", Map("item", itemName, "x", rowClickX, "y", rowY, "attempt", 1))
    Sleep(900)

    if (ClickBattleItemConfirmYes(itemName)) {
        RunLogger.Event("item_use_success", Map("item", itemName, "method", "confirm"))
        return true
    }

    return false
}

UseSelectedBattleItems() {
    global IsFarming
    MarkTargetCycleTiming("item_setup_start")
    settings := GetBattleItemSettings()
    plan := BuildBattleItemPlan(settings)
    result := NewBattleItemSetupResult(plan)
    if (!plan["enabled"]) {
        MarkTargetCycleTiming("item_setup_end")
        SetTargetCycleItemResult(result)
        return result
    }
    if (plan["selected_count"] == 0) {
        RunLogger.Event("item_setup_skipped", Map("reason", "no_items_selected"))
        MarkTargetCycleTiming("item_setup_end")
        SetTargetCycleItemResult(result)
        return result
    }

    DenyStaleBattleItemConfirms("before_item_setup")
    MacroEventManager.Broadcast("StatusTextUpdated", "Using battle items...")
    RunLogger.Event("item_setup_start", Map("count", plan["selected_count"]))
    for item in plan["selected"] {
        if (!IsFarming) {
            result["status"] := "stopped"
            break
        }
        result["attempted_count"]++
        CloseBattleItemsMenuIfOpen()
        Sleep(300)
        if (UseSingleBattleItem(item.name, item.y, item.requiresCard, item.keyword)) {
            result["used_count"]++
        }
        Sleep(900)
    }
    CloseBattleItemsMenuIfOpen()
    if (result["status"] != "stopped") {
        result["status"] := "complete"
    }
    RunLogger.Event("item_setup_end")
    MarkTargetCycleTiming("item_setup_end")
    SetTargetCycleItemResult(result)
    return result
}

StartShowdownFight(itemSetupResult := unset) {
    global IsAutoStop, IsRiskAutoStop, IsFarming
    if (!IsAutoStop && !IsRiskAutoStop) {
        cleanupRequired := !IsSet(itemSetupResult) || itemSetupResult["cleanup_required"]
        if (cleanupRequired) {
            DenyStaleBattleItemConfirms("before_start_fight")
            CloseBattleItemsMenuIfOpen()
            Sleep(600)
        }
        if (!IsFarming || !CheckShowdownUI()) {
            return false
        }
        trustedStatus := FreshTargetBattlePreClickStatus()
        started := BeginTargetBattleClick("start_fight_click", "ahk_exe RobloxPlayerBeta.exe", trustedStatus)
        if (started) {
            Sleep(30)
        }
        return started
    }

    DenyStaleBattleItemConfirms("before_start_fight")
    CloseBattleItemsMenuIfOpen()
    Sleep(600)
    if (!IsFarming) {
        return false
    }
    CustomClick(783, 496)
    RunLogger.Event("start_fight_click", Map("x", 783, "y", 496))
    Sleep(900)
    return true
}

ClaimRewards() {
    global MACRO_STATE, IsFarming, CheckboxRepeat, CurrentLevel, LevelToStop, IsAutoStop, ForceClaimReason
    global ClaimSessionState, ReconnectInProgress
    MacroEventManager.Broadcast("StatusTextUpdated", "Goal reached! Claiming...")
    forceClaim := ForceClaimReason != ""
    claimSource := ResolveClaimSource(ForceClaimReason)
    claimStartTime := A_TickCount
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if (ClaimSourceAllowsFreshCashOut(claimSource)) {
        freshFastCashOutPending := ClaimSessionState.ConsumeFreshCashOut(
            IsFarming,
            !!WinExist(targetWindow),
            ReconnectInProgress,
            MACRO_STATE
        )
    } else {
        ClearFreshTerminalClaim()
        freshFastCashOutPending := false
    }
    ClaimSessionState.BeginClaim(claimStartTime)
    CaptureRewardSnapshot(targetWindow, CurrentLevel, "pre_claim", claimSource)
    RunLogger.Event("claim_start", Map(
        "current_level", CurrentLevel,
        "target_level", LevelToStop,
        "auto_stop", IsAutoStop,
        "force_reason", ForceClaimReason,
        "claim_source", claimSource,
        "fresh_terminal_fast_path_pending", freshFastCashOutPending
    ))
    claimFailCount := 0
    cashOutClickedAt := 0
    forcedClaimClickCount := 0
    lastDisconnectCheck := 0
    try {
        loop {
            try {
                if (!IsFarming) {
                    ClearFreshTerminalClaim()
                    MACRO_STATE := "IDLE"
                    break
                }

                if (freshFastCashOutPending) {
                    freshFastCashOutPending := false
                    if (IsFarming
                        && MACRO_STATE == "CLAIMING"
                        && !ReconnectInProgress
                        && WinExist(targetWindow)) {
                        CustomClick(782, 584)
                        clickedAt := A_TickCount
                        ClaimSessionState.MarkFreshTerminalFastPath()
                        ClaimSessionState.MarkCashOutClick(clickedAt)
                        MarkTargetCycleTiming("cashout_click", true)
                        RunLogger.Event("cash_out_click", Map(
                            "current_level", CurrentLevel,
                            "attempt", 0,
                            "fresh_terminal_fast_path", true
                        ))
                        cashOutClickedAt := clickedAt
                        claimFailCount := 0
                        Sleep(30)
                        continue
                    }
                }

                if (A_TickCount - lastDisconnectCheck >= 250) {
                    lastDisconnectCheck := A_TickCount
                    if (CheckIfDisconnected()) {
                        HandleDisconnect()
                    }
                }
                if (MaybeDismissBlockingPopups()) {
                    continue
                }

                if (!IsAutoStop && CurrentLevel <= LevelToStop && !forceClaim) {
                    MacroEventManager.Broadcast("StatusTextUpdated", "Claim blocked: current level " . CurrentLevel . "/" . LevelToStop)
                    MACRO_STATE := "FARM_LOOP"
                    break
                }

                claimButtonVisible := CheckClaimButton()
                if (!claimButtonVisible) {
                    claimFailCount++

                    if (CheckLoadCardsUI()) {
                        ClaimSessionState.MarkLoadCardsVisible()
                        MarkTargetCycleTiming("load_cards_visible")
                        EmitTargetCycleTiming()
                        RecordRiskOutcome(ForceClaimReason, CurrentLevel)
                        EmitClaimPhaseTiming()
                        RunLogger.EndRun("claimed_load_cards_detected", Map("final_level", CurrentLevel, "claim_fail_count", claimFailCount, "claim_source", claimSource))
                        CurrentLevel := 0
                        MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                        ClearFreshTerminalClaim()
                        MACRO_STATE := "LOADING_CARDS"
                        break
                    }

                    if (claimSource == "defeated") {
                        ; A defeat result already owns the final Claim button. Never
                        ; probe the Victory Cash Out coordinate while that Claim is pending.
                        if (A_TickCount - claimStartTime > 15000) {
                            EmitClaimPhaseTiming()
                            RunLogger.AbandonRun("defeat_claim_timeout", Map("last_level", CurrentLevel, "claim_source", claimSource))
                            ForceClaimReason := ""
                            ClearFreshTerminalClaim()
                            MACRO_STATE := "PREPARATION"
                            break
                        }
                        Sleep(200)
                        continue
                    }

                    if (cashOutClickedAt) {
                        cashOutElapsed := A_TickCount - cashOutClickedAt

                        if (cashOutElapsed < 900) {
                            MacroEventManager.Broadcast("StatusTextUpdated", "Waiting for claim button...")
                            Sleep(40)
                            continue
                        }

                        if (forcedClaimClickCount < 3) {
                            if (!IsFarming || ReconnectInProgress || MACRO_STATE != "CLAIMING") {
                                continue
                            }
                            MacroEventManager.Broadcast("StatusTextUpdated", "Trying final claim click...")
                            CustomClick(635, 511)
                            ClaimSessionState.MarkForcedAttempt()
                            MarkTargetCycleTiming("forced_claim_attempt")
                            forcedClaimClickCount++
                            RunLogger.Event("forced_claim_click", Map("current_level", CurrentLevel, "attempt", forcedClaimClickCount, "elapsed_ms_after_cashout", cashOutElapsed))
                            Sleep(500)
                            continue
                        }

                        if (cashOutElapsed < 8000) {
                            MacroEventManager.Broadcast("StatusTextUpdated", "Waiting for claim to finish...")
                            Sleep(200)
                            continue
                        }

                        EmitClaimPhaseTiming()
                        RunLogger.AbandonRun("claim_timeout_after_cashout", Map("last_level", CurrentLevel, "claim_fail_count", claimFailCount, "forced_claim_clicks", forcedClaimClickCount))
                        ForceClaimReason := ""
                        CurrentLevel := 0
                        MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                        ClearFreshTerminalClaim()
                        MACRO_STATE := "PREPARATION"
                        break
                    }

                    if (claimFailCount >= 4 && !CheckShowdownUI()) {
                        EmitClaimPhaseTiming()
                        RunLogger.AbandonRun("claim_ui_missing", Map("last_level", CurrentLevel, "claim_fail_count", claimFailCount))
                        ForceClaimReason := ""
                        ClearFreshTerminalClaim()
                        MACRO_STATE := "PREPARATION"
                        break
                    }

                    if (claimFailCount >= 6 || A_TickCount - claimStartTime > 15000) {
                        EmitClaimPhaseTiming()
                        RunLogger.AbandonRun("claim_timeout", Map("last_level", CurrentLevel, "claim_fail_count", claimFailCount))
                        ForceClaimReason := ""
                        ClearFreshTerminalClaim()
                        MACRO_STATE := "PREPARATION"
                        break
                    }

                    if (!IsFarming || ReconnectInProgress || MACRO_STATE != "CLAIMING") {
                        continue
                    }
                    CustomClick(782, 584)
                    cashOutClickedAt := A_TickCount
                    ClaimSessionState.MarkCashOutClick(cashOutClickedAt)
                    MarkTargetCycleTiming("cashout_click", true)
                    RunLogger.Event("cash_out_click", Map("current_level", CurrentLevel, "attempt", claimFailCount))
                    claimFailCount := 0
                } else {
                    ClaimSessionState.MarkClaimVisible()
                    if (!IsFarming || ReconnectInProgress || MACRO_STATE != "CLAIMING") {
                        continue
                    }
                    CustomClick(635, 511)
                    claimClickedAt := A_TickCount
                    ClaimSessionState.MarkConfirmedClaimClick(claimClickedAt)
                    MarkTargetCycleTiming("claim_click", true)
                    RunLogger.Event("claim_click", Map("current_level", CurrentLevel, "claim_source", claimSource))
                    Highlight()
                    ToolTip()

                    MacroEventManager.Broadcast("StatusTextUpdated", "Waiting for UI to clear...")
                    waitStart := A_TickCount
                    claimFinished := false
                    Loop {
                        if (!IsFarming) {
                            ClearFreshTerminalClaim()
                            MACRO_STATE := "IDLE"
                            claimFinished := true
                            break
                        }

                        if (A_TickCount - lastDisconnectCheck >= 250) {
                            lastDisconnectCheck := A_TickCount
                            if (CheckIfDisconnected()) {
                                HandleDisconnect()
                            }
                        }

                        claimClearDecision := ClaimClearWaitDecision(
                            CheckLoadCardsUI(),
                            CheckboxRepeat.Value != 0,
                            A_TickCount - waitStart > 8000
                        )

                        if (claimClearDecision["action"] == "repeat_off_verified") {
                            ClaimSessionState.MarkLoadCardsVisible()
                            MarkTargetCycleTiming("load_cards_visible")
                            IsFarming := false
                            ClearFreshTerminalClaim()
                            MACRO_STATE := "IDLE"
                            RecordRiskOutcome(ForceClaimReason, CurrentLevel)
                            EmitTargetCycleTiming()
                            EmitClaimPhaseTiming()
                            RunLogger.EndRun(claimClearDecision["end_reason"], Map(
                                "final_level", CurrentLevel,
                                "claim_source", claimSource,
                                "claim_verified", claimClearDecision["claim_verified"]
                            ))
                            ForceClaimReason := ""
                            MacroEventManager.Broadcast("FarmingStopped")
                            claimFinished := true
                            break
                        }

                        if (claimClearDecision["action"] == "repeat_on_verified") {
                            ClaimSessionState.MarkLoadCardsVisible()
                            finalLevel := CurrentLevel
                            MarkTargetCycleTiming("load_cards_visible")
                            EmitTargetCycleTiming()
                            CurrentLevel := 0
                            MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                            RecordRiskOutcome(ForceClaimReason, finalLevel)
                            EmitClaimPhaseTiming()
                            RunLogger.EndRun(claimClearDecision["end_reason"], Map("final_level", finalLevel, "claim_source", claimSource))
                            ForceClaimReason := ""
                            ClearFreshTerminalClaim()
                            MACRO_STATE := "LOADING_CARDS"
                            claimFinished := true
                            break
                        }

                        if (claimClearDecision["action"] == "timeout") {
                            EmitClaimPhaseTiming()
                            RunLogger.AbandonRun("claim_clear_timeout", Map("last_level", CurrentLevel))
                            ForceClaimReason := ""
                            CurrentLevel := 0
                            MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                            ClearFreshTerminalClaim()
                            MACRO_STATE := "PREPARATION"
                            claimFinished := true
                            break
                        }

                        Sleep(40)
                    }
                    if (claimFinished) {
                        break
                    }
                }
            } catch Error as err {
                if (err.Message == "GameReconnected") {
                    ClearFreshTerminalClaim()
                    throw err
                }
                Sleep(500)
            }

            Sleep(20)
        }
    } finally {
        EmitClaimPhaseTiming()
    }
}

CheckAutoStopPixel() {
    checkX := 280
    checkY := 399
    targetColor := "0xFF3C3C"
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"

    if WinExist(targetWindow) {
        try {
            currentColor := PixelGetColor(checkX, checkY)
            return (StrUpper(currentColor) == StrUpper(targetColor))
        } catch Error as e {
            ; Optional: log the error for debugging
            MsgBox "PixelGetColor failed: " e.Message
            return false
        }
    }
    return false
}

CheckNextButtonText() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"

    if !WinExist(targetWindow) {
        return false
    }

    nextText := GameOCR.FromWindow(targetWindow, {x: 720, y: 455, w: 140, h: 85}).Text
    nextText := StrUpper(nextText)
    nextText := StrReplace(nextText, "3", "E")
    nextText := StrReplace(nextText, "×", "X")

    return InStr(nextText, "NEXT") || InStr(nextText, "NEX") || InStr(nextText, "EXT")
}

CheckNextBattleButton() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"

    if !WinExist(targetWindow) {
        return false
    }

    try {
        ; Sample green background points around NEXT BATTLE, avoiding the white text.
        greenHits := 0
        points := [
            [710, 518], [865, 518],
            [710, 540], [865, 540],
            [725, 545], [850, 545],
            [790, 545]
        ]

        for point in points {
            color := PixelGetColor(point[1], point[2])
            red := Integer("0x" . SubStr(color, 3, 2))
            green := Integer("0x" . SubStr(color, 5, 2))
            blue := Integer("0x" . SubStr(color, 7, 2))

            if (green > 120 && red < 140 && blue < 140) {
                greenHits++
            }
        }

        return (greenHits >= 3)
    } catch {
        return false
    }
}

CheckBossBattleButton() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"

    if !WinExist(targetWindow) {
        return false
    }

    try {
        buttonText := GameOCR.FromWindow(targetWindow, {x: 690, y: 500, w: 220, h: 65, scale: 2}).Text
        buttonText := StrUpper(buttonText)
        buttonText := StrReplace(buttonText, "8", "B")
        buttonText := StrReplace(buttonText, "0", "O")
        buttonText := StrReplace(buttonText, "5", "S")

        return InStr(buttonText, "BOSS") || InStr(buttonText, "B0SS")
    } catch {
        return false
    }
}

CheckShowdownVictoryText() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"

    if !WinExist(targetWindow) {
        return false
    }

    try {
        victoryText := GameOCR.FromWindow(targetWindow, {x: 350, y: 445, w: 520, h: 80, scale: 2}).Text
        victoryText := StrUpper(victoryText)
        victoryText := StrReplace(victoryText, "1", "I")
        victoryText := StrReplace(victoryText, "|", "I")

        return InStr(victoryText, "VICTORY") || InStr(victoryText, "VICTOR")
    } catch {
        return false
    }
}

CheckShowdownDefeatText() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"

    if !WinExist(targetWindow) {
        return false
    }

    try {
        ; Only scan the large final overlay title. The normal battle text can say
        ; "Enemy card was defeated", which must not be treated as a lost run.
        resultText := GameOCR.FromWindow(targetWindow, {x: 420, y: 240, w: 430, h: 85, scale: 2}).Text
        resultText := StrUpper(resultText)
        resultText := StrReplace(resultText, "0", "O")
        resultText := StrReplace(resultText, "1", "I")
        resultText := StrReplace(resultText, "|", "I")

        return InStr(resultText, "DEFEATED")
            || InStr(resultText, "DEFEAT!")
    } catch {
        return false
    }
}

ReadShowdownBattleStatus(targetWindow) {
    if !WinExist(targetWindow) {
        return Map("state", "blank", "raw", "", "normalized", "")
    }

    try {
        rawText := GameOCR.FromWindow(targetWindow, {x: 350, y: 445, w: 520, h: 80, scale: 2}).Text
        return ClassifyShowdownBattleStatus(rawText)
    } catch {
        return Map("state", "blank", "raw", "", "normalized", "")
    }
}

ReadTargetBattleStatus(targetWindow, checkDefeat := true) {
    status := ReadShowdownBattleStatus(targetWindow)
    if (checkDefeat && CheckShowdownDefeatText()) {
        status["state"] := "defeat"
        status["raw"] := "DEFEATED"
        status["normalized"] := "DEFEATED"
    }
    return status
}

ConfirmTargetProgressNewRun() {
    global IsAutoStop, IsRiskAutoStop, CurrentLevel, ShowdownTargetProgress
    if (IsAutoStop || IsRiskAutoStop) {
        return
    }

    ResetClaimSessionForNewRun()
    ShowdownTargetProgress.ResetForNewRun()
    MarkTargetCycleTiming("progress_reset")
    CurrentLevel := ShowdownTargetProgress.LogicalLevel
    MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
    RunLogger.Event("target_progress_reset", Map("logical_level", CurrentLevel))
}

ShouldLogResumeObservation(key, intervalMs := 30000) {
    static lastLoggedAt := Map()
    if (lastLoggedAt.Has(key) && A_TickCount - lastLoggedAt[key] < intervalMs) {
        return false
    }
    lastLoggedAt[key] := A_TickCount
    return true
}

ShouldLogResumeUnresolved(intervalMs := 15000) {
    static lastLoggedAt := 0
    if (lastLoggedAt > 0 && A_TickCount - lastLoggedAt < intervalMs) {
        return false
    }
    lastLoggedAt := A_TickCount
    return true
}

ReadResumeBattleLevelConsensus(targetWindow, timeoutMs := 10000) {
    global IsFarming
    regions := [
        {x: 245, y: 195, w: 300, h: 55},
        {x: 230, y: 175, w: 330, h: 80},
        {x: 255, y: 205, w: 220, h: 35},
        {x: 240, y: 185, w: 360, h: 75}
    ]
    consensus := ResumeLevelConsensus()
    startedAt := A_TickCount

    while (IsFarming && A_TickCount - startedAt < timeoutMs) {
        observations := []
        for regionIndex, region in regions {
            if (!IsFarming) {
                break
            }

            rawText := ""
            try {
                rawText := GameOCR.FromWindow(targetWindow, {
                    x: region.x,
                    y: region.y,
                    w: region.w,
                    h: region.h,
                    scale: 2
                }).Text
            } catch {
                rawText := ""
            }

            parsed := ParseResumeBattleLevel(rawText)
            if (parsed["candidate"] == 0) {
                continue
            }

            observation := Map(
                "region_index", regionIndex,
                "raw", rawText,
                "candidate", parsed["candidate"],
                "method", parsed["method"]
            )
            observations.Push(observation)
            logKey := regionIndex . "|" . parsed["candidate"] . "|" . parsed["method"] . "|" . rawText
            if (ShouldLogResumeObservation(logKey)) {
                RunLogger.Event("target_resume_level_observed", Map(
                    "region_index", regionIndex,
                    "raw", rawText,
                    "candidate", parsed["candidate"],
                    "method", parsed["method"]
                ))
            }
        }

        consensus.ObserveRound(observations)
        resolution := consensus.Resolve()
        if (resolution["resolved"]) {
            resolution["elapsed_ms"] := A_TickCount - startedAt
            return resolution
        }
        Sleep(200)
    }

    resolution := consensus.Resolve()
    resolution["elapsed_ms"] := A_TickCount - startedAt
    return resolution
}

InitializeTargetProgressFromExistingRun(targetWindow) {
    global CurrentLevel, LevelToStop, IsFarming, MACRO_STATE, ForceClaimReason, ShowdownTargetProgress
    if (ShowdownTargetProgress.Initialized || !IsFarming) {
        return ShowdownTargetProgress.Initialized
    }

    resolution := ReadResumeBattleLevelConsensus(targetWindow)
    if (!IsFarming) {
        return false
    }
    if (!resolution["resolved"]) {
        if (ShouldLogResumeUnresolved()) {
            RunLogger.Event("target_resume_level_unresolved", Map(
                "elapsed_ms", resolution["elapsed_ms"],
                "observed_candidates", resolution["observed_candidates"]
            ))
        }
        MacroEventManager.Broadcast("StatusTextUpdated", "Waiting for a reliable Battle level...")
        return false
    }

    status := ReadTargetBattleStatus(targetWindow)
    if (!IsFarming) {
        return false
    }
    initialized := ShowdownTargetProgress.InitializeFromExistingRun(
        resolution["candidate"],
        status["state"],
        status["raw"],
        LevelToStop
    )
    resumeCompletedLevel := ResumeEnemyTelemetryLevel(resolution["candidate"], status["state"])
    if (resumeCompletedLevel > 0
        && resumeCompletedLevel == initialized.Get("last_completed_level", 0)) {
        CaptureEnemyWaveSnapshot(resumeCompletedLevel, "resume_terminal", status["state"], targetWindow)
        if (!IsFarming) {
            return false
        }
        if (CheckIfDisconnected()) {
            HandleDisconnect()
            return false
        }
    }
    CurrentLevel := ShowdownTargetProgress.LogicalLevel
    MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
    RunLogger.Event("target_resume_level_resolved", Map(
        "logical_level", CurrentLevel,
        "method", resolution["method"],
        "exact_rounds", resolution["exact_rounds"],
        "fuzzy_rounds", resolution["fuzzy_rounds"],
        "distinct_regions", resolution["distinct_regions"]
    ))

    if (initialized["action"] == "target_completed") {
        ClearFreshTerminalClaim()
        CurrentLevel := ShowdownTargetProgress.FinalLevel
        MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
        ForceClaimReason := "target_battle_completed"
        RunLogger.Event("target_battle_completed", Map(
            "completed_level", ShowdownTargetProgress.FinalLevel,
            "target_level", LevelToStop,
            "result_type", ShowdownTargetProgress.FinalResultType,
            "raw", ShowdownTargetProgress.FinalRaw
        ))
        ArmFreshTerminalClaim()
        MACRO_STATE := "CLAIMING"
        return true
    }

    if (initialized["action"] == "defeated") {
        TransitionTargetDefeatToClaim(targetWindow, "resume")
        return true
    }

    if (initialized["action"] == "battle_in_progress") {
        MacroEventManager.Broadcast("StatusTextUpdated", "Resumed Battle " . CurrentLevel . "; waiting for result...")
        return true
    }

    BeginNextTargetBattle(targetWindow, status)
    return true
}

BeginTargetBattleClick(clickEvent, targetWindow := "ahk_exe RobloxPlayerBeta.exe", preClickStatus := unset) {
    global IsFarming, LevelToStop, ShowdownTargetProgress
    if (!IsFarming || !ShowdownTargetProgress.Initialized || ShowdownTargetProgress.BattleInProgress || ShowdownTargetProgress.FinalOutcome != "") {
        return false
    }

    if (!IsSet(preClickStatus)) {
        preClickStatus := ReadTargetBattleStatus(targetWindow)
    }
    if (!IsFarming) {
        return false
    }
    if (!IsFarming || ShowdownTargetProgress.BattleInProgress || ShowdownTargetProgress.FinalOutcome != "") {
        return false
    }
    started := ShowdownTargetProgress.BeginBattle(preClickStatus["state"], preClickStatus["raw"])
    if (!started["started"]) {
        return false
    }

    if (!IsFarming) {
        ShowdownTargetProgress.CancelBattleStart()
        return false
    }
    clickCompleted := false
    try {
        CustomClick(783, 496)
        clickCompleted := true
        MarkTargetCycleTiming("first_battle_started", true)
        RunLogger.Event("battle_started", Map(
            "level", started["level"],
            "pre_click_status", started["pre_click_status"]
        ))
        RunLogger.Event(clickEvent, Map(
            "x", 783,
            "y", 496,
            "level", started["level"],
            "target_level", LevelToStop
        ))

        if (started["result_armed"]) {
            RunLogger.Event("battle_result_armed", Map(
                "level", started["level"],
                "observed_state", started["pre_click_status"],
                "raw", started["raw"]
            ))
        }
    } catch Error as err {
        if (!clickCompleted) {
            ShowdownTargetProgress.CancelBattleStart()
        }
        throw err
    }
    return true
}

BeginNextTargetBattle(targetWindow, preClickStatus := unset) {
    global IsFarming
    if (!IsFarming) {
        return false
    }
    if (IsSet(preClickStatus)) {
        return BeginTargetBattleClick("next_click", targetWindow, preClickStatus)
    }
    return BeginTargetBattleClick("next_click", targetWindow)
}

ExtractShowdownLevel(scanned_text) {
    normalizedText := scanned_text
    normalizedText := StrReplace(normalizedText, "S", "5")
    normalizedText := StrReplace(normalizedText, "s", "5")
    normalizedText := StrReplace(normalizedText, "O", "0")
    normalizedText := StrReplace(normalizedText, "T", "7")
    normalizedText := StrReplace(normalizedText, "t", "7")
    normalizedText := StrReplace(normalizedText, "I", "l")
    normalizedText := StrReplace(normalizedText, "|", "l")

    if RegExMatch(normalizedText, "i)\bBatt\w*\D+(\d{1,3})\b", &battleMatch) {
        return battleMatch[1]
    }

    digitText := scanned_text
    digitText := StrReplace(digitText, "S", "5")
    digitText := StrReplace(digitText, "s", "5")
    digitText := StrReplace(digitText, "O", "0")
    digitText := StrReplace(digitText, "T", "7")
    digitText := StrReplace(digitText, "t", "7")
    digitText := StrReplace(digitText, "I", "1")
    digitText := StrReplace(digitText, "l", "1")
    digitText := StrReplace(digitText, "i", "1")

    if RegExMatch(digitText, "\b\d{1,3}\b", &fallbackMatch) {
        return fallbackMatch[0]
    }

    return ""
}

ReadCurrentShowdownLevel(targetWindow, &ocrText) {
    regions := [
        {x: 245, y: 195, w: 300, h: 55},
        {x: 230, y: 175, w: 330, h: 80},
        {x: 255, y: 205, w: 220, h: 35},
        {x: 240, y: 185, w: 360, h: 75}
    ]

    for region in regions {
        candidateText := GameOCR.FromWindow(targetWindow, {x: region.x, y: region.y, w: region.w, h: region.h, scale: 2}).Text
        levelText := ExtractShowdownLevel(candidateText)
        if (levelText != "") {
            ocrText := candidateText
            return levelText
        }
    }

    ocrText := GameOCR.FromWindow(targetWindow, {x: regions[1].x, y: regions[1].y, w: regions[1].w, h: regions[1].h, scale: 2}).Text
    return ""
}

LogTrainingSnapshot(targetWindow, level, phase) {
    if (!RunLogger.Enabled("Basic") || !WinExist(targetWindow)) {
        return
    }

    try {
        battleText := GameOCR.FromWindow(targetWindow, {x: 245, y: 195, w: 300, h: 55, scale: 2}).Text
        teamText := GameOCR.FromWindow(targetWindow, {x: 260, y: 275, w: 380, h: 190, scale: 2}).Text
        enemyText := GameOCR.FromWindow(targetWindow, {x: 670, y: 245, w: 360, h: 225, scale: 2}).Text
        rewardText := GameOCR.FromWindow(targetWindow, {x: 250, y: 505, w: 420, h: 115, scale: 2}).Text
        actionText := GameOCR.FromWindow(targetWindow, {x: 360, y: 470, w: 520, h: 85, scale: 2}).Text

        RunLogger.EventAt("Basic", "training_snapshot", Map(
            "level", level,
            "phase", phase,
            "battle_raw", battleText,
            "team_raw", teamText,
            "enemy_raw", enemyText,
            "reward_raw", rewardText,
            "action_raw", actionText,
            "next_button", CheckNextBattleButton(),
            "boss_button", CheckBossBattleButton(),
            "victory", CheckShowdownVictoryText()
        ))
    } catch Error as err {
        RunLogger.EventAt("Basic", "training_snapshot_error", Map("level", level, "phase", phase, "error", err.Message))
    }
}

CaptureRewardSnapshot(targetWindow, level, phase, claimSource := "") {
    if (!RunLogger.Enabled("Basic") || !WinExist(targetWindow)) {
        return false
    }
    try {
        rewardText := GameOCR.FromWindow(targetWindow, {x: 250, y: 505, w: 420, h: 115, scale: 2}).Text
        actionText := GameOCR.FromWindow(targetWindow, {x: 360, y: 470, w: 520, h: 85, scale: 2}).Text
        RunLogger.EventAt("Basic", "training_snapshot", Map(
            "level", Integer(level),
            "phase", phase,
            "claim_source", claimSource,
            "snapshot_kind", "reward_only",
            "battle_raw", "",
            "team_raw", "",
            "enemy_raw", "",
            "reward_raw", rewardText,
            "action_raw", actionText,
            "next_button", "",
            "boss_button", "",
            "victory", ""
        ))
        return true
    } catch Error as err {
        RunLogger.EventAt("Basic", "training_snapshot_error", Map(
            "level", Integer(level),
            "phase", phase,
            "snapshot_kind", "reward_only",
            "error", err.Message
        ))
        return false
    }
}

TransitionTargetDefeatToClaim(targetWindow, transitionSource := "live") {
    global CurrentLevel, MACRO_STATE, ForceClaimReason, ShowdownTargetProgress
    ClearFreshTerminalClaim()
    CurrentLevel := ShowdownTargetProgress.FinalLevel
    MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
    ForceClaimReason := "defeat_text_seen"
    CaptureRewardSnapshot(targetWindow, CurrentLevel, "defeat_before_claim", "defeated")
    RunLogger.Event("battle_defeated", Map(
        "active_level", ShowdownTargetProgress.FinalLevel,
        "raw", ShowdownTargetProgress.FinalRaw,
        "transition_source", transitionSource,
        "claim_source", "defeated"
    ))
    MACRO_STATE := "CLAIMING"
    return true
}

ShouldRejectLevelRegression(observedLevel, lastReliableLevel, rawText) {
    static rejectedLevel := 0
    static rejectedCount := 0
    static rejectedSince := 0

    if (lastReliableLevel < 20) {
        rejectedLevel := 0
        rejectedCount := 0
        rejectedSince := 0
        return false
    }

    if (observedLevel >= lastReliableLevel - 5) {
        rejectedLevel := 0
        rejectedCount := 0
        rejectedSince := 0
        return false
    }

    if (CheckLoadCardsUI()) {
        rejectedLevel := 0
        rejectedCount := 0
        rejectedSince := 0
        return false
    }

    if (observedLevel == rejectedLevel) {
        rejectedCount++
    } else {
        rejectedLevel := observedLevel
        rejectedCount := 1
        rejectedSince := A_TickCount
    }

    if (rejectedCount >= 18 && A_TickCount - rejectedSince > 4500) {
        RunLogger.Event("ocr_regression_accepted_after_repeat", Map(
            "observed_level", observedLevel,
            "last_reliable_level", lastReliableLevel,
            "repeat_count", rejectedCount,
            "elapsed_ms", A_TickCount - rejectedSince,
            "raw", rawText
        ))
        rejectedLevel := 0
        rejectedCount := 0
        rejectedSince := 0
        return false
    }

    RunLogger.Event("ocr_regression_rejected", Map(
        "observed_level", observedLevel,
        "last_reliable_level", lastReliableLevel,
        "repeat_count", rejectedCount,
        "raw", rawText
    ))
    return true
}

LogFarmStall(targetWindow, lastReliableLevel, blindClickCount, reason) {
    if (!RunLogger.Enabled("Basic")) {
        return
    }

    RunLogger.Event("farm_stall", Map(
        "last_reliable_level", lastReliableLevel,
        "blind_count", blindClickCount,
        "reason", reason,
        "next_button", CheckNextBattleButton(),
        "boss_button", CheckBossBattleButton(),
        "claim_button", CheckClaimButton(),
        "victory", CheckShowdownVictoryText(),
        "defeat", CheckShowdownDefeatText()
    ))
    LogTrainingSnapshot(targetWindow, lastReliableLevel, "farm_stall_" reason)
}

GetTimingProfile() {
    global SpeedProfile, IniFilePath
    profile := SpeedProfile
    if (profile == "") {
        profile := IniRead(IniFilePath, "Settings", "SpeedProfile", "Balanced")
    }

    switch profile {
        case "Fast":
            return Map("fast_stability", 60, "stop_stability", 260, "ocr_interval", 90, "click_cooldown", 80, "blind_cooldown", 650, "ui_missing_sleep", 1800, "stall_ms", 11000)
        case "Safe":
            return Map("fast_stability", 130, "stop_stability", 500, "ocr_interval", 170, "click_cooldown", 170, "blind_cooldown", 1150, "ui_missing_sleep", 3000, "stall_ms", 18000)
        default:
            return Map("fast_stability", 80, "stop_stability", 350, "ocr_interval", 120, "click_cooldown", 120, "blind_cooldown", 900, "ui_missing_sleep", 2500, "stall_ms", 15000)
    }
}

ParseShortNumber(rawValue) {
    text := String(rawValue)
    text := StrReplace(text, "O", "0")
    text := StrReplace(text, "o", "0")
    text := StrReplace(text, "I", "1")
    text := StrReplace(text, "l", "1")
    text := StrReplace(text, ",", ".")
    text := StrReplace(text, "•", ".")

    if !RegExMatch(text, "i)(\d+(?:\.\d+)?)\s*(K|M|B|T|QD|QN)?", &numberMatch) {
        return ""
    }

    value := Float(numberMatch[1])
    unit := StrUpper(numberMatch[2])
    switch unit {
        case "K":
            return value * 1000
        case "M":
            return value * 1000000
        case "B":
            return value * 1000000000
        case "T":
            return value * 1000000000000
        case "QD":
            return value * 1000000000000000
        case "QN":
            return value * 1000000000000000000
        default:
            return value
    }
}

ReadRiskStats(targetWindow) {
    stats := Map("strong_hp_ratio", "", "strong_hp_max", "", "enemy_atk_sum", "", "enemy_atk_max", "", "team_raw", "", "enemy_raw", "")
    if !WinExist(targetWindow) {
        return stats
    }

    try {
        teamText := GameOCR.FromWindow(targetWindow, {x: 260, y: 275, w: 380, h: 190, scale: 2}).Text
        enemyText := GameOCR.FromWindow(targetWindow, {x: 670, y: 245, w: 360, h: 225, scale: 2}).Text
        stats["team_raw"] := teamText
        stats["enemy_raw"] := enemyText

        pos := 1
        bestMaxHp := 0
        bestRatio := ""
        while RegExMatch(teamText, "i)([0-9OIl.,•]+)\s*(K|M|B|T|QD|QN)?\s*/\s*([0-9OIl.,•]+)\s*(K|M|B|T|QD|QN)?", &hpMatch, pos) {
            currentHp := ParseShortNumber(hpMatch[1] hpMatch[2])
            maxHp := ParseShortNumber(hpMatch[3] hpMatch[4])
            if (currentHp != "" && maxHp != "" && maxHp > bestMaxHp) {
                bestMaxHp := maxHp
                bestRatio := currentHp / maxHp
            }
            pos := hpMatch.Pos + hpMatch.Len
        }

        pos := 1
        atkSum := 0
        atkMax := 0
        while RegExMatch(enemyText, "i)ATK\s*([0-9OIl.,•]+)\s*(K|M|B|T|QD|QN)?", &atkMatch, pos) {
            atkValue := ParseShortNumber(atkMatch[1] atkMatch[2])
            if (atkValue != "") {
                atkSum += atkValue
                atkMax := Max(atkMax, atkValue)
            }
            pos := atkMatch.Pos + atkMatch.Len
        }

        stats["strong_hp_ratio"] := bestRatio
        stats["strong_hp_max"] := bestMaxHp ? bestMaxHp : ""
        stats["enemy_atk_sum"] := atkSum ? atkSum : ""
        stats["enemy_atk_max"] := atkMax ? atkMax : ""
    } catch Error as err {
        RunLogger.Event("risk_stats_error", Map("error", err.Message))
    }

    return stats
}

GetRiskSetting(name, defaultValue) {
    global IniFilePath
    return IniRead(IniFilePath, "RiskAuto", name, defaultValue)
}

IsHpFillColor(color) {
    red := Integer("0x" . SubStr(color, 3, 2))
    green := Integer("0x" . SubStr(color, 5, 2))
    blue := Integer("0x" . SubStr(color, 7, 2))

    ; Filled HP can be green/yellow/red. Empty bar is dark/desaturated.
    bright := Max(red, green, blue)
    spread := bright - Min(red, green, blue)
    return (bright >= 120 && spread >= 45)
}

IsHpOverlayColor(color) {
    red := Integer("0x" . SubStr(color, 3, 2))
    green := Integer("0x" . SubStr(color, 5, 2))
    blue := Integer("0x" . SubStr(color, 7, 2))

    bright := Max(red, green, blue)
    spread := bright - Min(red, green, blue)
    return (bright >= 170 && spread <= 35)
}

CheckRiskHpPixelGuard() {
    ratio := Float(GetRiskSetting("RiskHpRatio", "0.18"))
    ratio := Max(0.05, Min(0.5, ratio))

    ; Client coordinates for the first/strong card HP bar at 1280x720.
    barStartX := Integer(GetRiskSetting("RiskHpBarStartX", "273"))
    barEndX := Integer(GetRiskSetting("RiskHpBarEndX", "365"))
    barY := Integer(GetRiskSetting("RiskHpBarY", "407"))
    thresholdX := barStartX + Round((barEndX - barStartX) * ratio)

    try {
        filledHits := 0
        overlayHits := 0
        samplePoints := [
            [thresholdX, barY - 8],
            [thresholdX, barY],
            [thresholdX, barY - 2],
            [thresholdX, barY + 4],
            [thresholdX + 6, barY - 8],
            [thresholdX + 6, barY + 4]
        ]

        sampled := []
        colorsText := ""
        for point in samplePoints {
            color := PixelGetColor(point[1], point[2])
            sampled.Push(color)
            colorsText .= (colorsText == "" ? "" : "|") color
            if (IsHpFillColor(color)) {
                filledHits++
            } else if (IsHpOverlayColor(color)) {
                overlayHits++
            }
        }

        isLow := (filledHits == 0 && overlayHits < 2)
        return Map(
            "low", isLow,
            "ratio", ratio,
            "x", thresholdX,
            "y", barY,
            "filled_hits", filledHits,
            "overlay_hits", overlayHits,
            "colors", colorsText
        )
    } catch Error as err {
        RunLogger.Event("risk_hp_pixel_error", Map("error", err.Message))
        return Map("low", false, "ratio", ratio, "x", thresholdX, "y", barY, "filled_hits", "", "overlay_hits", "", "colors", "")
    }
}

GetLastDefeatLevel() {
    global IniFilePath
    return Integer(IniRead(IniFilePath, "RiskAuto", "LastDefeatLevel", "0"))
}

RecordRiskOutcome(reason, finalLevel) {
    global IniFilePath
    if (InStr(reason, "defeat")) {
        if (finalLevel > 0) {
            IniWrite(finalLevel, IniFilePath, "RiskAuto", "LastDefeatLevel")
            RunLogger.Event("risk_history_updated", Map("last_defeat_level", finalLevel, "reason", reason))
        }
    }
}

RiskAutoShouldClaim(stableLevel, targetWindow, logSnapshot := false) {
    global IsRiskAutoStop, LevelToStop, RiskAutoLowHpPending, RiskAutoLowHpPendingLevel
    if (!IsRiskAutoStop) {
        return false
    }

    nextVisible := CheckNextBattleButton()
    bossVisible := CheckBossBattleButton()

    hpPixel := CheckRiskHpPixelGuard()
    lastDefeatLevel := GetLastDefeatLevel()

    if (logSnapshot || hpPixel["low"]) {
        stats := ReadRiskStats(targetWindow)
        RunLogger.EventAt("Analytics", "risk_snapshot", Map(
            "level", stableLevel,
            "target_level", LevelToStop,
            "strong_hp_ratio", stats["strong_hp_ratio"],
            "strong_hp_max", stats["strong_hp_max"],
            "enemy_atk_sum", stats["enemy_atk_sum"],
            "enemy_atk_max", stats["enemy_atk_max"],
            "last_defeat_level", lastDefeatLevel,
            "hp_pixel_low", hpPixel["low"],
            "hp_pixel_ratio", hpPixel["ratio"],
            "hp_pixel_x", hpPixel["x"],
            "hp_pixel_y", hpPixel["y"],
            "hp_pixel_filled_hits", hpPixel["filled_hits"],
            "hp_pixel_overlay_hits", hpPixel["overlay_hits"],
            "hp_pixel_colors", hpPixel["colors"],
            "next_button", nextVisible,
            "boss_button", bossVisible,
            "team_raw", stats["team_raw"],
            "enemy_raw", stats["enemy_raw"]
        ))
    }

    if (hpPixel["low"] && !RiskAutoLowHpPending) {
        RiskAutoLowHpPending := true
        RiskAutoLowHpPendingLevel := stableLevel
        RunLogger.Event("risk_low_hp_pending", Map("level", stableLevel, "hp_pixel_ratio", hpPixel["ratio"], "hp_pixel_x", hpPixel["x"], "hp_pixel_y", hpPixel["y"], "hp_pixel_filled_hits", hpPixel["filled_hits"], "hp_pixel_overlay_hits", hpPixel["overlay_hits"], "hp_pixel_colors", hpPixel["colors"]))
    }

    if (RiskAutoLowHpPending && stableLevel > RiskAutoLowHpPendingLevel) {
        RunLogger.Event("claim_reason", Map("reason", "risk_auto_low_hp_after_battle", "level", stableLevel, "pending_level", RiskAutoLowHpPendingLevel, "hp_pixel_ratio", hpPixel["ratio"], "hp_pixel_x", hpPixel["x"], "hp_pixel_y", hpPixel["y"], "hp_pixel_filled_hits", hpPixel["filled_hits"], "hp_pixel_overlay_hits", hpPixel["overlay_hits"], "hp_pixel_colors", hpPixel["colors"]))
        return true
    }

    return false
}


; === FARMING LOOPS ===
RunTargetLevelFarmLoop() {
    global CurrentLevel, LevelToStop, IsFarming, MACRO_STATE, ForceClaimReason, ShowdownTargetProgress
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"

    if (ShowdownTargetProgress.FinalOutcome == "target_completed") {
        ClearFreshTerminalClaim()
        CurrentLevel := ShowdownTargetProgress.FinalLevel
        MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
        ForceClaimReason := "target_battle_completed"
        MACRO_STATE := "CLAIMING"
        return
    }
    if (ShowdownTargetProgress.FinalOutcome == "defeated") {
        TransitionTargetDefeatToClaim(targetWindow, "persisted_outcome")
        return
    }

    if (!ShowdownTargetProgress.Initialized) {
        if (CheckIfDisconnected()) {
            HandleDisconnect()
        }
        if (!InitializeTargetProgressFromExistingRun(targetWindow)) {
            return
        }
        if (ShowdownTargetProgress.FinalOutcome != "" || MACRO_STATE == "CLAIMING" || !IsFarming) {
            return
        }
    }

    if (ShowdownTargetProgress.Initialized
        && !ShowdownTargetProgress.BattleInProgress
        && ShowdownTargetProgress.FinalOutcome == "") {
        BeginNextTargetBattle(targetWindow)
    }

    showdownUiFailCount := 0
    lastStatusCheck := 0
    lastUiCheck := 0
    lastDefeatCheck := 0
    lastDisconnectCheck := 0
    timings := GetTimingProfile()
    ocrIntervalMs := 50
    uiCheckIntervalMs := 250
    defeatCheckIntervalMs := 150
    uiMissingSleepMs := timings["ui_missing_sleep"]
    stallMs := timings["stall_ms"]

    Loop {
        if (!IsFarming) {
            break
        }

        try {
            if (A_TickCount - lastDisconnectCheck >= 250) {
                lastDisconnectCheck := A_TickCount
                if (CheckIfDisconnected()) {
                    HandleDisconnect()
                }
            }
            if (!IsFarming) {
                break
            }
            if (MaybeDismissBlockingPopups()) {
                showdownUiFailCount := 0
                continue
            }

            if (A_TickCount - lastStatusCheck < ocrIntervalMs) {
                Sleep(20)
                continue
            }
            lastStatusCheck := A_TickCount

            if (A_TickCount - lastUiCheck >= uiCheckIntervalMs) {
                lastUiCheck := A_TickCount
                if (!CheckShowdownUI()) {
                    missingStatus := ReadTargetBattleStatus(targetWindow, true)
                    missingObservation := missingStatus["state"] == "defeat"
                        ? ShowdownTargetProgress.ObserveStatus(missingStatus["state"], missingStatus["raw"], LevelToStop)
                        : Map("action", "none", "confirmation_count", 0)
                    missingDecision := TargetMissingUiDecision(
                        missingObservation["action"],
                        false,
                        showdownUiFailCount + 1
                    )
                    if (missingStatus["state"] == "defeat") {
                        RunLogger.Event("defeat_confirmation_while_ui_missing", Map(
                            "action", missingObservation["action"],
                            "confirmation_count", missingObservation.Get("confirmation_count", 0),
                            "raw", missingStatus["raw"]
                        ))
                        if (missingDecision == "claiming") {
                            TransitionTargetDefeatToClaim(targetWindow, "showdown_ui_missing")
                            return
                        }
                        ; A first defeat observation is pending confirmation and must
                        ; not count toward generic Showdown recovery.
                        Sleep(200)
                        continue
                    }
                    if (CheckLoadCardsUI()) {
                        RunLogger.AbandonRun("load_cards_seen_in_farm_loop", Map("last_level", CurrentLevel))
                        CurrentLevel := 0
                        MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                        ClearFreshTerminalClaim()
                        MACRO_STATE := "LOADING_CARDS"
                        break
                    }

                    if (DismissBlockingPopups()) {
                        showdownUiFailCount := 0
                        continue
                    }

                    showdownUiFailCount++
                    if (showdownUiFailCount == 1 || showdownUiFailCount == 5 || showdownUiFailCount == 10) {
                        RunLogger.Event("showdown_ui_missing", Map("count", showdownUiFailCount, "last_level", CurrentLevel))
                    }
                    Sleep(uiMissingSleepMs)

                    if (showdownUiFailCount >= 10) {
                        MacroEventManager.Broadcast("StatusTextUpdated", "Showdown UI not found! Running AutoSetup...")
                        Highlight()
                        RunLogger.Event("recovery_autosetup_start", Map("reason", "showdown_ui_missing"))
                        RunLogger.AbandonRun("showdown_ui_missing", Map("last_level", CurrentLevel, "missing_count", showdownUiFailCount))
                        TheSetup3()
                        ClearFreshTerminalClaim()
                        MACRO_STATE := "PREPARATION"
                        break
                    }
                    continue
                }
                showdownUiFailCount := 0
            }

            if (ShowdownTargetProgress.Initialized
                && !ShowdownTargetProgress.BattleInProgress
                && ShowdownTargetProgress.FinalOutcome == "") {
                BeginNextTargetBattle(targetWindow)
                continue
            }

            checkDefeat := A_TickCount - lastDefeatCheck >= defeatCheckIntervalMs
            if (checkDefeat) {
                lastDefeatCheck := A_TickCount
            }
            status := ReadTargetBattleStatus(targetWindow, checkDefeat)
            observation := ShowdownTargetProgress.ObserveStatus(status["state"], status["raw"], LevelToStop)
            action := observation["action"]

            if (action == "armed") {
                RunLogger.Event("battle_result_armed", Map(
                    "level", ShowdownTargetProgress.ActiveBattleLevel,
                    "observed_state", status["state"],
                    "raw", status["raw"]
                ))
            } else if (action == "stale_terminal") {
                if (ShowdownTargetProgress.ShouldLogStale()) {
                    RunLogger.Event("stale_terminal_ignored", Map(
                        "active_level", ShowdownTargetProgress.ActiveBattleLevel,
                        "terminal_state", status["state"],
                        "raw", status["raw"]
                    ))
                }
            } else if (action == "terminal_pending") {
                RunLogger.Event("battle_terminal_pending", Map(
                    "level", ShowdownTargetProgress.ActiveBattleLevel,
                    "terminal_state", status["state"],
                    "confirmation_count", observation["confirmation_count"],
                    "raw", status["raw"]
                ))
            } else if (action == "completed") {
                completedLevel := observation["completed_level"]
                CurrentLevel := observation["next_logical_level"]
                MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                RunLogger.Event("battle_completed", Map(
                    "completed_level", completedLevel,
                    "next_logical_level", observation["next_logical_level"],
                    "result_type", status["state"],
                    "raw", status["raw"]
                ))
                if (status["state"] == "checkpoint") {
                    CaptureRewardSnapshot(targetWindow, completedLevel, "checkpoint", "")
                }
                CaptureEnemyWaveSnapshot(completedLevel, "live_terminal", status["state"], targetWindow)
                if (!IsFarming) {
                    return
                }
                if (CheckIfDisconnected()) {
                    HandleDisconnect()
                    return
                }
                MacroEventManager.Broadcast("StatusTextUpdated", "Battle completed; starting level " . CurrentLevel . "...")
                BeginNextTargetBattle(targetWindow, status)
            } else if (action == "target_completed") {
                MarkTargetCycleTiming("target_completed")
                CurrentLevel := ShowdownTargetProgress.FinalLevel
                MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                ForceClaimReason := "target_battle_completed"
                RunLogger.Event("target_battle_completed", Map(
                    "completed_level", ShowdownTargetProgress.FinalLevel,
                    "target_level", LevelToStop,
                    "result_type", ShowdownTargetProgress.FinalResultType,
                    "raw", ShowdownTargetProgress.FinalRaw
                ))
                CaptureRewardSnapshot(targetWindow, ShowdownTargetProgress.FinalLevel, "target_completed", "target_completed")
                CaptureEnemyWaveSnapshot(ShowdownTargetProgress.FinalLevel, "live_terminal", ShowdownTargetProgress.FinalResultType, targetWindow)
                if (!IsFarming) {
                    return
                }
                MacroEventManager.Broadcast("StatusTextUpdated", "Target battle completed; claiming...")
                ArmFreshTerminalClaim()
                MACRO_STATE := "CLAIMING"
                return
            } else if (action == "defeated") {
                TransitionTargetDefeatToClaim(targetWindow, "live_status")
                return
            }

            if (ShowdownTargetProgress.BattleInProgress
                && !ShowdownTargetProgress.ResultArmed
                && ShowdownTargetProgress.BattleStartedAt > 0
                && A_TickCount - ShowdownTargetProgress.BattleStartedAt > stallMs
                && ShowdownTargetProgress.ShouldLogStall()) {
                RunLogger.Event("target_progress_stall", Map(
                    "active_level", ShowdownTargetProgress.ActiveBattleLevel,
                    "battle_in_progress", ShowdownTargetProgress.BattleInProgress,
                    "result_armed", ShowdownTargetProgress.ResultArmed,
                    "last_status", ShowdownTargetProgress.LastStatus
                ))
            }
        } catch Error as err {
            if (err.Message == "GameReconnected") {
                ClearEnemyTelemetryRun()
                throw err
            }
            Sleep(500)
        }

        Sleep(20)
    }
}

RunFarmLoop() {
    global CurrentLevel, LevelToStop, IsFarming, MACRO_STATE, IsAutoStop, IsRiskAutoStop, ForceClaimReason, SpeedProfile, RiskAutoLowHpPending, RiskAutoLowHpPendingLevel, IniFilePath
    RiskAutoLowHpPending := false
    RiskAutoLowHpPendingLevel := 0
    if (RunLogger.Enabled() && RunLogger.runId == "") {
        presetContext := TeamPresetActiveRunContext(IniFilePath)
        RunLogger.StartRun(Map(
            "target_level", LevelToStop,
            "auto_stop", IsAutoStop,
            "risk_auto", IsRiskAutoStop,
            "speed_profile", SpeedProfile,
            "resume", true,
            "preset_id", presetContext["preset_id"],
            "preset_name", presetContext["preset_name"]
        ))
    }

    ShowdownUIFailCount := 0 ; this tracks how many times the macro fails to detect showdown UI before leaving and going back into the game
    blindClickCount := 0 ; tracks OCR blind click attempts
    lastClickedLevel := 0
    clickCooldownUntil := 0
    lastOcrCheck := 0
    confirmedLevel := 0
    confirmedLevelSince := 0
    lastReliableLevel := 0
    targetBattleStarted := false
    targetBossStarted := false
    lastTrainingSnapshotLevel := 0
    lastRiskSnapshotLevel := 0
    lastNextClickLoggedLevel := 0
    lastProgressTick := A_TickCount
    lastStallLoggedAt := 0
    timings := GetTimingProfile()
    fastLevelStabilityMs := timings["fast_stability"]
    stopLevelStabilityMs := timings["stop_stability"]
    ocrIntervalMs := timings["ocr_interval"]
    clickCooldownMs := timings["click_cooldown"]
    blindClickCooldownMs := timings["blind_cooldown"]
    uiMissingSleepMs := timings["ui_missing_sleep"]
    stallMs := timings["stall_ms"]
    isManualTarget := (!IsAutoStop && !IsRiskAutoStop)
    RunLogger.Event("farm_loop_start", Map("current_level", CurrentLevel, "target_level", LevelToStop, "auto_stop", IsAutoStop, "risk_auto", IsRiskAutoStop, "speed_profile", SpeedProfile))

    if (isManualTarget) {
        RunTargetLevelFarmLoop()
        return
    }
    
    Loop {
        if (!IsFarming)
            break
            
        try {
            if (CheckIfDisconnected()) {
                HandleDisconnect()
            }
            if (MaybeDismissBlockingPopups()) {
                ShowdownUIFailCount := 0
                lastProgressTick := A_TickCount
                continue
            }
            targetWindow := "ahk_exe RobloxPlayerBeta.exe"
            WinGetClientPos(&cX, &cY, &cWidth, &cHeight, targetWindow)
            scanX := cX + 245
            scanY := cY + 195
            
            if (!IsFarming) {
                break
            }

            if (A_TickCount - lastOcrCheck < ocrIntervalMs) {
                Sleep(20)
                continue
            }
            lastOcrCheck := A_TickCount

            if (!CheckShowdownUI()) {
                if (CheckLoadCardsUI()) {
                    RunLogger.AbandonRun("load_cards_seen_in_farm_loop", Map("last_level", CurrentLevel, "last_reliable_level", lastReliableLevel))
                    CurrentLevel := 0
                    MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                    ClearFreshTerminalClaim()
                    MACRO_STATE := "LOADING_CARDS"
                    break
                }

                if (DismissBlockingPopups()) {
                    ShowdownUIFailCount := 0
                    lastProgressTick := A_TickCount
                    continue
                }

                ShowdownUIFailCount++ ; increments showdown ui check failures if showdown ui not found
                ; ToolTip("Warning! UI missing: " ShowdownUIFailCount "/10", scanX, scanY+90)
                TextStatus.Text := "Status: Warning! UI missing: " ShowdownUIFailCount "/10"
                if (ShowdownUIFailCount == 1 || ShowdownUIFailCount == 5 || ShowdownUIFailCount == 10) {
                    RunLogger.Event("showdown_ui_missing", Map("count", ShowdownUIFailCount, "last_level", CurrentLevel, "last_reliable_level", lastReliableLevel))
                }
                Sleep(uiMissingSleepMs)
                
                if (ShowdownUIFailCount >= 10) {
                    ToolTip() 
                    TextStatus.Text := "Status: Showdown UI not found! Running AutoSetup..."
                    Highlight()
                    RunLogger.Event("recovery_autosetup_start", Map("reason", "showdown_ui_missing"))
                    RunLogger.AbandonRun("showdown_ui_missing", Map("last_level", CurrentLevel, "last_reliable_level", lastReliableLevel, "missing_count", ShowdownUIFailCount))
                    TheSetup3() ; if it reaches 10 failed checks, leaves the game, joins back in, then go to showdown area
                    ShowdownUIFailCount := 0

                    ClearFreshTerminalClaim()
                    MACRO_STATE := "PREPARATION"
                    break ; restart the entire macro cycle
                }

                continue
            } else {
                ShowdownUIFailCount := 0 ; reset strikes if showdown ui is found
            }

            TextStatus.Text := "Status: Farming..."
            cleaned_text := ReadCurrentShowdownLevel(targetWindow, &scanned_text)
            Highlight(scanX, scanY, 300, 55)
            ToolTip("OCR readings: " scanned_text, scanX, scanY + 65)

            ; erase everything after the dash
            if InStr(scanned_text, "-") {
                scanned_text := StrSplit(scanned_text, "-")[1]
            }

            if (cleaned_text == "") {
                blindClickCount++
                ToolTip("OCR Blind: waiting... " blindClickCount, scanX, scanY+67)

                defeatVisible := CheckShowdownDefeatText()
                if (defeatVisible && CheckClaimButton()) {
                    ForceClaimReason := "defeat_text_seen"
                    RunLogger.Event("claim_reason", Map("reason", ForceClaimReason, "level", lastReliableLevel))
                    MACRO_STATE := "CLAIMING"
                    break
                }

                if (blindClickCount >= 4 && CheckClaimButton()) {
                    ForceClaimReason := "claim_button_seen_in_farm_loop"
                    RunLogger.Event("claim_reason", Map("reason", ForceClaimReason, "level", lastReliableLevel))
                    MACRO_STATE := "CLAIMING"
                    break
                }

                if (isManualTarget && targetBattleStarted) {
                    if (targetBossStarted && CheckShowdownVictoryText()) {
                        MacroEventManager.Broadcast("StatusTextUpdated", "Target victory detected; claiming...")
                        RunLogger.Event("claim_reason", Map("reason", "target_victory_blind", "level", lastReliableLevel))
                        MACRO_STATE := "CLAIMING"
                        break
                    }

                    MacroEventManager.Broadcast("StatusTextUpdated", "Target battle running; waiting to finish...")
                    Sleep(200)
                    continue
                }

                if (isManualTarget && lastReliableLevel > LevelToStop) {
                    MacroEventManager.Broadcast("StatusTextUpdated", "Target battle finished; claiming...")
                    RunLogger.Event("claim_reason", Map("reason", "level_above_target_blind", "level", lastReliableLevel))
                    MACRO_STATE := "CLAIMING"
                    break
                }

                if (blindClickCount >= 2 && A_TickCount > clickCooldownUntil && CheckNextBattleButton()) {
                    CustomClick(783, 496)
                    RunLogger.Event("blind_next_click", Map("last_reliable_level", lastReliableLevel, "current_level", CurrentLevel))
                    Sleep(20)
                    lastProgressTick := A_TickCount
                    blindClickCount := 0
                    lastClickedLevel := CurrentLevel
                    if (isManualTarget && lastReliableLevel == LevelToStop) {
                        targetBattleStarted := true
                        MacroEventManager.Broadcast("StatusTextUpdated", "Target battle started; waiting to finish...")
                    }
                    clickCooldownUntil := A_TickCount + blindClickCooldownMs
                } else {
                    MacroEventManager.Broadcast("StatusTextUpdated", "OCR blind; waiting...")
                    if (A_TickCount - lastProgressTick > stallMs && A_TickCount - lastStallLoggedAt > 10000) {
                        LogFarmStall(targetWindow, lastReliableLevel, blindClickCount, "ocr_blind_no_action")
                        lastStallLoggedAt := A_TickCount
                    }
                }
                continue 
            }
            
            blindClickCount := 0
            observedLevel := Integer(cleaned_text)
            if (ShouldRejectLevelRegression(observedLevel, lastReliableLevel, scanned_text)) {
                MacroEventManager.Broadcast("StatusTextUpdated", "Ignoring bad OCR level " . observedLevel . " after " . lastReliableLevel)
                Sleep(80)
                continue
            }

            CurrentLevel := observedLevel
            lastReliableLevel := CurrentLevel
            lastProgressTick := A_TickCount
            MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
            RunLogger.Level(CurrentLevel, scanned_text)

            if (CurrentLevel != confirmedLevel) {
                confirmedLevel := CurrentLevel
                confirmedLevelSince := A_TickCount
                if (CurrentLevel != lastClickedLevel) {
                    clickCooldownUntil := 0
                }
                continue
            }

            requiredStabilityMs := fastLevelStabilityMs
            if (isManualTarget && CurrentLevel >= Max(1, LevelToStop - 1)) {
                requiredStabilityMs := stopLevelStabilityMs
            }

            if (A_TickCount - confirmedLevelSince < requiredStabilityMs) {
                continue
            }

            stableLevel := confirmedLevel

            if (RunLogger.Enabled("Basic") && stableLevel != lastTrainingSnapshotLevel) {
                LogTrainingSnapshot(targetWindow, stableLevel, "stable_level")
                lastTrainingSnapshotLevel := stableLevel
            }

            logRiskSnapshot := (stableLevel != lastRiskSnapshotLevel)
            if (RiskAutoShouldClaim(stableLevel, targetWindow, logRiskSnapshot)) {
                ForceClaimReason := "risk_auto"
                MacroEventManager.Broadcast("StatusTextUpdated", "Risk auto-stop triggered; claiming...")
                MACRO_STATE := "CLAIMING"
                break
            }
            if (logRiskSnapshot) {
                lastRiskSnapshotLevel := stableLevel
            }

            if (isManualTarget && stableLevel > LevelToStop) {
                MacroEventManager.Broadcast("StatusTextUpdated", "Target battle finished; claiming...")
                LogTrainingSnapshot(targetWindow, stableLevel, "pre_claim_above_target")
                RunLogger.Event("claim_reason", Map("reason", "level_above_target", "level", stableLevel))
                MACRO_STATE := "CLAIMING"
                break
            }

            if (isManualTarget && stableLevel == LevelToStop && targetBattleStarted) {
                if (targetBossStarted && CheckShowdownVictoryText()) {
                    MacroEventManager.Broadcast("StatusTextUpdated", "Target victory detected; claiming...")
                    LogTrainingSnapshot(targetWindow, stableLevel, "pre_claim_boss_victory")
                    RunLogger.Event("claim_reason", Map("reason", "target_boss_victory", "level", stableLevel))
                    MACRO_STATE := "CLAIMING"
                    break
                }

                if (!targetBossStarted && CheckBossBattleButton()) {
                    CustomClick(783, 496)
                    RunLogger.Event("boss_battle_click", Map("level", stableLevel))
                    Sleep(20)
                    lastProgressTick := A_TickCount
                    targetBossStarted := true
                    MacroEventManager.Broadcast("StatusTextUpdated", "Target boss started; waiting to finish...")
                    clickCooldownUntil := A_TickCount + blindClickCooldownMs
                    confirmedLevel := 0
                    confirmedLevelSince := 0
                    continue
                }

                if (CheckShowdownVictoryText()) {
                    MacroEventManager.Broadcast("StatusTextUpdated", "Target victory detected; claiming...")
                    LogTrainingSnapshot(targetWindow, stableLevel, "pre_claim_victory")
                    RunLogger.Event("claim_reason", Map("reason", "target_victory", "level", stableLevel))
                    MACRO_STATE := "CLAIMING"
                    break
                }

                MacroEventManager.Broadcast("StatusTextUpdated", "Target battle running; waiting to finish...")
                Sleep(200)
                continue
            }

            if (IsAutoStop && stableLevel >= LevelToStop) {
                RunLogger.Event("claim_reason", Map("reason", "auto_level_guard", "level", stableLevel))
                MACRO_STATE := "CLAIMING"
                break
            }

            if (clickCooldownUntil && A_TickCount < clickCooldownUntil && stableLevel == lastClickedLevel) {
                continue
            }

            if (IsAutoStop) {
                if (CheckAutoStopPixel()) {
                    RunLogger.Event("claim_reason", Map("reason", "auto_stop_pixel", "level", stableLevel))
                    MACRO_STATE := "CLAIMING"
                    break
                }
            }

            if (isManualTarget && stableLevel <= LevelToStop) {
                preClickLevelText := ReadCurrentShowdownLevel(targetWindow, &preClickOcrText)
                if (preClickLevelText != "" && Integer(preClickLevelText) > LevelToStop) {
                    MacroEventManager.Broadcast("StatusTextUpdated", "Target battle finished before click; claiming...")
                    RunLogger.Event("claim_reason", Map("reason", "preclick_level_above_target", "level", Integer(preClickLevelText)))
                    MACRO_STATE := "CLAIMING"
                    break
                }

                if (preClickLevelText != "" && Integer(preClickLevelText) == LevelToStop && targetBattleStarted) {
                    MacroEventManager.Broadcast("StatusTextUpdated", "Target battle running; waiting to finish...")
                    confirmedLevel := Integer(preClickLevelText)
                    confirmedLevelSince := A_TickCount
                    continue
                }

                CustomClick(783, 496)
                if (stableLevel != lastNextClickLoggedLevel) {
                    RunLogger.Event("next_click", Map("level", stableLevel, "target_level", LevelToStop))
                    lastNextClickLoggedLevel := stableLevel
                }
                Sleep(20)
                lastProgressTick := A_TickCount
                lastClickedLevel := stableLevel
                clickCooldownUntil := A_TickCount + clickCooldownMs
                if (stableLevel == LevelToStop) {
                    targetBattleStarted := true
                    RunLogger.Event("target_battle_started", Map("level", stableLevel))
                    MacroEventManager.Broadcast("StatusTextUpdated", "Target battle started; waiting to finish...")
                }
                confirmedLevel := 0
                confirmedLevelSince := 0
            } else if (IsRiskAutoStop || (IsAutoStop && stableLevel < LevelToStop)) {
                CustomClick(783, 496)
                RunLogger.Event(IsRiskAutoStop ? "risk_next_click" : "auto_next_click", Map("level", stableLevel))
                Sleep(20)
                lastProgressTick := A_TickCount
                lastClickedLevel := stableLevel
                clickCooldownUntil := A_TickCount + clickCooldownMs
                confirmedLevel := 0
                confirmedLevelSince := 0
            }
        } catch Error as err {
            if (err.Message == "GameReconnected") {
                ClearEnemyTelemetryRun()
                throw err
            }
            Sleep(500)
        }
        
        Sleep(20)
    }
}
