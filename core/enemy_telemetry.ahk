#Requires AutoHotkey v2.0

global EnemyTelemetryRunState := EnemyTelemetryDedupState()

class EnemyTelemetryDedupState {
    __New() {
        this.Generation := 0
        this.Active := false
        this.RunIdentity := ""
        this.CapturedLevels := Map()
    }

    Reset(runIdentity := "") {
        this.Generation++
        this.Active := true
        this.RunIdentity := String(runIdentity)
        this.CapturedLevels := Map()
        return this.Generation
    }

    Clear() {
        this.Generation++
        this.Active := false
        this.RunIdentity := ""
        this.CapturedLevels := Map()
        return this.Generation
    }

    EnsureActive(runIdentity := "") {
        identity := String(runIdentity)
        if (!this.Active
            || (identity != "" && this.RunIdentity != "" && identity != this.RunIdentity)) {
            this.Reset(identity)
        } else if (this.RunIdentity == "" && identity != "") {
            this.RunIdentity := identity
        }
        return this.Generation
    }

    WasCaptured(level, runIdentity := "") {
        this.EnsureActive(runIdentity)
        return this.CapturedLevels.Has(Integer(level))
    }

    TryMarkCaptured(level, runIdentity := "") {
        this.EnsureActive(runIdentity)
        key := Integer(level)
        if (this.CapturedLevels.Has(key)) {
            return false
        }
        this.CapturedLevels[key] := true
        return true
    }
}

CurrentEnemyTelemetryRunIdentity() {
    try {
        return String(RunLogger.runId)
    } catch {
        return ""
    }
}

ResetEnemyTelemetryRun() {
    global EnemyTelemetryRunState
    return EnemyTelemetryRunState.Reset(CurrentEnemyTelemetryRunIdentity())
}

ClearEnemyTelemetryRun(*) {
    global EnemyTelemetryRunState
    return EnemyTelemetryRunState.Clear()
}

WasEnemyTelemetryCaptured(level) {
    global EnemyTelemetryRunState
    return EnemyTelemetryRunState.WasCaptured(level, CurrentEnemyTelemetryRunIdentity())
}

MarkEnemyTelemetryCaptured(level) {
    global EnemyTelemetryRunState
    return EnemyTelemetryRunState.TryMarkCaptured(level, CurrentEnemyTelemetryRunIdentity())
}

EnemyTelemetryGeneration() {
    global EnemyTelemetryRunState
    return EnemyTelemetryRunState.EnsureActive(CurrentEnemyTelemetryRunIdentity())
}

IsShowdownBossLevel(level) {
    value := Integer(level)
    return value == 5
        || value == 10
        || value == 25
        || value == 50
        || value == 100
        || value == 150
        || value == 200
}

EnemyTelemetryExpectedSlots(level) {
    return IsShowdownBossLevel(level) ? ["center"] : ["left", "center", "right"]
}

EnemyTelemetryAggregateRegion() {
    return {x: 670, y: 245, w: 360, h: 225, scale: 2}
}

EnemyTelemetryAggregateRetryRegion() {
    return {x: 670, y: 245, w: 360, h: 225, scale: 3}
}

EnemyTelemetrySlotRegions() {
    return Map(
        "left", {x: 655, y: 245, w: 135, h: 225, scale: 2},
        "center", {x: 785, y: 245, w: 135, h: 225, scale: 2},
        "right", {x: 915, y: 245, w: 135, h: 225, scale: 2}
    )
}

LimitEnemyTelemetryRaw(rawText, maximumLength := 500) {
    return SubStr(String(rawText), 1, Max(0, Integer(maximumLength)))
}

NormalizeEnemyStatOcr(rawText) {
    normalized := StrReplace(String(rawText), "`r", "")
    normalized := RegExReplace(normalized, "[ `t]+", " ")
    normalized := RegExReplace(normalized, "`n{3,}", "`n`n")
    return Trim(normalized)
}

EmptyEnemyStat(rawText := "") {
    return Map(
        "raw_text", String(rawText),
        "normalized_text", "",
        "mantissa_text", "",
        "suffix", "",
        "exponent", "",
        "numeric_value", "",
        "recognized", false,
        "parsed", false,
        "body_raw", "",
        "s_repaired", false
    )
}

