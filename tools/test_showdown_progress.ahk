#Requires AutoHotkey v2.0
#Warn All, Off
#Include ..\core\team_presets.ahk
#Include ..\core\showdown_progress.ahk
#Include ..\core\enemy_telemetry.ahk
#Include ..\core\showdown.ahk

class MacroEventManager {
    static Listeners := Map()

    static Listen(eventName, callback) {
        if (!this.Listeners.Has(eventName)) {
            this.Listeners[eventName] := []
        }
        this.Listeners[eventName].Push(callback)
    }

    static Broadcast(eventName, data*) {
        if (!this.Listeners.Has(eventName)) {
            return
        }
        for callback in this.Listeners[eventName] {
            callback(data*)
        }
    }
}

failures := []
assertions := 0

AssertEqual(actual, expected, label) {
    global failures, assertions
    assertions++
    if (actual != expected) {
        failures.Push(label . ": expected " . expected . ", got " . actual)
    }
}

AssertTrue(value, label) {
    global failures, assertions
    assertions++
    if (!value) {
        failures.Push(label . ": expected true")
    }
}

Observation(regionIndex, candidate, method) {
    return Map("region_index", regionIndex, "candidate", candidate, "method", method, "raw", "")
}

ConfirmTerminal(tracker, state, targetLevel := 999) {
    first := tracker.ObserveStatus(state, state, targetLevel)
    second := tracker.ObserveStatus(state, state, targetLevel)
    return [first, second]
}

ItemSettings(useItems, itemLuck := 0, cashProfit := 0, healthBoost := 0, attackBoost := 0) {
    return Map(
        "UseBattleItems", useItems,
        "UseItemLuck", itemLuck,
        "UseCashProfit", cashProfit,
        "UseHealthBoost", healthBoost,
        "UseAttackBoost", attackBoost
    )
}

plan := BuildBattleItemPlan(ItemSettings(0, 1, 1, 1, 1))
itemResult := NewBattleItemSetupResult(plan)
AssertEqual(plan["selected_count"], 0, "performance items off selects nothing")
AssertTrue(!itemResult["cleanup_required"], "performance items off needs no cleanup")
AssertTrue(!itemResult["item_ui_touched"], "performance items off does not touch UI")

plan := BuildBattleItemPlan(ItemSettings(1))
itemResult := NewBattleItemSetupResult(plan)
AssertEqual(plan["selected_count"], 0, "performance zero configured items")
AssertTrue(!itemResult["cleanup_required"], "performance zero items needs no cleanup")

plan := BuildBattleItemPlan(ItemSettings(1, 1))
itemResult := NewBattleItemSetupResult(plan)
AssertEqual(plan["selected_count"], 1, "performance selected item is planned")
AssertTrue(itemResult["cleanup_required"], "performance selected item requires cleanup")
AssertTrue(itemResult["item_ui_touched"], "performance selected item touches UI")

status := ClassifyShowdownBattleStatus("Victory! Boss I blocks the checkpoint")
AssertEqual(status["state"], "victory", "performance Victory has checkpoint priority")
status := ClassifyShowdownBattleStatus("CHECKPOINT! Rewards banked - team revived!")
AssertEqual(status["state"], "checkpoint", "performance final checkpoint remains checkpoint")
status := ClassifyShowdownBattleStatus("Enemy card was defeated!")
AssertEqual(status["state"], "enemy_card_defeated", "performance enemy defeat remains nonterminal")

freshTracker := ShowdownProgress()
freshTracker.ResetForNewRun()
trustedFreshStatus := FreshTargetBattlePreClickStatus()
freshStarted := freshTracker.BeginBattle(trustedFreshStatus["state"], trustedFreshStatus["raw"])
AssertEqual(trustedFreshStatus["state"], "blank", "fresh run uses trusted blank status")
AssertEqual(trustedFreshStatus["raw"], "", "fresh run trusted status has no OCR raw")
AssertTrue(freshStarted["started"], "fresh run trusted blank uses common BeginBattle")
AssertEqual(freshTracker.ActiveBattleLevel, 1, "fresh run starts active Battle 1")
AssertTrue(freshTracker.BattleInProgress, "fresh run marks battle in progress")
AssertTrue(!freshTracker.ResultArmed, "fresh blank waits for real nonterminal evidence")

