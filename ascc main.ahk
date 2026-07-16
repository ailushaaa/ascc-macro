#Requires AutoHotkey v2.0
#SingleInstance Force

; === LIBRARIES AND DEPENDENCIES ===
#include core\team_presets.ahk ; named card-selection action sequences
#include core\config.ahk ; config handler to save macro settings
#include core\logger.ahk ; run analytics and diagnostic event logger
#include core\showdown_progress.ahk ; Target Level progress from confirmed battle results
#include lib\OCR.ahk ; OCR library, shoutout Descolada on github
#include core\game_ocr.ahk ; English-only wrapper for in-game OCR
#include core\enemy_telemetry.ahk ; completed-wave enemy Max HP/ATK telemetry
#include lib\Gdip_All.ahk
#include lib\Gdip_ImageSearch.ahk
#include assets\imagesearch\base64images.ahk ; ui image assets as base64 string

; === INCLUDES ===
#include core\failsafes.ahk ; UI checks, disconnect procedures
#include core\navigation.ahk ; clicks, movement, window sizing
#include core\showdown.ahk ; loading cards, farm loops
#include gui\interface.ahk ; GUI

; === Event Manager Class ===
class MacroEventManager {
    static listeners := Map() ; make listeners a dictionary

    static Listen(eventName, callback) {
        if !this.listeners.Has(eventName)
            this.listeners[eventName] := []

        this.listeners[eventName].Push(callback)
    } ; if there's no such eventName yet, make one, then insert the function (callback) into its value

    static Broadcast(eventName, data*) {
        if this.listeners.Has(eventName) {
            for callback in this.listeners[eventName]
                callback(data*)
        }
    } ; if the eventName exists, insert whatever's in data* into the function's parameter and execute it, do this for every function assigned to this event
}

; === GLOBAL VARIABLES ===
global TargetMonitor := 1 ; Set to 1 for Primary Monitor, 2 for Secondary, etc...
global LevelToStop := 5
global IsAutoStop := false ; used for auto level stop
global IsRiskAutoStop := false
global StopMode := "Manual"
global SpeedProfile := "Balanced"
global CurrentLevel := 0
global CurrentLevel2 := 0 ; for potions part (to be developed in the future)
global IsFarming := false
global MACRO_STATE := "IDLE" ; IDLE, PREPARATION (setting window size, going to showdown area, etc), LOADING_CARDS, FARM_LOOP, CLAIMING, RECONNECTING
global CURRENT_ACTION := "Awaiting start..." ; this is just for tracking the macro for debugging purposes

global IsRecoveryMode := false
global IsManualShutdown := false ; set when the user intentionally closes the macro
global ReconnectInProgress := false
global ForceClaimReason := ""
global RiskAutoLowHpPending := false
global RiskAutoLowHpPendingLevel := 0
if (A_Args.Length > 0 && A_Args[1] == "/recovery") {
    IsRecoveryMode := true
}

CoordMode("Mouse", "Client")
CoordMode("Pixel", "Client")
CoordMode("ToolTip", "Screen")
DllCall("SetThreadDpiAwarenessContext", "ptr", -4)

; === GDI+ STUFF ===
global pToken := Gdip_Startup()
if (!pToken) {
    MsgBox("GDI+ failed to start! The macro cannot run.")
    ExitApp()
}

OnExit(ExitFunc)
ExitFunc(*) {
    global pToken

    DetectHiddenWindows(true)
    
    targetGuardHwnd := "heartbeat.ahk ahk_class AutoHotkey"
    if WinExist(targetGuardHwnd) {
        WinClose(targetGuardHwnd)
    } 

    Gdip_Shutdown(pToken)
    ExitApp()
}

; === HEARTBEAT LAUNCHER ===
if !WinExist("heartbeat.ahk") {
    if FileExist(A_ScriptDir "\heartbeat.ahk") {
        Run('"' . A_AhkPath . '" "' . A_ScriptDir '\heartbeat.ahk"')
    }
} ; if heartbeat.ahk isn't open, run it

SetTimer(SendHeartbeatPulse, 10000) ; send pulse every 10 seconds

CreateGUI()
return ; THE WALL

; === UTILITY FUNCTIONS ===
SendHeartbeatPulse() {
    global MACRO_STATE, CURRENT_ACTION
    DetectHiddenWindows(true)
    if (targetHwnd := WinExist("heartbeat.ahk")) {
        dataString := MACRO_STATE . "|" . CURRENT_ACTION
        cds := Buffer(A_PtrSize * 3, 0)
        NumPut("UPtr", 1, cds, 0)
        NumPut("UInt", (StrLen(dataString) + 1) * 2, cds, A_PtrSize)
        NumPut("UPtr", StrPtr(dataString), cds, A_PtrSize * 2)

        DllCall("SendMessage", "Ptr", targetHwnd, "UInt", 0x004A, "Ptr", A_ScriptHwnd, "Ptr", cds.Ptr)
    }
} ; tells heartbeat.ahk that the macro is alive and working fine

