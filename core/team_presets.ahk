#Requires AutoHotkey v2.0

global TeamPresetReferenceWidth := 1264
global TeamPresetReferenceHeight := 681

TeamPresetReplaySettings() {
    ; Reliability timings live here so replay and recording use the same scroll behavior.
    return Map(
        "origin_up_notches", 120,
        "scroll_batch_size", 5,
        "scroll_batch_pause_ms", 45,
        "scroll_settle_ms", 180,
        "click_settle_ms", 140,
        "click_retry_pause_ms", 180,
        "click_attempts", 3
    )
}

TeamPresetParseSelectedCount(rawText) {
    text := StrUpper(String(rawText))
    text := StrReplace(text, "O", "0")
    text := StrReplace(text, "|", "I")
    text := RegExReplace(text, "\s+", " ")
    if (RegExMatch(text, "YOUR\s*TEAM.{0,100}?([0-3])\s*(?:/|OF)\s*3", &match)) {
        return Integer(match[1])
    }
    if (RegExMatch(text, "([0-3])\s*(?:/|OF)\s*3.{0,100}?YOUR\s*TEAM", &match)) {
        return Integer(match[1])
    }
    return -1
}

TeamPresetClickAction(x, y) {
    return Map("type", "click", "x", Integer(x), "y", Integer(y))
}

TeamPresetWheelAction(direction, count := 1) {
    return Map("type", "wheel", "direction", StrLower(direction), "count", Integer(count))
}

TeamPresetAppendWheel(actions, direction, count := 1) {
    direction := StrLower(direction)
    count := Integer(count)
    if ((direction != "up" && direction != "down") || count < 1) {
        throw Error("Invalid team preset wheel action.")
    }

    if (actions.Length) {
        previous := actions[actions.Length]
        if (previous["type"] == "wheel" && previous["direction"] == direction) {
            previous["count"] += count
            return previous
        }
    }

    action := TeamPresetWheelAction(direction, count)
    actions.Push(action)
    return action
}

TeamPresetCountClicks(actions) {
    clickCount := 0
    for action in actions {
        if (action.Has("type") && action["type"] == "click") {
            clickCount++
        }
    }
    return clickCount
}

TeamPresetValidateActions(actions) {
    global TeamPresetReferenceWidth, TeamPresetReferenceHeight
    if (!(actions is Array) || !actions.Length) {
        return Map("ok", false, "error", "The action list is empty.", "click_count", 0)
    }

    clickCount := 0
    for index, action in actions {
        if (clickCount == 3) {
            return Map("ok", false, "error", "No actions are allowed after the third click.", "click_count", clickCount)
        }
        if (!(action is Map) || !action.Has("type")) {
            return Map("ok", false, "error", "Action " index " is malformed.", "click_count", clickCount)
        }

        if (action["type"] == "wheel") {
            if (!action.Has("direction") || (action["direction"] != "up" && action["direction"] != "down")) {
                return Map("ok", false, "error", "Action " index " has an invalid wheel direction.", "click_count", clickCount)
            }
            if (!action.Has("count") || !(action["count"] is Integer) || action["count"] < 1 || action["count"] > 10000) {
                return Map("ok", false, "error", "Action " index " has an invalid wheel count.", "click_count", clickCount)
            }
        } else if (action["type"] == "click") {
            if (!action.Has("x") || !action.Has("y")
                || !(action["x"] is Integer) || !(action["y"] is Integer)
                || action["x"] < 0 || action["x"] >= TeamPresetReferenceWidth
                || action["y"] < 0 || action["y"] >= TeamPresetReferenceHeight) {
                return Map("ok", false, "error", "Action " index " has invalid click coordinates.", "click_count", clickCount)
            }
            clickCount++
        } else {
            return Map("ok", false, "error", "Action " index " has an unknown type.", "click_count", clickCount)
        }
    }

    if (clickCount != 3) {
        return Map("ok", false, "error", "A team preset must contain exactly three clicks.", "click_count", clickCount)
    }
    return Map("ok", true, "error", "", "click_count", clickCount)
}

TeamPresetSerializeActions(actions) {
    validation := TeamPresetValidateActions(actions)
    if (!validation["ok"]) {
        throw Error(validation["error"])
    }

    parts := []
    for action in actions {
        if (action["type"] == "wheel") {
            code := action["direction"] == "down" ? "D" : "U"
            parts.Push(code "," action["count"])
        } else {
            parts.Push("C," action["x"] "," action["y"])
        }
    }
    serialized := ""
    for index, part in parts {
        serialized .= (index == 1 ? "" : ";") part
    }
    return serialized
}

