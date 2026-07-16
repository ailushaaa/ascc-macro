#Requires AutoHotkey v2.0

; === UI CHECKS ===
CheckShowdownUI() {
    return ImageSearchBase64(GetShowdownUIBase64())
} ; checks if the showdown UI is on the screen by checking if the top left icon of the showdown is on the screen

CheckIfIngame() {
    FocusRoblox()
    return ImageSearchBase64(GetIfIngameBase64())
} ; checks if the player is ingame

CheckLoadCardsUI() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow) {
        return false
    }

    FocusRoblox()
    if (ImageSearchBase64(GetLoadCardsUIBase64())) {
        return true
    }

    return CheckLoadCardsButtonSignature(targetWindow)
} ; checks if in load card menu of showdown

CheckLoadCardsButtonSignature(targetWindow) {
    try {
        WinGetClientPos(&clientX, &clientY, &clientWidth, &clientHeight, targetWindow)
        if (clientWidth < 800 || clientHeight < 500) {
            return false
        }

        ; Roblox rearranges the right panel slightly between a bordered
        ; 1280x720 window (1264x681 client) and a full 16:9 client.
        if (clientHeight / clientWidth >= 0.55) {
            referenceWidth := 1280
            referenceHeight := 720
            greenPoints := [[830, 544], [970, 544], [830, 576], [970, 576]]
            orangePoints := [[840, 597], [960, 597], [840, 613], [960, 613]]
        } else {
            referenceWidth := 1264
            referenceHeight := 681
            greenPoints := [[800, 515], [950, 515], [800, 545], [950, 545]]
            orangePoints := [[815, 565], [940, 565], [815, 580], [940, 580]]
        }

        ; The card menu uniquely has a green BATTLE button directly above an
        ; orange HISTORY button. Sample solid areas away from their text.
        greenHits := 0
        orangeHits := 0

        for point in greenPoints {
            x := Round(point[1] * clientWidth / referenceWidth)
            y := Round(point[2] * clientHeight / referenceHeight)
            if (IsLoadCardsBattleGreen(PixelGetColor(x, y, "RGB"))) {
                greenHits++
            }
        }

        for point in orangePoints {
            x := Round(point[1] * clientWidth / referenceWidth)
            y := Round(point[2] * clientHeight / referenceHeight)
            if (IsLoadCardsHistoryOrange(PixelGetColor(x, y, "RGB"))) {
                orangeHits++
            }
        }

        return greenHits >= 3 && orangeHits >= 3
    } catch {
        return false
    }
}

IsLoadCardsBattleGreen(color) {
    red := (color >> 16) & 0xFF
    green := (color >> 8) & 0xFF
    blue := color & 0xFF
    return green >= 150 && green >= red + 75 && blue <= 70
}

IsLoadCardsHistoryOrange(color) {
    red := (color >> 16) & 0xFF
    green := (color >> 8) & 0xFF
    blue := color & 0xFF
    return red >= 150 && green >= 65 && red >= green + 40 && blue <= 90
}

CheckIfDisconnected() {
    if (ImageSearchBase64(GetIfDisconnectedBase64())) {
        return true
    }

    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow) {
        return false
    }

    try {
        disconnectText := OCR.FromWindow(targetWindow, {x: 420, y: 240, w: 430, h: 260, scale: 2}).Text
        disconnectText := StrUpper(disconnectText)
        disconnectText := StrReplace(disconnectText, "0", "O")
        disconnectText := StrReplace(disconnectText, "1", "I")
        disconnectText := StrReplace(disconnectText, "|", "I")

        return InStr(disconnectText, "DISCONNECTED")
            || InStr(disconnectText, "ERROR CODE")
            || InStr(disconnectText, "RECONNECT")
            || InStr(disconnectText, "INTERNET CONNECTION")
    } catch {
        return false
    }
} ; checks for disconnected UI

CheckClaimButton() {
    return ImageSearchBase64(GetClaimButtonBase64())
} ; checks for claim button UI

NormalizeBlockingPopupText(rawText) {
    normalized := StrUpper(String(rawText))
    normalized := StrReplace(normalized, "`r", " ")
    normalized := RegExReplace(normalized, "\s+", " ")
    normalized := StrReplace(normalized, "0", "O")
    normalized := StrReplace(normalized, "1", "I")
    normalized := StrReplace(normalized, "|", "I")
    return Trim(normalized)
}

ScaleClientPoint(referenceX, referenceY, clientWidth, clientHeight, referenceWidth := 1264, referenceHeight := 681) {
    return Map(
        "x", Round(referenceX * clientWidth / referenceWidth),
        "y", Round(referenceY * clientHeight / referenceHeight)
    )
}

