#Requires AutoHotkey v2.0
global TargetMonitor, MACRO_STATE, CurrentLevel
global ResetRecoverySession := ResetRecoverySessionGuard()

class ResetRecoverySessionGuard {
    __New() {
        this.Active := false
        this.Generation := 0
        this.ResetIssued := false
    }

    Begin() {
        if (this.Active) {
            return Map("accepted", false, "generation", this.Generation)
        }
        this.Generation++
        this.Active := true
        this.ResetIssued := false
        return Map("accepted", true, "generation", this.Generation)
    }

    CanIssueReset(generation) {
        return this.Active && generation == this.Generation && !this.ResetIssued
    }

    MarkResetIssued(generation) {
        if (!this.CanIssueReset(generation)) {
            return false
        }
        this.ResetIssued := true
        return true
    }

    End(generation) {
        if (!this.Active || generation != this.Generation) {
            return false
        }
        this.Active := false
        return true
    }
}

FocusRoblox() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if WinExist(targetWindow) {
        WinActivate(targetWindow)
        Sleep(200)
    }
} ; forcefully focuses on roblox

CustomClick(x, y) {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    
    if (WinGetID("A") != WinExist(targetWindow)) {
        WinActivate(targetWindow)
        WinWaitActive(targetWindow, , 1)
    }
    
    ; makes mouse cursor actually move instead of teleporting
    MouseMove(x, y, 1)
    Sleep(10)
    
    ; wiggle cursor to increase chances of clicking
    MouseMove(x + 1, y + 1, 1)
    ;Sleep(10)
    MouseMove(x, y, 1)
    ;Sleep(80)
    
    ; click
    Click("Left Down")
    Sleep(20)
    Click("Left Up")
    
    Sleep(20)
} ; jitters the mouse a bit to be able to click without failure

CustomRightClick(x, y) {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    
    if (WinGetID("A") != WinExist(targetWindow)) {
        WinActivate(targetWindow)
        WinWaitActive(targetWindow, , 1)
    }
    
    ; makes mouse cursor actually move instead of teleporting
    MouseMove(x, y, 2) 
    Sleep(50) 
    
    ; wiggle cursor to increase chances of clicking
    MouseMove(x + 1, y + 1, 1)
    Sleep(30)
    MouseMove(x, y, 1)
    Sleep(80)
    
    ; click
    Click("Right Down")
    Sleep(80) 
    Click("Right Up")
    
    Sleep(250) 
} ; same as the previous one but for right clicking

SetWindowSize() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    global TargetMonitor 
    
    try {
        MonitorGetWorkArea(TargetMonitor, &Left, &Top, &Right, &Bottom)
    } catch {
        Left := 0
        Top := 0
    }
    
    WinMove(Left, Top, 1280, 720, targetWindow)
    Sleep(1000)
} ; resize roblox to 1280 x 720 then place them at topleft-most of the monitor

ReleaseMovementKeys() {
    for key in ["w", "a", "s", "d", "Space", "Shift"] {
        try Send "{" . key . " up}"
    }
}

SendMovementKeyState(key, isDown, sendCallback := "") {
    sequence := "{" . key . (isDown ? " down}" : " up}")
    if (IsObject(sendCallback)) {
        sendCallback.Call(sequence)
    } else {
        Send sequence
    }
}

HoldMovementKeyFor(key, durationMs, sleepCallback := "", sendCallback := "") {
    SendMovementKeyState(key, true, sendCallback)
    try {
        return IsObject(sleepCallback)
            ? sleepCallback.Call(durationMs)
            : MacroSleep(durationMs)
    } finally {
        SendMovementKeyState(key, false, sendCallback)
    }
}

EnsureRobloxActive(targetWindow, timeoutSeconds := 1) {
    targetHwnd := WinExist(targetWindow)
    if (!targetHwnd) {
        return false
    }
    FocusRoblox()
    if (!WinWaitActive(targetWindow, , timeoutSeconds)) {
        return false
    }
    try {
        return WinGetID("A") == targetHwnd
    } catch {
        return false
    }
}

JoinResetMatchedTerms(terms) {
    joined := ""
    for term in terms {
        joined .= (joined == "" ? "" : ",") . term
    }
    return joined
}

RobloxPauseMenuOcrRegion() {
    return {x: 200, y: 520, w: 850, h: 130, scale: 2}
}

RobloxRespawnConfirmationOcrRegion() {
    return {x: 250, y: 180, w: 760, h: 260, scale: 2}
}