failedFreshTracker := ShowdownProgress()
failedFreshStart := failedFreshTracker.BeginBattle("blank", "")
AssertTrue(!failedFreshStart["started"], "uninitialized fresh begin is rejected")
AssertTrue(!failedFreshTracker.BattleInProgress, "rejected fresh begin leaves tracker inactive")

tracker := ShowdownProgress()
AssertTrue(!tracker.Initialized, "1 new tracker is not initialized")
AssertEqual(tracker.LogicalLevel, 0, "1 new tracker level is unknown")

tracker.ResetForNewRun()
AssertTrue(tracker.Initialized, "2 reset initializes tracker")
AssertEqual(tracker.LogicalLevel, 1, "2 reset starts Battle 1")

parsed := ParseResumeBattleLevel("Battle 155")
AssertEqual(parsed["candidate"], 155, "3 exact Battle 155")
AssertEqual(parsed["method"], "exact", "3 exact method")

parsed := ParseResumeBattleLevel("Battle t55")
AssertEqual(parsed["candidate"], 155, "4 t55 is 155")
AssertEqual(parsed["method"], "fuzzy", "4 t55 is fuzzy")

parsed := ParseResumeBattleLevel("Battle t75")
AssertEqual(parsed["candidate"], 175, "5 t75 is 175")
AssertEqual(parsed["method"], "fuzzy", "5 t75 is fuzzy")

parsed := ParseResumeBattleLevel("Battle¯t55")
AssertEqual(parsed["candidate"], 155, "5 Battle macron t55 is 155")
AssertEqual(parsed["method"], "fuzzy", "5 Battle macron t55 is fuzzy")

parsed := ParseResumeBattleLevel("Battle¯t75")
AssertEqual(parsed["candidate"], 175, "5 Battle macron t75 is 175")
AssertEqual(parsed["method"], "fuzzy", "5 Battle macron t75 is fuzzy")

parsed := ParseResumeBattleLevel("Battle — 155")
AssertEqual(parsed["candidate"], 155, "5 em dash exact 155")
AssertEqual(parsed["method"], "exact", "5 em dash exact method")

AssertEqual(ParseResumeBattleLevel("Battle TOT")["candidate"], 0, "6 TOT rejected")
AssertEqual(ParseResumeBattleLevel("Battle SS")["candidate"], 0, "7 SS rejected")
AssertEqual(ParseResumeBattleLevel("Battle Boss I")["candidate"], 0, "8 Boss I rejected")
AssertEqual(ParseResumeBattleLevel("BattleA'7")["candidate"], 0, "9 BattleA apostrophe 7 rejected")

for invalidLevel in [755, 745, 391, 364, 272, 707, 775, 380, 468, 738] {
    AssertEqual(ParseResumeBattleLevel("Battle " . invalidLevel)["candidate"], 0, "10 out of range " . invalidLevel)
}

consensus := ResumeLevelConsensus()
consensus.ObserveRound([Observation(1, 155, "exact")])
AssertTrue(!consensus.Resolve()["resolved"], "11 one exact round is insufficient")
consensus.ObserveRound([Observation(2, 155, "exact")])
AssertTrue(!consensus.Resolve()["resolved"], "12 two exact rounds are insufficient")
consensus.ObserveRound([Observation(1, 155, "exact")])
resolved := consensus.Resolve()
AssertTrue(resolved["resolved"], "13 three exact rounds resolve")
AssertEqual(resolved["candidate"], 155, "13 exact consensus candidate")
AssertEqual(resolved["distinct_regions"], 2, "13 exact consensus uses two regions")

consensus := ResumeLevelConsensus()
Loop 4 {
    consensus.ObserveRound([Observation(Mod(A_Index, 2) + 1, 155, "fuzzy")])
}
AssertTrue(!consensus.Resolve()["resolved"], "14 four fuzzy rounds are insufficient")
consensus.ObserveRound([Observation(2, 155, "fuzzy")])
resolved := consensus.Resolve()
AssertTrue(resolved["resolved"], "14 five fuzzy rounds resolve")
AssertEqual(resolved["candidate"], 155, "14 fuzzy consensus candidate")