TeamPresetParseActions(serialized) {
    actions := []
    if (Trim(serialized) == "") {
        return Map("ok", false, "error", "The action list is empty.", "actions", actions)
    }

    for index, encodedAction in StrSplit(serialized, ";") {
        fields := StrSplit(encodedAction, ",")
        code := fields.Length ? fields[1] : ""
        if ((code == "D" || code == "U") && fields.Length == 2 && RegExMatch(fields[2], "^\d+$")) {
            count := Integer(fields[2])
            actions.Push(TeamPresetWheelAction(code == "D" ? "down" : "up", count))
        } else if (code == "C" && fields.Length == 3
            && RegExMatch(fields[2], "^\d+$") && RegExMatch(fields[3], "^\d+$")) {
            actions.Push(TeamPresetClickAction(Integer(fields[2]), Integer(fields[3])))
        } else {
            return Map("ok", false, "error", "Encoded action " index " is malformed.", "actions", [])
        }
    }

    validation := TeamPresetValidateActions(actions)
    return Map("ok", validation["ok"], "error", validation["error"], "actions", actions)
}

TeamPresetClientToReferencePoint(clientX, clientY, clientWidth, clientHeight) {
    global TeamPresetReferenceWidth, TeamPresetReferenceHeight
    validation := TeamPresetValidateClientPoint(clientX, clientY, clientWidth, clientHeight)
    if (!validation["ok"]) {
        throw Error(validation["error"])
    }
    return Map(
        "x", Min(TeamPresetReferenceWidth - 1, Round(clientX * TeamPresetReferenceWidth / clientWidth)),
        "y", Min(TeamPresetReferenceHeight - 1, Round(clientY * TeamPresetReferenceHeight / clientHeight))
    )
}

TeamPresetValidateClientPoint(clientX, clientY, clientWidth, clientHeight) {
    if (!IsNumber(clientWidth) || !IsNumber(clientHeight) || clientWidth <= 0 || clientHeight <= 0) {
        return Map("ok", false, "error", "Roblox client size is invalid.")
    }
    if (!IsNumber(clientX) || !IsNumber(clientY)
        || clientX < 0 || clientY < 0
        || clientX >= clientWidth || clientY >= clientHeight) {
        return Map("ok", false, "error", "Click inside the Roblox client and try this card again.")
    }
    return Map("ok", true, "error", "")
}

TeamPresetRecordingCanAccept(state) {
    return state is Map
        && state.Get("active", false)
        && !state.Get("complete", false)
        && !state.Get("cancelled", false)
        && state.Get("error", "") == ""
        && state.Get("click_count", 0) < 3
}

TeamPresetCreateRecordingState(target := "") {
    return Map(
        "active", true,
        "capture_open", true,
        "cancelled", false,
        "complete", false,
        "third_verified", false,
        "error", "",
        "target", target,
        "actions", [],
        "click_count", 0,
        "notice", "",
        "raw_queue", [],
        "next_sequence", 0,
        "last_processed_sequence", 0
    )
}

TeamPresetRawCaptureCanAccept(state) {
    return state is Map
        && state.Get("capture_open", false)
        && !state.Get("cancelled", false)
        && state.Get("error", "") == ""
        && state.Get("click_count", 0) < 3
}

TeamPresetQueueRawWheel(state, direction) {
    if (!TeamPresetRawCaptureCanAccept(state)) {
        return 0
    }
    direction := StrLower(direction)
    if (direction != "up" && direction != "down") {
        throw Error("Invalid raw team preset wheel direction.")
    }
    sequence := state.Get("next_sequence", 0) + 1
    state["next_sequence"] := sequence
    state["raw_queue"].Push(Map("seq", sequence, "type", "wheel", "direction", direction))
    return sequence
}

TeamPresetQueueRawClick(state, clientX, clientY, clientWidth, clientHeight) {
    if (!TeamPresetRawCaptureCanAccept(state)) {
        return 0
    }
    sequence := state.Get("next_sequence", 0) + 1
    state["next_sequence"] := sequence
    state["raw_queue"].Push(Map(
        "seq", sequence,
        "type", "click",
        "client_x", clientX,
        "client_y", clientY,
        "client_width", clientWidth,
        "client_height", clientHeight
    ))
    return sequence
}

TeamPresetPopNextRawEvent(state) {
    queue := state.Get("raw_queue", [])
    if (!queue.Length) {
        return false
    }
    nextIndex := 1
    nextSequence := queue[1]["seq"]
    for index, event in queue {
        if (event["seq"] < nextSequence) {
            nextIndex := index
            nextSequence := event["seq"]
        }
    }
    event := queue.RemoveAt(nextIndex)
    state["last_processed_sequence"] := event["seq"]
    return event
}

