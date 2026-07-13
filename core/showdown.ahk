#Requires AutoHotkey v2.0
global CurrentLevel, LevelToStop, MACRO_STATE, IsFarming

LoadCards() {
    ; load settings from config.ini
    global IniFilePath
    strongX := IniRead(IniFilePath, "LoadCards", "StrongX", 0)
    strongY := IniRead(IniFilePath, "LoadCards", "StrongY", 0)
    scrollAmount := IniRead(IniFilePath, "LoadCards", "ScrollAmount", 0)
    weak1X := IniRead(IniFilePath, "LoadCards", "Weak1X", 0)
    weak1Y := IniRead(IniFilePath, "LoadCards", "Weak1Y", 0)
    weak2X := IniRead(IniFilePath, "LoadCards", "Weak2X", 0)
    weak2Y := IniRead(IniFilePath, "LoadCards", "Weak2Y", 0)

    if (CheckIfDisconnected()) {
        HandleDisconnect()
    }

    if (strongX == 0 || weak1X == 0) {
        MacroEventManager.Broadcast("FarmingStopped")
        MsgBox("Load Card Settings uncalibrated! Please calibrate them.")
        return
    }

    CustomClick(strongX, strongY)
    RunLogger.Event("load_card_click", Map("slot", "strong", "x", strongX, "y", strongY))
    Sleep(10)
    loop scrollAmount {
            Send "{WheelDown 30}"
            Sleep(40)
    }
    CustomClick(weak1X, weak1Y)
    RunLogger.Event("load_card_click", Map("slot", "weak1", "x", weak1X, "y", weak1Y))
    Sleep(10)
    CustomClick(weak2X, weak2Y)
    RunLogger.Event("load_card_click", Map("slot", "weak2", "x", weak2X, "y", weak2Y))
    Sleep(20)
} ; loads the cards

EnterShowdownBattle() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow) {
        return false
    }

    Loop 4 {
        if (!CheckLoadCardsUI()) {
            return true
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
        Sleep(700)
    }

    return !CheckLoadCardsUI()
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
        menuText := OCR.FromWindow(targetWindow, {x: 680, y: 215, w: 340, h: 310, scale: 2}).Text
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
        popupText := OCR.FromWindow(targetWindow, {x: 450, y: 290, w: 360, h: 160, scale: 2}).Text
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
    settings := GetBattleItemSettings()
    if (!settings["UseBattleItems"]) {
        return
    }

    DenyStaleBattleItemConfirms("before_item_setup")

    selected := []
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

    if (!selected.Length) {
        RunLogger.Event("item_setup_skipped", Map("reason", "no_items_selected"))
        return
    }

    MacroEventManager.Broadcast("StatusTextUpdated", "Using battle items...")
    RunLogger.Event("item_setup_start", Map("count", selected.Length))
    for item in selected {
        if (!IsFarming) {
            break
        }
        CloseBattleItemsMenuIfOpen()
        Sleep(300)
        UseSingleBattleItem(item.name, item.y, item.requiresCard, item.keyword)
        Sleep(900)
    }
    CloseBattleItemsMenuIfOpen()
    RunLogger.Event("item_setup_end")
}

StartShowdownFight() {
    DenyStaleBattleItemConfirms("before_start_fight")
    CloseBattleItemsMenuIfOpen()
    Sleep(600)
    CustomClick(783, 496)
    RunLogger.Event("start_fight_click", Map("x", 783, "y", 496))
    Sleep(900)
}