ReadJoinEventPopupText(targetWindow) {
    WinGetClientPos(, , &clientWidth, &clientHeight, targetWindow)
    topLeft := ScaleClientPoint(420, 145, clientWidth, clientHeight)
    bottomRight := ScaleClientPoint(840, 575, clientWidth, clientHeight)
    return GameOCR.FromWindow(targetWindow, {
        x: topLeft["x"],
        y: topLeft["y"],
        w: Max(1, bottomRight["x"] - topLeft["x"]),
        h: Max(1, bottomRight["y"] - topLeft["y"]),
        scale: 2
    }).Text
}

IsJoinEventPopupText(rawText) {
    normalized := NormalizeBlockingPopupText(rawText)
    return InStr(normalized, "JOIN EVENT")
        || (InStr(normalized, "NOTIFY ME") && InStr(normalized, "EVENT"))
}

DismissJoinEventPopup(targetWindow) {
    rawText := ReadJoinEventPopupText(targetWindow)
    if (!IsJoinEventPopupText(rawText)) {
        return false
    }

    WinGetClientPos(, , &clientWidth, &clientHeight, targetWindow)
    closePoint := ScaleClientPoint(474, 184, clientWidth, clientHeight)
    MacroEventManager.Broadcast("StatusTextUpdated", "Closing Join Event notification...")
    RunLogger.Event("join_event_popup_detected", Map(
        "raw", SubStr(rawText, 1, 300),
        "client_width", clientWidth,
        "client_height", clientHeight,
        "close_x", closePoint["x"],
        "close_y", closePoint["y"]
    ))

    Loop 2 {
        CustomClick(closePoint["x"], closePoint["y"])
        RunLogger.Event("join_event_popup_close_click", Map(
            "attempt", A_Index,
            "x", closePoint["x"],
            "y", closePoint["y"]
        ))
        Sleep(300)

        verifyText := ReadJoinEventPopupText(targetWindow)
        if (!IsJoinEventPopupText(verifyText)) {
            RunLogger.Event("join_event_popup_dismissed", Map("attempt", A_Index))
            return true
        }
    }

    RunLogger.Event("join_event_popup_dismiss_failed")
    return false
}

MaybeDismissBlockingPopups(intervalMs := 1000) {
    static lastCheckedAt := 0
    now := A_TickCount
    if (lastCheckedAt > 0 && now - lastCheckedAt < intervalMs) {
        return false
    }
    lastCheckedAt := now

    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow) {
        return false
    }
    try {
        return DismissJoinEventPopup(targetWindow)
    } catch Error as err {
        RunLogger.Event("join_event_popup_check_error", Map("error", err.Message))
        return false
    }
}

DismissBlockingPopups() {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow) {
        return false
    }

    try {
        if (DismissJoinEventPopup(targetWindow)) {
            return true
        }

        popupText := GameOCR.FromWindow(targetWindow, {x: 300, y: 210, w: 700, h: 360, scale: 2}).Text
        popupText := NormalizeBlockingPopupText(popupText)

        if (InStr(popupText, "OFFLINE") || InStr(popupText, "EARNINGS") || InStr(popupText, "NOT TODAY")) {
            MacroEventManager.Broadcast("StatusTextUpdated", "Dismissing blocking popup...")
            CustomClick(760, 475)
            Sleep(700)
            return true
        }
    } catch Error as err {
        RunLogger.Event("blocking_popup_check_error", Map("error", err.Message))
        return false
    }

    return false
}

ImageSearchBase64(base64string) {
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if !WinExist(targetWindow)
        return false

    hwnd := WinExist(targetWindow)
    WinGetClientPos(&bmX, &bmY, &bmWidth, &bmHeight, hwnd)
    
    ; capture game frame straight to RAM
    captureString := bmX "|" bmY "|" bmWidth "|" bmHeight
    RobloxWindowBitmap := Gdip_BitmapFromScreen(captureString)
    
    ; decode asset string straight to RAM
    TargetImageBitmap := Gdip_BitmapFromBase64(base64String)
    
    ; runs search matrix
    outputList := ""
    result := Gdip_ImageSearch(RobloxWindowBitmap, TargetImageBitmap, &outputList, 0, 0, 0, 0, 35)
    
    ; very important part that frees up ram that was used by this function
    Gdip_DisposeImage(RobloxWindowBitmap)
    Gdip_DisposeImage(TargetImageBitmap)
    
    return (result > 0)
} ; uses GDI+ for imagesearch using base64 strings converted from pictures of game UI

