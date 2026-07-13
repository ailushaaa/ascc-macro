#Requires AutoHotkey v2.0
global TargetMonitor, MACRO_STATE, CurrentLevel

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

TheSetup3() {
    global IsFarming, MACRO_STATE, CurrentLevel, TextStatus
    if (!IsFarming) {
        return false
    }

    TextStatus.Text := "Status: Resetting..."
    MacroEventManager.Broadcast("StatusTextUpdated", "Resetting...")
    RunLogger.Event("setup_reset_start", Map("state", MACRO_STATE))
    showdownNavigateFailCount := 0
    while (showdownNavigateFailCount <= 3) {
        if (!IsFarming) {
            return false
        }

        if (CheckIfDisconnected()) {
            HandleDisconnect()
        }

        RunLogger.Event("setup_attempt", Map("attempt", showdownNavigateFailCount + 1))
        Send "{Escape}"
        if (!MacroSleep(500)) {
            return false
        }
        Send "R"
        if (!MacroSleep(500)) {
            return false
        }
        Send "{Enter}"
        RunLogger.Event("respawn_wait_start", Map("wait_ms", 5500))
        if (!StatusSleep(5500, "Status: Waiting for respawn to finish...")) {
            return false
        }
        RunLogger.Event("respawn_wait_end")

        CustomClick(754, 475)
        if (!MacroSleep(500)) {
            return false
        }
        RunLogger.Event("navigate_showdown_start")
        if (!GoToShowdown2()) {
            return false
        }
        RunLogger.Event("navigate_showdown_end")

        uiFound := false
        Loop 30 {
            if (!IsFarming) {
                return false
            }

            if (CheckLoadCardsUI() || CheckShowdownUI()) {
                uiFound := true
                break
            }
            if (!MacroSleep(200)) {
                return false
            }
        }
        if (uiFound) {
            RunLogger.Event("setup_ui_found", Map(
                "attempt", showdownNavigateFailCount + 1,
                "load_cards", CheckLoadCardsUI(),
                "showdown", CheckShowdownUI()
            ))
            return true
        }   else {
            RunLogger.Event("setup_ui_missing_after_attempt", Map("attempt", showdownNavigateFailCount + 1))
            showdownNavigateFailCount++
        }
    }

    RunLogger.AbandonRun("setup_failed", Map("last_level", CurrentLevel))
    RunLogger.Event("setup_retry_scheduled", Map("reason", "setup_failed"))
    MacroEventManager.Broadcast("StatusTextUpdated", "Setup failed; retrying...")
    MACRO_STATE := "PREPARATION"
    Sleep(2000)
    return false
}

GoToShowdown2() {
    global IsFarming
    if (!IsFarming) {
        return false
    }

    MacroEventManager.Broadcast("StatusTextUpdated", "Going to showdown...")
    RunLogger.Event("go_to_showdown_step", Map("step", "open_menu"))
    CustomClick(804, 34)
    if (!MacroSleep(500)) {
        return false
    }

    Send "{s down}"
    RunLogger.Event("go_to_showdown_step", Map("step", "move_s", "duration_ms", 11300))
    if (!MacroSleep(11300)) {
        Send "{s up}"
        return false
    }
    Send "{s up}"

    if (!IsFarming) {
        return false
    }

    Send "{a down}"
    RunLogger.Event("go_to_showdown_step", Map("step", "move_a", "duration_ms", 2300))
    if (!MacroSleep(2300)) {
        Send "{a up}"
        return false
    }
    Send "{a up}"
    if (!MacroSleep(500)) {
        return false
    }

    return true
}
