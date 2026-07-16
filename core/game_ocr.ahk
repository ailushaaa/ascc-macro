#Requires AutoHotkey v2.0

class GameOCR {
    static Language := "en-US"
    static LastError := ""
    static LastErrorTick := 0

    static FromWindow(WinTitle := "", Options := 0, WinText := "", ExcludeTitle := "", ExcludeText := "") {
        if (!Options && IsObject(WinTitle)) {
            ocrOptions := this.CloneOptions(WinTitle)
            WinTitle := ""
        } else {
            ocrOptions := this.CloneOptions(Options)
        }
        ocrOptions.lang := this.Language

        try {
            return OCR.FromWindow(WinTitle, ocrOptions, WinText, ExcludeTitle, ExcludeText)
        } catch Error as err {
            try {
                this.LogFailure(err)
            } catch {
            }
            throw err
        }
    }

    static CloneOptions(options) {
        if (options is Map) {
            cloned := {}
            for key, value in options {
                cloned.%key% := value
            }
            return cloned
        }
        return IsObject(options) ? options.Clone() : {}
    }

    static LogFailure(err) {
        errorText := err.Message
        if (errorText != this.LastError || A_TickCount - this.LastErrorTick >= 30000) {
            this.LastError := errorText
            this.LastErrorTick := A_TickCount
            try {
                RunLogger.Event("ocr_error", Map(
                    "language", this.Language,
                    "message", errorText,
                    "what", err.What,
                    "line", err.Line
                ))
            } catch {
            }
        }
    }
}
