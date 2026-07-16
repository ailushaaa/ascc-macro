#Requires AutoHotkey v2.0
#Warn All, Off
#Include ..\core\team_presets.ahk
#Include ..\core\config.ahk
#Include ..\core\failsafes.ahk
#Include ..\gui\interface.ahk

global TeamPresetTestFailures := []
global TeamPresetTestAssertions := 0
global TeamPresetTestEvents := []
global TeamPresetTestSleeps := []
global TeamPresetTestStop := false
global TeamPresetTestBatchCalls := 0
global TeamPresetTestNotches := 0
global TeamPresetTestStopAfterBatches := 0
global TeamPresetTestMouseX := 0
global TeamPresetTestMouseY := 0
global TeamPresetTestThirdPendingObserved := false
global TeamPresetTestValidationState := false
global TeamPresetTestExclusiveCalls := 0
global TeamPresetTestCleanupCalls := 0
global TeamPresetTestRestoredPolicy := false
global TeamPresetTestSelectedCards := Map()
global TeamPresetTestIgnoredClicks := Map()
global TeamPresetTestSlotTransitions := []
global TeamPresetTestCountReadable := true
global TeamPresetRecordingTestCounts := []
global TeamPresetRecordingTestOriginCalls := 0
global TeamPresetRecordingTestCaptureCalls := 0

try {
    RunTeamPresetTests()
} catch Error as err {
    FileAppend("Team preset test error at line " err.Line ": " err.Message "`n", "**")
    ExitApp(1)
}
ExitApp(0)

AssertPresetEqual(actual, expected, label) {
    global TeamPresetTestFailures, TeamPresetTestAssertions
    TeamPresetTestAssertions++
    if (actual != expected) {
        TeamPresetTestFailures.Push(label ": expected " expected ", got " actual)
    }
}

AssertPresetTrue(value, label) {
    global TeamPresetTestFailures, TeamPresetTestAssertions
    TeamPresetTestAssertions++
    if (!value) {
        TeamPresetTestFailures.Push(label ": expected true")
    }
}

PresetTestPrepareScroll(x, y) {
    global TeamPresetTestEvents
    TeamPresetTestEvents.Push("prepare:" x ":" y)
}

PresetTestScrollDown(count) {
    PresetTestRecordScrollBatch("down", count)
}

PresetTestScrollUp(count) {
    PresetTestRecordScrollBatch("up", count)
}

PresetTestRecordScrollBatch(direction, count) {
    global TeamPresetTestEvents, TeamPresetTestBatchCalls, TeamPresetTestNotches, TeamPresetTestStopAfterBatches, TeamPresetTestStop
    TeamPresetTestBatchCalls++
    TeamPresetTestNotches += count
    TeamPresetTestEvents.Push(direction ":" count)
    if (TeamPresetTestStopAfterBatches > 0 && TeamPresetTestBatchCalls >= TeamPresetTestStopAfterBatches) {
        TeamPresetTestStop := true
    }
}

PresetTestClick(x, y) {
    global TeamPresetTestEvents, TeamPresetTestStop
    TeamPresetTestEvents.Push("click:" x ":" y)
    if (x == 999) {
        TeamPresetTestStop := true
    }
}

PresetTestSleep(milliseconds) {
    global TeamPresetTestSleeps
    TeamPresetTestSleeps.Push(milliseconds)
}

PresetTestShouldStop() {
    global TeamPresetTestStop
    return TeamPresetTestStop
}

PresetTestLog(action, index) {
}

PresetTestCallbacks() {
    return Map(
        "prepare_scroll", PresetTestPrepareScroll,
        "scroll_down", PresetTestScrollDown,
        "scroll_up", PresetTestScrollUp,
        "click", PresetTestClick,
        "sleep", PresetTestSleep,
        "stop", PresetTestShouldStop,
        "log", PresetTestLog
    )
}

PresetVerifiedPrepareOrigin() {
    global TeamPresetTestEvents
    TeamPresetTestEvents.Push("prepare_origin")
}

PresetVerifiedClick(x, y) {
    global TeamPresetTestEvents, TeamPresetTestSelectedCards, TeamPresetTestIgnoredClicks
    key := x ":" y
    TeamPresetTestEvents.Push("click:" key)
    if (TeamPresetTestIgnoredClicks.Has(key) && TeamPresetTestIgnoredClicks[key] > 0) {
        TeamPresetTestIgnoredClicks[key]--
        return
    }
    if (TeamPresetTestSelectedCards.Has(key)) {
        TeamPresetTestSelectedCards.Delete(key)
    } else {
        TeamPresetTestSelectedCards[key] := true
    }
}

PresetVerifiedReadCount() {
    global TeamPresetTestSelectedCards, TeamPresetTestCountReadable
    return TeamPresetTestCountReadable ? TeamPresetTestSelectedCards.Count : -1
}

PresetVerifiedSlotEvent(phase, beforeCount, afterCount, attempt) {
    global TeamPresetTestSlotTransitions
    TeamPresetTestSlotTransitions.Push(phase ":" beforeCount ":" afterCount ":" attempt)
}

PresetVerifiedNoop(*) {
}

PresetVerifiedCallbacks() {
    return Map(
        "prepare_origin", PresetVerifiedPrepareOrigin,
        "prepare_scroll", PresetTestPrepareScroll,
        "scroll_down", PresetTestScrollDown,
        "scroll_up", PresetTestScrollUp,
        "click", PresetVerifiedClick,
        "read_team_count", PresetVerifiedReadCount,
        "sleep", PresetTestSleep,
        "stop", PresetTestShouldStop,
        "log", PresetTestLog,
        "origin_event", PresetVerifiedNoop,
        "scroll_batch", PresetVerifiedNoop,
        "slot_event", PresetVerifiedSlotEvent,
        "retry_event", PresetVerifiedNoop
    )
}

