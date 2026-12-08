#Requires AutoHotkey v2.0
; ==============================================================================
; StaticGuard.ahk  -  automatic static-element dimming: the engine's side (solyomblaze fork)
; ------------------------------------------------------------------------------
; The work itself is done by a small helper program, scripts\StaticGuard.cs (read its header for how it
; finds side bars, title bars, status bars...). It needs per-pixel work every two seconds that AutoHotkey
; is too slow for, so it is C#, built on this machine from that source with the C# compiler that ships
; with Windows (.NET Framework 4) into bin\StaticGuard.exe. It is rebuilt whenever the .cs file is newer.
;
; This class: settings ([StaticGuard] in config\settings.ini), building, starting / stopping the helper,
; and the messages the Settings window sends it. The helper leaves by itself when the engine is gone.
; ==============================================================================
class StaticGuardCtl {
    static Enabled  := true
    static Percent  := 40
    static LearnSec := 90
    static Pid      := 0
    static Ui       := ""      ; Settings window controls: {chk, getPct, getLearn} (set by the page that shows them)
    static LastBuildError := ""

    static MSG_RELOAD  := 0x8051
    static MSG_PAUSE   := 0x8052
    static MSG_PREVIEW := 0x8053
    static MSG_DUMP    := 0x8054
    static MSG_CALIB   := 0x8055
    static MSG_FORGET  := 0x8056
    static CalibSec    := 40

    static Init() {
        this.Load()
        this.Sync()
    }

    static Load() {
        global IniPath
        try this.Enabled := (IniRead(IniPath, "StaticGuard", "Enabled", "1") = "1")
        try {
            v := IniRead(IniPath, "StaticGuard", "Percent", "40")
            this.Percent := IsNumber(v) ? Max(5, Min(95, Integer(v))) : 40
        }
        try {
            v := IniRead(IniPath, "StaticGuard", "LearnSec", "90")
            this.LearnSec := IsNumber(v) ? Max(15, Min(1800, Integer(v))) : 90
        }
    }

    static Save() {
        global IniPath
        try IniWrite(this.Enabled ? 1 : 0, IniPath, "StaticGuard", "Enabled")
        try IniWrite(this.Percent, IniPath, "StaticGuard", "Percent")
        try IniWrite(this.LearnSec, IniPath, "StaticGuard", "LearnSec")
    }