EnemyKnownStatSuffixes() {
    return Map("", ["", 0], "k", ["K", 3], "m", ["M", 6], "b", ["B", 9], "t", ["T", 12], "qa", ["Qa", 15])
}

ParseCompactStatToken(token) {
    raw := Trim(String(token))
    compact := RegExReplace(raw, "\s+", "")
    if (compact == "")
        return EmptyEnemyStat(raw)

    suffixRaw := ""
    bodyRaw := compact
    suffixMatched := false
    for suffixCandidate in ["Qa", "K", "M", "B", "T"] {
        suffixLength := StrLen(suffixCandidate)
        if (StrLen(compact) > suffixLength
            && StrLower(SubStr(compact, 1 - suffixLength)) == StrLower(suffixCandidate)) {
            suffixRaw := SubStr(compact, 1 - suffixLength)
            bodyRaw := SubStr(compact, 1, StrLen(compact) - suffixLength)
            suffixMatched := true
            break
        }
    }

    if (!suffixMatched) {
        if (RegExMatch(compact, "i)^([0-9OoIl|Ss]+(?:[.,][0-9OoIl|Ss]+)?)([A-Za-z]+)$", &unknownMatch)) {
            bodyRaw := unknownMatch[1]
            suffixRaw := unknownMatch[2]
        } else if (!RegExMatch(compact, "i)^[0-9OoIl|Ss]+(?:[.,][0-9OoIl|Ss]+)?$")) {
            return EmptyEnemyStat(raw)
        }
    }

    normalizedBody := StrReplace(bodyRaw, ",", ".")
    normalizedBody := StrReplace(normalizedBody, "O", "0")
    normalizedBody := StrReplace(normalizedBody, "o", "0")
    normalizedBody := StrReplace(normalizedBody, "I", "1")
    normalizedBody := StrReplace(normalizedBody, "l", "1")
    normalizedBody := StrReplace(normalizedBody, "|", "1")
    sRepaired := RegExMatch(bodyRaw, "i)S") != 0
    normalizedBody := StrReplace(normalizedBody, "S", "5")
    normalizedBody := StrReplace(normalizedBody, "s", "5")
    if (!RegExMatch(normalizedBody, "^[0-9]+(?:\.[0-9]+)?$")) {
        failed := EmptyEnemyStat(raw)
        failed["normalized_text"] := normalizedBody . suffixRaw
        failed["body_raw"] := bodyRaw
        failed["s_repaired"] := sRepaired
        return failed
    }

    suffixKey := StrLower(suffixRaw)
    knownSuffixes := EnemyKnownStatSuffixes()
    recognized := knownSuffixes.Has(suffixKey)
    suffix := recognized ? knownSuffixes[suffixKey][1] : suffixRaw
    exponent := recognized ? knownSuffixes[suffixKey][2] : ""
    normalizedText := normalizedBody . suffix
    numericValue := recognized ? Float(normalizedBody) * (10 ** exponent) : ""

    return Map(
        "raw_text", raw,
        "normalized_text", normalizedText,
        "mantissa_text", normalizedBody,
        "suffix", suffix,
        "exponent", exponent,
        "numeric_value", numericValue,
        "recognized", recognized,
        "parsed", true,
        "body_raw", bodyRaw,
        "s_repaired", sRepaired
    )
}

EmptyEnemyCard(rawText := "", method := "none") {
    raw := LimitEnemyTelemetryRaw(rawText)
    return Map(
        "present", Trim(raw) != "",
        "complete", false,
        "max_hp", EmptyEnemyStat(),
        "atk", EmptyEnemyStat(),
        "raw", raw,
        "method", method,
        "confidence", Trim(raw) == "" ? "none" : "low",
        "error", "missing_max_hp,missing_atk",
        "atk_original_text", "",
        "atk_repaired", false,
        "atk_repair_reason", "",
        "validation_ratio", ""
    )
}

EnemyTelemetryStatTokenPattern() {
    return "(\S+)"
}

EnemyTelemetryHpPairPattern() {
    return "i)(?<!\S)([0-9OoIl|Ss][^\s/\\|]*)\s*[\/\\|]\s*(\S+)"
}

EnemyTelemetryAtkPattern() {
    return "i)\b(?:ATK|A7K|AIK|TK)\b\s*[:\-]?\s*(\S+)"
}