ResetVerifiedPresetState(initialSelected := [], ignoredClicks := unset, countReadable := true) {
    global TeamPresetTestSelectedCards, TeamPresetTestIgnoredClicks, TeamPresetTestSlotTransitions, TeamPresetTestCountReadable
    ResetPresetExecutionTestState()
    TeamPresetTestSelectedCards := Map()
    for key in initialSelected {
        TeamPresetTestSelectedCards[key] := true
    }
    TeamPresetTestIgnoredClicks := Map()
    if (IsSet(ignoredClicks)) {
        for key, count in ignoredClicks {
            TeamPresetTestIgnoredClicks[key] := count
        }
    }
    TeamPresetTestSlotTransitions := []
    TeamPresetTestCountReadable := countReadable
}

JoinPresetEvents(events) {
    result := ""
    for index, event in events {
        result .= (index == 1 ? "" : "|") event
    }
    return result
}

CountPresetEvent(events, expected) {
    count := 0
    for event in events {
        if (event == expected) {
            count++
        }
    }
    return count
}

ResetPresetExecutionTestState(stopAfterBatches := 0) {
    global TeamPresetTestEvents, TeamPresetTestSleeps, TeamPresetTestStop, TeamPresetTestBatchCalls, TeamPresetTestNotches, TeamPresetTestStopAfterBatches
    TeamPresetTestEvents := []
    TeamPresetTestSleeps := []
    TeamPresetTestStop := false
    TeamPresetTestBatchCalls := 0
    TeamPresetTestNotches := 0
    TeamPresetTestStopAfterBatches := stopAfterBatches
}

NewRecordingTestState() {
    return TeamPresetCreateRecordingState("test-window")
}

PresetTestValidateCapturedClick(event) {
    return Map("ok", true, "error", "")
}

PresetTestSlowValidateCapturedClick(event) {
    global TeamPresetTestMouseX, TeamPresetTestMouseY
    Sleep(15)
    TeamPresetTestMouseX := 999
    TeamPresetTestMouseY := 888
    return Map("ok", true, "error", "")
}

PresetTestValidateThirdPending(event) {
    global TeamPresetTestThirdPendingObserved, TeamPresetTestValidationState
    TeamPresetTestThirdPendingObserved := TeamPresetTestValidationState["click_count"] == 2
        && !TeamPresetTestValidationState["complete"]
        && !TeamPresetTestValidationState["third_verified"]
    return Map("ok", true, "error", "")
}

PresetTestRejectCapturedClick(event) {
    return Map("ok", false, "error", "Load Cards UI test disappearance.")
}

ProcessAllQueuedPresetEvents(state, validator) {
    while (state["raw_queue"].Length && !state["complete"] && state["error"] == "") {
        TeamPresetProcessNextRawEvent(state, validator)
    }
}

PresetTestExclusiveWork() {
    global TeamPresetTestExclusiveCalls
    TeamPresetTestExclusiveCalls++
    return Map("success", true, "status", "complete")
}

PresetTestExclusiveCancelledWork() {
    state := NewRecordingTestState()
    TeamPresetCancelRecordingState(state)
    return TeamPresetRecordingResult(state)
}

PresetTestExclusiveThrowingWork() {
    throw Error("Injected recording failure.")
}

PresetTestExclusiveCleanup() {
    global TeamPresetTestCleanupCalls, TeamPresetTestRestoredPolicy
    TeamPresetTestCleanupCalls++
    TeamPresetTestRestoredPolicy := TeamPresetControlPolicy(false, false, true)
}

ResetPresetRecordingGateTest(counts) {
    global TeamPresetRecordingTestCounts, TeamPresetRecordingTestOriginCalls, TeamPresetRecordingTestCaptureCalls
    TeamPresetRecordingTestCounts := counts.Clone()
    TeamPresetRecordingTestOriginCalls := 0
    TeamPresetRecordingTestCaptureCalls := 0
}

PresetRecordingGateReadCount() {
    global TeamPresetRecordingTestCounts
    return TeamPresetRecordingTestCounts.Length ? TeamPresetRecordingTestCounts.RemoveAt(1) : -1
}

PresetRecordingGateNormalize() {
    global TeamPresetRecordingTestOriginCalls
    TeamPresetRecordingTestOriginCalls++
    return Map("success", true, "status", "complete", "error", "")
}

PresetRecordingGateBeginCapture() {
    global TeamPresetRecordingTestCaptureCalls
    TeamPresetRecordingTestCaptureCalls++
}

PresetRecordingGateCallbacks() {
    return Map(
        "read_team_count", PresetRecordingGateReadCount,
        "normalize_origin", PresetRecordingGateNormalize,
        "begin_capture", PresetRecordingGateBeginCapture
    )
}

BasePresetActions() {
    return [
        TeamPresetWheelAction("down", 2),
        TeamPresetClickAction(100, 200),
        TeamPresetWheelAction("up", 1),
        TeamPresetClickAction(300, 400),
        TeamPresetClickAction(500, 600)
    ]
}