consensus := ResumeLevelConsensus()
Loop 3 {
    region := Mod(A_Index, 2) + 1
    consensus.ObserveRound([Observation(region, 55, "exact"), Observation(region, 155, "exact")])
}
AssertTrue(!consensus.Resolve()["resolved"], "15 competing exact candidates do not resolve")

consensus := ResumeLevelConsensus()
Loop 5 {
    region := Mod(A_Index, 2) + 1
    observations := [Observation(region, 155, "exact")]
    if (A_Index == 1) {
        observations.Push(Observation(1, 55, "exact"))
    }
    consensus.ObserveRound(observations)
}
resolved := consensus.Resolve()
AssertTrue(resolved["resolved"], "15 weak exact outlier does not block strong exact")
AssertEqual(resolved["candidate"], 155, "15 strong exact survives weak outlier")

consensus := ResumeLevelConsensus()
Loop 5 {
    region := Mod(A_Index, 2) + 1
    observations := [Observation(region, 155, "exact")]
    if (A_Index <= 2) {
        observations.Push(Observation(A_Index, 55, "exact"))
    }
    consensus.ObserveRound(observations)
}
AssertTrue(!consensus.Resolve()["resolved"], "15 significant exact competitor blocks strong exact")

consensus := ResumeLevelConsensus()
Loop 6 {
    region := Mod(A_Index, 2) + 1
    observations := [Observation(region, 155, "fuzzy")]
    if (A_Index == 1) {
        observations.Push(Observation(1, 55, "exact"))
    }
    consensus.ObserveRound(observations)
}
resolved := consensus.Resolve()
AssertTrue(resolved["resolved"], "15 weak exact outlier does not block fuzzy")
AssertEqual(resolved["candidate"], 155, "15 fuzzy survives weak exact outlier")
AssertEqual(resolved["method"], "fuzzy", "15 fuzzy method survives weak exact outlier")

consensus := ResumeLevelConsensus()
Loop 6 {
    region := Mod(A_Index, 2) + 1
    observations := [Observation(region, 155, "fuzzy")]
    if (A_Index <= 2) {
        observations.Push(Observation(A_Index, 55, "exact"))
    }
    consensus.ObserveRound(observations)
}
AssertTrue(!consensus.Resolve()["resolved"], "15 significant exact blocks fuzzy")

consensus := ResumeLevelConsensus()
Loop 5 {
    region := Mod(A_Index, 2) + 1
    observations := [Observation(region, 55, "fuzzy")]
    if (A_Index <= 3) {
        observations.Push(Observation(region, 155, "exact"))
    }
    consensus.ObserveRound(observations)
}
resolved := consensus.Resolve()
AssertTrue(resolved["resolved"], "16 exact wins over fuzzy")
AssertEqual(resolved["candidate"], 155, "16 exact candidate wins")
AssertEqual(resolved["method"], "exact", "16 exact method wins")

tracker := ShowdownProgress()
resume := tracker.InitializeFromExistingRun(156, "victory", "VICTORY", 200)
AssertEqual(resume["last_completed_level"], 155, "17 Victory Battle 156 means completed 155")
AssertEqual(tracker.LogicalLevel, 156, "17 resume logical level is 156")
AssertTrue(!tracker.BattleInProgress, "17 terminal resume has no active battle")

tracker := ShowdownProgress()
tracker.InitializeFromExistingRun(156, "victory", "VICTORY", 155)
AssertEqual(tracker.FinalOutcome, "target_completed", "18 resume target is final")
AssertEqual(tracker.FinalLevel, 155, "18 resume target final level")

tracker := ShowdownProgress()
resume := tracker.InitializeFromExistingRun(156, "activity", "action", 155)
AssertEqual(resume["action"], "target_completed", "18 activity above target completes resume")
AssertEqual(tracker.FinalOutcome, "target_completed", "18 activity above target stores final outcome")
AssertEqual(tracker.FinalLevel, 155, "18 activity above target stores completed 155")
AssertEqual(tracker.FinalResultType, "resume_target_already_reached", "18 activity above target result type")
AssertTrue(!tracker.BattleInProgress, "18 activity above target does not start battle")