TeamPresetFailRecording(state, errorMessage) {
    state["error"] := errorMessage
    state["active"] := false
    state["capture_open"] := false
    state["complete"] := false
    state["raw_queue"] := []
}

TeamPresetCancelRecordingState(state) {
    if (!(state is Map) || state.Get("complete", false)) {
        return false
    }
    state["cancelled"] := true
    state["active"] := false
    state["capture_open"] := false
    state["raw_queue"] := []
    return true
}

TeamPresetProcessNextRawEvent(state, clickValidator) {
    event := TeamPresetPopNextRawEvent(state)
    if (!event) {
        return Map("processed", false, "accepted", false, "event", false)
    }
    if (!TeamPresetRecordingCanAccept(state)) {
        return Map("processed", true, "accepted", false, "event", event)
    }

    if (event["type"] == "wheel") {
        accepted := TeamPresetTryAppendRecordedWheel(state, event["direction"])
        return Map("processed", true, "accepted", accepted, "event", event)
    }
    if (event["type"] != "click") {
        TeamPresetFailRecording(state, "Unknown raw team preset event.")
        return Map("processed", true, "accepted", false, "event", event)
    }

    validation := clickValidator.Call(event)
    validationOk := validation is Map ? validation.Get("ok", false) : !!validation
    if (!validationOk) {
        errorMessage := validation is Map
            ? validation.Get("error", "Load Cards UI closed during team preset recording.")
            : "Load Cards UI closed during team preset recording."
        TeamPresetFailRecording(state, errorMessage)
        return Map("processed", true, "accepted", false, "event", event)
    }

    isThirdClick := state["click_count"] == 2
    if (isThirdClick) {
        ; The completion gate may open only after the slow UI check above returned.
        state["third_verified"] := true
    }
    result := TeamPresetTryAppendRecordedClick(
        state,
        event["client_x"], event["client_y"],
        event["client_width"], event["client_height"]
    )
    if (result["accepted"] && state["click_count"] == 3) {
        state["capture_open"] := false
        state["raw_queue"] := []
    }
    return Map("processed", true, "accepted", result["accepted"], "event", event, "result", result)
}

TeamPresetRecordingResult(state) {
    if (state.Get("cancelled", false)) {
        return Map("success", false, "status", "cancelled", "error", "", "actions", [])
    }
    if (state.Get("error", "") != "") {
        return Map("success", false, "status", "error", "error", state["error"], "actions", [])
    }
    if (!state.Get("complete", false) || !state.Get("third_verified", false)) {
        return Map("success", false, "status", "error", "error", "Team preset recording did not complete.", "actions", [])
    }
    validation := TeamPresetValidateActions(state["actions"])
    if (!validation["ok"]) {
        return Map("success", false, "status", "error", "error", validation["error"], "actions", [])
    }
    return Map("success", true, "status", "complete", "error", "", "actions", state["actions"])
}

TeamPresetTryAppendRecordedWheel(state, direction, count := 1) {
    if (!TeamPresetRecordingCanAccept(state)) {
        return false
    }
    TeamPresetAppendWheel(state["actions"], direction, count)
    return true
}

TeamPresetTryAppendRecordedClick(state, clientX, clientY, clientWidth, clientHeight) {
    if (!TeamPresetRecordingCanAccept(state)) {
        return Map("accepted", false, "error", "Recording is already complete.")
    }
    pointValidation := TeamPresetValidateClientPoint(clientX, clientY, clientWidth, clientHeight)
    if (!pointValidation["ok"]) {
        state["notice"] := pointValidation["error"]
        return Map("accepted", false, "error", pointValidation["error"])
    }

    point := TeamPresetClientToReferencePoint(clientX, clientY, clientWidth, clientHeight)
    state["actions"].Push(TeamPresetClickAction(point["x"], point["y"]))
    state["click_count"]++
    state["notice"] := ""
    if (state["click_count"] == 3) {
        ; Close both gates synchronously after the third click has been verified.
        state["complete"] := true
        state["active"] := false
        state["capture_open"] := false
    }
    return Map("accepted", true, "error", "", "point", point)
}

TeamPresetFindNextClick(actions, startIndex) {
    index := startIndex + 1
    while (index <= actions.Length) {
        if (actions[index]["type"] == "click") {
            return actions[index]
        }
        index++
    }
    return false
}

TeamPresetScrollPrimitive(direction, count, callbacks, settings := unset) {
    settings := IsSet(settings) ? settings : TeamPresetReplaySettings()
    callbackName := direction == "down" ? "scroll_down" : "scroll_up"
    remaining := count
    batchCount := 0
    while (remaining > 0) {
        if (callbacks["stop"].Call()) {
            return false
        }
        batchSize := Min(settings["scroll_batch_size"], remaining)
        callbacks[callbackName].Call(batchSize)
        remaining -= batchSize
        batchCount++
        if (callbacks.Has("scroll_batch")) {
            callbacks["scroll_batch"].Call(direction, batchSize, batchCount, remaining)
        }
        if (remaining > 0) {
            callbacks["sleep"].Call(settings["scroll_batch_pause_ms"])
        }
    }
    return true
}