EnemyTelemetryLeadingMaxPattern() {
    return "i)(?:^|\s)(?:[A-Za-z]\s+)?[\/\\|]\s*(\S+)"
}

EnemyTelemetryRatioRange(isBossLevel) {
    return isBossLevel ? Map("min", 36.0, "max", 54.0) : Map("min", 12.0, "max", 18.0)
}

EnemyTelemetryValidationRatio(maxHp, atk) {
    if (!maxHp["recognized"] || !atk["recognized"]
        || maxHp["numeric_value"] == "" || atk["numeric_value"] == ""
        || atk["numeric_value"] <= 0) {
        return ""
    }
    return maxHp["numeric_value"] / atk["numeric_value"]
}

IsEnemyTelemetryRatioValid(ratio, isBossLevel) {
    if (ratio == "")
        return false
    bounds := EnemyTelemetryRatioRange(isBossLevel)
    return ratio >= bounds["min"] && ratio <= bounds["max"]
}

SetEnemyStatMantissa(stat, mantissa) {
    stat["mantissa_text"] := String(mantissa)
    stat["normalized_text"] := String(mantissa) . stat["suffix"]
    stat["numeric_value"] := Float(mantissa) * (10 ** stat["exponent"])
}

TryRepairEnemyAtk(maxHp, atk, isBossLevel) {
    result := Map("repaired", false, "reason", "", "ambiguous", false, "ratio", EnemyTelemetryValidationRatio(maxHp, atk))
    if (!maxHp["recognized"] || !atk["recognized"] || !atk["parsed"])
        return result
    if (maxHp["suffix"] != atk["suffix"])
        return result
    if (IsEnemyTelemetryRatioValid(result["ratio"], isBossLevel))
        return result

    digits := atk["mantissa_text"]
    if (!RegExMatch(digits, "^[0-9]{2,3}$") || RegExMatch(atk["body_raw"], "[.,]"))
        return result

    candidates := []
    if (StrLen(digits) == 2) {
        candidates.Push(SubStr(digits, 1, 1) . "." . SubStr(digits, 2))
    } else {
        candidates.Push(SubStr(digits, 1, 1) . "." . SubStr(digits, 2))
        candidates.Push(SubStr(digits, 1, 2) . "." . SubStr(digits, 3))
    }

    validCandidates := []
    for candidate in candidates {
        candidateValue := Float(candidate) * (10 ** atk["exponent"])
        if (candidateValue <= 0)
            continue
        candidateRatio := maxHp["numeric_value"] / candidateValue
        if (IsEnemyTelemetryRatioValid(candidateRatio, isBossLevel))
            validCandidates.Push(Map("mantissa", candidate, "ratio", candidateRatio))
    }
    if (validCandidates.Length != 1) {
        result["ambiguous"] := validCandidates.Length > 1
        return result
    }

    selected := validCandidates[1]
    SetEnemyStatMantissa(atk, selected["mantissa"])
    result["repaired"] := true
    result["reason"] := atk["s_repaired"] ? "ocr_s_to_5+missing_decimal" : "missing_decimal"
    result["ratio"] := selected["ratio"]
    return result
}