ClassifyRobloxResetUiText(rawText) {
    raw := Trim(String(rawText))
    normalized := StrUpper(raw)
    normalized := StrReplace(normalized, Chr(0x2019), "'")
    normalized := StrReplace(normalized, "0", "O")
    normalized := StrReplace(normalized, "1", "I")
    normalized := StrReplace(normalized, "|", "I")

    hasRespawn := InStr(normalized, "RESPAWN")
    hasRespawnPartial := RegExMatch(normalized, "\bRESP(?:A(?:W(?:N)?)?)?\b")
    hasRespawnCharacter := InStr(normalized, "RESPAWN CHARACTER") || InStr(normalized, "RESPAWN YOUR CHARACTER")
    hasAreYouSure := InStr(normalized, "ARE YOU SURE")
    hasDontRespawn := InStr(normalized, "DON'T RESPAWN") || InStr(normalized, "DONT RESPAWN")
    hasLeave := InStr(normalized, "LEAVE")
    hasResume := InStr(normalized, "RESUME")
    hasPeople := InStr(normalized, "PEOPLE")
    hasSettings := InStr(normalized, "SETTINGS")

    hasReset := InStr(normalized, "RESET") || RegExMatch(normalized, "RE[S5][E3]T")
    hasResetCharacter := InStr(normalized, "RESET CHARACTER")
    hasCancel := InStr(normalized, "CANCEL")
    hasDontReset := InStr(normalized, "DON'T RESET") || InStr(normalized, "DONT RESET")
    hasLegacyResetRelated := hasReset || hasResetCharacter || hasCancel || hasDontReset

    menuContextCount := (hasLeave ? 1 : 0)
        + (hasResume ? 1 : 0)
        + (hasPeople ? 1 : 0)
        + (hasSettings ? 1 : 0)
    matchedTerms := []

    if (normalized == "") {
        state := "absent"
    } else if ((hasAreYouSure && hasRespawn) || hasRespawnCharacter || (hasRespawn && hasDontRespawn)) {
        state := "confirmation"
        if (hasAreYouSure)
            matchedTerms.Push("ARE YOU SURE")
        if (hasRespawnCharacter)
            matchedTerms.Push("RESPAWN YOUR CHARACTER")
        if (hasRespawn)
            matchedTerms.Push("RESPAWN")
        if (hasDontRespawn)
            matchedTerms.Push("DONT RESPAWN")
    } else if (hasReset && (hasCancel || hasDontReset)) {
        state := "confirmation"
        matchedTerms.Push("RESET_ALIAS")
        matchedTerms.Push(hasCancel ? "CANCEL_ALIAS" : "DONT_RESET_ALIAS")
    } else if (hasRespawn && menuContextCount >= 2) {
        state := "menu"
        matchedTerms.Push("RESPAWN")
        if (hasLeave)
            matchedTerms.Push("LEAVE")
        if (hasResume)
            matchedTerms.Push("RESUME")
        if (hasPeople)
            matchedTerms.Push("PEOPLE")
        if (hasSettings)
            matchedTerms.Push("SETTINGS")
    } else if (hasResetCharacter && menuContextCount >= 2) {
        state := "menu"
        matchedTerms.Push("RESET_CHARACTER_ALIAS")
        if (hasLeave)
            matchedTerms.Push("LEAVE")
        if (hasResume)
            matchedTerms.Push("RESUME")
        if (hasPeople)
            matchedTerms.Push("PEOPLE")
        if (hasSettings)
            matchedTerms.Push("SETTINGS")
    } else if (hasRespawn || hasRespawnPartial || hasDontRespawn || hasLegacyResetRelated) {
        state := "respawn_related_unknown"
        if (hasRespawn || hasRespawnPartial)
            matchedTerms.Push("RESPAWN_PARTIAL")
        if (hasDontRespawn)
            matchedTerms.Push("DONT_RESPAWN_PARTIAL")
        if (hasLegacyResetRelated)
            matchedTerms.Push("RESET_ALIAS_PARTIAL")
    } else {
        state := "absent"
    }
    return Map(
        "state", state,
        "raw", raw,
        "normalized", normalized,
        "read_ok", true,
        "matched_terms", JoinResetMatchedTerms(matchedTerms)
    )
}

ResetUiReadFailed(raw := "") {
    return Map("state", "read_failed", "raw", String(raw), "normalized", "", "read_ok", false, "matched_terms", "")
}

ReadRobloxResetUiRegion(targetWindow, region) {
    if (!WinExist(targetWindow)) {
        return ResetUiReadFailed("window_missing")
    }
    try {
        rawText := GameOCR.FromWindow(targetWindow, region).Text
        return ClassifyRobloxResetUiText(rawText)
    } catch {
        return ResetUiReadFailed()
    }
}

