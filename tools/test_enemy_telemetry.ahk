#Requires AutoHotkey v2.0
#Warn All, Off
global IsFarming := true
#Include ..\core\enemy_telemetry.ahk

RunEnemyTelemetryTests()
ExitApp(0)

class EnemyTelemetryTestContext {
    static Failures := []
    static Assertions := 0
    static Events := []
    static OcrCalls := 0
}

AssertEnemyEqual(actual, expected, label) {
    EnemyTelemetryTestContext.Assertions++
    if (actual != expected)
        EnemyTelemetryTestContext.Failures.Push(label . ": expected " . expected . ", got " . actual)
}

AssertEnemyTrue(value, label) {
    EnemyTelemetryTestContext.Assertions++
    if (!value)
        EnemyTelemetryTestContext.Failures.Push(label . ": expected true")
}

CaptureEnemyTestEvent(eventName, fields) {
    EnemyTelemetryTestContext.Events.Push(Map("event", eventName, "fields", fields))
}

ThrowEnemyOcr(regionName, region) {
    EnemyTelemetryTestContext.OcrCalls++
    throw Error("synthetic OCR failure " . regionName)
}

CompleteBossOcr(regionName, region) {
    EnemyTelemetryTestContext.OcrCalls++
    if (regionName == "aggregate")
        return "Battle 999`n0 / 558.0B ATK 12.4B"
    return ""
}

RetryImprovesEnemyOcr(regionName, region) {
    EnemyTelemetryTestContext.OcrCalls++
    if (regionName == "aggregate")
        return "0 / 150B ATK 6.XB`n0 / 300B ATK 20B`n0 / 450B ATK 30B"
    if (regionName == "aggregate_retry")
        return "0 / 150B ATK 10B`n0 / 300B ATK 20B`n0 / 450B ATK 30B"
    return ""
}

CleanEnemyOcr(regionName, region) {
    EnemyTelemetryTestContext.OcrCalls++
    if (regionName == "aggregate")
        return "0 / 150B ATK 10B`n0 / 300B ATK 20B`n0 / 450B ATK 30B"
    return ""
}

EmptyEnemyOcr(regionName, region) {
    EnemyTelemetryTestContext.OcrCalls++
    return ""
}

NoWait(*) {
    return true
}

