#Requires AutoHotkey v2.0
#Warn All, Off
global TargetMonitor := 1
global MACRO_STATE := "IDLE"
global CurrentLevel := 0
#Include ..\core\failsafes.ahk
#Include ..\core\navigation.ahk

assertions := 0

RunUpdateCompatTests()
ExitApp(0)

RunUpdateCompatTests() {
global assertions
Assert(IsJoinEventPopupText("Join Event`nNotify Me"), "Join Event modal is detected")
Assert(IsJoinEventPopupText("JOIN EVENT"), "Join Event title alone is sufficient")
Assert(!IsJoinEventPopupText("NEXT BATTLE EVENT REWARD"), "normal Showdown text is not a Join Event modal")

closePoint := ScaleClientPoint(474, 184, 1264, 681)
Assert(closePoint["x"] == 474 && closePoint["y"] == 184, "Join Event close point matches captured client")
scaledClose := ScaleClientPoint(474, 184, 1280, 720)
Assert(scaledClose["x"] == 480 && scaledClose["y"] == 195, "Join Event close point scales to full client")

anchorPoint := GetLegacyShowdownAnchorPointForSize(1264, 681)
Assert(anchorPoint["x"] == 889 && anchorPoint["y"] == 34, "legacy route anchor moved to new Market center")
scaledAnchor := GetLegacyShowdownAnchorPointForSize(1280, 720)
Assert(scaledAnchor["x"] == 900 && scaledAnchor["y"] == 36, "legacy route anchor scales to full client")

FileAppend("PASS: " . assertions . " assertions`n", "*")
}

Assert(condition, message) {
    global assertions
    assertions++
    if (!condition) {
        throw Error("Assertion failed: " . message)
    }
}