ReadRobloxPauseMenuState(targetWindow) {
    return ReadRobloxResetUiRegion(targetWindow, RobloxPauseMenuOcrRegion())
}

ReadRobloxRespawnConfirmationState(targetWindow) {
    return ReadRobloxResetUiRegion(targetWindow, RobloxRespawnConfirmationOcrRegion())
}

ReadRobloxRespawnPostEnterState(targetWindow) {
    confirmationUi := ReadRobloxRespawnConfirmationState(targetWindow)
    if (confirmationUi["state"] != "absent") {
        return confirmationUi
    }

    menuUi := ReadRobloxPauseMenuState(targetWindow)
    if (menuUi["state"] != "absent") {
        return menuUi
    }
    return ClassifyRobloxResetUiText("")
}

CanSendRespawnShortcut(menuState) {
    return menuState == "menu"
}

CanUseRespawnButtonFallback(menuState, shortcutSent, fallbackUsed, confirmationState) {
    return shortcutSent
        && !fallbackUsed
        && menuState == "menu"
        && confirmationState == "absent"
}

ShouldSendSecondRespawnEscape(menuState, confirmationState) {
    return menuState == "absent" && confirmationState == "absent"
}

CanConfirmRespawn(confirmationState) {
    return confirmationState == "confirmation"
}

DispatchRespawnShortcutKey(sequence, sendCallback := "") {
    if (IsObject(sendCallback)) {
        sendCallback.Call(sequence)
    } else {
        SendEvent sequence
    }
}

SendPhysicalRespawnShortcut(sleepCallback := "", sendCallback := "") {
    DispatchRespawnShortcutKey("{vk52 down}", sendCallback)
    try {
        return IsObject(sleepCallback)
            ? sleepCallback.Call(30)
            : MacroSleep(30)
    } finally {
        DispatchRespawnShortcutKey("{vk52 up}", sendCallback)
    }
}

ScaleRespawnButtonPoint(clientWidth, clientHeight) {
    return Map(
        "x", Round(630 * clientWidth / 1264),
        "y", Round(594 * clientHeight / 681),
        "client_width", clientWidth,
        "client_height", clientHeight
    )
}

GetScaledRespawnButtonPoint(targetWindow) {
    WinGetClientPos(, , &clientWidth, &clientHeight, targetWindow)
    return ScaleRespawnButtonPoint(clientWidth, clientHeight)
}

class ResetConfirmationEvidence {
    __New(requiredAbsent := 3, minimumDelayMs := 250) {
        this.RequiredAbsent := requiredAbsent
        this.MinimumDelayMs := minimumDelayMs
        this.Begin(false, 0)
    }

    Begin(confirmationDetected, confirmSentAt) {
        this.ConfirmationDetected := confirmationDetected
        this.ConfirmSentAt := confirmSentAt
        this.ConsecutiveAbsent := 0
        this.Accepted := false
        this.Failed := false
        this.Reason := confirmationDetected ? "" : "confirmation_not_detected"
        this.Cancelled := false
    }

    Cancel(reason := "stopped") {
        this.Cancelled := true
        this.Accepted := false
        this.Failed := true
        this.Reason := reason
        this.ConsecutiveAbsent := 0
        return this.Result()
    }

    Timeout() {
        this.Accepted := false
        this.Failed := true
        this.Reason := "confirmation_not_cleared"
        return this.Result()
    }

    Observe(ui, observedAt) {
        if (this.Cancelled) {
            return this.Result()
        }
        if (!this.ConfirmationDetected) {
            this.Failed := true
            this.Reason := "confirmation_not_detected"
            this.ConsecutiveAbsent := 0
            return this.Result()
        }

        state := ui["state"]
        readOk := ui.Get("read_ok", false)
        if (state == "menu") {
            this.Failed := true
            this.Reason := "returned_to_menu"
            this.ConsecutiveAbsent := 0
            return this.Result()
        }

        if (readOk && state == "absent" && observedAt - this.ConfirmSentAt >= this.MinimumDelayMs) {
            this.ConsecutiveAbsent++
            if (this.ConsecutiveAbsent >= this.RequiredAbsent) {
                this.Accepted := true
                this.Reason := ""
            }
        } else {
            this.ConsecutiveAbsent := 0
        }
        return this.Result()
    }

    Result() {
        return Map(
            "accepted", this.Accepted,
            "failed", this.Failed,
            "reason", this.Reason,
            "consecutive_absent", this.ConsecutiveAbsent
        )
    }
}