RunEnemyTelemetryTests() {
    global IsFarming
    EnemyTelemetryTestContext.Failures := []
    EnemyTelemetryTestContext.Assertions := 0
    EnemyTelemetryTestContext.Events := []
    EnemyTelemetryTestContext.OcrCalls := 0

    card := ParseEnemyCardBlock("0 / 558.0B ATK 37.2B")
    AssertEnemyEqual(card["max_hp"]["normalized_text"], "558.0B", "1 denominator is Max HP")
    AssertEnemyEqual(card["atk"]["normalized_text"], "37.2B", "1 ATK parsed")

    card := ParseEnemyCardBlock("123B / 558B ATK 37B")
    AssertEnemyEqual(card["max_hp"]["normalized_text"], "558B", "2 current HP is not Max HP")
    AssertEnemyTrue(card["max_hp"]["normalized_text"] != "123B", "2 numerator rejected as Max HP")

    card := ParseEnemyCardBlock("0/1.85T ATK 123.4B")
    AssertEnemyEqual(card["max_hp"]["normalized_text"], "1.85T", "3 compact T Max HP")
    AssertEnemyEqual(card["atk"]["normalized_text"], "123.4B", "3 compact B ATK")
    AssertEnemyTrue(ParseEnemyCardBlock("0 | 30B ATK 2B")["complete"], "3 vertical HP separator")
    AssertEnemyTrue(ParseEnemyCardBlock("0 \ 30B ATK 2B")["complete"], "3 backslash HP separator")

    card := ParseEnemyCardBlock("0 / 558,5B ATK 37,2B")
    AssertEnemyEqual(card["max_hp"]["normalized_text"], "558.5B", "4 decimal comma Max HP")
    AssertEnemyEqual(card["atk"]["normalized_text"], "37.2B", "4 decimal comma ATK")

    card := ParseEnemyCardBlock("O / 5O8B ATK 3O.2B")
    AssertEnemyEqual(card["max_hp"]["normalized_text"], "508B", "5 O normalized inside token")
    AssertEnemyEqual(card["atk"]["normalized_text"], "30.2B", "5 O normalized in ATK token")

    card := ParseEnemyCardBlock("| / Il5B ATK l2.1B")
    AssertEnemyEqual(card["max_hp"]["normalized_text"], "115B", "6 I/l normalized inside token")
    AssertEnemyEqual(card["atk"]["normalized_text"], "12.1B", "6 l normalized in ATK")

    card := ParseEnemyCardBlock("558B ATK 37B")
    AssertEnemyTrue(!card["complete"], "7 one HP token is incomplete")
    AssertEnemyEqual(card["max_hp"]["normalized_text"], "", "7 one HP token is not Max HP")

    card := ParseEnemyCardBlock("0 / 558B")
    AssertEnemyTrue(!card["complete"], "8 missing ATK is incomplete")
    AssertEnemyEqual(card["atk"]["normalized_text"], "", "8 missing ATK stays empty")

    card := ParseEnemyCardBlock("ATK 37B")
    AssertEnemyTrue(!card["complete"], "9 missing Max HP is incomplete")

    aggregateText := "0 / 150B ATK 10B`n0 / 300B ATK 20B`n0 / 450B ATK 30B"
    aggregate := ParseEnemyAggregate(aggregateText, 3)
    AssertEnemyEqual(aggregate["block_count"], 3, "10 three aggregate blocks")
    AssertEnemyEqual(aggregate["blocks"][1]["max_hp"]["normalized_text"], "150B", "10 first aggregate block")
    AssertEnemyEqual(aggregate["blocks"][3]["atk"]["normalized_text"], "30B", "10 third aggregate block")

    mapped := MapEnemyAggregateToSlots(aggregate, false)
    AssertEnemyTrue(mapped["direct_mapping"], "11 exactly three blocks map directly")
    AssertEnemyEqual(mapped["slots"]["left"]["max_hp"]["normalized_text"], "150B", "11 left mapping")
    AssertEnemyEqual(mapped["slots"]["center"]["max_hp"]["normalized_text"], "300B", "11 center mapping")
    AssertEnemyEqual(mapped["slots"]["right"]["max_hp"]["normalized_text"], "450B", "11 right mapping")

    twoBlocks := ParseEnemyAggregate("0 / 150B ATK 10B`n0 / 450B ATK 30B", 3)
    twoMapped := MapEnemyAggregateToSlots(twoBlocks, false)
    AssertEnemyTrue(!twoMapped["direct_mapping"], "12 two blocks are not assigned to slots")
    AssertEnemyEqual(BuildEnemySlotFallbackPlan(6, twoBlocks)["fallback_slots"].Length, 3, "12 ambiguous two blocks fall back all slots")

    bossAggregate := ParseEnemyAggregate("0 / 1.85T ATK 41.1B", 1)
    bossMapped := MapEnemyAggregateToSlots(bossAggregate, true)
    AssertEnemyTrue(bossMapped["direct_mapping"], "13 one boss block maps directly")
    AssertEnemyEqual(bossMapped["slots"]["center"]["max_hp"]["normalized_text"], "1.85T", "13 boss maps center")

    for level in [5, 10, 25, 50, 100, 150, 200]
        AssertEnemyTrue(IsShowdownBossLevel(level), "14 boss level " . level)
    for level in [1, 4, 6, 99, 101, 199]
        AssertEnemyTrue(!IsShowdownBossLevel(level), "15 normal level " . level)

    card := ParseEnemyCardBlock("Dragon 77 power 22 shiny")
    AssertEnemyTrue(!card["present"] || !card["complete"], "16 random card numbers do not form a card")

    unknown := ParseCompactStatToken("42.7Xx")
    AssertEnemyEqual(unknown["normalized_text"], "42.7Xx", "17 unknown suffix text preserved")
    AssertEnemyTrue(!unknown["recognized"], "17 unknown suffix numeric conversion rejected")
    AssertEnemyTrue(unknown["parsed"], "17 unknown suffix remains parsed text")

    liveCard := ParseEnemyCardBlock("0 / 98.25B ATK 6.SSB")
    AssertEnemyTrue(liveCard["atk"]["normalized_text"] != "6", "live 1 damaged ATK is not parsed as prefix 6")
    AssertEnemyEqual(liveCard["atk"]["normalized_text"], "6.55B", "live 1 full 6.SSB token normalized")
    liveCard := ParseEnemyCardBlock("0 / 112.65B ATK 7.SIB")
    AssertEnemyTrue(liveCard["atk"]["normalized_text"] != "7", "live 2 damaged ATK is not parsed as prefix 7")
    AssertEnemyEqual(liveCard["atk"]["normalized_text"], "7.51B", "live 2 full 7.SIB token normalized")
    liveCard := ParseEnemyCardBlock("0 / 68.85B ATK 4.S9B")
    AssertEnemyTrue(liveCard["atk"]["normalized_text"] != "4", "live 3 damaged ATK is not parsed as prefix 4")
    AssertEnemyEqual(liveCard["atk"]["normalized_text"], "4.59B", "live 3 full 4.S9B token normalized")

    AssertEnemyEqual(ParseCompactStatToken("S.OSB")["normalized_text"], "5.05B", "live 4 S.OSB normalization")
    AssertEnemyEqual(ParseCompactStatToken("4.S9B")["normalized_text"], "4.59B", "live 5 4.S9B normalization")
    AssertEnemyEqual(ParseCompactStatToken("6.SSB")["normalized_text"], "6.55B", "live 6 6.SSB normalization")
    AssertEnemyEqual(ParseCompactStatToken("7.SIB")["normalized_text"], "7.51B", "live 7 7.SIB normalization")
    AssertEnemyEqual(NormalizeEnemyStatOcr("SWORD BOSS"), "SWORD BOSS", "live 8 ordinary text S is unchanged")
    unknownS := ParseCompactStatToken("42XS")
    AssertEnemyEqual(unknownS["suffix"], "XS", "live 8 S inside suffix is not changed")

    repaired := ParseEnemyCardBlock("0 / 50.91B ATK 339B")
    AssertEnemyEqual(repaired["atk"]["normalized_text"], "3.39B", "live 9 339B contextual repair")
    AssertEnemyEqual(repaired["confidence"], "medium", "live 9 repaired confidence medium")
    AssertEnemyTrue(repaired["atk_repaired"], "live 9 repair metadata")
    repaired := ParseEnemyCardBlock("0 / 95.65B ATK 637B")
    AssertEnemyEqual(repaired["atk"]["normalized_text"], "6.37B", "live 10 637B contextual repair")
    repaired := ParseEnemyCardBlock("0 / 50.21B ATK 334B")
    AssertEnemyEqual(repaired["atk"]["normalized_text"], "3.34B", "live 11 334B contextual repair")
    repaired := ParseEnemyCardBlock("0 / 65.75B ATK 438B")
    AssertEnemyEqual(repaired["atk"]["normalized_text"], "4.38B", "live 12 438B contextual repair")

    unrepaired := ParseEnemyCardBlock("0 / 100B ATK 339B")
    AssertEnemyTrue(!unrepaired["complete"], "live 13 no unique plausible repair stays incomplete")
    AssertEnemyEqual(unrepaired["atk"]["normalized_text"], "339B", "live 13 suspicious original preserved")
    realLarge := ParseEnemyCardBlock("0 / 5000B ATK 339B")
    AssertEnemyTrue(realLarge["complete"], "live 14 plausible large ATK remains valid")
    AssertEnemyEqual(realLarge["atk"]["normalized_text"], "339B", "live 14 no blind decimal insertion")
    AssertEnemyTrue(!realLarge["atk_repaired"], "live 14 real large value not marked repaired")

    unknownCard := ParseEnemyCardBlock("0 / 600Xx ATK 40Xx")
    AssertEnemyEqual(unknownCard["confidence"], "low", "live 15 unknown suffix confidence low")
    AssertEnemyTrue(!unknownCard["complete"], "live 15 unknown suffix incomplete")
    repairedS := ParseEnemyCardBlock("0 / 52.54B ATK 3SB")
    AssertEnemyEqual(repairedS["atk"]["normalized_text"], "3.5B", "live 16 3SB contextual repair")
    AssertEnemyEqual(repairedS["confidence"], "medium", "live 16 3SB never high confidence")

    leading := ParseEnemyCardBlock("/ 53.53B TK 3.56B")
    AssertEnemyEqual(leading["max_hp"]["normalized_text"], "53.53B", "live 17 leading separator Max HP")
    AssertEnemyEqual(leading["atk"]["normalized_text"], "3.56B", "live 17 exact TK alias")
    AssertEnemyEqual(leading["confidence"], "medium", "live 17 leading separator medium")
    leading := ParseEnemyCardBlock("b / 79.54B ATK 5.3B")
    AssertEnemyEqual(leading["max_hp"]["normalized_text"], "79.54B", "live 18 damaged numerator ignored")
    AssertEnemyTrue(leading["complete"], "live 18 leading separator block complete")
    AssertEnemyTrue(!ParseEnemyCardBlock("0147.25B ATK 3.15B")["complete"], "live 19 no separator is not Max HP")
    AssertEnemyTrue(!ParseEnemyCardBlock("Doss O 243.74B 1 ATK", true)["complete"], "live 20 boss without separator/value incomplete")

    AssertEnemyEqual(StrLen(LimitEnemyTelemetryRaw("abcdefghij", 4)), 4, "18 raw text bounded")

    ResetEnemyTelemetryRun()
    EnemyTelemetryTestContext.Events := []
    EnemyTelemetryTestContext.OcrCalls := 0
    failureResult := CaptureEnemyWaveSnapshot(6, "live_terminal", "victory", "test", ThrowEnemyOcr, CaptureEnemyTestEvent, NoWait)
    AssertEnemyTrue(failureResult["captured"], "19 OCR exception still records snapshot")
    AssertEnemyTrue(!failureResult["fields"]["complete"], "19 OCR exception snapshot incomplete")
    AssertEnemyEqual(EnemyTelemetryTestContext.Events[1]["event"], "enemy_wave_snapshot", "19 stable snapshot event emitted")

    AssertEnemyEqual(EnemyTelemetryExpectedSlots(6).Length, 3, "20 normal expected slots")
    AssertEnemyEqual(EnemyTelemetryExpectedSlots(5).Length, 1, "21 boss expected slots")

    emptyAggregate := ParseEnemyAggregate("", 3)
    AssertEnemyEqual(BuildEnemySlotFallbackPlan(6, emptyAggregate)["fallback_slots"].Length, 3, "22 empty aggregate plans fallback")
    AssertEnemyEqual(BuildEnemySlotFallbackPlan(6, aggregate)["fallback_slots"].Length, 0, "23 complete aggregate avoids fallback")

    partialAggregate := ParseEnemyAggregate("0 / 150B ATK 10B`n0 / 300B`n0 / 450B ATK 30B", 3)
    partialPlan := BuildEnemySlotFallbackPlan(6, partialAggregate)
    AssertEnemyEqual(partialPlan["fallback_slots"].Length, 1, "24 partial exact aggregate falls back one slot")
    AssertEnemyEqual(partialPlan["fallback_slots"][1], "center", "24 only incomplete center falls back")

    ResetEnemyTelemetryRun()
    EnemyTelemetryTestContext.Events := []
    EnemyTelemetryTestContext.OcrCalls := 0
    directLevel := CaptureEnemyWaveSnapshot(5, "live_terminal", "checkpoint", "test", CompleteBossOcr, CaptureEnemyTestEvent, NoWait)
    AssertEnemyEqual(directLevel["fields"]["completed_level"], 5, "25 completedLevel used directly")
    AssertEnemyTrue(directLevel["fields"]["is_boss_level"], "25 OCR Battle 999 cannot change layout level")

    ResetEnemyTelemetryRun()
    EnemyTelemetryTestContext.Events := []
    EnemyTelemetryTestContext.OcrCalls := 0
    retryResult := CaptureEnemyWaveSnapshot(6, "live_terminal", "victory", "test", RetryImprovesEnemyOcr, CaptureEnemyTestEvent, NoWait)
    AssertEnemyEqual(retryResult["fields"]["aggregate_attempt_count"], 2, "live 21 malformed aggregate retries once")
    AssertEnemyEqual(retryResult["fields"]["aggregate_selected_attempt"], 2, "live 23 better aggregate retry selected")
    AssertEnemyTrue(retryResult["fields"]["complete"], "live 23 selected retry is complete")
    AssertEnemyEqual(EnemyTelemetryTestContext.OcrCalls, 2, "live 21 retry is bounded to one extra aggregate")

    ResetEnemyTelemetryRun()
    EnemyTelemetryTestContext.Events := []
    EnemyTelemetryTestContext.OcrCalls := 0
    cleanResult := CaptureEnemyWaveSnapshot(6, "live_terminal", "victory", "test", CleanEnemyOcr, CaptureEnemyTestEvent, NoWait)
    AssertEnemyEqual(cleanResult["fields"]["aggregate_attempt_count"], 1, "live 22 clean aggregate does not retry")
    AssertEnemyEqual(EnemyTelemetryTestContext.OcrCalls, 1, "live 22 clean aggregate uses one OCR")
    AssertEnemyTrue(!ShouldRetryEnemyAggregate(ParseEnemyAggregate("0 / 150B ATK 10B`n0 / 300B ATK 20B`n0 / 450B ATK 30B", 3)), "live 22 clean score accepted")

    lowAggregate := ParseEnemyAggregate("0 / 150B ATK 6.XB`n0 / 300B ATK 20B`n0 / 450B ATK 30B", 3)
    AssertEnemyTrue(ShouldRetryEnemyAggregate(lowAggregate), "live 24 low confidence aggregate requests retry")
    AssertEnemyEqual(BuildEnemySlotFallbackPlan(6, lowAggregate)["fallback_slots"].Length, 1, "live 24 low confidence slot requests fallback")
    AssertEnemyTrue(ParseEnemyCardBlock("0 / 50.91B ATK 339B")["complete"], "live 25 repaired medium card is complete")
    AssertEnemyTrue(!ParseEnemyCardBlock("0 / 100B ATK 339B")["complete"], "live 26 non-unique repair remains incomplete")

    AssertEnemyEqual(CanonicalEnemyTelemetryResultType(9), "victory", "live 27 normal level canonical victory")
    AssertEnemyEqual(CanonicalEnemyTelemetryResultType(10), "checkpoint", "live 28 boss level canonical checkpoint")
    ResetEnemyTelemetryRun()
    EnemyTelemetryTestContext.Events := []
    EnemyTelemetryTestContext.OcrCalls := 0
    mismatchResult := CaptureEnemyWaveSnapshot(9, "live_terminal", "checkpoint", "test", CleanEnemyOcr, CaptureEnemyTestEvent, NoWait)
    AssertEnemyEqual(mismatchResult["fields"]["result_type"], "victory", "live 27 level 9 canonical result")
    AssertEnemyEqual(mismatchResult["fields"]["observed_result_type"], "checkpoint", "live 27 observed result preserved")
    AssertEnemyTrue(mismatchResult["fields"]["result_type_mismatch"], "live 29 result type mismatch flagged")
    AssertEnemyEqual(mismatchResult["fields"]["schema_version"], 2, "live schema version 2")

    ResetEnemyTelemetryRun()
    AssertEnemyTrue(MarkEnemyTelemetryCaptured(5), "dedup 1 first level allowed")
    AssertEnemyTrue(!MarkEnemyTelemetryCaptured(5), "dedup 2 same run level rejected")
    ResetEnemyTelemetryRun()
    AssertEnemyTrue(MarkEnemyTelemetryCaptured(5), "dedup 3 new run allows same level")

    ResetEnemyTelemetryRun()
    firstTerminal := MarkEnemyTelemetryCaptured(7)
    secondTerminal := MarkEnemyTelemetryCaptured(7)
    AssertEnemyTrue(firstTerminal && !secondTerminal, "dedup 4 double terminal confirmation captures once")

    targetPlan := BuildEnemyTelemetryContinuationPlan("target_completed")
    AssertEnemyEqual(targetPlan[1], "capture", "integration 5 target capture first")
    AssertEnemyEqual(targetPlan[2], "arm_fresh_terminal_claim", "integration 5 claim armed after capture")
    completedPlan := BuildEnemyTelemetryContinuationPlan("completed")
    AssertEnemyEqual(completedPlan[1], "capture", "integration 6 completed capture first")
    AssertEnemyEqual(completedPlan[2], "begin_next_battle", "integration 6 next battle after capture")

    AssertEnemyTrue(!MarkEnemyTelemetryCaptured(7), "dedup 7 claim re-entry cannot duplicate")
    AssertEnemyEqual(ResumeEnemyTelemetryLevel(6, "victory"), 5, "resume 8 Battle 6 victory completes 5")
    AssertEnemyEqual(ResumeEnemyTelemetryLevel(6, "checkpoint"), 5, "resume 8 Battle 6 checkpoint completes 5")
    AssertEnemyTrue(ResumeEnemyTelemetryLevel(6, "victory") != 6, "resume 9 does not capture candidate level")
    AssertEnemyEqual(ResumeEnemyTelemetryLevel(6, "activity"), 0, "resume 10 activity has no snapshot")
    AssertEnemyEqual(BuildEnemyTelemetryContinuationPlan("defeated").Length, 0, "integration 11 defeat has no capture plan")

    logicalLevel := 12
    ResetEnemyTelemetryRun()
    CaptureEnemyWaveSnapshot(12, "live_terminal", "victory", "test", ThrowEnemyOcr, CaptureEnemyTestEvent, NoWait)
    AssertEnemyEqual(logicalLevel, 12, "integration 12 telemetry failure does not change LogicalLevel")
    AssertEnemyEqual(completedPlan[2], "begin_next_battle", "integration 13 telemetry failure does not remove continuation")
    AssertEnemyEqual(targetPlan[2], "arm_fresh_terminal_claim", "integration 14 telemetry failure does not remove Claim")

    IsFarming := false
    ResetEnemyTelemetryRun()
    EnemyTelemetryTestContext.OcrCalls := 0
    stoppedResult := CaptureEnemyWaveSnapshot(8, "live_terminal", "victory", "test", EmptyEnemyOcr, CaptureEnemyTestEvent, NoWait)
    AssertEnemyTrue(!stoppedResult["captured"], "integration 15 stop prevents capture")
    AssertEnemyEqual(EnemyTelemetryTestContext.OcrCalls, 0, "integration 15 stop prevents OCR")
    IsFarming := true

    ResetEnemyTelemetryRun()
    MarkEnemyTelemetryCaptured(5)
    ResetEnemyTelemetryRun()
    AssertEnemyTrue(MarkEnemyTelemetryCaptured(5), "integration 16 new Load Cards generation clears dedup")

    aggregateRegion := EnemyTelemetryAggregateRegion()
    slotRegions := EnemyTelemetrySlotRegions()
    AssertEnemyEqual(aggregateRegion.x, 670, "aggregate region x")
    AssertEnemyEqual(aggregateRegion.w, 360, "aggregate region width")
    AssertEnemyEqual(slotRegions["left"].x, 655, "left fallback region")
    AssertEnemyEqual(slotRegions["center"].x, 785, "center fallback region")
    AssertEnemyEqual(slotRegions["right"].x, 915, "right fallback region")

    if (EnemyTelemetryTestContext.Failures.Length) {
        output := "Enemy telemetry tests failed (" . EnemyTelemetryTestContext.Failures.Length . "):`n"
        for failure in EnemyTelemetryTestContext.Failures
            output .= "- " . failure . "`n"
        FileAppend(output, "*")
        ExitApp(1)
    }
    FileAppend("Enemy telemetry tests passed (" . EnemyTelemetryTestContext.Assertions . " assertions).`n", "*")
}
