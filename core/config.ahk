#Requires AutoHotkey v2.0

global IniFilePath := A_ScriptDir "\config.ini"

; config loader, places default values if no config file yet
LoadMacroConfig() {
    global IniFilePath
    
    settings := Map()
    settings["LevelToStop"] := IniRead(IniFilePath, "Settings", "LevelToStop", "5")
    settings["CheckboxRepeat"] := IniRead(IniFilePath, "Settings", "CheckboxRepeat", "1")
    settings["StopMode"] := IniRead(IniFilePath, "Settings", "StopMode", "Automatic")
    settings["LogMode"] := IniRead(IniFilePath, "Settings", "LogMode", "Basic")
    settings["SpeedProfile"] := IniRead(IniFilePath, "Settings", "SpeedProfile", "Balanced")
    settings["RiskHpRatio"] := IniRead(IniFilePath, "RiskAuto", "RiskHpRatio", "0.18")
    settings["UseBattleItems"] := IniRead(IniFilePath, "BattleItems", "UseBattleItems", "0")
    settings["UseHealthBoost"] := IniRead(IniFilePath, "BattleItems", "UseHealthBoost", "0")
    settings["UseAttackBoost"] := IniRead(IniFilePath, "BattleItems", "UseAttackBoost", "0")
    settings["UseCashProfit"] := IniRead(IniFilePath, "BattleItems", "UseCashProfit", "0")
    settings["UseItemLuck"] := IniRead(IniFilePath, "BattleItems", "UseItemLuck", "0")
    
    return settings
}

; config saver to file
SaveMacroConfig(level, repeatValue, stopMode := "Automatic", logMode := "Basic", itemSettings := unset, speedProfile := "Balanced", riskSettings := unset) {
    global IniFilePath
    
    IniWrite(level, IniFilePath, "Settings", "LevelToStop")
    IniWrite(repeatValue, IniFilePath, "Settings", "CheckboxRepeat")
    IniWrite(stopMode, IniFilePath, "Settings", "StopMode")
    IniWrite(logMode, IniFilePath, "Settings", "LogMode")
    IniWrite(speedProfile, IniFilePath, "Settings", "SpeedProfile")

    if IsSet(itemSettings) {
        IniWrite(itemSettings["UseBattleItems"], IniFilePath, "BattleItems", "UseBattleItems")
        IniWrite(itemSettings["UseHealthBoost"], IniFilePath, "BattleItems", "UseHealthBoost")
        IniWrite(itemSettings["UseAttackBoost"], IniFilePath, "BattleItems", "UseAttackBoost")
        IniWrite(itemSettings["UseCashProfit"], IniFilePath, "BattleItems", "UseCashProfit")
        IniWrite(itemSettings["UseItemLuck"], IniFilePath, "BattleItems", "UseItemLuck")
    }

    if IsSet(riskSettings) {
        IniWrite(riskSettings["RiskHpRatio"], IniFilePath, "RiskAuto", "RiskHpRatio")
    }
}

; === TEAM PRESETS ===
global TeamPresetDropdown := ""
global TeamPresetIds := []
global TeamPresetNewButton := ""
global TeamPresetReRecordButton := ""
global TeamPresetDeleteButton := ""
global TeamPresetRecordingState := false
global TeamPresetRecordingInProgress := TeamPresetCreateRecordingLock()

InitializeTeamPresets() {
    global IniFilePath
    TeamPresetRepository.MigrateLegacy(IniFilePath)
    return TeamPresetRepository.List(IniFilePath, false)
}