TeamPresetResetScrollOrigin(callbacks, settings := unset) {
    settings := IsSet(settings) ? settings : TeamPresetReplaySettings()
    if (callbacks["stop"].Call()) {
        return Map("success", false, "status", "stopped", "error", "Card selection stopped.", "batch_count", 0)
    }
    if (callbacks.Has("prepare_origin")) {
        callbacks["prepare_origin"].Call()
    }
    if (callbacks.Has("origin_event")) {
        callbacks["origin_event"].Call("start", settings["origin_up_notches"])
    }
    batchCount := Ceil(settings["origin_up_notches"] / settings["scroll_batch_size"])
    success := TeamPresetScrollPrimitive("up", settings["origin_up_notches"], callbacks, settings)
    if (success) {
        callbacks["sleep"].Call(settings["scroll_settle_ms"])
    }
    if (callbacks.Has("origin_event")) {
        callbacks["origin_event"].Call(success ? "complete" : "stopped", settings["origin_up_notches"])
    }
    return Map(
        "success", success,
        "status", success ? "complete" : "stopped",
        "error", success ? "" : "Card selection stopped.",
        "batch_count", batchCount
    )
}

TeamPresetReadSelectedCount(callbacks) {
    try {
        count := callbacks["read_team_count"].Call()
        return count is Integer && count >= 0 && count <= 3 ? count : -1
    } catch {
        return -1
    }
}

TeamPresetRecordingCountGate(count, stage) {
    if (count == 0) {
        return Map("success", true, "status", "ready", "error", "", "selected_count", 0, "stage", stage, "actions", [])
    }
    if (count < 0) {
        return Map(
            "success", false,
            "status", "occupancy_unknown",
            "error", "Could not confirm that Your Team is empty before recording. Clear the selected cards and press New/Re-record again.",
            "selected_count", -1,
            "stage", stage,
            "actions", []
        )
    }
    return Map(
        "success", false,
        "status", "team_not_empty",
        "error", "Your Team must be empty before recording. Clear the selected cards and press New/Re-record again.",
        "selected_count", count,
        "stage", stage,
        "actions", []
    )
}

TeamPresetPrepareRecording(callbacks) {
    before := TeamPresetRecordingCountGate(TeamPresetReadSelectedCount(callbacks), "before_origin")
    if (!before["success"]) {
        return before
    }

    origin := callbacks["normalize_origin"].Call()
    if (!(origin is Map) || !origin.Get("success", false)) {
        return Map(
            "success", false,
            "status", origin is Map ? origin.Get("status", "origin_failed") : "origin_failed",
            "error", origin is Map ? origin.Get("error", "Could not normalize the card list before recording.") : "Could not normalize the card list before recording.",
            "selected_count", 0,
            "stage", "origin",
            "actions", []
        )
    }

    after := TeamPresetRecordingCountGate(TeamPresetReadSelectedCount(callbacks), "after_origin")
    if (!after["success"]) {
        return after
    }

    callbacks["begin_capture"].Call()
    return Map("success", true, "status", "ready", "error", "", "selected_count", 0, "stage", "capture", "actions", [])
}

TeamPresetCanEnterBattle(selectionResult) {
    return selectionResult is Map
        && selectionResult.Get("success", false)
        && selectionResult.Get("selected_count", -1) == 3
}