RunTeamPresetTests() {
    global TeamPresetTestFailures, TeamPresetTestAssertions, TeamPresetTestEvents, TeamPresetTestSleeps, TeamPresetTestStop
    global TeamPresetTestBatchCalls, TeamPresetTestNotches
    global TeamPresetTestMouseX, TeamPresetTestMouseY, TeamPresetTestThirdPendingObserved, TeamPresetTestValidationState
    global TeamPresetTestExclusiveCalls, TeamPresetTestCleanupCalls, TeamPresetTestRestoredPolicy
    global TeamPresetTestSelectedCards, TeamPresetTestIgnoredClicks, TeamPresetTestSlotTransitions, TeamPresetTestCountReadable
    global TeamPresetRecordingTestOriginCalls, TeamPresetRecordingTestCaptureCalls
    tempIni := A_ScriptDir "\.test-ascc-team-presets-" A_TickCount ".ini"
    try FileDelete(tempIni)

    actions := BasePresetActions()
    encoded := TeamPresetSerializeActions(actions)
    parsed := TeamPresetParseActions(encoded)
    AssertPresetTrue(parsed["ok"], "1 serialize/parse succeeds")
    AssertPresetEqual(TeamPresetSerializeActions(parsed["actions"]), encoded, "1 serialize/parse round trip")

    AssertPresetEqual(parsed["actions"][1]["direction"], "down", "2 order starts WheelDown")
    AssertPresetEqual(parsed["actions"][2]["type"], "click", "2 click follows first scroll")
    AssertPresetEqual(parsed["actions"][3]["direction"], "up", "2 WheelUp remains between clicks")

    compressed := []
    TeamPresetAppendWheel(compressed, "down")
    TeamPresetAppendWheel(compressed, "down", 2)
    AssertPresetEqual(compressed.Length, 1, "3 identical wheels compress")
    AssertPresetEqual(compressed[1]["count"], 3, "3 compressed wheel count")

    TeamPresetAppendWheel(compressed, "up")
    AssertPresetEqual(compressed.Length, 2, "4 direction change creates action")
    AssertPresetEqual(compressed[2]["direction"], "up", "4 direction change preserved")

    validation := TeamPresetValidateActions(actions)
    AssertPresetTrue(validation["ok"], "5 exactly three clicks valid")
    fourClicks := actions.Clone()
    fourClicks.Push(TeamPresetClickAction(1, 1))
    AssertPresetTrue(!TeamPresetValidateActions(fourClicks)["ok"], "5 fourth click invalid")
    afterThird := [TeamPresetClickAction(1, 1), TeamPresetClickAction(2, 2), TeamPresetClickAction(3, 3), TeamPresetWheelAction("down", 1)]
    AssertPresetTrue(!TeamPresetValidateActions(afterThird)["ok"], "5 actions after third click invalid")

    scrollFirst := [TeamPresetWheelAction("down", 1), TeamPresetClickAction(1, 1), TeamPresetClickAction(2, 2), TeamPresetClickAction(3, 3)]
    AssertPresetTrue(TeamPresetValidateActions(scrollFirst)["ok"], "6 scroll before first card supported")

    scaled := ScaleClientPoint(500, 300, 2528, 1362)
    AssertPresetEqual(scaled["x"], 1000, "7 reference to client x")
    AssertPresetEqual(scaled["y"], 600, "7 reference to client y")
    reference := TeamPresetClientToReferencePoint(1000, 600, 2528, 1362)
    AssertPresetEqual(reference["x"], 500, "8 client to reference x")
    AssertPresetEqual(reference["y"], 300, "8 client to reference y")

    ResetPresetExecutionTestState()
    executed := TeamPresetExecutor.Execute(actions, PresetTestCallbacks())
    AssertPresetTrue(executed["success"], "9 executor succeeds")
    AssertPresetEqual(TeamPresetTestEvents[1], "prepare:100:200", "9 leading scroll prepares at next click")
    AssertPresetEqual(TeamPresetTestEvents[2], "down:2", "9 prepare is followed by exact wheel batch")
    AssertPresetEqual(TeamPresetTestEvents[3], "click:100:200", "9 wheel is followed by first click")
    AssertPresetEqual(TeamPresetTestEvents[4], "prepare:300:400", "9 later scroll uses following card")
    AssertPresetEqual(TeamPresetTestEvents[5], "up:1", "9 WheelUp order")
    AssertPresetEqual(TeamPresetTestEvents[6], "click:300:400", "9 executor second click order")
    AssertPresetEqual(TeamPresetTestEvents[7], "click:500:600", "9 executor third click order")

    ResetPresetExecutionTestState()
    AssertPresetTrue(TeamPresetScrollPrimitive("down", 5, PresetTestCallbacks()), "10 batch 5 completes")
    AssertPresetEqual(TeamPresetTestBatchCalls, 1, "10 count 5 uses one batch")
    AssertPresetEqual(TeamPresetTestEvents[1], "down:5", "10 count 5 batch is exact")
    AssertPresetEqual(TeamPresetTestNotches, 5, "10 count 5 preserves notches")

    ResetPresetExecutionTestState()
    AssertPresetTrue(TeamPresetScrollPrimitive("down", 65, PresetTestCallbacks()), "11 batch 65 completes")
    AssertPresetEqual(TeamPresetTestBatchCalls, 13, "11 count 65 uses paced batches")
    AssertPresetEqual(TeamPresetTestEvents[1], "down:5", "11 first paced batch is 5")
    AssertPresetEqual(TeamPresetTestEvents[2], "down:5", "11 second paced batch is 5")
    AssertPresetEqual(TeamPresetTestEvents[13], "down:5", "11 final paced batch is 5")
    AssertPresetEqual(TeamPresetTestNotches, 65, "11 count 65 preserves notches")

    ResetPresetExecutionTestState(1)
    AssertPresetTrue(!TeamPresetScrollPrimitive("down", 65, PresetTestCallbacks()), "12 stop between batches interrupts run")
    AssertPresetEqual(TeamPresetTestBatchCalls, 1, "12 stop prevents remaining batches")
    AssertPresetEqual(TeamPresetTestNotches, 5, "12 stop preserves only completed batch")

    AssertPresetTrue(!InStr(encoded, "sleep") && !InStr(encoded, "time"), "10 human timing not serialized")
    for delay in TeamPresetTestSleeps {
        AssertPresetTrue(delay <= TeamPresetReplaySettings()["scroll_settle_ms"], "10 executor uses bounded technical delay")
    }

    stopActions := [TeamPresetClickAction(999, 1), TeamPresetClickAction(2, 2), TeamPresetClickAction(3, 3)]
    ResetPresetExecutionTestState()
    stopped := TeamPresetExecutor.Execute(stopActions, PresetTestCallbacks())
    AssertPresetEqual(stopped["status"], "stopped", "12 stop returns stopped")
    AssertPresetEqual(TeamPresetTestEvents.Length, 1, "12 stop prevents remaining actions")

    boundaryState := NewRecordingTestState()
    AssertPresetTrue(TeamPresetTryAppendRecordedClick(boundaryState, 100, 100, 1264, 681)["accepted"], "13 first recorded click accepted")
    AssertPresetTrue(TeamPresetTryAppendRecordedClick(boundaryState, 200, 200, 1264, 681)["accepted"], "13 second recorded click accepted")
    AssertPresetTrue(TeamPresetTryAppendRecordedClick(boundaryState, 300, 300, 1264, 681)["accepted"], "13 third recorded click accepted")
    actionCountAfterThird := boundaryState["actions"].Length
    AssertPresetTrue(boundaryState["complete"] && !boundaryState["active"], "13 third click closes recording gate immediately")
    AssertPresetTrue(!TeamPresetTryAppendRecordedWheel(boundaryState, "down"), "13 wheel after third click ignored")
    AssertPresetEqual(boundaryState["actions"].Length, actionCountAfterThird, "13 no action can follow third click")

    invalidPointState := NewRecordingTestState()
    invalidPoint := TeamPresetTryAppendRecordedClick(invalidPointState, -1, 100, 1264, 681)
    AssertPresetTrue(!invalidPoint["accepted"], "14 click outside client rejected")
    AssertPresetEqual(invalidPointState["click_count"], 0, "14 invalid click does not advance slot")
    AssertPresetEqual(invalidPointState["actions"].Length, 0, "14 invalid click is not stored")
    AssertPresetTrue(!TeamPresetValidateClientPoint(100, 100, 0, 681)["ok"], "14 zero client width rejected")
    AssertPresetTrue(!TeamPresetValidateClientPoint(1264, 100, 1264, 681)["ok"], "14 right edge outside client rejected")
    edgeReference := TeamPresetClientToReferencePoint(2527, 1361, 2528, 1362)
    AssertPresetTrue(edgeReference["x"] < 1264 && edgeReference["y"] < 681, "14 valid edge click stays inside reference client")

    created := TeamPresetRepository.Create(tempIni, "Main team", actions)
    AssertPresetTrue(created["success"], "15 initial preset created")
    activeRunContext := TeamPresetActiveRunContext(tempIni)
    AssertPresetEqual(activeRunContext["preset_id"], created["id"], "15 run context carries active preset id")
    AssertPresetEqual(activeRunContext["preset_name"], "Main team", "15 run context carries active preset name")
    oldEncoded := IniRead(tempIni, "TeamPreset." created["id"], "Actions", "")
    cancelledDraft := Map("success", false, "status", "cancelled", "error", "", "actions", scrollFirst)
    cancelledCommit := TeamPresetCommitRecording(tempIni, "Main team", created["id"], cancelledDraft)
    AssertPresetTrue(!cancelledCommit["committed"], "15 cancelled re-record is not committed")
    AssertPresetEqual(IniRead(tempIni, "TeamPreset." created["id"], "Actions", ""), oldEncoded, "15 cancelled re-record preserves persisted actions")

    duplicate := TeamPresetRepository.Create(tempIni, "main TEAM", actions)
    AssertPresetTrue(!duplicate["success"], "16 names are case-insensitively unique")

    second := TeamPresetRepository.Create(tempIni, "Second team", scrollFirst)
    AssertPresetTrue(second["success"], "17 second preset created")
    TeamPresetRepository.SetActive(tempIni, created["id"])
    blockedSelection := TeamPresetTrySelect(tempIni, [created["id"], second["id"]], 2, true)
    AssertPresetTrue(!blockedSelection["changed"], "17 dropdown change blocked while farming")
    AssertPresetEqual(IniRead(tempIni, "TeamPresets", "ActiveId", ""), created["id"], "17 blocked dropdown keeps ActiveId")
    AssertPresetEqual(blockedSelection["selection_index"], 1, "17 blocked dropdown restores previous selection")

    deleted := TeamPresetRepository.Delete(tempIni, created["id"])
    AssertPresetTrue(deleted["success"], "18 active preset deleted")
    AssertPresetEqual(TeamPresetRepository.GetActive(tempIni, false)["id"], second["id"], "18 next preset becomes active")

    invalidIni := A_ScriptDir "\.test-ascc-team-presets-invalid-" A_TickCount ".ini"
    try FileDelete(invalidIni)
    invalidCreated := TeamPresetRepository.Create(invalidIni, "Broken team", actions)
    IniWrite("C,1,1", invalidIni, "TeamPreset." invalidCreated["id"], "Actions")
    invalidStart := TeamPresetValidateActiveForStart(invalidIni)
    AssertPresetTrue(!invalidStart["success"], "19 invalid preset rejected before Start")
    AssertPresetEqual(invalidStart["status"], "invalid", "19 invalid pre-start result is explicit")

    migrationIni := A_ScriptDir "\.test-ascc-team-presets-migration-" A_TickCount ".ini"
    try FileDelete(migrationIni)
    IniWrite(660, migrationIni, "LoadCards", "StrongX")
    IniWrite(304, migrationIni, "LoadCards", "StrongY")
    IniWrite(10, migrationIni, "LoadCards", "ScrollAmount")
    IniWrite(541, migrationIni, "LoadCards", "Weak1X")
    IniWrite(350, migrationIni, "LoadCards", "Weak1Y")
    IniWrite(660, migrationIni, "LoadCards", "Weak2X")
    IniWrite(350, migrationIni, "LoadCards", "Weak2Y")
    AssertPresetTrue(TeamPresetRepository.MigrateLegacy(migrationIni), "20 legacy migration runs")
    legacy := TeamPresetRepository.GetActive(migrationIni, false)
    AssertPresetEqual(legacy["name"], "Legacy team", "20 legacy name")
    AssertPresetEqual(legacy["actions"][2]["count"], 300, "20 legacy WheelDown 30 behavior preserved")
    AssertPresetEqual(IniRead(migrationIni, "LoadCards", "StrongX", ""), "660", "20 legacy keys retained")

    ResetPresetExecutionTestState()
    AssertPresetTrue(TeamPresetScrollPrimitive("down", legacy["actions"][2]["count"], PresetTestCallbacks()), "20 legacy scroll executes")
    AssertPresetEqual(TeamPresetTestBatchCalls, 60, "20 legacy 300 uses paced batches")
    AssertPresetEqual(TeamPresetTestNotches, 300, "20 legacy batching preserves total notches")

    AssertPresetTrue(!TeamPresetRepository.MigrateLegacy(migrationIni), "21 repeated migration is no-op")
    AssertPresetEqual(TeamPresetRepository.List(migrationIni, false).Length, 1, "21 repeated migration creates no duplicate")

    ; Raw callbacks store immutable client-space snapshots; validation happens later.
    snapshotState := NewRecordingTestState()
    TeamPresetTestMouseX := 126
    TeamPresetTestMouseY := 68
    snapshotSequence := TeamPresetQueueRawClick(snapshotState, TeamPresetTestMouseX, TeamPresetTestMouseY, 1264, 681)
    TeamPresetTestMouseX := 700
    TeamPresetTestMouseY := 500
    snapshotProcessed := TeamPresetProcessNextRawEvent(snapshotState, PresetTestSlowValidateCapturedClick)
    AssertPresetEqual(snapshotSequence, 1, "22 captured click gets first monotonic sequence")
    AssertPresetTrue(snapshotProcessed["accepted"], "22 delayed captured click is accepted")
    AssertPresetEqual(snapshotState["actions"][1]["x"], 126, "22 later mouse movement cannot change captured x")
    AssertPresetEqual(snapshotState["actions"][1]["y"], 68, "22 slow validator cannot change captured y")

    clickWheelState := NewRecordingTestState()
    TeamPresetQueueRawClick(clickWheelState, 10, 10, 1264, 681)
    TeamPresetQueueRawWheel(clickWheelState, "down")
    TeamPresetQueueRawClick(clickWheelState, 20, 20, 1264, 681)
    TeamPresetQueueRawClick(clickWheelState, 30, 30, 1264, 681)
    ProcessAllQueuedPresetEvents(clickWheelState, PresetTestValidateCapturedClick)
    AssertPresetEqual(clickWheelState["actions"][1]["type"], "click", "23 click-wheel physical order starts with click")
    AssertPresetEqual(clickWheelState["actions"][2]["type"], "wheel", "23 click-wheel physical order keeps wheel second")

    wheelClickState := NewRecordingTestState()
    TeamPresetQueueRawWheel(wheelClickState, "up")
    TeamPresetQueueRawClick(wheelClickState, 40, 40, 1264, 681)
    TeamPresetQueueRawClick(wheelClickState, 50, 50, 1264, 681)
    TeamPresetQueueRawClick(wheelClickState, 60, 60, 1264, 681)
    ProcessAllQueuedPresetEvents(wheelClickState, PresetTestValidateCapturedClick)
    AssertPresetEqual(wheelClickState["actions"][1]["type"], "wheel", "24 wheel-click physical order starts with wheel")
    AssertPresetEqual(wheelClickState["actions"][2]["type"], "click", "24 wheel-click physical order keeps click second")

    rapidClickState := NewRecordingTestState()
    TeamPresetQueueRawClick(rapidClickState, 70, 70, 1264, 681)
    TeamPresetQueueRawClick(rapidClickState, 80, 80, 1264, 681)
    TeamPresetQueueRawClick(rapidClickState, 90, 90, 1264, 681)
    AssertPresetEqual(rapidClickState["raw_queue"].Length, 3, "25 multiple fast clicks are all queued")
    ProcessAllQueuedPresetEvents(rapidClickState, PresetTestValidateCapturedClick)
    AssertPresetEqual(rapidClickState["click_count"], 3, "25 multiple fast clicks are all processed")

    sequenceState := NewRecordingTestState()
    TeamPresetQueueRawWheel(sequenceState, "down")
    TeamPresetQueueRawClick(sequenceState, 100, 100, 1264, 681)
    swappedEvent := sequenceState["raw_queue"][1]
    sequenceState["raw_queue"][1] := sequenceState["raw_queue"][2]
    sequenceState["raw_queue"][2] := swappedEvent
    TeamPresetProcessNextRawEvent(sequenceState, PresetTestValidateCapturedClick)
    TeamPresetProcessNextRawEvent(sequenceState, PresetTestValidateCapturedClick)
    AssertPresetEqual(sequenceState["actions"][1]["type"], "wheel", "26 processing chooses smallest seq, not array position")
    AssertPresetEqual(sequenceState["last_processed_sequence"], 2, "26 processing advances strictly through seq")

    postThirdState := NewRecordingTestState()
    TeamPresetQueueRawClick(postThirdState, 110, 110, 1264, 681)
    TeamPresetQueueRawClick(postThirdState, 120, 120, 1264, 681)
    TeamPresetQueueRawClick(postThirdState, 130, 130, 1264, 681)
    TeamPresetQueueRawWheel(postThirdState, "down")
    ProcessAllQueuedPresetEvents(postThirdState, PresetTestValidateCapturedClick)
    AssertPresetEqual(postThirdState["actions"].Length, 3, "27 event queued after third click is discarded")
    AssertPresetEqual(postThirdState["raw_queue"].Length, 0, "27 third click clears pending post-third events")
    AssertPresetEqual(TeamPresetQueueRawWheel(postThirdState, "up"), 0, "27 capture gate rejects later events")

    verificationState := NewRecordingTestState()
    TeamPresetQueueRawClick(verificationState, 140, 140, 1264, 681)
    TeamPresetQueueRawClick(verificationState, 150, 150, 1264, 681)
    TeamPresetQueueRawClick(verificationState, 160, 160, 1264, 681)
    TeamPresetProcessNextRawEvent(verificationState, PresetTestValidateCapturedClick)
    TeamPresetProcessNextRawEvent(verificationState, PresetTestValidateCapturedClick)
    TeamPresetTestValidationState := verificationState
    TeamPresetTestThirdPendingObserved := false
    AssertPresetTrue(!TeamPresetRecordingResult(verificationState)["success"], "28 recording cannot succeed before third UI verification")
    TeamPresetProcessNextRawEvent(verificationState, PresetTestValidateThirdPending)
    AssertPresetTrue(TeamPresetTestThirdPendingObserved, "28 completion stays closed inside third validator")
    AssertPresetTrue(TeamPresetRecordingResult(verificationState)["success"], "28 recording succeeds only after third UI verification")

    transactionIni := A_ScriptDir "\.test-ascc-team-presets-transaction-" A_TickCount ".ini"
    try FileDelete(transactionIni)
    transactionOld := TeamPresetRepository.Create(transactionIni, "Existing team", actions)
    transactionOldEncoded := IniRead(transactionIni, "TeamPreset." transactionOld["id"], "Actions", "")
    uiFailureState := NewRecordingTestState()
    TeamPresetQueueRawClick(uiFailureState, 170, 170, 1264, 681)
    TeamPresetProcessNextRawEvent(uiFailureState, PresetTestRejectCapturedClick)
    uiFailureResult := TeamPresetRecordingResult(uiFailureState)
    failedNewCommit := TeamPresetCommitRecording(transactionIni, "Never created", "", uiFailureResult)
    failedReplaceCommit := TeamPresetCommitRecording(transactionIni, "Existing team", transactionOld["id"], uiFailureResult)
    AssertPresetTrue(!failedNewCommit["committed"], "29 UI disappearance cannot commit New preset")
    AssertPresetEqual(TeamPresetRepository.List(transactionIni, false).Length, 1, "29 failed New leaves repository unchanged")
    AssertPresetTrue(!failedReplaceCommit["committed"], "30 UI disappearance cannot commit re-record")
    AssertPresetEqual(IniRead(transactionIni, "TeamPreset." transactionOld["id"], "Actions", ""), transactionOldEncoded, "30 failed re-record preserves old actions")

    exclusiveLock := TeamPresetCreateRecordingLock()
    exclusiveLock["busy"] := true
    TeamPresetTestExclusiveCalls := 0
    rejectedExclusive := TeamPresetRunExclusiveRecording(exclusiveLock, PresetTestExclusiveWork)
    AssertPresetEqual(rejectedExclusive["status"], "busy", "31 second direct recording is rejected")
    AssertPresetEqual(TeamPresetTestExclusiveCalls, 0, "31 rejected recording cannot replace first recording state")

    transactionSecond := TeamPresetRepository.Create(transactionIni, "Other team", scrollFirst)
    TeamPresetRepository.SetActive(transactionIni, transactionOld["id"])
    busySelection := TeamPresetTrySelect(transactionIni, [transactionOld["id"], transactionSecond["id"]], 2, true)
    AssertPresetTrue(!busySelection["changed"], "32 dropdown change is blocked by recording busy mode")
    AssertPresetEqual(IniRead(transactionIni, "TeamPresets", "ActiveId", ""), transactionOld["id"], "32 busy dropdown cannot change ActiveId")
    AssertPresetEqual(busySelection["selection_index"], 1, "32 busy dropdown restores previous selection")

    startEffects := Map("save", 0, "logger", 0, "is_farming", false, "macro_state", "IDLE")
    busyStartGuard := TeamPresetValidateStartAllowed(true)
    if (busyStartGuard["success"]) {
        startEffects["save"]++
        startEffects["logger"]++
        startEffects["is_farming"] := true
        startEffects["macro_state"] := "PREPARATION"
    }
    AssertPresetTrue(!busyStartGuard["success"], "33 Start is rejected while recording is busy")
    AssertPresetEqual(startEffects["save"], 0, "33 busy Start stops before SaveMacroConfig")
    AssertPresetEqual(startEffects["logger"], 0, "33 busy Start stops before RunLogger.Init")
    AssertPresetTrue(!startEffects["is_farming"], "33 busy Start cannot set IsFarming")
    AssertPresetEqual(startEffects["macro_state"], "IDLE", "33 busy Start cannot enter PREPARATION")
    AssertPresetTrue(!TeamPresetEditingAllowed(false, "IDLE", true), "33 editing guard rejects recording busy mode")

    cancelLock := TeamPresetCreateRecordingLock()
    TeamPresetTestCleanupCalls := 0
    cancelledExclusive := TeamPresetRunExclusiveRecording(cancelLock, PresetTestExclusiveCancelledWork, PresetTestExclusiveCleanup)
    AssertPresetEqual(cancelledExclusive["status"], "cancelled", "34 Escape-style cancellation returns cancelled")
    AssertPresetTrue(!TeamPresetRecordingIsBusy(cancelLock), "34 Escape-style cancellation clears busy in finally")
    AssertPresetEqual(TeamPresetTestCleanupCalls, 1, "34 Escape-style cancellation restores controls once")

    exceptionLock := TeamPresetCreateRecordingLock()
    TeamPresetTestCleanupCalls := 0
    exceptionObserved := false
    try TeamPresetRunExclusiveRecording(exceptionLock, PresetTestExclusiveThrowingWork, PresetTestExclusiveCleanup)
    catch Error {
        exceptionObserved := true
    }
    AssertPresetTrue(exceptionObserved, "35 injected recording exception propagates")
    AssertPresetTrue(!TeamPresetRecordingIsBusy(exceptionLock), "35 exception clears busy in finally")
    AssertPresetEqual(TeamPresetTestCleanupCalls, 1, "35 exception restores controls once")

    busyPolicy := TeamPresetControlPolicy(false, true, true)
    restoredWithPreset := TeamPresetControlPolicy(false, false, true)
    restoredWithoutPreset := TeamPresetControlPolicy(false, false, false)
    farmingPolicy := TeamPresetControlPolicy(true, false, true)
    AssertPresetTrue(!busyPolicy["start"] && !busyPolicy["dropdown"] && !busyPolicy["new"] && !busyPolicy["re_record"] && !busyPolicy["delete"], "36 busy mode disables all conflicting controls")
    AssertPresetTrue(restoredWithPreset["start"] && restoredWithPreset["dropdown"] && restoredWithPreset["new"] && restoredWithPreset["re_record"] && restoredWithPreset["delete"], "36 idle cleanup restores all controls when preset exists")
    AssertPresetTrue(restoredWithoutPreset["start"] && restoredWithoutPreset["new"] && !restoredWithoutPreset["dropdown"] && !restoredWithoutPreset["re_record"] && !restoredWithoutPreset["delete"], "36 idle cleanup respects missing preset")
    AssertPresetTrue(!farmingPolicy["start"] && !farmingPolicy["dropdown"] && !farmingPolicy["new"], "36 cleanup respects active farming state")

    ResetVerifiedPresetState()
    recordingOrigin := TeamPresetResetScrollOrigin(PresetVerifiedCallbacks())
    recordingOriginEvents := JoinPresetEvents(TeamPresetTestEvents)
    AssertPresetTrue(recordingOrigin["success"], "37 recording origin reset completes")
    AssertPresetEqual(TeamPresetTestNotches, TeamPresetReplaySettings()["origin_up_notches"], "37 recording origin uses bounded exact WheelUp count")
    AssertPresetEqual(TeamPresetTestEvents[1], "prepare_origin", "37 recording origin prepares list before scrolling")
    ResetVerifiedPresetState()
    replayOrigin := TeamPresetResetScrollOrigin(PresetVerifiedCallbacks())
    AssertPresetTrue(replayOrigin["success"], "37 replay origin reset completes")
    AssertPresetEqual(JoinPresetEvents(TeamPresetTestEvents), recordingOriginEvents, "37 recording and replay share identical top origin sequence")

    ResetVerifiedPresetState()
    leadingResult := TeamPresetExecutor.ExecuteVerified(actions, PresetVerifiedCallbacks())
    leadingEvents := JoinPresetEvents(TeamPresetTestEvents)
    AssertPresetTrue(leadingResult["success"], "38 verified replay with leading scroll succeeds")
    AssertPresetTrue(InStr(leadingEvents, "prepare_origin|up:5"), "38 origin reset precedes action replay")
    AssertPresetTrue(InStr(leadingEvents, "prepare:100:200|down:2|click:100:200"), "38 leading scroll targets following click and preserves order")
    AssertPresetEqual(TeamPresetTestSlotTransitions[1], "select:0:1:1", "39 click confirms 0 to 1")
    AssertPresetEqual(TeamPresetTestSlotTransitions[2], "select:1:2:1", "40 click confirms 1 to 2")
    AssertPresetEqual(TeamPresetTestSlotTransitions[3], "select:2:3:1", "41 click confirms 2 to 3")
    AssertPresetTrue(TeamPresetCanEnterBattle(leadingResult), "42 BATTLE allowed only after verified 3/3")

    ResetPresetExecutionTestState()
    AssertPresetTrue(TeamPresetScrollPrimitive("down", 68, PresetTestCallbacks()), "43 paced 68-notch scroll completes")
    AssertPresetEqual(TeamPresetTestNotches, 68, "43 paced scroll preserves exactly 68 notches")
    AssertPresetEqual(TeamPresetTestBatchCalls, 14, "43 68 notches use fourteen batches of at most five")
    AssertPresetEqual(TeamPresetTestEvents[14], "down:3", "43 paced scroll preserves final remainder")
    AssertPresetEqual(TeamPresetTestSleeps[1], TeamPresetReplaySettings()["scroll_batch_pause_ms"], "43 batch pause comes from centralized settings")

    ignoredOnce := Map("100:200", 1)
    ResetVerifiedPresetState([], ignoredOnce)
    localRetry := TeamPresetExecutor.ExecuteVerified(actions, PresetVerifiedCallbacks())
    AssertPresetTrue(localRetry["success"], "44 unaccepted click succeeds after local retry")
    AssertPresetTrue(!localRetry["clean_retry"], "44 local click retry does not replay whole preset")
    AssertPresetEqual(CountPresetEvent(TeamPresetTestEvents, "click:100:200"), 2, "44 only current click is repeated")
    AssertPresetEqual(CountPresetEvent(TeamPresetTestEvents, "click:300:400"), 1, "44 later click executes once")

    ignoredSecondAttempt := Map("300:400", TeamPresetReplaySettings()["click_attempts"])
    ResetVerifiedPresetState([], ignoredSecondAttempt)
    fullRetry := TeamPresetExecutor.ExecuteVerified(actions, PresetVerifiedCallbacks())
    AssertPresetTrue(fullRetry["success"], "45 one bounded full clean retry can recover")
    AssertPresetTrue(fullRetry["clean_retry"], "45 full retry is reported")
    AssertPresetTrue(InStr(JoinPresetEvents(TeamPresetTestEvents), "click:100:200|prepare_origin"), "45 full retry clears accepted prefix before replay")

    ResetVerifiedPresetState(["100:200", "300:400"])
    dirtyCleaned := TeamPresetExecutor.ExecuteVerified(actions, PresetVerifiedCallbacks())
    AssertPresetTrue(dirtyCleaned["success"], "46 dirty known prefix is safely cleaned")
    AssertPresetEqual(TeamPresetTestSlotTransitions[1], "clean:2:1:1", "46 cleanup confirms first removal")
    AssertPresetEqual(TeamPresetTestSlotTransitions[2], "clean:1:0:1", "46 cleanup confirms empty team")
    AssertPresetEqual(dirtyCleaned["selected_count"], 3, "46 replay ends at verified 3/3")

    ResetVerifiedPresetState([], Map(), false)
    unknownDirty := TeamPresetExecutor.ExecuteVerified(actions, PresetVerifiedCallbacks())
    AssertPresetEqual(unknownDirty["status"], "occupancy_unknown", "47 replay fails when 0/3 cannot be confirmed")
    AssertPresetEqual(CountPresetEvent(TeamPresetTestEvents, "click:100:200"), 0, "47 unknown occupancy forbids blind replay")
    AssertPresetTrue(!TeamPresetCanEnterBattle(Map("success", true, "selected_count", 2)), "48 BATTLE forbidden when selected count is not 3")

    ResetVerifiedPresetState()
    deterministicFirst := TeamPresetExecutor.ExecuteVerified(actions, PresetVerifiedCallbacks())
    deterministicFirstEvents := JoinPresetEvents(TeamPresetTestEvents)
    ResetVerifiedPresetState()
    deterministicSecond := TeamPresetExecutor.ExecuteVerified(actions, PresetVerifiedCallbacks())
    AssertPresetTrue(deterministicFirst["success"] && deterministicSecond["success"], "49 repeated deterministic replays succeed")
    AssertPresetEqual(JoinPresetEvents(TeamPresetTestEvents), deterministicFirstEvents, "49 same preset and clean UI produce identical action sequence")

    ResetPresetRecordingGateTest([0, 0])
    cleanRecordingGate := TeamPresetPrepareRecording(PresetRecordingGateCallbacks())
    AssertPresetTrue(cleanRecordingGate["success"], "50 confirmed 0/3 before and after origin allows recording")
    AssertPresetEqual(TeamPresetRecordingTestOriginCalls, 1, "50 clean recording normalizes origin once")
    AssertPresetEqual(TeamPresetRecordingTestCaptureCalls, 1, "50 clean recording enables capture hotkeys once")

    for dirtyCount in [1, 2, 3] {
        ResetPresetRecordingGateTest([dirtyCount])
        dirtyRecordingGate := TeamPresetPrepareRecording(PresetRecordingGateCallbacks())
        AssertPresetEqual(dirtyRecordingGate["status"], "team_not_empty", "51 dirty " dirtyCount "/3 blocks recording")
        AssertPresetEqual(TeamPresetRecordingTestCaptureCalls, 0, "51 dirty " dirtyCount "/3 cannot enable capture hotkeys")
    }

    ResetPresetRecordingGateTest([-1])
    unknownRecordingGate := TeamPresetPrepareRecording(PresetRecordingGateCallbacks())
    AssertPresetEqual(unknownRecordingGate["status"], "occupancy_unknown", "52 unknown occupancy blocks recording")
    AssertPresetEqual(TeamPresetRecordingTestCaptureCalls, 0, "52 unknown occupancy cannot enable capture hotkeys")

    ResetPresetRecordingGateTest([0, 2])
    changedDuringOriginGate := TeamPresetPrepareRecording(PresetRecordingGateCallbacks())
    AssertPresetEqual(changedDuringOriginGate["status"], "team_not_empty", "53 post-origin dirty team blocks recording")
    AssertPresetEqual(changedDuringOriginGate["stage"], "after_origin", "53 occupancy is rechecked after origin normalization")
    AssertPresetEqual(TeamPresetRecordingTestCaptureCalls, 0, "53 post-origin dirty team cannot enable capture hotkeys")

    failedGateCommit := TeamPresetCommitRecording(transactionIni, "Existing team", transactionOld["id"], changedDuringOriginGate)
    AssertPresetTrue(!failedGateCommit["committed"], "54 rejected Re-record is not committed")
    AssertPresetEqual(IniRead(transactionIni, "TeamPreset." transactionOld["id"], "Actions", ""), transactionOldEncoded, "54 rejected Re-record preserves old Actions")

    try FileDelete(tempIni)
    try FileDelete(migrationIni)
    try FileDelete(invalidIni)
    try FileDelete(transactionIni)

    if (TeamPresetTestFailures.Length) {
        output := "Team preset tests failed (" TeamPresetTestFailures.Length "):`n"
        for failure in TeamPresetTestFailures {
            output .= "- " failure "`n"
        }
        FileAppend(output, "*")
        ExitApp(1)
    }
    FileAppend("Team preset tests passed (" TeamPresetTestAssertions " assertions).`n", "*")
    ExitApp(0)
}