ParseEnemyCardBlock(rawText, isBossLevel := false) {
    raw := String(rawText)
    card := EmptyEnemyCard(raw)
    leadingSeparator := false
    maxToken := ""
    remainder := ""
    if (RegExMatch(raw, EnemyTelemetryHpPairPattern(), &hpMatch)) {
        maxToken := hpMatch[2]
        remainder := SubStr(raw, hpMatch.Pos(0) + hpMatch.Len(0))
    } else if (RegExMatch(raw, EnemyTelemetryLeadingMaxPattern(), &leadingMatch)) {
        leadingSeparator := true
        maxToken := leadingMatch[1]
        remainder := SubStr(raw, leadingMatch.Pos(0) + leadingMatch.Len(0))
    } else {
        card["error"] := "missing_max_hp_pair"
        return card
    }

    maxHp := ParseCompactStatToken(maxToken)
    atk := EmptyEnemyStat()
    atkOriginalText := ""
    if (RegExMatch(remainder, EnemyTelemetryAtkPattern(), &atkMatch)) {
        atkOriginalText := atkMatch[1]
        atk := ParseCompactStatToken(atkMatch[1])
    }

    errors := []
    if (!maxHp["parsed"])
        errors.Push("missing_max_hp")
    if (!atk["parsed"])
        errors.Push("missing_atk")
    if (maxHp["parsed"] && !maxHp["recognized"])
        errors.Push("unknown_max_hp_suffix")
    if (atk["parsed"] && !atk["recognized"])
        errors.Push("unknown_atk_suffix")

    repair := Map("repaired", false, "reason", "", "ambiguous", false, "ratio", "")
    if (maxHp["parsed"] && atk["parsed"] && maxHp["recognized"] && atk["recognized"])
        repair := TryRepairEnemyAtk(maxHp, atk, isBossLevel)
    ratio := repair["ratio"] != "" ? repair["ratio"] : EnemyTelemetryValidationRatio(maxHp, atk)
    plausible := IsEnemyTelemetryRatioValid(ratio, isBossLevel)
    if (maxHp["parsed"] && atk["parsed"] && maxHp["recognized"] && atk["recognized"] && !plausible) {
        if (ratio != "" && ratio <= 1)
            errors.Push("atk_not_below_max_hp")
        else if (repair["ambiguous"])
            errors.Push("ambiguous_atk_repair")
        else
            errors.Push("implausible_stat_ratio")
    }

    sRepair := atk["parsed"] && atk["s_repaired"]
    repaired := repair["repaired"] || sRepair
    repairReason := repair["reason"]
    if (repairReason == "" && sRepair)
        repairReason := "ocr_s_to_5"
    structurallyValid := maxHp["parsed"] && atk["parsed"] && maxHp["recognized"] && atk["recognized"] && plausible
    confidence := "low"
    if (structurallyValid)
        confidence := (leadingSeparator || repaired || maxHp["s_repaired"]) ? "medium" : "high"

    card["present"] := true
    card["max_hp"] := maxHp
    card["atk"] := atk
    card["complete"] := confidence == "high" || confidence == "medium"
    card["confidence"] := confidence
    card["error"] := JoinEnemyTelemetryValues(errors)
    card["atk_original_text"] := atkOriginalText
    card["atk_repaired"] := repaired
    card["atk_repair_reason"] := repairReason
    card["validation_ratio"] := ratio
    return card
}

ParseEnemyAggregate(rawText, expectedSlots := 3, isBossLevel := unset) {
    raw := String(rawText)
    normalized := NormalizeEnemyStatOcr(raw)
    bossLayout := IsSet(isBossLevel) ? isBossLevel : Integer(expectedSlots) == 1
    pairPattern := EnemyTelemetryHpPairPattern()
    pairs := []
    searchAt := 1
    while (RegExMatch(normalized, pairPattern, &pairMatch, searchAt)) {
        pairs.Push(Map("pos", pairMatch.Pos(0), "len", pairMatch.Len(0)))
        searchAt := pairMatch.Pos(0) + Max(1, pairMatch.Len(0))
    }

    blocks := []
    completeBlocks := []
    for index, pair in pairs {
        blockEnd := index < pairs.Length ? pairs[index + 1]["pos"] - 1 : StrLen(normalized)
        blockRaw := SubStr(normalized, pair["pos"], blockEnd - pair["pos"] + 1)
        card := ParseEnemyCardBlock(blockRaw, bossLayout)
        blocks.Push(card)
        if (card["complete"])
            completeBlocks.Push(card)
    }

    return Map(
        "raw", LimitEnemyTelemetryRaw(raw),
        "normalized", LimitEnemyTelemetryRaw(normalized),
        "blocks", blocks,
        "complete_blocks", completeBlocks,
        "block_count", blocks.Length,
        "complete_count", completeBlocks.Length,
        "expected_slot_count", Integer(expectedSlots)
    )
}

ScoreEnemyAggregate(aggregate) {
    malformedCount := 0
    plausibilityCount := 0
    for card in aggregate["blocks"] {
        if (card["complete"])
            plausibilityCount++
        else
            malformedCount++
    }
    malformedCount += Abs(aggregate["expected_slot_count"] - aggregate["block_count"])
    return Map(
        "complete_count", aggregate["complete_count"],
        "malformed_count", malformedCount,
        "plausibility_count", plausibilityCount
    )
}

ShouldRetryEnemyAggregate(aggregate) {
    return aggregate["block_count"] != aggregate["expected_slot_count"]
        || aggregate["complete_count"] != aggregate["expected_slot_count"]
}