tracker := ShowdownProgress()
resume := tracker.InitializeFromExistingRun(201, "blank", "", 200)
AssertEqual(resume["action"], "target_completed", "18 blank Battle 201 completes target 200")
AssertEqual(tracker.FinalLevel, 200, "18 blank Battle 201 stores completed 200")

tracker := ShowdownProgress()
resume := tracker.InitializeFromExistingRun(155, "activity", "action", 155)
AssertEqual(resume["action"], "ready_to_start", "18 Battle equal target still needs completion")
AssertEqual(tracker.FinalOutcome, "", "18 Battle equal target is not final")

tracker := ShowdownProgress()
resume := tracker.InitializeFromExistingRun(156, "enemy_card_defeated", "enemy", 155)
AssertEqual(resume["action"], "battle_in_progress", "18 active enemy defeat is not interrupted above target")
AssertEqual(tracker.FinalOutcome, "", "18 active enemy defeat has no final outcome")
AssertTrue(tracker.BattleInProgress, "18 active enemy defeat keeps battle running")

tracker := ShowdownProgress()
resume := tracker.InitializeFromExistingRun(156, "defeat", "DEFEATED", 155)
AssertEqual(resume["action"], "defeated", "18 defeat remains defeat above target")
AssertEqual(tracker.FinalOutcome, "defeated", "18 defeat final outcome preserved")

tracker := ShowdownProgress()
resume := tracker.InitializeFromExistingRun(6, "checkpoint", "CHECKPOINT", 10)
AssertEqual(resume["last_completed_level"], 5, "19 Checkpoint Battle 6 means completed 5")
AssertEqual(tracker.LogicalLevel, 6, "19 checkpoint resumes Battle 6")

tracker := ShowdownProgress()
tracker.InitializeFromExistingRun(155, "enemy_card_defeated", "ENEMY CARD WAS DEFEATED", 200)
AssertEqual(tracker.ActiveBattleLevel, 155, "20 enemy defeat resumes active Battle 155")
AssertTrue(tracker.BattleInProgress, "20 enemy defeat marks battle in progress")
AssertTrue(tracker.ResultArmed, "20 enemy defeat arms result")
AssertTrue(!tracker.BeginBattle("activity")["started"], "20 no new battle starts while resumed battle runs")

tracker.InitializeFromExistingRun(77, "activity", "", 200)
AssertEqual(tracker.LogicalLevel, 155, "21 later OCR seed cannot change initialized tracker")

tracker := ShowdownProgress()
tracker.ResetForNewRun()
tracker.LogicalLevel := 5
tracker.BeginBattle("activity", "FIGHT")
ConfirmTerminal(tracker, "victory", 5)
AssertEqual(tracker.FinalOutcome, "target_completed", "22 target completion persists")
AssertEqual(tracker.FinalLevel, 5, "22 target final level persists")

tracker := ShowdownProgress()
tracker.ResetForNewRun()
tracker.LogicalLevel := 7
tracker.BeginBattle("activity", "FIGHT")
ConfirmTerminal(tracker, "defeat", 10)
AssertEqual(tracker.FinalOutcome, "defeated", "23 defeat persists")
AssertEqual(tracker.FinalLevel, 7, "23 defeat final level persists")

tracker.ResetForNewRun()
AssertEqual(tracker.FinalOutcome, "", "24 reset clears final outcome")
AssertEqual(tracker.FinalLevel, 0, "24 reset clears final level")

tracker.BeginBattle("activity", "FIGHT")
tracker.CancelBattleStart()
AssertTrue(!tracker.BattleInProgress, "24 cancel rolls back battle in progress")
AssertEqual(tracker.ActiveBattleLevel, 0, "24 cancel clears active level")