TeamPresetEnsureEmptyTeam(actions, callbacks, settings := unset) {
    settings := IsSet(settings) ? settings : TeamPresetReplaySettings()
    selectedCount := TeamPresetReadSelectedCount(callbacks)
    if (selectedCount < 0) {
        return Map("success", false, "status", "occupancy_unknown", "error", "Could not verify Your Team slot count.", "selected_count", -1)
    }
    if (selectedCount == 0) {
        return Map("success", true, "status", "already_empty", "error", "", "selected_count", 0)
    }

    origin := TeamPresetResetScrollOrigin(callbacks, settings)
    if (!origin["success"]) {
        return Map("success", false, "status", origin["status"], "error", origin["error"], "selected_count", selectedCount)
    }
    expectedCount := selectedCount
    for index, action in actions {
        if (callbacks["stop"].Call()) {
            return Map("success", false, "status", "stopped", "error", "Card selection stopped.", "selected_count", expectedCount)
        }
        if (action["type"] == "wheel") {
            nextClick := TeamPresetFindNextClick(actions, index)
            if (!nextClick) {
                break
            }
            callbacks["prepare_scroll"].Call(nextClick["x"], nextClick["y"])
            if (!TeamPresetScrollPrimitive(action["direction"], action["count"], callbacks, settings)) {
                return Map("success", false, "status", "stopped", "error", "Card selection stopped.", "selected_count", expectedCount)
            }
            callbacks["sleep"].Call(settings["scroll_settle_ms"])
            continue
        }

        callbacks["click"].Call(action["x"], action["y"])
        callbacks["sleep"].Call(settings["click_settle_ms"])
        afterCount := TeamPresetReadSelectedCount(callbacks)
        if (callbacks.Has("slot_event")) {
            callbacks["slot_event"].Call("clean", expectedCount, afterCount, 1)
        }
        if (afterCount != expectedCount - 1) {
            return Map("success", false, "status", "cleanup_failed", "error", "Could not safely clear Your Team.", "selected_count", afterCount)
        }
        expectedCount := afterCount
        if (expectedCount == 0) {
            break
        }
    }
    if (expectedCount != 0) {
        return Map("success", false, "status", "cleanup_failed", "error", "Your Team is still occupied.", "selected_count", expectedCount)
    }
    return Map("success", true, "status", "cleared", "error", "", "selected_count", 0)
}

class TeamPresetExecutor {
    static Execute(actions, callbacks) {
        validation := TeamPresetValidateActions(actions)
        if (!validation["ok"]) {
            return Map("success", false, "status", "invalid", "error", validation["error"], "actions_executed", 0)
        }

        executed := 0
        try {
            for index, action in actions {
                if (callbacks["stop"].Call()) {
                    return Map("success", false, "status", "stopped", "error", "Card selection stopped.", "actions_executed", executed)
                }

                callbacks["log"].Call(action, index)
                if (action["type"] == "wheel") {
                    nextClick := TeamPresetFindNextClick(actions, index)
                    if (!nextClick) {
                        return Map("success", false, "status", "invalid", "error", "A wheel action has no following card click.", "actions_executed", executed)
                    }
                    callbacks["prepare_scroll"].Call(nextClick["x"], nextClick["y"])
                    if (!TeamPresetScrollPrimitive(action["direction"], action["count"], callbacks)) {
                        return Map("success", false, "status", "stopped", "error", "Card selection stopped.", "actions_executed", executed)
                    }
                    callbacks["sleep"].Call(18)
                } else {
                    callbacks["click"].Call(action["x"], action["y"])
                    callbacks["sleep"].Call(30)
                }
                executed++
            }
        } catch Error as err {
            return Map("success", false, "status", "error", "error", err.Message, "actions_executed", executed)
        }
        return Map("success", true, "status", "complete", "error", "", "actions_executed", executed)
    }

    static ExecuteVerified(actions, callbacks, settings := unset) {
        settings := IsSet(settings) ? settings : TeamPresetReplaySettings()
        first := this.ExecuteVerifiedAttempt(actions, callbacks, settings)
        if (first["success"] || first["status"] == "invalid" || first["status"] == "stopped"
            || first["status"] == "occupancy_unknown" || first["status"] == "cleanup_failed") {
            first["clean_retry"] := false
            return first
        }
        if (callbacks.Has("retry_event")) {
            callbacks["retry_event"].Call(first["status"], first.Get("selected_count", -1))
        }
        second := this.ExecuteVerifiedAttempt(actions, callbacks, settings)
        second["clean_retry"] := true
        return second
    }