RefreshTeamPresetControls(preferredId := "") {
    global IniFilePath, TeamPresetDropdown, TeamPresetIds
    presets := TeamPresetRepository.List(IniFilePath)
    TeamPresetIds := []
    names := []
    for preset in presets {
        TeamPresetIds.Push(preset["id"])
        names.Push(preset["name"])
    }

    TeamPresetDropdown.Delete()
    if (!names.Length) {
        TeamPresetDropdown.Add(["No preset configured"])
        TeamPresetDropdown.Choose(1)
        SetTeamPresetControlsForFarming()
        return
    }

    TeamPresetDropdown.Add(names)
    activeId := preferredId != "" ? preferredId : IniRead(IniFilePath, "TeamPresets", "ActiveId", "")
    selectedIndex := 1
    for index, id in TeamPresetIds {
        if (id == activeId) {
            selectedIndex := index
            break
        }
    }
    TeamPresetDropdown.Choose(selectedIndex)
    TeamPresetRepository.SetActive(IniFilePath, TeamPresetIds[selectedIndex])
    SetTeamPresetControlsForFarming()
}

SetTeamPresetControlsForFarming(runningState := unset) {
    global IsFarming, StartButton, TeamPresetDropdown, TeamPresetIds, TeamPresetNewButton, TeamPresetReRecordButton, TeamPresetDeleteButton
    global TeamPresetRecordingInProgress
    running := IsSet(runningState) ? !!runningState : !!IsFarming
    hasPresets := TeamPresetIds.Length > 0
    policy := TeamPresetControlPolicy(running, TeamPresetRecordingIsBusy(TeamPresetRecordingInProgress), hasPresets)
    StartButton.Enabled := policy["start"]
    TeamPresetDropdown.Enabled := policy["dropdown"]
    TeamPresetNewButton.Enabled := policy["new"]
    TeamPresetReRecordButton.Enabled := policy["re_record"]
    TeamPresetDeleteButton.Enabled := policy["delete"]
}

IsTeamPresetRecordingInProgress() {
    global TeamPresetRecordingInProgress
    return TeamPresetRecordingIsBusy(TeamPresetRecordingInProgress)
}

SelectedTeamPresetId() {
    global TeamPresetDropdown, TeamPresetIds
    index := TeamPresetDropdown.Value
    if (index < 1 || index > TeamPresetIds.Length) {
        return ""
    }
    return TeamPresetIds[index]
}

TeamPresetSelected(ctrl, *) {
    global IniFilePath, TeamPresetIds, IsFarming
    selection := TeamPresetTrySelect(IniFilePath, TeamPresetIds, ctrl.Value, IsFarming || IsTeamPresetRecordingInProgress())
    if (!selection["success"]) {
        if (selection["selection_index"] > 0) {
            ctrl.Choose(selection["selection_index"])
        }
        return
    }
    if (selection["changed"]) {
        RunLogger.Event("team_preset_selected", Map("preset_id", selection["active_id"]))
    }
}

EnsureTeamPresetEditingAllowed() {
    global IsFarming, MACRO_STATE
    if (!TeamPresetEditingAllowed(IsFarming, MACRO_STATE, IsTeamPresetRecordingInProgress())) {
        MsgBox("Stop the macro before changing a team preset.", "Team Preset", "Icon!")
        return false
    }
    return true
}

NewTeamPresetClicked(*) {
    global IniFilePath
    if (!EnsureTeamPresetEditingAllowed()) {
        return
    }
    result := InputBox("Enter a unique team name:", "New Team Preset", "w360 h140")
    if (result.Result != "OK") {
        return
    }
    name := Trim(result.Value)
    if (name == "") {
        MsgBox("Team name cannot be empty.", "Team Preset", "Icon!")
        return
    }
    if (TeamPresetRepository.NameExists(IniFilePath, name)) {
        MsgBox("A team with this name already exists.", "Team Preset", "Icon!")
        return
    }
    RecordAndSaveTeamPreset(name)
}

ReRecordTeamPresetClicked(*) {
    global IniFilePath
    if (!EnsureTeamPresetEditingAllowed()) {
        return
    }
    id := SelectedTeamPresetId()
    preset := id == "" ? false : TeamPresetRepository.ReadPreset(IniFilePath, id)
    if (!preset) {
        MsgBox("Select a team preset first.", "Team Preset", "Icon!")
        return
    }
    RecordAndSaveTeamPreset(preset["name"], id)
}