DebugLog(actionString) {
    global CURRENT_ACTION := actionString
    SendHeartbeatPulse() ; Force an immediate pulse so the UI updates instantly
}

Highlight(x?, y?, w?, h?, showTime:=0, color:="Red", d:=2) {
    static guis := []

    if !IsSet(x) {
        for _, r in guis
            r.Destroy()
        guis := []
        return
    }
    if !guis.Length {
        Loop 4
            guis.Push(Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08000000"))
    }
    Loop 4 {
        i:=A_Index
        , x1:=(i=2 ? x+w : x-d)
        , y1:=(i=3 ? y+h : y-d)
        , w1:=(i=1 or i=3 ? w+2*d : d)
        , h1:=(i=2 or i=4 ? h+2*d : d)
        guis[i].BackColor := color
        guis[i].Show("NA x" . x1 . " y" . y1 . " w" . w1 . " h" . h1)
    }
    if showTime > 0 {
        Sleep(showTime)
        Highlight()
    } else if showTime < 0
        SetTimer(Highlight, -Abs(showTime))
} ; for highlighting where OCR is scanning

StatusSleep(timeMs, statusText) {
    global TextStatus, IsFarming
    endTime := A_TickCount + timeMs
    
    while (A_TickCount < endTime) {
        if (!IsFarming) {
            return false
        }

        ; Universal check!
        if (CheckIfDisconnected()) {
            HandleDisconnect()
        }
        MaybeDismissBlockingPopups()
        
        timeLeft := Round((endTime - A_TickCount) / 1000, 1)
        TextStatus.Text := statusText . " (" . timeLeft . "s)"
        Sleep(100) 
    }
    TextStatus.Text := statusText 
    return true
} ; just to show countdowns of sleep function if ever they are longer than 2000ms ?

MacroSleep(timeMs, stepMs := 100) {
    global IsFarming
    endTime := A_TickCount + timeMs

    while (A_TickCount < endTime) {
        if (!IsFarming) {
            return false
        }

        if (CheckIfDisconnected()) {
            HandleDisconnect()
        }
        MaybeDismissBlockingPopups()

        Sleep(Min(stepMs, endTime - A_TickCount))
    }

    return true
}

; === State Manager Engine ===
PerformMacroState() {
    global MACRO_STATE, IsFarming, LevelToStop, CurrentLevel, IsAutoStop, IsRiskAutoStop, StopMode, SpeedProfile

    lastState := ""
    stateEnteredAt := 0
    stateTimeoutMs := 90000

    while (IsFarming) {
        try {
            if (MACRO_STATE != lastState) {
                lastState := MACRO_STATE
                stateEnteredAt := A_TickCount
                RunLogger.Event("state_enter", Map("state", MACRO_STATE, "current_level", CurrentLevel, "target_level", LevelToStop))
            }

            if (MACRO_STATE != "IDLE" && MACRO_STATE != "FARM_LOOP" && A_TickCount - stateEnteredAt > stateTimeoutMs) {
                MacroEventManager.Broadcast("StatusTextUpdated", "State timed out; resetting...")
                RunLogger.Event("state_timeout", Map("state", MACRO_STATE, "timeout_ms", stateTimeoutMs, "current_level", CurrentLevel))
                RunLogger.AbandonRun("state_timeout", Map("state", MACRO_STATE, "last_level", CurrentLevel))
                MACRO_STATE := "PREPARATION"
                lastState := ""
                continue
            }

            switch MACRO_STATE {
                case "PREPARATION":
                    ; if !ProcessExist("RobloxPlayerBeta.exe") {
                    ;     LaunchASCCviaDeeplink()
                    ; } ; if game down, open ASCC via Deeplink (roblox://placeId=109715918987082)

                    if !WinExist("ahk_exe RobloxPlayerBeta.exe") {
                        DebugLog("No game window found. Triggering Deeplink...")
                        
                        ; If the launcher fails or times out, restart the loop from the top
                        if !LaunchASCCviaDeeplink() {
                            Sleep(2000)
                            continue 
                        }
                    }

                    if WinWait("ahk_exe RobloxPlayerBeta.exe",, 15) {
                        DebugLog("Focusing and Resizing...")
                        FocusRoblox()
                        SetWindowSize()
                        Sleep(500)
                    } else {
                        DebugLog("Window failed to appear after launch.")
                        continue ; Restart the loop
                    }

                    FocusRoblox()
                    SetWindowSize()
                    Sleep(500)
                    DismissBlockingPopups()

                    if (CheckLoadCardsUI()) {
                        RunLogger.Event("preparation_ui_detected", Map("ui", "load_cards"))
                        MACRO_STATE := "LOADING_CARDS"
                        continue
                    }

                    if (CheckShowdownUI()) {
                        MacroEventManager.Broadcast("StatusTextUpdated", "Active run detected; resuming farming...")
                        RunLogger.Event("preparation_ui_detected", Map("ui", "showdown"))
                        MACRO_STATE := "FARM_LOOP"
                        continue
                    }

                    if (!CheckLoadCardsUI() && !CheckShowdownUI()) {
                        RunLogger.Event("preparation_ui_missing", Map("action", "setup"))
                        TheSetup3()
                    }

                    if (!IsFarming) {
                        break
                    }

                    if (CheckLoadCardsUI()) {
                        RunLogger.Event("preparation_ui_detected", Map("ui", "load_cards_after_setup"))
                        MACRO_STATE := "LOADING_CARDS"
                        continue
                    }

                    if (CheckShowdownUI()) {
                        MacroEventManager.Broadcast("StatusTextUpdated", "Active run detected; resuming farming...")
                        RunLogger.Event("preparation_ui_detected", Map("ui", "showdown_after_setup"))
                        MACRO_STATE := "FARM_LOOP"
                        continue
                    }

                    if (!CheckLoadCardsUI() && !CheckShowdownUI()) {
                        Sleep(1000)
                        continue
                    }

                    MACRO_STATE := "LOADING_CARDS"
                
                case "LOADING_CARDS": 
                    CurrentLevel := 0
                    MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)
                    MacroEventManager.Broadcast("StatusTextUpdated", "Loading cards...")
                    RunLogger.Event("load_cards_begin", Map("target_level", LevelToStop, "auto_stop", IsAutoStop, "risk_auto", IsRiskAutoStop))
                    BeginTargetCycleTiming()
                    loadCardsResult := LoadCards()
                    if (!TeamPresetCanEnterBattle(loadCardsResult)) {
                        RunLogger.AbandonRun("card_selection_failed", Map("reason", loadCardsResult["error"]))
                        MacroEventManager.Broadcast("StatusTextUpdated", loadCardsResult["error"])
                        IsFarming := false
                        MACRO_STATE := "IDLE"
                        MacroEventManager.Broadcast("FarmingStopped")
                        continue
                    }
                    RunLogger.StartRun(Map(
                        "target_level", LevelToStop,
                        "auto_stop", IsAutoStop,
                        "risk_auto", IsRiskAutoStop,
                        "stop_mode", StopMode,
                        "speed_profile", SpeedProfile,
                        "preset_id", loadCardsResult.Get("preset_id", ""),
                        "preset_name", loadCardsResult.Get("preset_name", "")
                    ))
                    if (!EnterShowdownBattle()) {
                        if (!IsFarming) {
                            MACRO_STATE := "IDLE"
                            continue
                        }
                        RunLogger.AbandonRun("load_cards_battle_click_failed")
                        MacroEventManager.Broadcast("StatusTextUpdated", "Could not start showdown; retrying setup...")
                        MACRO_STATE := "PREPARATION"
                        continue
                    }
                    itemSetupResult := UseSelectedBattleItems()
                    firstBattleStarted := false
                    firstBattleStartError := ""
                    try {
                        firstBattleStarted := StartShowdownFight(itemSetupResult)
                    } catch Error as startErr {
                        if (startErr.Message == "GameReconnected") {
                            throw startErr
                        }
                        firstBattleStartError := startErr.Message
                    }
                    if (!firstBattleStarted) {
                        if (!IsFarming) {
                            MACRO_STATE := "IDLE"
                            continue
                        }
                        showdownReady := CheckShowdownUI()
                        failureReason := firstBattleStartError != ""
                            ? "click_error"
                            : (showdownReady ? "start_rejected" : "showdown_ui_missing")
                        RunLogger.Event("first_battle_start_failed", Map(
                            "reason", failureReason,
                            "showdown_ui", showdownReady,
                            "error", firstBattleStartError
                        ))
                        MacroEventManager.Broadcast("StatusTextUpdated", "First battle did not start; recovering safely...")
                        MACRO_STATE := "PREPARATION"
                        continue
                    }
                    MACRO_STATE := "FARM_LOOP"
                
                case "FARM_LOOP":
                    RunFarmLoop()

                case "CLAIMING": 
                    ClaimRewards()
            }
        } catch Error as err {
            if (err.Message == "GameReconnected") {
                MACRO_STATE := "PREPARATION"
                continue
            } else {
                throw err
            }
        }
        Sleep(50)
    }
    MacroEventManager.Broadcast("FarmingStopped")
}

; === HOTKEYS ===
F10:: {
    StopMacro()
}

Insert:: {
    StopMacro()
} ; stops farming

End:: {
    global IsManualShutdown
    IsManualShutdown := true
    ExitApp
}

Home::Pause(-1) ; actually pausing the whole process, as if time has stopped

; ^t:: {
;     if CheckShowdownUI() {
;         MsgBox("Found!")
;     } else {
;         MsgBox("Not found")
;     }
; }
; this is just for testing image search, dont mind it

^F12:: {
    MsgBox("Main script thread is now locked! Click OK to unfreeze, or wait 45 seconds to let the Heartbeat kill this process.")
    Loop {
        Sleep(1000) ; This loop will block the script from doing anything else permenantly
    }
}