IsSecondEnemyAggregateBetter(firstAggregate, secondAggregate) {
    first := ScoreEnemyAggregate(firstAggregate)
    second := ScoreEnemyAggregate(secondAggregate)
    if (second["complete_count"] != first["complete_count"])
        return second["complete_count"] > first["complete_count"]
    if (second["malformed_count"] != first["malformed_count"])
        return second["malformed_count"] < first["malformed_count"]
    if (second["plausibility_count"] != first["plausibility_count"])
        return second["plausibility_count"] > first["plausibility_count"]
    return false
}

MapEnemyAggregateToSlots(aggregate, isBossLevel) {
    expectedNames := isBossLevel ? ["center"] : ["left", "center", "right"]
    slots := Map(
        "left", EmptyEnemyCard(),
        "center", EmptyEnemyCard(),
        "right", EmptyEnemyCard()
    )
    directMapping := aggregate["block_count"] == expectedNames.Length
    if (directMapping) {
        for index, slotName in expectedNames {
            card := aggregate["blocks"][index]
            card["method"] := "aggregate"
            slots[slotName] := card
        }
    }
    return Map("direct_mapping", directMapping, "slots", slots)
}

BuildEnemySlotFallbackPlan(level, aggregate) {
    expectedNames := EnemyTelemetryExpectedSlots(level)
    mapped := MapEnemyAggregateToSlots(aggregate, IsShowdownBossLevel(level))
    plan := []
    if (!mapped["direct_mapping"]) {
        for slotName in expectedNames
            plan.Push(slotName)
        return Map("slots", mapped["slots"], "fallback_slots", plan, "direct_mapping", false)
    }
    for slotName in expectedNames {
        if (!mapped["slots"][slotName]["complete"])
            plan.Push(slotName)
    }
    return Map("slots", mapped["slots"], "fallback_slots", plan, "direct_mapping", true)
}

EnemyTelemetryCanCapture() {
    global IsFarming
    return IsFarming
}

ReadEnemyTelemetryOcr(targetWindow, region, regionName, ocrCallback := "") {
    if (IsObject(ocrCallback)) {
        return String(ocrCallback.Call(regionName, region))
    }
    return String(GameOCR.FromWindow(targetWindow, region).Text)
}

EmitEnemyTelemetryEvent(eventName, fields, loggerCallback := "") {
    try {
        if (IsObject(loggerCallback)) {
            loggerCallback.Call(eventName, fields)
        } else {
            RunLogger.Event(eventName, fields)
        }
        return true
    } catch {
        return false
    }
}

AppendEnemyTelemetryError(&errors, value) {
    text := Trim(String(value))
    if (text != "")
        errors.Push(text)
}

JoinEnemyTelemetryValues(values, separator := ",") {
    result := ""
    for value in values
        result .= (result == "" ? "" : separator) . String(value)
    return result
}

AddEnemySlotSnapshotFields(fields, slotName, card) {
    maxHp := card["max_hp"]
    atk := card["atk"]
    fields[slotName . "_present"] := card["present"]
    fields[slotName . "_complete"] := card["complete"]
    fields[slotName . "_max_hp_text"] := maxHp["normalized_text"]
    fields[slotName . "_max_hp_mantissa"] := maxHp["mantissa_text"]
    fields[slotName . "_max_hp_suffix"] := maxHp["suffix"]
    fields[slotName . "_atk_text"] := atk["normalized_text"]
    fields[slotName . "_atk_mantissa"] := atk["mantissa_text"]
    fields[slotName . "_atk_suffix"] := atk["suffix"]
    fields[slotName . "_atk_original_text"] := card["atk_original_text"]
    fields[slotName . "_atk_repaired"] := card["atk_repaired"]
    fields[slotName . "_atk_repair_reason"] := card["atk_repair_reason"]
    fields[slotName . "_validation_ratio"] := card["validation_ratio"]
    fields[slotName . "_raw"] := LimitEnemyTelemetryRaw(card["raw"])
    fields[slotName . "_method"] := card["method"]
    fields[slotName . "_confidence"] := card["confidence"]
}

BuildEnemyTelemetryContinuationPlan(action) {
    switch String(action) {
        case "completed":
            return ["capture", "begin_next_battle"]
        case "target_completed":
            return ["capture", "arm_fresh_terminal_claim", "claiming"]
        default:
            return []
    }
}