    static ExecuteVerifiedAttempt(actions, callbacks, settings) {
        validation := TeamPresetValidateActions(actions)
        if (!validation["ok"]) {
            return Map("success", false, "status", "invalid", "error", validation["error"], "actions_executed", 0, "selected_count", -1)
        }
        cleanup := TeamPresetEnsureEmptyTeam(actions, callbacks, settings)
        if (!cleanup["success"]) {
            return Map("success", false, "status", cleanup["status"], "error", cleanup["error"], "actions_executed", 0, "selected_count", cleanup["selected_count"])
        }
        origin := TeamPresetResetScrollOrigin(callbacks, settings)
        if (!origin["success"]) {
            return Map("success", false, "status", origin["status"], "error", origin["error"], "actions_executed", 0, "selected_count", 0)
        }

        executed := 0
        expectedCount := 0
        try {
            for index, action in actions {
                if (callbacks["stop"].Call()) {
                    return Map("success", false, "status", "stopped", "error", "Card selection stopped.", "actions_executed", executed, "selected_count", expectedCount)
                }
                callbacks["log"].Call(action, index)
                if (action["type"] == "wheel") {
                    nextClick := TeamPresetFindNextClick(actions, index)
                    if (!nextClick) {
                        return Map("success", false, "status", "invalid", "error", "A wheel action has no following card click.", "actions_executed", executed, "selected_count", expectedCount)
                    }
                    callbacks["prepare_scroll"].Call(nextClick["x"], nextClick["y"])
                    if (!TeamPresetScrollPrimitive(action["direction"], action["count"], callbacks, settings)) {
                        return Map("success", false, "status", "stopped", "error", "Card selection stopped.", "actions_executed", executed, "selected_count", expectedCount)
                    }
                    callbacks["sleep"].Call(settings["scroll_settle_ms"])
                } else {
                    beforeCount := TeamPresetReadSelectedCount(callbacks)
                    if (beforeCount != expectedCount) {
                        return Map("success", false, "status", "dirty_team", "error", "Your Team changed before the next card click.", "actions_executed", executed, "selected_count", beforeCount)
                    }
                    accepted := false
                    Loop settings["click_attempts"] {
                        attempt := A_Index
                        callbacks["click"].Call(action["x"], action["y"])
                        callbacks["sleep"].Call(settings["click_settle_ms"])
                        afterCount := TeamPresetReadSelectedCount(callbacks)
                        if (callbacks.Has("slot_event")) {
                            callbacks["slot_event"].Call("select", beforeCount, afterCount, attempt)
                        }
                        if (afterCount == beforeCount + 1) {
                            accepted := true
                            expectedCount := afterCount
                            break
                        }
                        if (afterCount != beforeCount) {
                            return Map("success", false, "status", "dirty_team", "error", "Your Team slot count changed unexpectedly.", "actions_executed", executed, "selected_count", afterCount)
                        }
                        if (attempt < settings["click_attempts"]) {
                            callbacks["sleep"].Call(settings["click_retry_pause_ms"])
                        }
                    }
                    if (!accepted) {
                        return Map("success", false, "status", "click_failed", "error", "Card click was not accepted by Your Team.", "actions_executed", executed, "selected_count", beforeCount)
                    }
                }
                executed++
            }
        } catch Error as err {
            return Map("success", false, "status", "error", "error", err.Message, "actions_executed", executed, "selected_count", expectedCount)
        }
        finalCount := TeamPresetReadSelectedCount(callbacks)
        if (finalCount != 3) {
            return Map("success", false, "status", "incomplete_team", "error", "Your Team must contain exactly 3/3 cards before BATTLE.", "actions_executed", executed, "selected_count", finalCount)
        }
        return Map("success", true, "status", "complete", "error", "", "actions_executed", executed, "selected_count", finalCount)
    }
}

class TeamPresetRepository {
    static MetadataSection := "TeamPresets"

    static ReadOrder(path) {
        order := []
        rawOrder := IniRead(path, this.MetadataSection, "Order", "")
        for id in StrSplit(rawOrder, "|") {
            id := Trim(id)
            if (id != "" && RegExMatch(id, "^team\d+$")) {
                order.Push(id)
            }
        }
        return order
    }

    static WriteOrder(path, order) {
        rawOrder := ""
        for index, id in order {
            rawOrder .= (index == 1 ? "" : "|") id
        }
        IniWrite(rawOrder, path, this.MetadataSection, "Order")
    }

    static ReadPreset(path, id) {
        if (!RegExMatch(id, "^team\d+$")) {
            return false
        }
        section := "TeamPreset." id
        name := IniRead(path, section, "Name", "")
        encodedActions := IniRead(path, section, "Actions", "")
        if (Trim(name) == "" && encodedActions == "") {
            return false
        }
        parsed := TeamPresetParseActions(encodedActions)
        return Map(
            "id", id,
            "name", name,
            "actions", parsed["actions"],
            "valid", parsed["ok"] && Trim(name) != "",
            "error", Trim(name) == "" ? "The preset name is empty." : parsed["error"]
        )
    }

    static List(path, migrateLegacy := true) {
        if (migrateLegacy) {
            this.MigrateLegacy(path)
        }
        presets := []
        for id in this.ReadOrder(path) {
            preset := this.ReadPreset(path, id)
            if (preset) {
                presets.Push(preset)
            }
        }
        return presets
    }

    static GetActive(path, migrateLegacy := true) {
        presets := this.List(path, migrateLegacy)
        if (!presets.Length) {
            return false
        }
        activeId := IniRead(path, this.MetadataSection, "ActiveId", "")
        for preset in presets {
            if (preset["id"] == activeId) {
                return preset
            }
        }
        IniWrite(presets[1]["id"], path, this.MetadataSection, "ActiveId")
        return presets[1]
    }