DeleteTeamPresetClicked(*) {
    global IniFilePath
    if (!EnsureTeamPresetEditingAllowed()) {
        return
    }
    id := SelectedTeamPresetId()
    preset := id == "" ? false : TeamPresetRepository.ReadPreset(IniFilePath, id)
    if (!preset) {
        MsgBox("Select a team preset first.", "Team Preset", "Icon!")
        return
    }
    if (MsgBox("Delete team preset '" preset["name"] "'?", "Delete Team Preset", "YesNo Icon!") != "Yes") {
        return
    }
    deleted := TeamPresetRepository.Delete(IniFilePath, id)
    if (!deleted["success"]) {
        MsgBox(deleted["error"], "Team Preset", "Icon!")
        return
    }
    RunLogger.Event("team_preset_deleted", Map("preset_id", id))
    RefreshTeamPresetControls(deleted["active_id"])
}

RecordAndSaveTeamPreset(name, existingId := "") {
    global TeamPresetRecordingInProgress
    result := TeamPresetRunExclusiveRecording(
        TeamPresetRecordingInProgress,
        RecordAndSaveTeamPresetCore.Bind(name, existingId),
        RestoreTeamPresetControlsAfterRecording
    )
    if (result is Map && result.Get("status", "") == "busy") {
        MsgBox(result["error"], "Team Preset", "Icon!")
        return false
    }
    return result
}

RestoreTeamPresetControlsAfterRecording() {
    SetTeamPresetControlsForFarming()
}

RecordAndSaveTeamPresetCore(name, existingId := "") {
    global IniFilePath
    SetTeamPresetControlsForFarming()
    targetWindow := "ahk_exe RobloxPlayerBeta.exe"
    if (!WinExist(targetWindow)) {
        MsgBox("Roblox client not found. Launch the game and open Load Cards first.", "Team Preset", "Icon!")
        return false
    }
    RunLogger.Event("card_selection_start", Map("preset_id", existingId, "mode", existingId == "" ? "new" : "re_record"))
    recording := RecordTeamPresetActionsCore(targetWindow)
    if (recording["success"] && !CheckLoadCardsUI()) {
        recording := Map(
            "success", false,
            "status", "error",
            "error", "Load Cards UI closed before the team preset could be saved.",
            "actions", recording["actions"]
        )
    }

    saved := TeamPresetCommitRecording(IniFilePath, name, existingId, recording)
    if (!saved["success"]) {
        if (saved["status"] == "cancelled") {
            RunLogger.Event("team_preset_recording_cancelled", Map("preset_id", existingId))
        } else {
            RunLogger.Event("card_selection_failed", Map("preset_id", existingId, "reason", saved["error"]))
            MsgBox(saved["error"], "Team Preset", "Icon!")
        }
        return false
    }

    recordedClickIndex := 0
    for index, action in recording["actions"] {
        fields := Map("source", "recording", "action_index", index, "type", action["type"])
        if (action["type"] == "wheel") {
            fields["direction"] := action["direction"]
            fields["count"] := action["count"]
        } else {
            recordedClickIndex++
            fields["click_index"] := recordedClickIndex
            fields["x"] := action["x"]
            fields["y"] := action["y"]
        }
        RunLogger.Event("card_selection_action", fields)
    }

    id := saved["id"]
    if (existingId == "") {
        RunLogger.Event("team_preset_created", Map("preset_id", id))
    }
    RunLogger.Event("card_selection_complete", Map("preset_id", id, "action_count", recording["actions"].Length))
    RefreshTeamPresetControls(id)
    MsgBox("Team preset saved.", "Team Preset", "Iconi T2")
    return true
}