ResumeEnemyTelemetryLevel(candidateLevel, status) {
    state := String(status)
    if ((state == "victory" || state == "checkpoint") && Integer(candidateLevel) > 1)
        return Integer(candidateLevel) - 1
    return 0
}

CanonicalEnemyTelemetryResultType(completedLevel) {
    return IsShowdownBossLevel(completedLevel) ? "checkpoint" : "victory"
}

CaptureEnemyWaveSnapshotCore(completedLevel, source, resultType, targetWindow := "ahk_exe RobloxPlayerBeta.exe", ocrCallback := "", loggerCallback := "", sleepCallback := "") {
    level := Integer(completedLevel)
    if (!EnemyTelemetryCanCapture())
        return Map("captured", false, "duplicate", false, "reason", "stopped")

    if (!MarkEnemyTelemetryCaptured(level)) {
        fields := Map("completed_level", level, "telemetry_generation", EnemyTelemetryGeneration())
        EmitEnemyTelemetryEvent("enemy_wave_snapshot_duplicate_skipped", fields, loggerCallback)
        return Map("captured", false, "duplicate", true, "reason", "duplicate")
    }

    startedAt := A_TickCount
    isBoss := IsShowdownBossLevel(level)
    expectedNames := EnemyTelemetryExpectedSlots(level)
    errors := []
    aggregateRaw := ""
    aggregateAttemptCount := 1
    aggregateSelectedAttempt := 1

    if (EnemyTelemetryCanCapture()) {
        try {
            aggregateRaw := ReadEnemyTelemetryOcr(targetWindow, EnemyTelemetryAggregateRegion(), "aggregate", ocrCallback)
        } catch Error as err {
            AppendEnemyTelemetryError(&errors, "aggregate_ocr:" . err.Message)
        }
    } else {
        AppendEnemyTelemetryError(&errors, "stopped_before_aggregate")
    }

    aggregate := ParseEnemyAggregate(aggregateRaw, expectedNames.Length, isBoss)
    if (ShouldRetryEnemyAggregate(aggregate) && EnemyTelemetryCanCapture()) {
        aggregateAttemptCount := 2
        retryRaw := ""
        try {
            if (IsObject(sleepCallback))
                sleepCallback.Call(50)
            else
                Sleep(50)
            if (EnemyTelemetryCanCapture())
                retryRaw := ReadEnemyTelemetryOcr(targetWindow, EnemyTelemetryAggregateRetryRegion(), "aggregate_retry", ocrCallback)
        } catch Error as err {
            AppendEnemyTelemetryError(&errors, "aggregate_retry_ocr:" . err.Message)
        }
        retryAggregate := ParseEnemyAggregate(retryRaw, expectedNames.Length, isBoss)
        if (IsSecondEnemyAggregateBetter(aggregate, retryAggregate)) {
            aggregate := retryAggregate
            aggregateRaw := retryRaw
            aggregateSelectedAttempt := 2
        }
    }

    plan := BuildEnemySlotFallbackPlan(level, aggregate)
    slots := plan["slots"]
    fallbackUsed := false
    slotRegions := EnemyTelemetrySlotRegions()
    for slotName in plan["fallback_slots"] {
        if (!EnemyTelemetryCanCapture()) {
            AppendEnemyTelemetryError(&errors, "stopped_before_" . slotName)
            break
        }
        fallbackUsed := true
        slotRaw := ""
        try {
            slotRaw := ReadEnemyTelemetryOcr(targetWindow, slotRegions[slotName], slotName, ocrCallback)
            card := ParseEnemyCardBlock(slotRaw, isBoss)
            card["method"] := "slot_fallback"
            slots[slotName] := card
            if (!card["complete"])
                AppendEnemyTelemetryError(&errors, slotName . ":" . card["error"])
        } catch Error as err {
            failedCard := EmptyEnemyCard(slotRaw, "slot_fallback")
            failedCard["error"] := "ocr_exception"
            slots[slotName] := failedCard
            AppendEnemyTelemetryError(&errors, slotName . "_ocr:" . err.Message)
        }
    }

    parsedSlotCount := 0
    missingSlots := []
    incompleteFields := []
    for slotName in expectedNames {
        card := slots[slotName]
        if (card["complete"])
            parsedSlotCount++
        else
            missingSlots.Push(slotName)
        if (card["max_hp"]["normalized_text"] == "")
            incompleteFields.Push(slotName . "_max_hp")
        if (card["atk"]["normalized_text"] == "")
            incompleteFields.Push(slotName . "_atk")
    }
    complete := parsedSlotCount == expectedNames.Length

    captureMethod := "failed"
    if (fallbackUsed) {
        captureMethod := Trim(aggregateRaw) == "" ? "slot_fallback" : "aggregate_plus_slot_fallback"
    } else if (complete) {
        captureMethod := aggregateSelectedAttempt == 2 ? "aggregate_retry" : "aggregate"
    }
    if (!complete && errors.Length == 0)
        AppendEnemyTelemetryError(&errors, "incomplete_slots")

    fields := Map(
        "schema_version", 2,
        "completed_level", level,
        "source", String(source),
        "result_type", CanonicalEnemyTelemetryResultType(level),
        "observed_result_type", String(resultType),
        "result_type_mismatch", CanonicalEnemyTelemetryResultType(level) != String(resultType),
        "is_boss_level", isBoss,
        "expected_slot_count", expectedNames.Length,
        "parsed_slot_count", parsedSlotCount,
        "complete", complete,
        "capture_method", captureMethod,
        "capture_ms", A_TickCount - startedAt,
        "aggregate_raw", LimitEnemyTelemetryRaw(aggregateRaw),
        "aggregate_normalized", LimitEnemyTelemetryRaw(aggregate["normalized"]),
        "aggregate_attempt_count", aggregateAttemptCount,
        "aggregate_selected_attempt", aggregateSelectedAttempt,
        "parser_error", JoinEnemyTelemetryValues(errors, ";"),
        "missing_slots", JoinEnemyTelemetryValues(missingSlots),
        "incomplete_fields", JoinEnemyTelemetryValues(incompleteFields),
        "duplicate_prevented", false,
        "telemetry_generation", EnemyTelemetryGeneration()
    )
    for slotName in ["left", "center", "right"]
        AddEnemySlotSnapshotFields(fields, slotName, slots[slotName])

    EmitEnemyTelemetryEvent("enemy_wave_snapshot", fields, loggerCallback)
    return Map("captured", true, "duplicate", false, "reason", "", "fields", fields)
}