PollRobloxResetUi(targetWindow, expectedState, timeoutMs := 1500, pollIntervalMs := 100) {
    global IsFarming
    startedAt := A_TickCount
    lastDisconnectCheck := 0
    lastUi := ResetUiReadFailed()
    while (A_TickCount - startedAt < timeoutMs) {
        if (!IsFarming) {
            return Map("found", false, "reason", "stopped", "elapsed_ms", A_TickCount - startedAt, "ui", lastUi)
        }
        if (A_TickCount - lastDisconnectCheck >= 300) {
            lastDisconnectCheck := A_TickCount
            if (CheckIfDisconnected()) {
                return Map("found", false, "reason", "disconnected", "elapsed_ms", A_TickCount - startedAt, "ui", lastUi)
            }
        }
        if (!WinExist(targetWindow)) {
            return Map("found", false, "reason", "window_missing", "elapsed_ms", A_TickCount - startedAt, "ui", lastUi)
        }
        lastUi := expectedState == "menu"
            ? ReadRobloxPauseMenuState(targetWindow)
            : ReadRobloxRespawnConfirmationState(targetWindow)
        if (lastUi["state"] == expectedState) {
            return Map("found", true, "reason", "", "elapsed_ms", A_TickCount - startedAt, "ui", lastUi)
        }
        if (!MacroSleep(pollIntervalMs)) {
            return Map("found", false, "reason", "stopped", "elapsed_ms", A_TickCount - startedAt, "ui", lastUi)
        }
    }
    return Map("found", false, "reason", expectedState . "_not_detected", "elapsed_ms", A_TickCount - startedAt, "ui", lastUi)
}

PollResetConfirmationCleared(targetWindow, confirmSentAt, timeoutMs := 1200, pollIntervalMs := 100) {
    global IsFarming
    startedAt := A_TickCount
    lastDisconnectCheck := 0
    evidence := ResetConfirmationEvidence(3, 250)
    evidence.Begin(true, confirmSentAt)
    lastUi := ResetUiReadFailed()
    while (A_TickCount - startedAt < timeoutMs) {
        if (!IsFarming) {
            result := evidence.Cancel("stopped")
            return Map("found", false, "reason", result["reason"], "elapsed_ms", A_TickCount - startedAt, "ui", lastUi, "consecutive_absent", result["consecutive_absent"])
        }
        if (A_TickCount - lastDisconnectCheck >= 300) {
            lastDisconnectCheck := A_TickCount
            if (CheckIfDisconnected()) {
                result := evidence.Cancel("disconnected")
                return Map("found", false, "reason", result["reason"], "elapsed_ms", A_TickCount - startedAt, "ui", lastUi, "consecutive_absent", result["consecutive_absent"])
            }
        }
        if (!WinExist(targetWindow)) {
            result := evidence.Cancel("window_missing")
            return Map("found", false, "reason", result["reason"], "elapsed_ms", A_TickCount - startedAt, "ui", lastUi, "consecutive_absent", result["consecutive_absent"])
        }
        lastUi := ReadRobloxRespawnPostEnterState(targetWindow)
        result := evidence.Observe(lastUi, A_TickCount)
        if (result["accepted"]) {
            return Map("found", true, "reason", "", "elapsed_ms", A_TickCount - startedAt, "ui", lastUi, "consecutive_absent", result["consecutive_absent"])
        }
        if (result["failed"]) {
            return Map("found", false, "reason", result["reason"], "elapsed_ms", A_TickCount - startedAt, "ui", lastUi, "consecutive_absent", result["consecutive_absent"])
        }
        if (!MacroSleep(pollIntervalMs)) {
            result := evidence.Cancel("stopped")
            return Map("found", false, "reason", result["reason"], "elapsed_ms", A_TickCount - startedAt, "ui", lastUi, "consecutive_absent", result["consecutive_absent"])
        }
    }
    result := evidence.Timeout()
    return Map("found", false, "reason", result["reason"], "elapsed_ms", A_TickCount - startedAt, "ui", lastUi, "consecutive_absent", result["consecutive_absent"])
}

RespawnAttemptOutcome(success, reason, ui, shortcutSent := false, fallbackUsed := false, lastMenuState := "", lastConfirmationState := "", consecutiveAbsent := 0, commandIssued := false) {
    return Map(
        "success", success,
        "reason", reason,
        "ui", ui,
        "shortcut_sent", shortcutSent,
        "fallback_used", fallbackUsed,
        "last_menu_state", lastMenuState,
        "last_confirmation_state", lastConfirmationState,
        "consecutive_absent", consecutiveAbsent,
        "command_issued", commandIssued
    )
}

