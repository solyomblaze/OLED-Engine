#Requires AutoHotkey v2.0
; ==============================================================================
; Nebula.ahk  -  "Porfelhő": a slow, colour-shifting dust cloud instead of plain black (solyomblaze fork)
; ------------------------------------------------------------------------------
; The cloud is drawn by a small helper, scripts\Nebula.cs (read its header), built on this machine into
; bin\Nebula.exe like StaticGuard. The helper watches the engine's own black overlays: when one covers a
; monitor fully, it fades the cloud in above it, and it is gone the moment the engine starts to wake that
; monitor. So nothing here touches the idle logic; this class only keeps the setting, starts / stops the
; helper and asks it for a preview.
;
; Settings: [Nebula] Enabled (1/0), Level (brightest spot, % of white) in config\settings.ini.
; ==============================================================================
class NebulaCtl {
    static Enabled := true
    static Level   := 20
    static Pid     := 0
    static Ui      := ""      ; Settings window: {getLevel} (0 = plain black), set by the Gyors page
    static LastBuildError := ""

    static MSG_RELOAD  := 0x8061
    static MSG_PREVIEW := 0x8062

    static Init() {
        this.Load()
        this.Sync()
    }

    static Load() {
        global IniPath
        try this.Enabled := (IniRead(IniPath, "Nebula", "Enabled", "1") = "1")
        try {
            v := IniRead(IniPath, "Nebula", "Level", "20")
            this.Level := IsNumber(v) ? Max(4, Min(60, Integer(v))) : 20
        }
    }

    static Save() {
        global IniPath
        try IniWrite(this.Enabled ? 1 : 0, IniPath, "Nebula", "Enabled")
        try IniWrite(this.Level, IniPath, "Nebula", "Level")
    }

    ; Apply / Save & Close: the Gyors page's "look" drop-down (0 = black, else the cloud's level)
    static CommitUi() {
        u := this.Ui
        if !IsObject(u) {
            return
        }
        try {
            lv := u.getLevel.Call()
            this.Enabled := lv > 0
            if (lv > 0) {
                this.Level := lv
            }
        }
        this.Save()
        this.Sync()
    }

    static Sync() {
        if this.Enabled {
            this.Start()
        } else {
            this.Stop()
        }
    }

    static Running() {
        return (this.Pid && ProcessExist(this.Pid)) ? true : false
    }

    static ExePath() {
        return A_ScriptDir "\bin\Nebula.exe"
    }

    static EnsureBuilt() {
        exe := this.ExePath()
        this.LastBuildError := BuildCsHelper(A_ScriptDir "\scripts\Nebula.cs", exe, true, () => this.Stop())
        return FileExist(exe) ? true : false
    }

    static Start() {
        global IniPath
        if this.Running() {
            this.Post(this.MSG_RELOAD)
            return true
        }
        if !this.EnsureBuilt() {
            return false
        }
        try {
            Run('"' this.ExePath() '" ' DllCall("GetCurrentProcessId", "UInt") ' "' IniPath '"', , "Hide", &pid)
            this.Pid := pid
            return true
        } catch as e {
            this.LastBuildError := "Could not start the helper: " e.Message
        }
        return false
    }

    static Stop() {
        if this.Pid {
            try ProcessClose(this.Pid)
            this.Pid := 0
        }
    }

    ; shows the cloud for a few seconds on the monitor under the mouse (also when it is switched off: to choose)
    static Preview(level, sec := 8) {
        if !this.Running() {
            if !this.Start() {
                MsgBox("A porfelhő nem indult el.`n" this.LastBuildError, "OLED Engine", "Icon!")
                return
            }
            SetTimer(() => this.Post(this.MSG_PREVIEW, sec, level), -1500)
            return
        }
        this.Post(this.MSG_PREVIEW, sec, level)
    }

    static Post(msg, w := 0, l := 0) {
        if !this.Running() {
            return false
        }
        prev := A_DetectHiddenWindows
        DetectHiddenWindows(true)
        hw := WinExist("OLEDEngine.Nebula ahk_pid " this.Pid)
        DetectHiddenWindows(prev)
        if !hw {
            return false
        }
        return DllCall("PostMessage", "Ptr", hw, "UInt", msg, "Ptr", w, "Ptr", l, "Int")
    }
}