CaptureEnemyWaveSnapshot(completedLevel, source, resultType, targetWindow := "ahk_exe RobloxPlayerBeta.exe", ocrCallback := "", loggerCallback := "", sleepCallback := "") {
    try {
        return CaptureEnemyWaveSnapshotCore(completedLevel, source, resultType, targetWindow, ocrCallback, loggerCallback, sleepCallback)
    } catch Error as err {
        level := Integer(completedLevel)
        if (!WasEnemyTelemetryCaptured(level))
            MarkEnemyTelemetryCaptured(level)
        isBoss := IsShowdownBossLevel(level)
        expectedNames := EnemyTelemetryExpectedSlots(level)
        fields := Map(
            "schema_version", 2,
            "completed_level", level,
            "source", String(source),
            "result_type", CanonicalEnemyTelemetryResultType(level),
            "observed_result_type", String(resultType),
            "result_type_mismatch", CanonicalEnemyTelemetryResultType(level) != String(resultType),
            "is_boss_level", isBoss,
            "expected_slot_count", expectedNames.Length,
            "parsed_slot_count", 0,
            "complete", false,
            "capture_method", "failed",
            "capture_ms", 0,
            "aggregate_raw", "",
            "aggregate_normalized", "",
            "aggregate_attempt_count", 0,
            "aggregate_selected_attempt", 0,
            "parser_error", "unexpected:" . err.Message,
            "missing_slots", JoinEnemyTelemetryValues(expectedNames),
            "incomplete_fields", "",
            "duplicate_prevented", false,
            "telemetry_generation", EnemyTelemetryGeneration()
        )
        for slotName in ["left", "center", "right"]
            AddEnemySlotSnapshotFields(fields, slotName, EmptyEnemyCard())
        EmitEnemyTelemetryEvent("enemy_wave_snapshot", fields, loggerCallback)
        return Map("captured", true, "duplicate", false, "reason", "unexpected_error", "fields", fields)
    }
}