RecordTeamPresetActions(targetWindow := "ahk_exe RobloxPlayerBeta.exe") {
    global TeamPresetRecordingInProgress
    return TeamPresetRunExclusiveRecording(
        TeamPresetRecordingInProgress,
        RecordTeamPresetActionsCore.Bind(targetWindow),
        RestoreTeamPresetControlsAfterRecording
    )
}

RecordTeamPresetActionsCore(targetWindow := "ahk_exe RobloxPlayerBeta.exe") {
    global TeamPresetRecordingState
    previousMouseMode := A_CoordModeMouse
    previousToolTipMode := A_CoordModeToolTip
    TeamPresetRecordingState := TeamPresetCreateRecordingState(targetWindow)
    SetTeamPresetControlsForFarming()

    try {
        if (!CheckLoadCardsUI()) {
            TeamPresetFailRecording(TeamPresetRecordingState, "Open the Load Cards UI in Roblox before recording a team preset.")
            return TeamPresetRecordingResult(TeamPresetRecordingState)
        }
        WinActivate(targetWindow)
        if (!WinWaitActive(targetWindow, , 2)) {
            TeamPresetRecordingState["error"] := "Could not focus the Roblox client."
            return Map("success", false, "status", "error", "error", TeamPresetRecordingState["error"], "actions", [])
        }

        originCallbacks := Map(
            "prepare_origin", TeamPresetRecordingPrepareOrigin.Bind(targetWindow),
            "scroll_down", TeamPresetRecordingScrollDown,
            "scroll_up", TeamPresetRecordingScrollUp,
            "sleep", TeamPresetRecordingSleep,
            "stop", TeamPresetRecordingOriginShouldStop,
            "origin_event", TeamPresetRecordingOriginEvent
        )
        readiness := TeamPresetPrepareRecording(Map(
            "read_team_count", ReadLoadCardsSelectedCount,
            "normalize_origin", TeamPresetResetScrollOrigin.Bind(originCallbacks),
            "begin_capture", TeamPresetBeginRecordingCapture
        ))
        if (!readiness["success"]) {
            TeamPresetFailRecording(TeamPresetRecordingState, readiness["error"])
            return TeamPresetRecordingResult(TeamPresetRecordingState)
        }

        while (!TeamPresetRecordingState["complete"] && !TeamPresetRecordingState["cancelled"] && TeamPresetRecordingState["error"] == "") {
            if (!WinExist(targetWindow)) {
                TeamPresetFailRecording(TeamPresetRecordingState, "Roblox closed while the team preset was being recorded.")
                break
            }
            processed := TeamPresetProcessNextRawEvent(TeamPresetRecordingState, ValidateCapturedTeamPresetClick)
            if (!processed["processed"]) {
                Sleep(5)
            }
        }
        return TeamPresetRecordingResult(TeamPresetRecordingState)
    } catch Error as err {
        TeamPresetFailRecording(TeamPresetRecordingState, err.Message)
        return TeamPresetRecordingResult(TeamPresetRecordingState)
    } finally {
        SetTimer(RecordTeamPresetUpdateTooltip, 0)
        ToolTip()
        try Hotkey("~WheelDown", "Off")
        try Hotkey("~WheelUp", "Off")
        try Hotkey("~LButton Up", "Off")
        try Hotkey("Escape", "Off")
        CoordMode("Mouse", previousMouseMode)
        CoordMode("ToolTip", previousToolTipMode)
        if (TeamPresetRecordingState is Map) {
            TeamPresetRecordingState["active"] := false
            TeamPresetRecordingState["capture_open"] := false
            TeamPresetRecordingState["raw_queue"] := []
        }
    }
}

TeamPresetBeginRecordingCapture() {
    Hotkey("~WheelDown", RecordTeamPresetWheelDown, "On")
    Hotkey("~WheelUp", RecordTeamPresetWheelUp, "On")
    Hotkey("~LButton Up", RecordTeamPresetClick, "On")
    Hotkey("Escape", CancelTeamPresetRecording, "On")
    SetTimer(RecordTeamPresetUpdateTooltip, 25)
}