tracker := ShowdownProgress()
tracker.ResetForNewRun()
tracker.BeginBattle("activity", "FIGHT")
ConfirmTerminal(tracker, "victory", 10)
AssertTrue(tracker.NextBattleRequiresResultReset, "25 completed battle requires result reset")
tracker.BeginBattle("activity", "NEXT")
AssertTrue(!tracker.ResultArmed, "25 pre-click activity cannot arm next battle")

tracker.ObserveStatus("activity", "action", 10)
AssertTrue(!tracker.ResultArmed, "26 one nonterminal does not arm")
tracker.ObserveStatus("enemy_card_defeated", "enemy", 10)
AssertTrue(!tracker.ResultArmed, "27 two nonterminal observations do not arm")
tracker.ObserveStatus("victory", "old victory", 10)
AssertEqual(tracker.ResultResetEvidenceCount, 0, "29 stale terminal resets evidence")
AssertTrue(!tracker.ResultArmed, "29 stale terminal remains unarmed")

tracker.ObserveStatus("activity", "action", 10)
tracker.ObserveStatus("enemy_card_defeated", "enemy", 10)
AssertTrue(!tracker.ResultArmed, "27 two observations after reset still do not arm")
armed := tracker.ObserveStatus("activity", "action", 10)
AssertTrue(tracker.ResultArmed, "28 third nonterminal arms")
AssertEqual(armed["action"], "armed", "28 arming action reported")

firstVictory := tracker.ObserveStatus("victory", "VICTORY", 10)
AssertEqual(firstVictory["action"], "terminal_pending", "30 first Victory is pending")
secondVictory := tracker.ObserveStatus("victory", "VICTORY", 10)
AssertEqual(secondVictory["action"], "completed", "30 second Victory completes")
AssertEqual(secondVictory["completed_level"], 2, "30 completed exactly once at Battle 2")
oldVictory := tracker.ObserveStatus("victory", "VICTORY", 10)
AssertEqual(oldVictory["action"], "none", "30 old Victory cannot complete twice")
AssertEqual(tracker.LogicalLevel, 3, "30 logical level advanced once")

tracker := ShowdownProgress()
tracker.ResetForNewRun()
tracker.LogicalLevel := 200
tracker.BeginBattle("activity", "BOSS")
result := ConfirmTerminal(tracker, "checkpoint", 200)[2]
AssertEqual(result["completed_level"], 200, "31 Battle 200 completes as 200")
AssertEqual(tracker.LogicalLevel, 200, "31 no OCR Battle 201 required")
AssertEqual(tracker.FinalLevel, 200, "31 final level is 200")

timing := TargetCycleTiming()
timing.Reset(100)
timing.Mark("load_cards_click", 130)
timing.Mark("card_selection_start", 110)
timing.Mark("card_selection_end", 210)
timing.Mark("enter_showdown_start", 210)
timing.Mark("enter_showdown_end", 310)
timing.Mark("item_setup_start", 310)
timing.Mark("item_setup_end", 315)
timing.Mark("progress_reset", 300)
timing.MarkOnce("first_battle_started", 340)
timing.Mark("target_completed", 800)
timing.Mark("cashout_click", 820)
timing.Mark("claim_click", 860)
timing.Mark("load_cards_visible", 940)
timing.SetItemResult(NewBattleItemSetupResult(BuildBattleItemPlan(ItemSettings(0))))
summary := timing.BuildSummary(950)
AssertEqual(summary["run_start_to_load_cards_click_ms"], 30, "performance timing run to card click")
AssertEqual(summary["card_selection_ms"], 100, "performance timing card selection")
AssertEqual(summary["enter_showdown_ms"], 100, "performance timing enter showdown")
AssertEqual(summary["item_setup_ms"], 5, "performance timing item setup")
AssertEqual(summary["progress_reset_to_first_click_ms"], 40, "performance timing reset to first click")
AssertEqual(summary["first_battle_started_at_ms"], 240, "performance timing first click relative")
AssertEqual(summary["battle_phase_ms"], 460, "performance timing battle phase")
AssertEqual(summary["target_completed_to_cashout_ms"], 20, "performance timing target to cashout")
AssertEqual(summary["cashout_to_claim_click_ms"], 40, "performance timing cashout to claim")
AssertEqual(summary["claim_click_to_load_cards_ms"], 80, "performance timing claim to cards")
AssertEqual(summary["total_cycle_ms"], 850, "performance timing total cycle")
AssertEqual(summary["item_selected_count"], 0, "performance timing carries item count")
AssertTrue(!summary["item_cleanup_required"], "performance timing carries cleanup flag")

