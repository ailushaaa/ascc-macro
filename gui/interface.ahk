#Requires AutoHotkey v2.0
global LevelToStop, IsFarming, MACRO_STATE

; === GUI STUFF ===
CreateGUI() {
    global LevelToStop, IsFarming, MACRO_STATE, StartButton, StopButton
    savedConfig := LoadMacroConfig() ; for config
    InitializeTeamPresets()

    myGui := Gui("-MaximizeBox", "ASCC Showdown Farm")
    myGui.SetFont("s12", "Segoe UI") 

    ; === LEFT COLUMN ===
    ConfigBox := myGui.Add("GroupBox", "Section w280 h500 Center", "Main Farming Loop")

    global TextCurrentLevelLabel := myGui.Add("Text", "xp+15 yp+30 w250", "Current Level: 0")

    myGui.Add("Text", "xs+15 y+20 w100", "Level Mode:")
    stopModeChoices := ["Manual", "Risk Auto", "Legacy Auto"]
    stopModeIndex := 1
    for index, modeName in stopModeChoices {
        if (savedConfig["StopMode"] == modeName || (savedConfig["StopMode"] == "Automatic" && modeName == "Legacy Auto")) {
            stopModeIndex := index
            break
        }
    }
    global DropLevelMode := myGui.Add("DropDownList", "x+m yp-4 w130 Choose" . stopModeIndex, stopModeChoices)
    DropLevelMode.OnEvent("Change", ToggleLevelMode)

    global EditLevelToStopTextbox := myGui.Add("Edit", "xs+15 y+10 w250 +Number", savedConfig["LevelToStop"])
    ToggleLevelMode(DropLevelMode)
    global CheckboxRepeat := myGui.Add("CheckBox", "xs+15 y+15 w250 Checked" . savedConfig["CheckboxRepeat"], "Repeat Showdown")
    myGui.Add("Text", "xs+15 y+15 w80", "Logging:")
    logModeChoices := ["Off", "Basic", "Analytics"]
    logModeIndex := 2
    for index, modeName in logModeChoices {
        if (savedConfig["LogMode"] == modeName) {
            logModeIndex := index
            break
        }
    }
    global DropLogMode := myGui.Add("DropDownList", "x+m yp-4 w150 Choose" . logModeIndex, logModeChoices)

    myGui.Add("Text", "xs+15 y+12 w80", "Speed:")
    speedChoices := ["Fast", "Balanced", "Safe"]
    speedIndex := 2
    for index, speedName in speedChoices {
        if (savedConfig["SpeedProfile"] == speedName) {
            speedIndex := index
            break
        }
    }
    global DropSpeedProfile := myGui.Add("DropDownList", "x+m yp-4 w150 Choose" . speedIndex, speedChoices)

    myGui.Add("Text", "xs+15 y+12 w110", "Risk HP:")
    global EditRiskHpRatio := myGui.Add("Edit", "x+m yp-4 w60", savedConfig["RiskHpRatio"])

    global CheckboxUseBattleItems := myGui.Add("CheckBox", "xs+15 y+15 w250 Checked" . savedConfig["UseBattleItems"], "Use Battle Items")
    global CheckboxUseHealthBoost := myGui.Add("CheckBox", "xs+35 y+8 w230 Checked" . savedConfig["UseHealthBoost"], "Health Boost Potion")
    global CheckboxUseAttackBoost := myGui.Add("CheckBox", "xs+35 y+4 w230 Checked" . savedConfig["UseAttackBoost"], "Attack Boost Potion")
    global CheckboxUseCashProfit := myGui.Add("CheckBox", "xs+35 y+4 w230 Checked" . savedConfig["UseCashProfit"], "Cash Profit Potion")
    global CheckboxUseItemLuck := myGui.Add("CheckBox", "xs+35 y+4 w230 Checked" . savedConfig["UseItemLuck"], "Item Luck Potion")

    global StartButton := myGui.Add("Button", "xs+15 y+25 w120 h40 Default", "&Start")
    global StopButton := myGui.Add("Button", "x+10 yp w120 h40", "&Stop")
    StopButton.Enabled := false
    StopButton.OnEvent("Click", StopButtonClicked)

    ; === RIGHT COLUMN ===
    myGui.Add("GroupBox", "ys w350 h260 Center", "Hotkeys")
    
    myGui.Add("Text", "xp+15 yp+30 w320", "Press [Insert] to stop the macro.")
    myGui.Add("Text", "xp y+20 w320", "Press [End] to completely exit.")
    myGui.Add("Text", "xp y+20 w320 cBlue", "Press [F12] to toggle the macro state window.") 

    ; monitor selection
    global TargetMonitor := IniRead(IniFilePath, "Settings", "TargetMonitor", 1) 
    primaryMonitor := MonitorGetPrimary()
    monitorList := []
    wmiNames := GetDeviceManagerMonitorNames()
    Loop MonitorGetCount() {
        monitorName := wmiNames.Has(A_Index) ? wmiNames[A_Index] : StrReplace(MonitorGetName(A_Index), "\\.\", "")
        displayName := monitorName
        if (A_Index == primaryMonitor) {
            displayName .= " (Primary)"
        }
        monitorList.Push(displayName)
    }

    MyGui.Add("Text", "xm", "Target Monitor:")
    ddlMonitor := MyGui.Add("DropDownList", "x+m w350 Choose" TargetMonitor, monitorList)
    ddlMonitor.OnEvent("Change", UpdateTargetMonitor)

    teamPresetBox := MyGui.Add("GroupBox", "xm y+18 w645 h105", "Team Preset")
    teamPresetBox.GetPos(&teamBoxX, &teamBoxY, &teamBoxWidth, &teamBoxHeight)
    global TeamPresetDropdown := MyGui.Add("DropDownList", "xp+15 yp+30 w245")
    TeamPresetDropdown.OnEvent("Change", TeamPresetSelected)
    global TeamPresetNewButton := MyGui.Add("Button", "x+8 yp-1 w70", "New")
    TeamPresetNewButton.OnEvent("Click", NewTeamPresetClicked)
    global TeamPresetReRecordButton := MyGui.Add("Button", "x+8 yp w100", "Re-record")
    TeamPresetReRecordButton.OnEvent("Click", ReRecordTeamPresetClicked)
    global TeamPresetDeleteButton := MyGui.Add("Button", "x+8 yp w75", "Delete")
    TeamPresetDeleteButton.OnEvent("Click", DeleteTeamPresetClicked)
    RefreshTeamPresetControls()

    analyzeY := teamBoxY + teamBoxHeight + 12
    btnAnalyzeLogs := MyGui.Add("Button", "x" teamBoxX " y" analyzeY " w130", "Analyze Logs")
    btnAnalyzeLogs.OnEvent("Click", AnalyzeLogsClicked)
    btnAnalyzeLogs.GetPos(&analyzeX, &actualAnalyzeY, &analyzeWidth, &analyzeHeight)

    ; === BOTTOM ===
    statusY := actualAnalyzeY + analyzeHeight + 14
    global TextStatus := myGui.Add("Text", "x" teamBoxX " y" statusY " w645 r2", "Status: Idle")

    ; === GUI EVENTS ===
    StartButton.OnEvent("Click", StartButtonClicked)
    myGui.OnEvent("Close", OnHeartbeatGuiClose)

    OnHeartbeatGuiClose(*) {
        global IsManualShutdown
        IsManualShutdown := true
        ExitApp()
    }


    RegisterGUIEventListeners()

    myGui.Show()

    ; === AUTO RESUME IF EVER MACRO CRASHES ===
    if (IsRecoveryMode && savedConfig["CheckboxRepeat"] == "1") {
        MacroEventManager.Broadcast("StatusTextUpdated", "Automated recovery triggered! Starting...")
        
        SetTimer((*) => StartButtonClicked(), -2000) ; give a 2 second window when recovering from the macro crashing
    }
}

; === GUI FUNCTIONS ===
GetDeviceManagerMonitorNames() {
    names := []
    try {
        wmi := ComObjGet("winmgmts:{impersonationLevel=impersonate}!\\.\root\cimv2")
        query := wmi.ExecQuery("SELECT Name FROM Win32_PnPEntity WHERE PNPClass = 'Monitor'")
        
        for device in query {
            if (device.Name != "")
                names.Push(device.Name)
        }
    } catch as err {
    }
    return names
}

UpdateTargetMonitor(ctrl, *) {
    global TargetMonitor, IniFilePath
    
    ; ctrl.Value returns the index number (1, 2, 3...) of the selected item
    TargetMonitor := ctrl.Value
    
    ; Save to config so it persists
    IniWrite(TargetMonitor, IniFilePath, "Settings", "TargetMonitor")
}

ToggleLevelMode(ctrl, *) {
    global EditLevelToStopTextbox
    usesTarget := (ctrl.Text == "Manual")
    EditLevelToStopTextbox.Visible := usesTarget
    EditLevelToStopTextbox.Enabled := usesTarget
}

StartButtonClicked(*) {
    global LevelToStop, IsFarming, MACRO_STATE, EditLevelToStopTextbox, CheckboxRepeat, DropLevelMode, DropLogMode, DropSpeedProfile, IsAutoStop, IsRiskAutoStop, CurrentLevel, LogMode, StopMode, SpeedProfile
    global CheckboxUseBattleItems, CheckboxUseHealthBoost, CheckboxUseAttackBoost, CheckboxUseCashProfit, CheckboxUseItemLuck
    global EditRiskHpRatio, IniFilePath

    startGuard := TeamPresetValidateStartAllowed(IsTeamPresetRecordingInProgress())
    if (!startGuard["success"]) {
        MsgBox(startGuard["error"], "Team Preset", "Icon!")
        return
    }

    presetCheck := TeamPresetValidateActiveForStart(IniFilePath)
    if (!presetCheck["success"]) {
        MsgBox(presetCheck["error"], "Team Preset", "Icon!")
        return
    }

    selectedStopMode := DropLevelMode.Text
    manualLevelValue := EditLevelToStopTextbox.Value

    IsRiskAutoStop := (selectedStopMode == "Risk Auto")
    StopMode := selectedStopMode

    if (selectedStopMode == "Manual") {
        IsAutoStop := false
        
        if (manualLevelValue == "" || Integer(manualLevelValue) <= 0) {
            MsgBox("Please enter a valid target level above 0!", "Error", "Icon!")
            return
        }
        LevelToStop := Integer(manualLevelValue)
    } else if (selectedStopMode == "Risk Auto") {
        IsAutoStop := false
        LevelToStop := 9999
    } else {
        ; Legacy pixel mode
        IsAutoStop := true
        LevelToStop := 9999 ; Set arbitrarily high so the manual check never triggers
    }

    savedRepeat := CheckboxRepeat.Value
    LogMode := DropLogMode.Text
    SpeedProfile := DropSpeedProfile.Text
    itemSettings := Map(
        "UseBattleItems", CheckboxUseBattleItems.Value,
        "UseHealthBoost", CheckboxUseHealthBoost.Value,
        "UseAttackBoost", CheckboxUseAttackBoost.Value,
        "UseCashProfit", CheckboxUseCashProfit.Value,
        "UseItemLuck", CheckboxUseItemLuck.Value
    )
    riskSettings := Map(
        "RiskHpRatio", EditRiskHpRatio.Value
    )
    SaveMacroConfig(manualLevelValue, savedRepeat, selectedStopMode, LogMode, itemSettings, SpeedProfile, riskSettings)
    RunLogger.Init(LogMode)
    IsFarming := true
    SetTeamPresetControlsForFarming(true)
    CurrentLevel := 0
    MacroEventManager.Broadcast("LevelUpdated", CurrentLevel)

    StartButton.Enabled := false
    StartButton.Text := "Running"
    StopButton.Enabled := true

    ; if (!FocusRoblox()) {
    ;     MacroEventManager.Broadcast("FarmingStopped")
    ;     return
    ; }
    ; disabling this for now as PREPARATION state will launch Roblox by itself

    MACRO_STATE := "PREPARATION"
    PerformMacroState()
}

StopButtonClicked(*) {
    StopMacro()
}

FindPythonExecutable() {
    userProfile := EnvGet("USERPROFILE")
    candidates := [
        A_ScriptDir "\.venv\Scripts\python.exe",
        userProfile "\.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe",
        "py",
        "python"
    ]

    for candidate in candidates {
        if (InStr(candidate, "\") && FileExist(candidate)) {
            return candidate
        }
        if (!InStr(candidate, "\")) {
            return candidate
        }
    }

    return ""
}

AnalyzeLogsClicked(*) {
    pythonExe := FindPythonExecutable()
    if (pythonExe == "") {
        MsgBox("Python was not found. Please run tools\analyze_logs.py manually.", "Analyze Logs", "Icon!")
        return
    }

    logPath := A_ScriptDir "\logs\ascc-showdown-" FormatTime(, "yyyyMMdd") ".jsonl"
    if (!FileExist(logPath)) {
        MsgBox("No log file found for today:`n" logPath, "Analyze Logs", "Icon!")
        return
    }

    command := '"' pythonExe '" "' A_ScriptDir '\tools\analyze_logs.py" "' logPath '"'
    if (pythonExe == "py") {
        command := 'py -3 "' A_ScriptDir '\tools\analyze_logs.py" "' logPath '"'
    } else if (pythonExe == "python") {
        command := 'python "' A_ScriptDir '\tools\analyze_logs.py" "' logPath '"'
    }

    RunWait(A_ComSpec ' /c ' command, A_ScriptDir, "Hide")
    reportDir := A_ScriptDir "\reports\ascc-showdown-" FormatTime(, "yyyyMMdd")
    MsgBox("Analysis complete.`n" reportDir, "Analyze Logs", "Iconi")
}

StopMacro(*) {
    global IsFarming, MACRO_STATE
    if (!IsFarming) {
        MacroEventManager.Broadcast("StatusTextUpdated", "Macro already stopped.")
        return
    }

    IsFarming := false
    MACRO_STATE := "IDLE"
    ToolTip()
    Highlight()
    MacroEventManager.Broadcast("StatusTextUpdated", "Stopping macro...")
    MacroEventManager.Broadcast("FarmingStopped")
}

ResetGUIVisuals(*) {
    global IsFarming, MACRO_STATE, StartButton, StopButton, TextStatus
    IsFarming := false
    MACRO_STATE := "IDLE"

    StartButton.Enabled := true
    StartButton.Text := "&Start"
    StopButton.Enabled := false
    SetTeamPresetControlsForFarming(false)
    TextStatus.Text := "Status: Idle"
    ToolTip()
    Highlight()
}

; === EVENT MANAGER FUNCTIONS ===
RegisterGUIEventListeners() {
MacroEventManager.Listen("StatusTextUpdated", (newStatusText) => TextStatus.Text := "Status: " . newStatusText)
MacroEventManager.Listen("LevelUpdated", (newLevelValue) => TextCurrentLevelLabel.Text := "Current Level: " . newLevelValue)
MacroEventManager.Listen("FarmingStopped", ResetGUIVisuals)
}