TeamPresetRecordingPrepareOrigin(targetWindow) {
    WinGetClientPos(, , &clientWidth, &clientHeight, targetWindow)
    if (clientWidth <= 0 || clientHeight <= 0) {
        throw Error("Roblox client size is invalid.")
    }
    point := ScaleClientPoint(660, 304, clientWidth, clientHeight)
    MouseMove(point["x"], point["y"], 1)
}

TeamPresetRecordingScrollDown(count) {
    Send("{WheelDown " count "}")
}

TeamPresetRecordingScrollUp(count) {
    Send("{WheelUp " count "}")
}

TeamPresetRecordingSleep(milliseconds) {
    Sleep(milliseconds)
}

TeamPresetRecordingOriginShouldStop() {
    global TeamPresetRecordingState
    return !(TeamPresetRecordingState is Map)
        || TeamPresetRecordingState.Get("cancelled", false)
        || TeamPresetRecordingState.Get("error", "") != ""
}

TeamPresetRecordingOriginEvent(status, notches) {
    RunLogger.Event("team_preset_scroll_origin", Map("source", "recording", "status", status, "notches", notches))
}

TeamPresetRecordingIsActive() {
    global TeamPresetRecordingState
    return TeamPresetRawCaptureCanAccept(TeamPresetRecordingState)
        && WinActive(TeamPresetRecordingState["target"])
}

RecordTeamPresetWheelDown(*) {
    global TeamPresetRecordingState
    Critical("On")
    try {
        if (TeamPresetRecordingIsActive()) {
            TeamPresetQueueRawWheel(TeamPresetRecordingState, "down")
        }
    } finally {
        Critical("Off")
    }
}

RecordTeamPresetWheelUp(*) {
    global TeamPresetRecordingState
    Critical("On")
    try {
        if (TeamPresetRecordingIsActive()) {
            TeamPresetQueueRawWheel(TeamPresetRecordingState, "up")
        }
    } finally {
        Critical("Off")
    }
}

RecordTeamPresetClick(*) {
    global TeamPresetRecordingState
    Critical("On")
    try {
        if (!TeamPresetRecordingIsActive()) {
            return
        }
        targetWindow := TeamPresetRecordingState["target"]
        CoordMode("Mouse", "Client")
        MouseGetPos(&clientX, &clientY)
        WinGetClientPos(, , &clientWidth, &clientHeight, targetWindow)
        TeamPresetQueueRawClick(TeamPresetRecordingState, clientX, clientY, clientWidth, clientHeight)
    } catch Error as err {
        TeamPresetFailRecording(TeamPresetRecordingState, err.Message)
    } finally {
        Critical("Off")
    }
}

ValidateCapturedTeamPresetClick(event) {
    if (!CheckLoadCardsUI()) {
        return Map("ok", false, "error", "Load Cards UI closed during team preset recording.")
    }
    return Map("ok", true, "error", "")
}

CancelTeamPresetRecording(*) {
    global TeamPresetRecordingState
    Critical("On")
    try {
        TeamPresetCancelRecordingState(TeamPresetRecordingState)
    } finally {
        Critical("Off")
    }
}

RecordTeamPresetUpdateTooltip(*) {
    global TeamPresetRecordingState
    if (!(TeamPresetRecordingState is Map) || !TeamPresetRecordingState["active"]) {
        return
    }
    try {
        CoordMode("Mouse", "Screen")
        CoordMode("ToolTip", "Screen")
        MouseGetPos(&mouseX, &mouseY)
        nextClick := Min(3, TeamPresetRecordingState["click_count"] + 1)
        noticeText := TeamPresetRecordingState.Get("notice", "")
        ToolTip(
            (noticeText != "" ? noticeText "`n" : "")
            . "Select card " nextClick "/3`n"
            . "Scroll if needed, then click the card`n"
            . "Escape — cancel",
            mouseX + 16,
            mouseY + 16
        )
    }
}
