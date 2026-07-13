#Requires AutoHotkey v2.0

global LogMode := "Basic"

class RunLogger {
    static mode := "Off"
    static runId := ""
    static runStartTick := 0
    static path := ""
    static lastLevelLogged := 0

    static Init(mode) {
        this.mode := mode
        this.runId := ""
        this.runStartTick := 0
        this.lastLevelLogged := 0

        if (!this.Enabled()) {
            return
        }

        logDir := A_ScriptDir "\logs"
        DirCreate(logDir)
        this.path := logDir "\ascc-showdown-" FormatTime(, "yyyyMMdd") ".jsonl"
        this.Event("macro_start", Map("mode", mode))
    }

    static Enabled(requiredMode := "Basic") {
        return this.ModeRank(this.mode) >= this.ModeRank(requiredMode)
    }

    static ModeRank(mode) {
        switch mode {
            case "Basic":
                return 1
            case "Analytics":
                return 2
            case "Training":
                return 2
            default:
                return 0
        }
    }

    static StartRun(fields := unset) {
        if (!this.Enabled()) {
            return
        }

        if (this.runId != "") {
            this.EndRun("abandoned_new_run", Map("note", "new run started before previous run_end"))
        }

        this.runId := FormatTime(, "yyyyMMddHHmmss") "-" A_TickCount
        this.runStartTick := A_TickCount
        this.lastLevelLogged := 0
        this.Event("run_start", IsSet(fields) ? fields : Map())
    }

    static EndRun(reason, fields := unset) {
        if (!this.Enabled()) {
            return
        }

        data := IsSet(fields) ? fields : Map()
        data["reason"] := reason
        data["duration_ms"] := this.runStartTick ? A_TickCount - this.runStartTick : 0
        this.Event("run_end", data)
        this.runId := ""
        this.runStartTick := 0
        this.lastLevelLogged := 0
    }

    static AbandonRun(reason, fields := unset) {
        if (!this.Enabled() || this.runId == "") {
            return
        }

        data := IsSet(fields) ? fields : Map()
        this.EndRun("abandoned_" reason, data)
    }

    static Level(level, rawText := "") {
        if (!this.Enabled("Basic") || level == this.lastLevelLogged) {
            return
        }

        this.lastLevelLogged := level
        this.Event("level_observed", Map("level", level, "raw", rawText))
    }

    static Event(eventName, fields := unset) {
        if (!this.Enabled() || this.path == "") {
            return
        }

        data := IsSet(fields) ? fields : Map()
        elapsed := this.runStartTick ? A_TickCount - this.runStartTick : 0
        line := "{"
        line .= this.JsonPair("ts", FormatTime(, "yyyy-MM-dd HH:mm:ss"))
        line .= "," this.JsonPair("event", eventName)
        line .= "," this.JsonPair("run_id", this.runId)
        line .= "," this.JsonPair("elapsed_ms", elapsed)

        for key, value in data {
            line .= "," this.JsonPair(key, value)
        }

        line .= "}`n"
        FileAppend(line, this.path, "UTF-8")
    }

    static EventAt(requiredMode, eventName, fields := unset) {
        if (!this.Enabled(requiredMode)) {
            return
        }

        this.Event(eventName, IsSet(fields) ? fields : Map())
    }

    static JsonPair(key, value) {
        quote := Chr(34)
        return quote this.JsonEscape(key) quote ":" this.JsonValue(value)
    }

    static JsonValue(value) {
        if (value is Integer || value is Float) {
            return value
        }

        if (value == true) {
            return "true"
        }

        if (value == false) {
            return "false"
        }

        quote := Chr(34)
        return quote this.JsonEscape(value) quote
    }

    static JsonEscape(value) {
        text := String(value)
        text := StrReplace(text, "\", "\\")
        text := StrReplace(text, Chr(34), "\" Chr(34))
        text := StrReplace(text, "`r", "\r")
        text := StrReplace(text, "`n", "\n")
        text := StrReplace(text, "`t", "\t")
        return text
    }
}