    ; Apply / Save & Close: take the values from the Settings page, save them and tell the helper
    static CommitUi() {
        u := this.Ui
        if !IsObject(u) {
            return
        }
        try this.Enabled := !!u.chk.Value
        try {
            p := u.getPct.Call()
            if (p > 0) {
                this.Percent := p
            }
        }
        try {
            s := u.getLearn.Call()
            if (s > 0) {
                this.LearnSec := s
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
        return A_ScriptDir "\bin\StaticGuard.exe"
    }

    ; Builds bin\StaticGuard.exe from scripts\StaticGuard.cs when it is missing or older than the source
    static EnsureBuilt() {
        exe := this.ExePath()
        err := BuildCsHelper(A_ScriptDir "\scripts\StaticGuard.cs", exe, false, () => this.Stop())
        this.LastBuildError := err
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

    static Pause(on) {
        this.Post(this.MSG_PAUSE, on ? 1 : 0)
    }

    ; "Megmutatom": colours what is dimmed right now for a few seconds (starts the helper first if needed)
    static Preview() {
        this.Send(this.MSG_PREVIEW)
    }

    ; "Kalibrálás": 40 s of quick learning, the result in blue; a click on a blue area removes it for good
    static Calibrate() {
        this.Send(this.MSG_CALIB, this.CalibSec)
    }

    ; "Kivételek törlése": forgets every area removed during calibration (config\staticguard-skip.txt)
    static SkipFile() {
        global IniPath
        SplitPath(IniPath, , &dir)
        return dir "\staticguard-skip.txt"
    }

    static SkipCount() {
        n := 0
        try {
            loop read this.SkipFile() {
                if (A_LoopReadLine != "" && SubStr(A_LoopReadLine, 1, 1) != ";") {
                    n += 1
                }
            }
        }
        return n
    }

    static ForgetSkips() {
        n := this.SkipCount()
        if (n = 0) {
            MsgBox("Nincs kivétel: a kalibráláskor egy területre sem kattintottál.", "OLED Engine", "Iconi")
            return
        }
        if (MsgBox("Törlöd mind a " n " kivételt? Ezeket a részeket a program újra sötétíteni fogja.", "OLED Engine", "YesNo Icon?") != "Yes") {
            return
        }
        if this.Running() {
            this.Post(this.MSG_FORGET)
        } else {
            try FileDelete(this.SkipFile())
        }
    }

    ; starts the helper first if needed, then posts the message
    static Send(msg, w := 0) {
        if !this.Running() {
            if !this.Start() {
                MsgBox("A statikuselem-védelem nem indult el.`n" this.LastBuildError, "OLED Engine", "Icon!")
                return
            }
            SetTimer(() => this.Post(msg, w), -1500)
            return
        }
        this.Post(msg, w)
    }

    static Post(msg, w := 0) {
        if !this.Running() {
            return false
        }
        prev := A_DetectHiddenWindows
        DetectHiddenWindows(true)
        hw := WinExist("OLEDEngine.StaticGuard ahk_pid " this.Pid)
        DetectHiddenWindows(prev)
        if !hw {
            return false
        }
        return DllCall("PostMessage", "Ptr", hw, "UInt", msg, "Ptr", w, "Ptr", 0, "Int")
    }
}

; Builds a helper .exe from its C# source with the compiler that ships with Windows (.NET Framework 4), when the .exe
; is missing or older than the source. wpf: the helper draws with WPF (the graphics card). stopFn stops the running
; helper before its .exe is replaced. Returns "" when the .exe is up to date, else what went wrong (an older .exe, if
; there is one, stays usable).
BuildCsHelper(src, exe, wpf, stopFn) {
    if !FileExist(src) {
        return FileExist(exe) ? "" : "Missing " src
    }
    if (FileExist(exe) && FileGetTime(exe, "M") >= FileGetTime(src, "M")) {
        return ""
    }
    fw := ""
    for dir in [A_WinDir "\Microsoft.NET\Framework64\v4.0.30319", A_WinDir "\Microsoft.NET\Framework\v4.0.30319"] {
        if FileExist(dir "\csc.exe") {
            fw := dir
            break
        }
    }
    if (fw = "") {
        return "No C# compiler (.NET Framework 4) found"
    }
    SplitPath(exe, &exeName, &exeDir)
    SplitPath(exe, , , , &base)
    try DirCreate(exeDir)
    try DirCreate(A_ScriptDir "\logs")
    refs := wpf
        ? ' /r:"' fw '\WPF\PresentationCore.dll" /r:"' fw '\WPF\PresentationFramework.dll" /r:"' fw '\WPF\WindowsBase.dll" /r:"' fw '\System.Xaml.dll"'
        : " /r:System.Windows.Forms.dll /r:System.Drawing.dll"
    tmp := exe ".new"
    logFile := A_ScriptDir "\logs\" StrLower(base) "_build.txt"
    cmd := A_ComSpec ' /c ""' fw '\csc.exe" /nologo /target:winexe /optimize+' refs ' /out:"' tmp '" "' src '" > "' logFile '" 2>&1"'
    code := -1
    try code := RunWait(cmd, , "Hide")
    if (code != 0 || !FileExist(tmp)) {
        err := "Build failed, see logs\" StrLower(base) "_build.txt"
        try DebugLogEvent(base ": " err, "ERROR")
        return err
    }
    try {
        stopFn.Call()
        FileMove(tmp, exe, 1)
    } catch as e {
        return "Could not replace " exeName ": " e.Message
    }
    try DebugLogEvent(base ": helper built from " src)
    return ""
}