    static NameExists(path, name, exceptId := "", migrateLegacy := true) {
        normalizedName := StrLower(Trim(name))
        for preset in this.List(path, migrateLegacy) {
            if (preset["id"] != exceptId && StrLower(Trim(preset["name"])) == normalizedName) {
                return true
            }
        }
        return false
    }

    static Create(path, name, actions, migrateLegacy := true) {
        name := Trim(name)
        if (name == "") {
            return Map("success", false, "error", "Team name cannot be empty.")
        }
        if (this.NameExists(path, name, "", migrateLegacy)) {
            return Map("success", false, "error", "A team with this name already exists.")
        }
        validation := TeamPresetValidateActions(actions)
        if (!validation["ok"]) {
            return Map("success", false, "error", validation["error"])
        }

        nextIdText := IniRead(path, this.MetadataSection, "NextId", "1")
        nextId := RegExMatch(nextIdText, "^\d+$") && Integer(nextIdText) > 0 ? Integer(nextIdText) : 1
        order := this.ReadOrder(path)
        Loop {
            id := "team" nextId
            if (!this.ReadPreset(path, id)) {
                break
            }
            nextId++
        }
        section := "TeamPreset." id
        IniWrite(name, path, section, "Name")
        IniWrite(TeamPresetSerializeActions(actions), path, section, "Actions")
        order.Push(id)
        this.WriteOrder(path, order)
        IniWrite(id, path, this.MetadataSection, "ActiveId")
        IniWrite(nextId + 1, path, this.MetadataSection, "NextId")
        IniWrite(1, path, this.MetadataSection, "SchemaVersion")
        return Map("success", true, "error", "", "id", id)
    }

    static Replace(path, id, actions) {
        preset := this.ReadPreset(path, id)
        if (!preset) {
            return Map("success", false, "error", "The selected team no longer exists.")
        }
        validation := TeamPresetValidateActions(actions)
        if (!validation["ok"]) {
            return Map("success", false, "error", validation["error"])
        }
        IniWrite(TeamPresetSerializeActions(actions), path, "TeamPreset." id, "Actions")
        IniWrite(id, path, this.MetadataSection, "ActiveId")
        return Map("success", true, "error", "", "id", id)
    }

    static SetActive(path, id) {
        for preset in this.List(path) {
            if (preset["id"] == id) {
                IniWrite(id, path, this.MetadataSection, "ActiveId")
                return true
            }
        }
        return false
    }

    static Delete(path, id) {
        order := this.ReadOrder(path)
        newOrder := []
        deletedIndex := 0
        for index, currentId in order {
            if (currentId == id) {
                deletedIndex := index
            } else {
                newOrder.Push(currentId)
            }
        }
        if (!deletedIndex) {
            return Map("success", false, "error", "The selected team no longer exists.")
        }

        IniDelete(path, "TeamPreset." id)
        this.WriteOrder(path, newOrder)
        activeId := IniRead(path, this.MetadataSection, "ActiveId", "")
        if (activeId == id || !this.ReadPreset(path, activeId)) {
            if (newOrder.Length) {
                nextIndex := Min(deletedIndex, newOrder.Length)
                activeId := newOrder[nextIndex]
            } else {
                activeId := ""
            }
            IniWrite(activeId, path, this.MetadataSection, "ActiveId")
        }
        return Map("success", true, "error", "", "active_id", activeId)
    }

    static MigrateLegacy(path) {
        if (this.ReadOrder(path).Length) {
            return false
        }
        if (IniRead(path, this.MetadataSection, "LegacyMigrated", "0") == "1") {
            return false
        }

        values := Map(
            "strong_x", IniRead(path, "LoadCards", "StrongX", ""),
            "strong_y", IniRead(path, "LoadCards", "StrongY", ""),
            "scroll", IniRead(path, "LoadCards", "ScrollAmount", ""),
            "weak1_x", IniRead(path, "LoadCards", "Weak1X", ""),
            "weak1_y", IniRead(path, "LoadCards", "Weak1Y", ""),
            "weak2_x", IniRead(path, "LoadCards", "Weak2X", ""),
            "weak2_y", IniRead(path, "LoadCards", "Weak2Y", "")
        )
        for key, value in values {
            if (!RegExMatch(value, "^\d+$")) {
                return false
            }
            values[key] := Integer(value)
        }
        if (values["strong_x"] <= 0 || values["strong_y"] <= 0
            || values["weak1_x"] <= 0 || values["weak1_y"] <= 0
            || values["weak2_x"] <= 0 || values["weak2_y"] <= 0
            || values["scroll"] < 0) {
            return false
        }

        actions := [TeamPresetClickAction(values["strong_x"], values["strong_y"])]
        ; The legacy loop sent 30 wheel notches for every ScrollAmount unit.
        if (values["scroll"] > 0) {
            TeamPresetAppendWheel(actions, "down", values["scroll"] * 30)
        }
        actions.Push(TeamPresetClickAction(values["weak1_x"], values["weak1_y"]))
        actions.Push(TeamPresetClickAction(values["weak2_x"], values["weak2_y"]))
        created := this.Create(path, "Legacy team", actions, false)
        if (created["success"]) {
            IniWrite(1, path, this.MetadataSection, "LegacyMigrated")
            return true
        }
        return false
    }
}