missingTiming := TargetCycleTiming()
missingTiming.Reset(500)
missingSummary := missingTiming.BuildSummary(700)
AssertEqual(missingSummary["claim_click_to_load_cards_ms"], "", "performance timing preserves missing duration")
AssertEqual(missingSummary["item_selected_count"], "", "performance timing preserves missing item value")

disabledTiming := TargetCycleTiming()
disabledTiming.Reset(100)
disabledTiming.Mark("load_cards_click", 120)
disabledTiming.SetItemResult(NewBattleItemSetupResult(BuildBattleItemPlan(ItemSettings(0))))
disabledTiming.Disable()
AssertTrue(!disabledTiming.Active, "timing Disable deactivates metrics")
AssertTrue(!disabledTiming.Emitted, "timing Disable clears emitted state")
AssertEqual(disabledTiming.Marks.Count, 0, "timing Disable clears marks")
AssertEqual(disabledTiming.ItemResult, "", "timing Disable clears item result")
disabledTiming.Mark("claim_click", 150)
AssertEqual(disabledTiming.Marks.Count, 0, "timing marks after Disable are no-op")
disabledTiming.Reset(200)
AssertTrue(disabledTiming.Active, "timing Reset reactivates clean cycle")
AssertEqual(disabledTiming.Marks.Count, 1, "timing Reset has only cycle start")
AssertEqual(disabledTiming.Marks["cycle_start"], 200, "timing Reset uses new cycle start")
AssertEqual(disabledTiming.ItemResult, "", "timing Reset keeps item result clean")

forcedTiming := TargetCycleTiming()
forcedTiming.Reset(100)
forcedTiming.Mark("cashout_click", 120)
forcedTiming.Mark("forced_claim_attempt", 150)
forcedTiming.Mark("load_cards_visible", 200)
forcedSummary := forcedTiming.BuildSummary(210)
AssertEqual(forcedSummary["cashout_to_claim_click_ms"], "", "forced claim attempt is not confirmed claim timing")
AssertEqual(forcedSummary["claim_click_to_load_cards_ms"], "", "forced attempt does not start claim-to-cards timing")

claimState := ClaimSession()
claimState.ArmFreshTerminal(100)
AssertTrue(claimState.ConsumeFreshCashOut(true, true, false, "CLAIMING"), "claim fresh terminal permits one fast cash out")
AssertTrue(!claimState.ConsumeFreshCashOut(true, true, false, "CLAIMING"), "claim second consume cannot repeat blind cash out")
AssertTrue(!claimState.FreshTerminalPending, "claim consume happens before click action")

claimState.ArmFreshTerminal(200)
AssertTrue(claimState.ConsumeFreshCashOut(true, true, false, "CLAIMING"), "claim simulated pre-click consume succeeds")
AssertTrue(!claimState.ConsumeFreshCashOut(true, true, false, "CLAIMING"), "claim simulated click error falls back on next entry")
claimState.BeginClaim(220)
AssertTrue(!claimState.FreshTerminalPending, "claim timeout does not restore fresh flag")

claimState.ArmFreshTerminal(300)
claimState.ResetAll()
AssertTrue(!claimState.FreshTerminalPending, "claim new run clears fresh flag")

claimState.ArmFreshTerminal(400)
AssertTrue(!claimState.ConsumeFreshCashOut(true, true, true, "CLAIMING"), "claim reconnect blocks fresh cash out")
AssertTrue(!claimState.FreshTerminalPending, "claim reconnect consumes stale fresh flag")
claimState.ArmFreshTerminal(500)
AssertTrue(!claimState.ConsumeFreshCashOut(true, true, false, "PREPARATION"), "claim preparation blocks fresh cash out")
claimState.ArmFreshTerminal(600)
AssertTrue(!claimState.ConsumeFreshCashOut(false, true, false, "CLAIMING"), "claim stop blocks fresh cash out")
ClaimSessionState.ArmFreshTerminal(610)
MacroEventManager.Broadcast("FarmingStopped")
AssertTrue(!ClaimSessionState.FreshTerminalPending, "claim FarmingStopped listener clears fresh flag")

