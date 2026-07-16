#Requires AutoHotkey v2.0
#Warn All, Off
global TargetMonitor := 1
global MACRO_STATE := "IDLE"
global CurrentLevel := 0
#Include ..\core\navigation.ahk

RunNavigationResetTests()
ExitApp(0)

class NavigationResetTestContext {
    static Failures := []
    static Assertions := 0
    static MovementEvents := []
}

AssertEqual(actual, expected, label) {
    NavigationResetTestContext.Assertions++
    if (actual != expected) {
        NavigationResetTestContext.Failures.Push(label . ": expected " . expected . ", got " . actual)
    }
}

AssertTrue(value, label) {
    NavigationResetTestContext.Assertions++
    if (!value) {
        NavigationResetTestContext.Failures.Push(label . ": expected true")
    }
}

ResetUi(state, readOk := true) {
    return Map("state", state, "raw", "", "normalized", "", "read_ok", readOk)
}

CaptureMovementEvent(sequence) {
    NavigationResetTestContext.MovementEvents.Push(sequence)
}

ReturnFalseSleep(*) {
    return false
}

ReturnTrueSleep(*) {
    return true
}

ThrowingSleep(*) {
    throw Error("expected movement test error")
}

RunNavigationResetTests() {
NavigationResetTestContext.Failures := []
NavigationResetTestContext.Assertions := 0
NavigationResetTestContext.MovementEvents := []

AssertEqual(ClassifyRobloxResetUiText("Leave`nRespawn`nResume")["state"], "menu", "1 actual lower pause menu")
AssertEqual(ClassifyRobloxResetUiText("People`nSettings`nLeave`nRespawn`nResume")["state"], "menu", "2 full actual pause menu")
AssertEqual(ClassifyRobloxResetUiText("Respawn")["state"], "respawn_related_unknown", "3 one respawn word is not a menu")
AssertEqual(ClassifyRobloxResetUiText("Are you sure you want to respawn your character?")["state"], "confirmation", "4 actual respawn question")
AssertEqual(ClassifyRobloxResetUiText("Respawn`nDon't Respawn")["state"], "confirmation", "5 actual don't respawn confirmation")
AssertEqual(ClassifyRobloxResetUiText("Respawn`nDont Respawn")["state"], "confirmation", "6 actual dont respawn confirmation")
AssertEqual(ClassifyRobloxResetUiText("Respawn your character")["state"], "confirmation", "7 actual respawn character phrase")
partialRespawnState := ClassifyRobloxResetUiText("Resp...")["state"]
AssertTrue(partialRespawnState == "respawn_related_unknown" || partialRespawnState == "absent", "8 partial respawn is never menu or confirmation")
AssertEqual(ClassifyRobloxResetUiText("Battle 12`nEnemy card")["state"], "absent", "9 ordinary game text is absent")
readFailure := ResetUiReadFailed("ocr error")
AssertEqual(readFailure["state"], "read_failed", "10 OCR exception state")
AssertTrue(!readFailure["read_ok"], "10 OCR exception read flag")

menuRegion := RobloxPauseMenuOcrRegion()
confirmationRegion := RobloxRespawnConfirmationOcrRegion()
AssertTrue(menuRegion.y + menuRegion.h > 620, "11 pause menu region includes lower buttons")
AssertEqual(menuRegion.x, 200, "11 pause menu region x")
AssertEqual(menuRegion.y, 520, "11 pause menu region y")
AssertEqual(menuRegion.w, 850, "11 pause menu region width")
AssertEqual(menuRegion.h, 130, "11 pause menu region height")
AssertTrue(confirmationRegion.y <= 180 && confirmationRegion.y + confirmationRegion.h >= 440, "12 confirmation region covers question and buttons")
AssertEqual(confirmationRegion.x, 250, "12 confirmation region x")
AssertEqual(confirmationRegion.w, 760, "12 confirmation region width")

AssertTrue(CanSendRespawnShortcut("menu"), "13 shortcut allowed after menu detection")
AssertTrue(!CanSendRespawnShortcut("absent"), "14 shortcut forbidden before menu detection")
AssertTrue(CanUseRespawnButtonFallback("menu", true, false, "absent"), "15 one fallback allowed after shortcut with menu still open")
AssertTrue(!CanUseRespawnButtonFallback("menu", true, true, "absent"), "16 second fallback is forbidden")
AssertTrue(!CanUseRespawnButtonFallback("menu", true, false, "confirmation"), "17 confirmation after shortcut suppresses fallback")
AssertTrue(CanConfirmRespawn("confirmation"), "18 confirmation after fallback permits Enter")
fallbackPoint := ScaleRespawnButtonPoint(1264, 681)
AssertEqual(fallbackPoint["x"], 630, "18 fallback reference x")
AssertEqual(fallbackPoint["y"], 594, "18 fallback reference y")
AssertTrue(!ShouldSendSecondRespawnEscape("menu", "absent"), "19 second Escape suppressed when menu is open")
AssertTrue(!ShouldSendSecondRespawnEscape("absent", "confirmation"), "20 second Escape suppressed when confirmation is open")
AssertTrue(ShouldSendSecondRespawnEscape("absent", "absent"), "20 second Escape allowed only when both states are absent")

NavigationResetTestContext.MovementEvents := []
shortcutResult := SendPhysicalRespawnShortcut(ReturnTrueSleep, CaptureMovementEvent)
AssertTrue(shortcutResult, "13 physical shortcut completes")
AssertEqual(NavigationResetTestContext.MovementEvents.Length, 2, "13 physical shortcut uses down and up")
AssertEqual(NavigationResetTestContext.MovementEvents[1], "{vk52 down}", "13 physical shortcut uses R virtual-key down")
AssertEqual(NavigationResetTestContext.MovementEvents[2], "{vk52 up}", "13 physical shortcut uses R virtual-key up")

AssertEqual(ClassifyRobloxResetUiText("Resume`nReset Character`nLeave")["state"], "menu", "24 legacy reset menu alias")
AssertEqual(ClassifyRobloxResetUiText("Reset Character?`nReset`nCancel")["state"], "confirmation", "24 legacy reset confirmation alias")
AssertEqual(ClassifyRobloxResetUiText("RESET")["state"], "respawn_related_unknown", "24 legacy partial reset alias")
AssertEqual(ClassifyRobloxResetUiText("")["state"], "absent", "24 blank successful OCR remains absent")

evidence := ResetConfirmationEvidence()
evidence.Begin(true, 1000)
returnedMenu := evidence.Observe(ResetUi("menu"), 1300)
AssertTrue(!returnedMenu["accepted"], "8 menu after Enter is not accepted")
AssertEqual(returnedMenu["reason"], "returned_to_menu", "8 menu failure reason")

evidence.Begin(true, 1000)
relatedUnknown := evidence.Observe(ResetUi("respawn_related_unknown"), 1300)
AssertTrue(!relatedUnknown["accepted"], "9 reset-related unknown is not accepted")
AssertEqual(relatedUnknown["consecutive_absent"], 0, "9 reset-related unknown clears evidence")

evidence.Begin(true, 1000)
readFailed := evidence.Observe(ResetUi("read_failed", false), 1300)
AssertTrue(!readFailed["accepted"], "10 read failure is not accepted")
AssertEqual(readFailed["consecutive_absent"], 0, "10 read failure clears evidence")

evidence.Begin(true, 1000)
evidence.Observe(ResetUi("absent"), 1250)
twoAbsent := evidence.Observe(ResetUi("absent"), 1350)
AssertTrue(!twoAbsent["accepted"], "11 two absent observations are insufficient")
threeAbsent := evidence.Observe(ResetUi("absent"), 1450)
AssertTrue(threeAbsent["accepted"], "12 three absent observations after delay are accepted")

evidence.Begin(true, 1000)
evidence.Observe(ResetUi("absent"), 1250)
evidence.Observe(ResetUi("confirmation"), 1350)
afterConfirmation := evidence.Observe(ResetUi("absent"), 1450)
AssertEqual(afterConfirmation["consecutive_absent"], 1, "13 confirmation resets absent evidence")
AssertTrue(!afterConfirmation["accepted"], "13 confirmation prevents acceptance")

evidence.Begin(true, 1000)
evidence.Observe(ResetUi("absent"), 1250)
evidence.Observe(ResetUi("respawn_related_unknown"), 1350)
afterUnknown := evidence.Observe(ResetUi("absent"), 1450)
AssertEqual(afterUnknown["consecutive_absent"], 1, "14 related unknown resets absent evidence")
AssertTrue(!afterUnknown["accepted"], "14 related unknown prevents acceptance")

evidence.Begin(true, 1000)
evidence.Observe(ResetUi("confirmation"), 1300)
notCleared := evidence.Timeout()
AssertTrue(!notCleared["accepted"], "15 confirmation did not disappear")
AssertEqual(notCleared["reason"], "confirmation_not_cleared", "15 confirmation timeout reason")

evidence.Begin(true, 1000)
returnedMenu := evidence.Observe(ResetUi("menu"), 1300)
AssertTrue(returnedMenu["failed"], "16 returned menu is terminal failure")
AssertEqual(returnedMenu["reason"], "returned_to_menu", "16 returned menu reason")

evidence.Begin(false, 1000)
withoutConfirmation := evidence.Observe(ResetUi("absent"), 1300)
AssertTrue(!withoutConfirmation["accepted"], "17 acceptance requires detected confirmation")
AssertEqual(withoutConfirmation["reason"], "confirmation_not_detected", "17 missing confirmation reason")

evidence.Begin(true, 1000)
stopped := evidence.Cancel("stopped")
AssertTrue(!stopped["accepted"], "18 stop cancels sequence")
AssertEqual(stopped["reason"], "stopped", "18 stop reason")

evidence.Begin(true, 1000)
evidence.Observe(ResetUi("absent"), 1250)
evidence.Observe(ResetUi("absent"), 1350)
evidence.Begin(true, 2000)
retryFirst := evidence.Observe(ResetUi("absent"), 2250)
AssertEqual(retryFirst["consecutive_absent"], 1, "19 retry starts evidence at zero")
AssertTrue(!retryFirst["accepted"], "19 retry cannot reuse old evidence")

NavigationResetTestContext.MovementEvents := []
holdResult := HoldMovementKeyFor("s", 11300, ReturnFalseSleep, CaptureMovementEvent)
AssertTrue(!holdResult, "20 early return is preserved")
AssertEqual(NavigationResetTestContext.MovementEvents.Length, 2, "20 early return sends down and up")
AssertEqual(NavigationResetTestContext.MovementEvents[1], "{s down}", "20 early return sends down first")
AssertEqual(NavigationResetTestContext.MovementEvents[2], "{s up}", "20 early return releases key")

NavigationResetTestContext.MovementEvents := []
movementErrorSeen := false
try {
    HoldMovementKeyFor("a", 2300, ThrowingSleep, CaptureMovementEvent)
} catch Error as err {
    movementErrorSeen := err.Message == "expected movement test error"
}
AssertTrue(movementErrorSeen, "20 movement error propagates")
AssertEqual(NavigationResetTestContext.MovementEvents.Length, 2, "20 movement error sends down and up")
AssertEqual(NavigationResetTestContext.MovementEvents[2], "{a up}", "20 movement error releases key")

sessionGuard := ResetRecoverySessionGuard()
firstSession := sessionGuard.Begin()
AssertTrue(firstSession["accepted"], "21 first recovery session is accepted")
AssertTrue(sessionGuard.CanIssueReset(firstSession["generation"]), "21 active generation may issue one reset")
AssertTrue(sessionGuard.MarkResetIssued(firstSession["generation"]), "21 first reset command is recorded")
AssertTrue(!sessionGuard.CanIssueReset(firstSession["generation"]), "21 successful reset forbids second shortcut")
concurrentSession := sessionGuard.Begin()
AssertTrue(!concurrentSession["accepted"], "22 one defeat creates at most one active respawn session")
AssertTrue(sessionGuard.End(firstSession["generation"]), "22 matching generation closes recovery")
secondSession := sessionGuard.Begin()
AssertTrue(secondSession["accepted"], "22 later independent recovery gets a new session")
AssertTrue(secondSession["generation"] > firstSession["generation"], "22 recovery generation is monotonic")
AssertTrue(!sessionGuard.MarkResetIssued(firstSession["generation"]), "22 stale generation cannot issue respawn")
sessionGuard.End(secondSession["generation"])

pendingOutcome := RespawnAttemptOutcome(true, "confirmation_pending", ResetUi("confirmation"), true, false, "menu", "confirmation", 0, true)
AssertTrue(pendingOutcome["success"], "23 stale confirmation after Enter is treated as dispatched reset")
AssertTrue(pendingOutcome["command_issued"], "23 dispatched reset is idempotently recorded")

if (NavigationResetTestContext.Failures.Length) {
    output := "Navigation reset tests failed (" . NavigationResetTestContext.Failures.Length . "):`n"
    for failure in NavigationResetTestContext.Failures {
        output .= "- " . failure . "`n"
    }
    FileAppend(output, "*")
    ExitApp(1)
}

FileAppend("Navigation reset tests passed (" . NavigationResetTestContext.Assertions . " assertions).`n", "*")
ExitApp(0)
}