AttemptResetCharacter(setupAttempt, resetAttempt) {
    global IsFarming
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    attemptStartedAt := A_TickCount
    lastUi := ResetUiReadFailed()
    lastMenuUi := ResetUiReadFailed()
    lastConfirmationUi := ResetUiReadFailed()
    shortcutSent := false
    fallbackUsed := false
    confirmationMethod := ""
    ReleaseMovementKeys()
    try {
        if (!IsFarming) {
            return RespawnAttemptOutcome(false, "stopped", lastUi)
        }
        if (!WinExist(targetWindow)) {
            return RespawnAttemptOutcome(false, "window_missing", lastUi)
        }
        if (!EnsureRobloxActive(targetWindow)) {
            return RespawnAttemptOutcome(false, "focus_failed", lastUi)
        }

        menuResult := Map("found", false, "reason", "menu_not_detected", "elapsed_ms", 0, "ui", lastUi)
        Loop 2 {
            if (A_Index == 2) {
                lastMenuUi := ReadRobloxPauseMenuState(targetWindow)
                lastConfirmationUi := ReadRobloxRespawnConfirmationState(targetWindow)
                if (lastMenuUi["state"] == "menu") {
                    menuResult := Map(
                        "found", true,
                        "reason", "",
                        "elapsed_ms", A_TickCount - attemptStartedAt,
                        "ui", lastMenuUi
                    )
                    break
                }
                if (lastConfirmationUi["state"] == "confirmation") {
                    return RespawnAttemptOutcome(
                        false,
                        "confirmation_detected_before_shortcut",
                        lastConfirmationUi,
                        shortcutSent,
                        fallbackUsed,
                        lastMenuUi["state"],
                        lastConfirmationUi["state"]
                    )
                }
                if (!ShouldSendSecondRespawnEscape(lastMenuUi["state"], lastConfirmationUi["state"])) {
                    lastUi := lastMenuUi["state"] != "absent" ? lastMenuUi : lastConfirmationUi
                    return RespawnAttemptOutcome(
                        false,
                        "menu_not_detected",
                        lastUi,
                        shortcutSent,
                        fallbackUsed,
                        lastMenuUi["state"],
                        lastConfirmationUi["state"]
                    )
                }
            }

            ReleaseMovementKeys()
            if (!EnsureRobloxActive(targetWindow)) {
                return RespawnAttemptOutcome(false, "focus_failed", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
            }
            if (!IsFarming) {
                return RespawnAttemptOutcome(false, "stopped", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
            }
            Send "{Escape}"
            menuResult := PollRobloxResetUi(targetWindow, "menu", 1500, 100)
            lastUi := menuResult["ui"]
            lastMenuUi := lastUi
            if (menuResult["found"]) {
                break
            }
            if (menuResult["reason"] == "stopped" || menuResult["reason"] == "disconnected" || menuResult["reason"] == "window_missing") {
                return RespawnAttemptOutcome(false, menuResult["reason"], lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
            }
        }
        if (!menuResult["found"]) {
            return RespawnAttemptOutcome(false, "menu_not_detected", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }
        lastMenuUi := menuResult["ui"]
        RunLogger.Event("reset_menu_detected", Map(
            "setup_attempt", setupAttempt,
            "reset_attempt", resetAttempt,
            "elapsed_ms", menuResult["elapsed_ms"],
            "matched_terms", lastMenuUi.Get("matched_terms", "")
        ))

        if (!CanSendRespawnShortcut(lastMenuUi["state"])) {
            return RespawnAttemptOutcome(false, "menu_not_detected", lastMenuUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }
        RunLogger.Event("reset_respawn_shortcut_sending", Map("setup_attempt", setupAttempt, "reset_attempt", resetAttempt))
        if (!EnsureRobloxActive(targetWindow)) {
            return RespawnAttemptOutcome(false, "focus_failed", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }
        if (!IsFarming) {
            return RespawnAttemptOutcome(false, "stopped", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }
        shortcutCompleted := SendPhysicalRespawnShortcut()
        shortcutSent := true
        RunLogger.Event("reset_respawn_shortcut_sent", Map("setup_attempt", setupAttempt, "reset_attempt", resetAttempt))
        if (!shortcutCompleted || !IsFarming) {
            return RespawnAttemptOutcome(false, "stopped", lastMenuUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }

        confirmationResult := PollRobloxResetUi(targetWindow, "confirmation", 1500, 100)
        lastUi := confirmationResult["ui"]
        lastConfirmationUi := lastUi
        if (confirmationResult["found"]) {
            confirmationMethod := "shortcut"
        } else if (confirmationResult["reason"] != "stopped"
            && confirmationResult["reason"] != "disconnected"
            && confirmationResult["reason"] != "window_missing") {
            lastMenuUi := ReadRobloxPauseMenuState(targetWindow)
            if (CanUseRespawnButtonFallback(lastMenuUi["state"], shortcutSent, fallbackUsed, lastConfirmationUi["state"])) {
                if (!EnsureRobloxActive(targetWindow)) {
                    return RespawnAttemptOutcome(false, "focus_failed", lastMenuUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
                }
                if (!IsFarming) {
                    return RespawnAttemptOutcome(false, "stopped", lastMenuUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
                }
                lastMenuUi := ReadRobloxPauseMenuState(targetWindow)
                if (CanUseRespawnButtonFallback(lastMenuUi["state"], shortcutSent, fallbackUsed, lastConfirmationUi["state"])) {
                    point := GetScaledRespawnButtonPoint(targetWindow)
                    RunLogger.Event("reset_respawn_button_fallback_click", Map(
                        "setup_attempt", setupAttempt,
                        "reset_attempt", resetAttempt,
                        "x", point["x"],
                        "y", point["y"]
                    ))
                    fallbackUsed := true
                    CustomClick(point["x"], point["y"])
                    confirmationResult := PollRobloxResetUi(targetWindow, "confirmation", 1500, 100)
                    lastUi := confirmationResult["ui"]
                    lastConfirmationUi := lastUi
                    if (confirmationResult["found"]) {
                        confirmationMethod := "fallback_click"
                    }
                }
            }
        }

        if (!confirmationResult["found"]) {
            reason := confirmationResult["reason"] == "stopped" || confirmationResult["reason"] == "disconnected" || confirmationResult["reason"] == "window_missing"
                ? confirmationResult["reason"]
                : "confirmation_not_detected"
            return RespawnAttemptOutcome(false, reason, lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }
        RunLogger.Event("reset_confirmation_detected", Map(
            "setup_attempt", setupAttempt,
            "reset_attempt", resetAttempt,
            "method", confirmationMethod,
            "elapsed_ms", confirmationResult["elapsed_ms"],
            "matched_terms", lastConfirmationUi.Get("matched_terms", "")
        ))

        if (!EnsureRobloxActive(targetWindow)) {
            return RespawnAttemptOutcome(false, "focus_failed", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }
        if (!IsFarming) {
            return RespawnAttemptOutcome(false, "stopped", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }
        if (!CanConfirmRespawn(lastConfirmationUi["state"])) {
            return RespawnAttemptOutcome(false, "confirmation_not_detected", lastConfirmationUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"])
        }
        Send "{Enter}"
        confirmSentAt := A_TickCount
        RunLogger.Event("reset_confirm_sent", Map("setup_attempt", setupAttempt, "reset_attempt", resetAttempt))
        clearedResult := PollResetConfirmationCleared(targetWindow, confirmSentAt, 1200, 100)
        lastUi := clearedResult["ui"]
        if (!clearedResult["found"] && clearedResult["reason"] == "confirmation_not_cleared") {
            ; Enter is a non-idempotent respawn command. Once dispatched after a
            ; verified confirmation, stale OCR must never cause a second Enter or
            ; a new respawn session. Navigation will verify the resulting game UI.
            RunLogger.Event("reset_confirmation_clear_pending", Map(
                "setup_attempt", setupAttempt,
                "reset_attempt", resetAttempt,
                "elapsed_ms", clearedResult["elapsed_ms"]
            ))
            return RespawnAttemptOutcome(true, "confirmation_pending", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"], clearedResult.Get("consecutive_absent", 0), true)
        }
        if (!clearedResult["found"]) {
            return RespawnAttemptOutcome(
                false,
                clearedResult["reason"],
                lastUi,
                shortcutSent,
                fallbackUsed,
                lastMenuUi["state"],
                lastConfirmationUi["state"],
                clearedResult.Get("consecutive_absent", 0)
            )
        }

        RunLogger.Event("reset_command_accepted", Map(
            "setup_attempt", setupAttempt,
            "reset_attempt", resetAttempt,
            "elapsed_ms", A_TickCount - attemptStartedAt
        ))
        return RespawnAttemptOutcome(true, "", lastUi, shortcutSent, fallbackUsed, lastMenuUi["state"], lastConfirmationUi["state"], clearedResult.Get("consecutive_absent", 0), true)
    } finally {
        ReleaseMovementKeys()
    }
}

TryResetCharacter(setupAttempt, &successfulResetAttempt) {
    global IsFarming
    successfulResetAttempt := 0
    Loop 3 {
        resetAttempt := A_Index
        resetAttemptStartedAt := A_TickCount
        RunLogger.Event("reset_attempt_start", Map("setup_attempt", setupAttempt, "reset_attempt", resetAttempt))
        try {
            result := AttemptResetCharacter(setupAttempt, resetAttempt)
        } catch Error as err {
            if (err.Message == "GameReconnected") {
                throw err
            }
            result := Map(
                "success", false,
                "reason", "error",
                "ui", ResetUiReadFailed(err.Message)
            )
        } finally {
            ReleaseMovementKeys()
        }

        if (result["success"]) {
            successfulResetAttempt := resetAttempt
            return true
        }
        lastUi := result["ui"]
        RunLogger.Event("reset_attempt_failed", Map(
            "setup_attempt", setupAttempt,
            "reset_attempt", resetAttempt,
            "reason", result["reason"],
            "last_ui_state", lastUi["state"],
            "last_raw", SubStr(lastUi["raw"], 1, 200),
            "consecutive_absent", result.Get("consecutive_absent", 0),
            "elapsed_ms", A_TickCount - resetAttemptStartedAt,
            "shortcut_sent", result.Get("shortcut_sent", false),
            "fallback_used", result.Get("fallback_used", false),
            "last_menu_state", result.Get("last_menu_state", ""),
            "last_confirmation_state", result.Get("last_confirmation_state", "")
        ))
        if (result["reason"] == "stopped" || !IsFarming) {
            return false
        }
        if (result["reason"] == "disconnected") {
            HandleDisconnect()
            return false
        }
    }
    return false
}

TheSetup3() {
    global ResetRecoverySession
    Critical("On")
    try session := ResetRecoverySession.Begin()
    finally Critical("Off")
    if (!session["accepted"]) {
        RunLogger.Event("setup_reset_rejected", Map("reason", "reset_session_active", "generation", session["generation"]))
        return false
    }
    try {
        return TheSetup3Core(session["generation"])
    } finally {
        Critical("On")
        try ResetRecoverySession.End(session["generation"])
        finally Critical("Off")
    }
}

TheSetup3Core(resetGeneration) {
    global IsFarming, MACRO_STATE, CurrentLevel, TextStatus
    global ResetRecoverySession
    if (!IsFarming) {
        ReleaseMovementKeys()
        return false
    }

    TextStatus.Text := "Status: Resetting..."
    MacroEventManager.Broadcast("StatusTextUpdated", "Resetting...")
    RunLogger.Event("setup_reset_start", Map("state", MACRO_STATE))
    setupAttempt := 1
    resetIssued := false
    successfulResetAttempt := 0
    while (setupAttempt <= 4) {
        ReleaseMovementKeys()
        try {
            if (!IsFarming) {
                return false
            }
            if (CheckIfDisconnected()) {
                HandleDisconnect()
            }

            RunLogger.Event("setup_attempt", Map("attempt", setupAttempt))
            issuedThisAttempt := false
            if (!resetIssued) {
                if (!ResetRecoverySession.CanIssueReset(resetGeneration)) {
                    RunLogger.Event("setup_reset_rejected", Map("reason", "generation_already_issued", "generation", resetGeneration))
                    return false
                }
                if (!TryResetCharacter(setupAttempt, &successfulResetAttempt)) {
                    if (!IsFarming) {
                        return false
                    }
                    setupAttempt++
                    continue
                }
                if (!ResetRecoverySession.MarkResetIssued(resetGeneration)) {
                    return false
                }
                resetIssued := true
                issuedThisAttempt := true
            } else {
                RunLogger.Event("setup_reset_reused", Map("setup_attempt", setupAttempt, "generation", resetGeneration))
            }

            if (issuedThisAttempt) {
                RunLogger.Event("respawn_wait_start", Map(
                    "wait_ms", 5500,
                    "setup_attempt", setupAttempt,
                    "reset_attempt", successfulResetAttempt,
                    "generation", resetGeneration
                ))
                if (!StatusSleep(5500, "Status: Waiting for respawn to finish...")) {
                    return false
                }
                RunLogger.Event("respawn_wait_end", Map(
                    "setup_attempt", setupAttempt,
                    "reset_attempt", successfulResetAttempt,
                    "generation", resetGeneration
                ))
            }

            targetWindow := "ahk_exe RobloxPlayerBeta.exe"
            if (!EnsureRobloxActive(targetWindow)) {
                RunLogger.Event("setup_navigation_result", Map(
                    "setup_attempt", setupAttempt,
                    "reset_attempt", successfulResetAttempt,
                    "ui_found", false,
                    "reason", "focus_failed_after_respawn"
                ))
                setupAttempt++
                continue
            }
            if (!IsFarming) {
                return false
            }
            ReleaseMovementKeys()
            CustomClick(754, 475)
            if (!MacroSleep(500)) {
                return false
            }
            ReleaseMovementKeys()
            RunLogger.Event("navigate_showdown_start", Map("setup_attempt", setupAttempt, "reset_attempt", successfulResetAttempt))
            if (!GoToShowdown2()) {
                if (!IsFarming) {
                    return false
                }
                RunLogger.Event("setup_navigation_result", Map(
                    "setup_attempt", setupAttempt,
                    "reset_attempt", successfulResetAttempt,
                    "ui_found", false,
                    "reason", "route_interrupted"
                ))
                setupAttempt++
                continue
            }
            RunLogger.Event("navigate_showdown_end", Map("setup_attempt", setupAttempt, "reset_attempt", successfulResetAttempt))

            uiWaitStartedAt := A_TickCount
            uiFound := false
            loadCardsVisible := false
            showdownVisible := false
            while (A_TickCount - uiWaitStartedAt < 9000) {
                if (!IsFarming) {
                    return false
                }
                if (CheckIfDisconnected()) {
                    HandleDisconnect()
                }
                loadCardsVisible := CheckLoadCardsUI()
                showdownVisible := loadCardsVisible ? false : CheckShowdownUI()
                if (loadCardsVisible || showdownVisible) {
                    uiFound := true
                    break
                }
                if (!MacroSleep(200)) {
                    return false
                }
            }

            navigationFields := Map(
                "setup_attempt", setupAttempt,
                "reset_attempt", successfulResetAttempt,
                "ui_found", uiFound,
                "load_cards", loadCardsVisible,
                "showdown", showdownVisible,
                "elapsed_ms", A_TickCount - uiWaitStartedAt
            )
            RunLogger.Event("setup_navigation_result", navigationFields)
            if (uiFound) {
                RunLogger.Event("setup_ui_found", navigationFields)
                return true
            }

            RunLogger.Event("setup_ui_missing_after_attempt", navigationFields)
            setupAttempt++
        } finally {
            ReleaseMovementKeys()
        }
    }

    RunLogger.AbandonRun("setup_failed", Map("last_level", CurrentLevel))
    RunLogger.Event("setup_retry_scheduled", Map("reason", "setup_failed"))
    MacroEventManager.Broadcast("StatusTextUpdated", "Setup failed; retrying...")
    MACRO_STATE := "PREPARATION"
    Sleep(2000)
    return false
}

GetLegacyShowdownAnchorPointForSize(clientWidth, clientHeight) {
    return Map(
        "x", Round(889 * clientWidth / 1264),
        "y", Round(34 * clientHeight / 681)
    )
}

GetLegacyShowdownAnchorPoint(targetWindow := "ahk_exe RobloxPlayerBeta.exe") {
    clientWidth := 1264
    clientHeight := 681
    try WinGetClientPos(, , &clientWidth, &clientHeight, targetWindow)
    return GetLegacyShowdownAnchorPointForSize(clientWidth, clientHeight)
}

GoToShowdown2() {
    global IsFarming
    ReleaseMovementKeys()
    try {
        if (!IsFarming) {
            return false
        }

        MacroEventManager.Broadcast("StatusTextUpdated", "Going to showdown...")
        targetWindow := "ahk_exe RobloxPlayerBeta.exe"
        anchorPoint := GetLegacyShowdownAnchorPoint(targetWindow)
        RunLogger.Event("go_to_showdown_step", Map(
            "step", "open_market_anchor",
            "x", anchorPoint["x"],
            "y", anchorPoint["y"]
        ))
        CustomClick(anchorPoint["x"], anchorPoint["y"])
        if (!MacroSleep(500)) {
            return false
        }

        if (!IsFarming) {
            return false
        }
        RunLogger.Event("go_to_showdown_step", Map("step", "move_s", "duration_ms", 11300))
        if (!HoldMovementKeyFor("s", 11300)) {
            return false
        }

        if (!IsFarming) {
            return false
        }

        RunLogger.Event("go_to_showdown_step", Map("step", "move_a", "duration_ms", 2300))
        if (!HoldMovementKeyFor("a", 2300)) {
            return false
        }
        if (!MacroSleep(500)) {
            return false
        }

        return true
    } finally {
        ReleaseMovementKeys()
    }
}