TeamPresetValidateActiveForStart(path) {
    preset := TeamPresetRepository.GetActive(path)
    if (!preset) {
        return Map(
            "success", false,
            "status", "missing",
            "error", "No team preset is configured. Create one before starting."
        )
    }
    validation := TeamPresetValidateActions(preset["actions"])
    if (!preset["valid"] || !validation["ok"]) {
        detail := preset["error"] != "" ? preset["error"] : validation["error"]
        return Map(
            "success", false,
            "status", "invalid",
            "error", "Team preset '" preset["name"] "' is damaged: " detail,
            "preset", preset
        )
    }
    return Map("success", true, "status", "valid", "error", "", "preset", preset)
}

TeamPresetActiveRunContext(path) {
    preset := TeamPresetRepository.GetActive(path)
    if (!preset || !preset["valid"]) {
        return Map("preset_id", "", "preset_name", "")
    }
    return Map("preset_id", preset["id"], "preset_name", preset["name"])
}

TeamPresetTrySelect(path, ids, requestedIndex, selectionLocked) {
    activeId := IniRead(path, "TeamPresets", "ActiveId", "")
    activeIndex := 0
    for index, id in ids {
        if (id == activeId) {
            activeIndex := index
            break
        }
    }

    if (selectionLocked) {
        return Map(
            "success", false,
            "changed", false,
            "active_id", activeId,
            "selection_index", activeIndex,
            "error", "Stop the macro before selecting another team preset."
        )
    }
    if (requestedIndex < 1 || requestedIndex > ids.Length) {
        return Map("success", false, "changed", false, "active_id", activeId, "selection_index", activeIndex, "error", "Invalid team selection.")
    }

    requestedId := ids[requestedIndex]
    if (!TeamPresetRepository.SetActive(path, requestedId)) {
        return Map("success", false, "changed", false, "active_id", activeId, "selection_index", activeIndex, "error", "The selected team no longer exists.")
    }
    return Map("success", true, "changed", requestedId != activeId, "active_id", requestedId, "selection_index", requestedIndex, "error", "")
}

TeamPresetCreateRecordingLock() {
    return Map("busy", false)
}

TeamPresetRecordingIsBusy(lock) {
    return lock is Map && lock.Get("busy", false)
}

TeamPresetRunExclusiveRecording(lock, workCallback, cleanupCallback := false) {
    if (TeamPresetRecordingIsBusy(lock)) {
        return Map("success", false, "status", "busy", "error", "A team preset recording is already in progress.", "actions", [])
    }
    lock["busy"] := true
    try {
        return workCallback.Call()
    } finally {
        lock["busy"] := false
        if (cleanupCallback) {
            cleanupCallback.Call()
        }
    }
}

TeamPresetValidateStartAllowed(recordingBusy) {
    return recordingBusy
        ? Map("success", false, "error", "Finish or cancel the team preset recording before starting the macro.")
        : Map("success", true, "error", "")
}

TeamPresetEditingAllowed(isFarming, macroState, recordingBusy) {
    return !isFarming && macroState == "IDLE" && !recordingBusy
}

TeamPresetControlPolicy(isFarming, recordingBusy, hasPresets) {
    locked := !!isFarming || !!recordingBusy
    return Map(
        "start", !locked,
        "dropdown", !locked && !!hasPresets,
        "new", !locked,
        "re_record", !locked && !!hasPresets,
        "delete", !locked && !!hasPresets
    )
}

TeamPresetCommitRecording(path, name, existingId, recordingResult) {
    if (!(recordingResult is Map) || !recordingResult.Get("success", false)) {
        return Map(
            "success", false,
            "committed", false,
            "status", recordingResult is Map ? recordingResult.Get("status", "error") : "error",
            "error", recordingResult is Map ? recordingResult.Get("error", "Recording did not complete.") : "Recording did not complete."
        )
    }

    saved := existingId == ""
        ? TeamPresetRepository.Create(path, name, recordingResult["actions"])
        : TeamPresetRepository.Replace(path, existingId, recordingResult["actions"])
    saved["committed"] := saved["success"]
    saved["status"] := saved["success"] ? "committed" : "error"
    return saved
}