; === FAILSAFE ACTIONS ===
CheckInternet() {
    http := ComObject("WinHttp.WinHttpRequest.5.1")
    try {
        http.Open("GET", "http://www.msftconnecttest.com/connecttest.txt", false)
        http.Send()
        return http.Status = 200
    }
    catch {
        return false
    }
} ; uses http request to check for internet connectivity, the link itself is from microsoft used to test connectivity

HandleDisconnect() {
    Highlight()
    ToolTip()
    RunLogger.Event("disconnect_detected")
    MacroEventManager.Broadcast("StatusTextUpdated", "Disconnected! Testing internet...")

    while (!CheckInternet()) {
        ; Use standard Sleep here so we don't create an infinite loop with StatusSleep
        Sleep(5000) 
        MacroEventManager.Broadcast("StatusTextUpdated", "Testing internet...")
    }

    MacroEventManager.Broadcast("StatusTextUpdated", "Internet restored!")
    Sleep(2000)

    CustomClick(733, 459)
    RunLogger.Event("reconnect_click")
    MacroEventManager.Broadcast("StatusTextUpdated", "Reconnecting to the game...")

    reconnectStart := A_TickCount
    while (!CheckIfIngame()) {
        if (A_TickCount - reconnectStart > 90000) {
            MacroEventManager.Broadcast("StatusTextUpdated", "Reconnect timed out; restarting setup...")
            RunLogger.Event("reconnect_timeout")
            throw Error("GameReconnected")
        }
        Sleep(1000)
    }
    MacroEventManager.Broadcast("StatusTextUpdated", "Successfully reconnected to the game!")
    RunLogger.Event("reconnect_ingame_detected")
    Sleep(3000)
    CustomClick(754, 475)
    Sleep(500)
    GoToShowdown2()
    
    ; This stops the script from returning to the old broken function
    throw Error("GameReconnected") 
} ; handles disconnection and navigates to showdown area, to be used almost everywhere in the code

EndRunEarly() {
    global IsFarming
    MacroEventManager.Broadcast("StatusTextUpdated", "Ending run early...")
    attempts := 0 ; Tracks how many times we try to force-clear a match
    
    Loop {
        if (!IsFarming)
            break
            
        try {
            if (CheckIfDisconnected()) {
                HandleDisconnect()
            }
            WinGetClientPos(&dX, &dY, &cWidth, &cHeight, "ahk_exe RobloxPlayerBeta.exe")
            claimScanX := dX + 565
            claimScanY := dY + 512
            
            if (!CheckClaimButton()) {
                attempts++
                
                ; If tried 5 times and no CLAIM, the run is already clear
                if (attempts > 10) {
                    Highlight()
                    ToolTip()
                    MacroEventManager.Broadcast("StatusTextUpdated", "Lobby clear, starting farm cycle...")
                    break
                }
                
                ToolTip("Checking for active match... Attempt " attempts "/5", claimScanX, claimScanY + 60)
                CustomClick(782, 584) ; Click Cash Out to test if we are in a match
                Sleep(1000)
            } else {
                ToolTip("CLAIM button found! Clicking CLAIM", claimScanX, claimScanY + 60)
                CustomClick(635, 511) ; Click CLAIM
                Sleep(500)
                Highlight()
                ToolTip()
                
                MacroEventManager.Broadcast("StatusTextUpdated", "Waiting for lobby...")
                Sleep(2000)
                break
            }
        } catch {
            Sleep(500)
        }
    }
} ; if starting the macro or when going back to showdown area and showdown is in the middle of the run, end the run to be able to start again

LaunchASCCviaDeeplink() {
    MacroEventManager.Broadcast("StatusTextUpdated", "Closing old game process...")
    if ProcessExist("RobloxPlayerBeta.exe") {
        ProcessClose("RobloxPlayerBeta.exe")
        Sleep(2000)
    }
    
    MacroEventManager.Broadcast("StatusTextUpdated", "Launching via Deeplink...")
    Run("roblox://placeId=109715918987082")
    
    ; Wait up to 60 seconds for the engine process window to instantiate
    if WinWait("ahk_exe RobloxPlayerBeta.exe",, 60) {
        MacroEventManager.Broadcast("StatusTextUpdated", "Roblox engine detected! Waiting for game load...")
        Sleep(13000) ; give the game 13 seconds to load
        WinActivate("ahk_exe RobloxPlayerBeta.exe")
        return true
    } else {
        MacroEventManager.Broadcast("StatusTextUpdated", "Launch initialization timed out!")
        return false
    }
}