ClaimRewards() {
    global MACRO_STATE, IsFarming, CheckboxRepeat, CurrentLevel, LevelToStop, IsAutoStop, ForceClaimReason
    MacroEventManager.Broadcast("StatusTextUpdated", "Goal reached! Claiming...")
    forceClaim := ForceClaimReason != ""
    RunLogger.Event("claim_start", Map("current_level", CurrentLevel, "target_level", LevelToStop, "auto_stop", IsAutoStop, "force_reason", ForceClaimReason))
    claimFailCount := 0
    claimStartTime := A_TickCount
    cashOutClickedAt := 0
    forcedClaimClickCount := 0
    loop {
        try {
            if (CheckIfDisconnected()) {
                HandleDisconnect()
            }

            if (!IsFarming) {
                MACRO_STATE := "IDLE"
                break
            }

            if (!IsAutoStop && CurrentLevel <= LevelToStop && !forceClaim) {
                MacroEventManager.Broadcast("StatusTextUpdated", "Claim blocked: current level " . CurrentLevel . "/" . LevelToStop)
                MACRO_STATE := "FARM_LOOP"
                break
            }

            if (!CheckClaimButton()) {
                claimFailCount++

                if (CheckLoadCardsUI()) {
                    RecordRiskOutcome(ForceClaimReason, CurrentLevel)
                    RunLogger.EndRun("claimed_load_cards_detected", Map("final_level", CurrentLevel, "claim_fail_count", claimFailCount))
                    CurrentLevel := 0
                    MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                    MACRO_STATE := "LOADING_CARDS"
                    break
                }

                if (cashOutClickedAt) {
                    cashOutElapsed := A_TickCount - cashOutClickedAt

                    if (cashOutElapsed < 900) {
                        MacroEventManager.Broadcast("StatusTextUpdated", "Waiting for claim button...")
                        Sleep(200)
                        continue
                    }

                    if (forcedClaimClickCount < 3) {
                        MacroEventManager.Broadcast("StatusTextUpdated", "Trying final claim click...")
                        CustomClick(635, 511)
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

                    RunLogger.AbandonRun("claim_timeout_after_cashout", Map("last_level", CurrentLevel, "claim_fail_count", claimFailCount, "forced_claim_clicks", forcedClaimClickCount))
                    ForceClaimReason := ""
                    CurrentLevel := 0
                    MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                    MACRO_STATE := "PREPARATION"
                    break
                }

                if (!CheckShowdownUI() && claimFailCount >= 4) {
                    RunLogger.AbandonRun("claim_ui_missing", Map("last_level", CurrentLevel, "claim_fail_count", claimFailCount))
                    ForceClaimReason := ""
                    MACRO_STATE := "PREPARATION"
                    break
                }

                if (claimFailCount >= 6 || A_TickCount - claimStartTime > 15000) {
                    RunLogger.AbandonRun("claim_timeout", Map("last_level", CurrentLevel, "claim_fail_count", claimFailCount))
                    ForceClaimReason := ""
                    MACRO_STATE := "PREPARATION"
                    break
                }

                CustomClick(782, 584)
                RunLogger.Event("cash_out_click", Map("current_level", CurrentLevel, "attempt", claimFailCount))
                cashOutClickedAt := A_TickCount
                claimFailCount := 0
                Sleep(300)
            } else {
                CustomClick(635, 511)
                RunLogger.Event("claim_click", Map("current_level", CurrentLevel))
                Highlight()
                ToolTip()

                MacroEventManager.Broadcast("StatusTextUpdated", "Waiting for UI to clear...")
                waitStart := A_TickCount
                claimFinished := false
                Loop {
                    if (!IsFarming) {
                        MACRO_STATE := "IDLE"
                        claimFinished := true
                        break
                    }

                    if (CheckIfDisconnected()) {
                        HandleDisconnect()
                    }

                    if (CheckboxRepeat.Value == 0) {
                        IsFarming := false
                        MACRO_STATE := "IDLE"
                        RecordRiskOutcome(ForceClaimReason, CurrentLevel)
                        RunLogger.EndRun("claimed_repeat_off", Map("final_level", CurrentLevel))
                        ForceClaimReason := ""
                        MacroEventManager.Broadcast("FarmingStopped")
                        claimFinished := true
                        break
                    }

                    if (CheckLoadCardsUI()) {
                        finalLevel := CurrentLevel
                        CurrentLevel := 0
                        MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                        RecordRiskOutcome(ForceClaimReason, finalLevel)
                        RunLogger.EndRun("claimed_repeat_on", Map("final_level", finalLevel))
                        ForceClaimReason := ""
                        MACRO_STATE := "LOADING_CARDS"
                        claimFinished := true
                        break
                    }

                    if (A_TickCount - waitStart > 8000) {
                        RunLogger.AbandonRun("claim_clear_timeout", Map("last_level", CurrentLevel))
                        ForceClaimReason := ""
                        CurrentLevel := 0
                        MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                        MACRO_STATE := "PREPARATION"
                        claimFinished := true
                        break
                    }

                    Sleep(200)
                }
                if (claimFinished) {
                    break
                }
            }
        } catch Error as err {
            if (err.Message == "GameReconnected") {
                throw err
            }
            Sleep(500)
        }

        Sleep(20)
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

    nextText := OCR.FromWindow(targetWindow, {x: 720, y: 455, w: 140, h: 85}).Text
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
        buttonText := OCR.FromWindow(targetWindow, {x: 690, y: 500, w: 220, h: 65, scale: 2}).Text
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
        victoryText := OCR.FromWindow(targetWindow, {x: 350, y: 445, w: 520, h: 80, scale: 2}).Text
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
        resultText := OCR.FromWindow(targetWindow, {x: 420, y: 240, w: 430, h: 85, scale: 2}).Text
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
        candidateText := OCR.FromWindow(targetWindow, {x: region.x, y: region.y, w: region.w, h: region.h, scale: 2}).Text
        levelText := ExtractShowdownLevel(candidateText)
        if (levelText != "") {
            ocrText := candidateText
            return levelText
        }
    }

    ocrText := OCR.FromWindow(targetWindow, {x: regions[1].x, y: regions[1].y, w: regions[1].w, h: regions[1].h, scale: 2}).Text
    return ""
}

LogTrainingSnapshot(targetWindow, level, phase) {
    if (!RunLogger.Enabled("Basic") || !WinExist(targetWindow)) {
        return
    }

    try {
        battleText := OCR.FromWindow(targetWindow, {x: 245, y: 195, w: 300, h: 55, scale: 2}).Text
        teamText := OCR.FromWindow(targetWindow, {x: 260, y: 275, w: 380, h: 190, scale: 2}).Text
        enemyText := OCR.FromWindow(targetWindow, {x: 670, y: 245, w: 360, h: 225, scale: 2}).Text
        rewardText := OCR.FromWindow(targetWindow, {x: 250, y: 505, w: 420, h: 115, scale: 2}).Text
        actionText := OCR.FromWindow(targetWindow, {x: 360, y: 470, w: 520, h: 85, scale: 2}).Text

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
        teamText := OCR.FromWindow(targetWindow, {x: 260, y: 275, w: 380, h: 190, scale: 2}).Text
        enemyText := OCR.FromWindow(targetWindow, {x: 670, y: 245, w: 360, h: 225, scale: 2}).Text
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
RunFarmLoop() {
    global CurrentLevel, LevelToStop, IsFarming, MACRO_STATE, IsAutoStop, IsRiskAutoStop, ForceClaimReason, SpeedProfile, RiskAutoLowHpPending, RiskAutoLowHpPendingLevel
    RiskAutoLowHpPending := false
    RiskAutoLowHpPendingLevel := 0
    if (RunLogger.Enabled() && RunLogger.runId == "") {
        RunLogger.StartRun(Map("target_level", LevelToStop, "auto_stop", IsAutoStop, "risk_auto", IsRiskAutoStop, "speed_profile", SpeedProfile, "resume", true))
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
    
    Loop {
        if (!IsFarming)
            break
            
        try {
            if (CheckIfDisconnected()) {
                HandleDisconnect()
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
                throw err
            }
            Sleep(500)
        }
        
        Sleep(20)
    }
}