claimState.BeginClaim(1000)
claimState.MarkClaimVisible(1040)
claimState.MarkConfirmedClaimClick(1041)
normalVisibleSummary := claimState.BuildTiming(1100)
AssertEqual(normalVisibleSummary["cashout_click_count"], 0, "claim already visible does not cash out")
AssertEqual(normalVisibleSummary["confirmed_claim_click_count"], 1, "claim visible records one confirmed click")

AssertEqual(ResolveClaimSource("defeat_text_seen"), "defeated", "defeat claim has explicit defeated source")
AssertEqual(ResolveClaimSource("risk_auto"), "risk_cashout", "risk claim has explicit cashout source")
AssertEqual(ResolveClaimSource("target_battle_completed"), "target_completed", "target claim has explicit completion source")
AssertTrue(!ClaimSourceAllowsFreshCashOut("defeated"), "defeat never uses blind fresh Cash Out")
AssertTrue(ClaimSourceAllowsFreshCashOut("target_completed"), "target completion retains fresh Cash Out path")

repeatOffWaiting := ClaimClearWaitDecision(false, false, false)
AssertEqual(repeatOffWaiting["action"], "wait", "Repeat Off waits while Load Cards is absent")
AssertEqual(repeatOffWaiting["next_state"], "CLAIMING", "Repeat Off stays in CLAIMING before verification")
repeatOffVerified := ClaimClearWaitDecision(true, false, false)
AssertEqual(repeatOffVerified["end_reason"], "claimed_repeat_off", "Load Cards verifies Repeat Off completion")
AssertEqual(repeatOffVerified["claim_verified"], 1, "verified Repeat Off carries claim_verified")
AssertEqual(repeatOffVerified["next_state"], "IDLE", "verified Repeat Off transitions to IDLE")
repeatOffTimeout := ClaimClearWaitDecision(false, false, true)
AssertEqual(repeatOffTimeout["end_reason"], "abandoned_claim_clear_timeout", "Repeat Off timeout is abandoned")
AssertEqual(repeatOffTimeout["next_state"], "PREPARATION", "Repeat Off timeout transitions to recovery")
repeatOnVerified := ClaimClearWaitDecision(true, true, false)
AssertEqual(repeatOnVerified["end_reason"], "claimed_repeat_on", "Repeat On verified result is unchanged")
AssertEqual(repeatOnVerified["next_state"], "LOADING_CARDS", "Repeat On continues to Load Cards")

missingDefeatTracker := ShowdownProgress()
missingDefeatTracker.ResetForNewRun()
missingDefeatTracker.BeginBattle("activity", "FIGHT")
firstMissingDefeat := missingDefeatTracker.ObserveStatus("defeat", "DEFEATED", 10)
AssertEqual(firstMissingDefeat["action"], "terminal_pending", "missing UI defeat requires stable confirmation")
AssertEqual(TargetMissingUiDecision(firstMissingDefeat["action"], false, 10), "defeat_pending", "pending defeat suppresses generic recovery")
secondMissingDefeat := missingDefeatTracker.ObserveStatus("defeat", "DEFEATED", 10)
AssertEqual(secondMissingDefeat["action"], "defeated", "second stable defeat is confirmed")
AssertEqual(TargetMissingUiDecision(secondMissingDefeat["action"], false, 10), "claiming", "confirmed defeat routes to CLAIMING")
AssertEqual(TargetMissingUiDecision("none", true, 1), "loading_cards", "missing UI still recognizes Load Cards")
AssertEqual(TargetMissingUiDecision("none", false, 10), "recovery", "generic recovery remains for non-defeat missing UI")

defeatClaimState := ClaimSession()
defeatClaimState.BeginClaim(3000)
defeatClaimState.MarkClaimVisible(3010)
defeatClaimState.MarkConfirmedClaimClick(3011)
defeatClaimSummary := defeatClaimState.BuildTiming(3020)
AssertEqual(defeatClaimSummary["cashout_click_count"], 0, "visible defeat Claim performs no Cash Out")
AssertEqual(defeatClaimSummary["confirmed_claim_click_count"], 1, "visible defeat Claim is clicked exactly once")

claimState.BeginClaim(1200)
claimState.MarkLoadCardsVisible(1210)
loadCardsSummary := claimState.BuildTiming(1220)
AssertEqual(loadCardsSummary["cashout_click_count"], 0, "claim load cards visible does not cash out")
AssertEqual(loadCardsSummary["confirmed_claim_click_count"], 0, "claim load cards visible does not claim")

claimState.BeginClaim(1300)
claimState.MarkForcedAttempt()
forcedClaimSummary := claimState.BuildTiming(1400)
AssertTrue(forcedClaimSummary["used_forced_attempt"], "claim forced attempt is recorded")
AssertEqual(forcedClaimSummary["confirmed_claim_click_count"], 0, "claim forced attempt is not confirmed claim")
AssertEqual(forcedClaimSummary["claim_visible_to_click_ms"], "", "claim missing visible/click timing stays empty")

claimState.BeginClaim(2000)
claimState.MarkFreshTerminalFastPath()
claimState.MarkCashOutClick(2010)
claimState.MarkClaimVisible(2050)
claimState.MarkConfirmedClaimClick(2051)
claimState.MarkLoadCardsVisible(2130)
happyClaimSummary := claimState.BuildTiming(2140)
AssertTrue(happyClaimSummary["fresh_terminal_fast_path"], "claim timing marks fresh terminal fast path")
AssertEqual(happyClaimSummary["claim_start_to_cashout_ms"], 10, "claim timing start to cash out")
AssertEqual(happyClaimSummary["cashout_to_claim_visible_ms"], 40, "claim timing cash out to visible")
AssertEqual(happyClaimSummary["claim_visible_to_click_ms"], 1, "claim timing visible to click")
AssertEqual(happyClaimSummary["claim_click_to_load_cards_ms"], 79, "claim timing click to load cards")
AssertEqual(happyClaimSummary["total_claim_ms"], 140, "claim timing total")
AssertEqual(happyClaimSummary["cashout_click_count"], 1, "claim timing cash out count")
AssertEqual(happyClaimSummary["confirmed_claim_click_count"], 1, "claim timing confirmed click count")

showdownSource := FileRead(A_ScriptDir . "\..\core\showdown.ahk")
fastPathStart := InStr(showdownSource, "if (freshFastCashOutPending)")
fastPathEnd := InStr(showdownSource, "if (!IsAutoStop", , fastPathStart)
fastPathSource := fastPathStart && fastPathEnd ? SubStr(showdownSource, fastPathStart, fastPathEnd - fastPathStart) : ""
AssertTrue(fastPathSource != "", "claim fresh fast path source is present")
AssertTrue(!InStr(fastPathSource, "Sleep(300)") && !InStr(fastPathSource, "Sleep(500)") && !InStr(fastPathSource, "Sleep(900)"), "claim fresh fast path has no long fixed sleep")
claimWaitStart := InStr(showdownSource, "waitStart := A_TickCount")
claimWaitEnd := InStr(showdownSource, "if (claimFinished)", , claimWaitStart)
claimWaitSource := claimWaitStart && claimWaitEnd ? SubStr(showdownSource, claimWaitStart, claimWaitEnd - claimWaitStart) : ""
AssertTrue(claimWaitSource != "", "post-click claim wait-loop source is present")
AssertTrue(!InStr(claimWaitSource, "CustomClick(635, 511)"), "post-click wait-loop sends no second Claim click")

if (failures.Length) {
    output := "ShowdownProgress tests failed (" . failures.Length . "):`n"
    for failure in failures {
        output .= "- " . failure . "`n"
    }
    FileAppend(output, "*")
    ExitApp(1)
}

FileAppend("ShowdownProgress tests passed (" . assertions . " assertions).`n", "*")
ExitApp(0)
