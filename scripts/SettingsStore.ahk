; ==============================================================================
; SettingsStore.ahk  -  Loading / saving settings: settings.ini, the Part 1 lines in OLED_Engine.ahk, per-monitor settings, wake modes, gentle dim, list parsing
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (34):
;   InitAppDirectoriesAndAssets, WakeModeStore, GetWakeMode, SetWakeMode, WakeEventAllowed,
;   LoadWakeModes, SaveWakeModes, GentleDimStore, GetGentleDim, SetGentleDim, LoadGentleDims,
;   SaveGentleDims, GetExtraMonSetting, SetExtraMonSetting, IsAnyExtraMonAutoEnabled, ReadIniInt,
;   ReadIniBool, LoadSettingsFromIni, SaveSettingsToIni, LoadAppSettingsFromIni, SaveAppSettingsToIni,
;   SaveSettingsToScript, SetScriptVar, ParseCompGamesList, ParseExcludedProcessesList,
;   ParseMediaBrowserLists, GetMediaPlayersListText, GetBrowsersListText, CleanExeList,
;   GetDefaultTrayItems, CloneTrayItems, SerializeTrayItems, JoinArray, ParseTrayMenuConfig
; ==============================================================================

InitAppDirectoriesAndAssets() {
    global ConfigDir, LogsDir, BackupsDir
    DirCreate(ConfigDir)
    DirCreate(LogsDir)

    ; --- Tidy-up for older versions: pull stray files into their folders (never overwrites newer files) ---
    ; Old layout kept settings.ini in data\Config; everything now lives in config\.
    oldCfg := A_ScriptDir "\data\Config"
    if DirExist(oldCfg) {
        Loop Files, oldCfg "\*.*" {
            try FileMove(A_LoopFilePath, ConfigDir "\" A_LoopFileName, 0)
        }
    }
    for oldDir in [oldCfg, A_ScriptDir "\data\Assets", A_ScriptDir "\data"] {
        try DirDelete(oldDir)   ; only removes the folder if it is empty
    }

    ; Settings files that used to sit next to the script
    for iniName in ["OLED Engine.ini", "OLED Engine.oledcare.ini", "OLED Engine.presets.ini", "AutomationConfig.ini"] {
        oldIni := A_ScriptDir "\" iniName
        newIni := ConfigDir "\" iniName
        if FileExist(oldIni) {
            try FileMove(oldIni, newIni, FileExist(newIni) ? 0 : 1)
            if FileExist(oldIni) {
                try FileDelete(oldIni)
            }
        }
    }

    ; Debug log used to live in config\
    oldDbg := ConfigDir "\OLED Engine.debug.log"
    if FileExist(oldDbg) {
        try FileMove(oldDbg, LogsDir "\debug.log", 0)
    }

    ; Script backups (.bak / .YYYYMMDD.bak) used to pile up next to the .ahk
    if !A_IsCompiled {
        Loop Files, A_ScriptFullPath ".*" {
            if (A_LoopFileExt = "bak") {
                try DirCreate(BackupsDir "\auto")
                try FileMove(A_LoopFilePath, BackupsDir "\auto\" A_LoopFileName, 0)
            }
        }
    }

    ; To bundle your own .ico or .wav files inside the compiled .exe, uncomment the lines below,
    ; create an assets\ folder first, and match your exact filenames (Source MUST be a literal string):
    ; DirCreate(A_ScriptDir "\assets")
    ; FileInstall("Assets\tray.ico", A_ScriptDir "\assets\tray.ico", 0)
}
; Wake mode per monitor index: 1 = mouse move, 2 = click (left/right), 3 = both (default)
; Wake mode per monitor index: 1 = mouse move, 2 = click (left/right), 3 = both (default)
WakeModeStore() {
    static m := Map()
    return m
}
GetWakeMode(monIdx) {
    m := WakeModeStore()
    return m.Has(monIdx) ? m[monIdx] : 3
}
SetWakeMode(monIdx, mode) {
    m := WakeModeStore()
    m[monIdx] := (IsInteger(mode) && mode >= 1 && mode <= 3) ? Integer(mode) : 3
}

WakeEventAllowed(monIdx, isClick, isMove) {
    mode := GetWakeMode(monIdx)
    return (isClick && (mode & 2)) || (isMove && (mode & 1))
}
; [wake-all] One global switch: a Move / Click wake on ANY monitor wakes every dimmed monitor (off by default)
WakeAllStore() {
    static v := [false]
    return v
}
GetWakeAllMonitors() {
    return WakeAllStore()[1]
}
SetWakeAllMonitors(on) {
    WakeAllStore()[1] := !!on
}
LoadWakeModes() {
    global IniPath
    SetWakeAllMonitors(IniRead(IniPath, "WakeMode", "AllMonitors", "0") = "1")
    Loop 5 {
        v := IniRead(IniPath, "WakeMode", "Mon" A_Index, "3")
        SetWakeMode(A_Index, IsInteger(v) ? Integer(v) : 3)
    }
}
SaveWakeModes() {
    global IniPath
    IniWrite(GetWakeAllMonitors() ? 1 : 0, IniPath, "WakeMode", "AllMonitors")
    Loop 5 {
        IniWrite(GetWakeMode(A_Index), IniPath, "WakeMode", "Mon" A_Index)
    }
}

; Gentle pre-dim per monitor index (off by default). Saved in the same ini as the Wake modes.
GentleDimStore() {
    static m := Map()
    return m
}
GetGentleDim(monIdx) {
    m := GentleDimStore()
    return m.Has(monIdx) ? m[monIdx] : false
}
SetGentleDim(monIdx, on) {
    GentleDimStore()[monIdx] := !!on
}
LoadGentleDims() {
    global IniPath, MAX_MONITORS
    Loop MAX_MONITORS {
        SetGentleDim(A_Index, IniRead(IniPath, "GentleDim", "Mon" A_Index, "0") = "1")
    }
}
SaveGentleDims() {
    global IniPath, MAX_MONITORS
    Loop MAX_MONITORS {
        IniWrite(GetGentleDim(A_Index) ? 1 : 0, IniPath, "GentleDim", "Mon" A_Index)
    }
}
GetExtraMonSetting(monIdx, key) {
    global Extra_Auto_Enabled, Extra_HDR_SDR_Mode_Enabled, Extra_Comp_Game_Auto_SDR
    global Extra_Dim_Percent, Extra_HDR_Dim_Percent, Extra_Fade_Ms
    global Extra_SDR_Desktop_Sec, Extra_SDR_Normal_Sec, Extra_SDR_Comp_Sec, Extra_SDR_Paused_Sec
    global Extra_HDR_Desktop_Sec, Extra_HDR_Normal_Sec, Extra_HDR_Comp_Sec, Extra_HDR_Paused_Sec
    global Mon3_Auto_Enabled, Mon3_HDR_SDR_Mode_Enabled, Mon3_Comp_Game_Auto_SDR
    global Mon3_Dim_Percent, Mon3_HDR_Dim_Percent, Mon3_Fade_Ms
    global Mon3_SDR_Desktop_Sec, Mon3_SDR_Normal_Sec, Mon3_SDR_Comp_Sec, Mon3_SDR_Paused_Sec
    global Mon3_HDR_Desktop_Sec, Mon3_HDR_Normal_Sec, Mon3_HDR_Comp_Sec, Mon3_HDR_Paused_Sec
    global Mon4_Auto_Enabled, Mon4_HDR_SDR_Mode_Enabled, Mon4_Comp_Game_Auto_SDR
    global Mon4_Dim_Percent, Mon4_HDR_Dim_Percent, Mon4_Fade_Ms
    global Mon4_SDR_Desktop_Sec, Mon4_SDR_Normal_Sec, Mon4_SDR_Comp_Sec, Mon4_SDR_Paused_Sec
    global Mon4_HDR_Desktop_Sec, Mon4_HDR_Normal_Sec, Mon4_HDR_Comp_Sec, Mon4_HDR_Paused_Sec
    global Mon5_Auto_Enabled, Mon5_HDR_SDR_Mode_Enabled, Mon5_Comp_Game_Auto_SDR
    global Mon5_Dim_Percent, Mon5_HDR_Dim_Percent, Mon5_Fade_Ms
    global Mon5_SDR_Desktop_Sec, Mon5_SDR_Normal_Sec, Mon5_SDR_Comp_Sec, Mon5_SDR_Paused_Sec
    global Mon5_HDR_Desktop_Sec, Mon5_HDR_Normal_Sec, Mon5_HDR_Comp_Sec, Mon5_HDR_Paused_Sec
    global ExtraDynamicMonCfg

    if (monIdx = 3) {
        switch key {
            case "Auto": return Mon3_Auto_Enabled
            case "HdrSdrMode": return Mon3_HDR_SDR_Mode_Enabled
            case "CompAutoSdr": return Mon3_Comp_Game_Auto_SDR
            case "DimPercent": return Mon3_Dim_Percent
            case "HdrDimPercent": return Mon3_HDR_Dim_Percent
            case "FadeMs": return Mon3_Fade_Ms
            case "SdrDesk": return Mon3_SDR_Desktop_Sec
            case "SdrNorm": return Mon3_SDR_Normal_Sec
            case "SdrComp": return Mon3_SDR_Comp_Sec
            case "SdrPause": return Mon3_SDR_Paused_Sec
            case "HdrDesk": return Mon3_HDR_Desktop_Sec
            case "HdrNorm": return Mon3_HDR_Normal_Sec
            case "HdrComp": return Mon3_HDR_Comp_Sec
            case "HdrPause": return Mon3_HDR_Paused_Sec
        }
    } else if (monIdx = 4) {
        switch key {
            case "Auto": return Mon4_Auto_Enabled
            case "HdrSdrMode": return Mon4_HDR_SDR_Mode_Enabled
            case "CompAutoSdr": return Mon4_Comp_Game_Auto_SDR
            case "DimPercent": return Mon4_Dim_Percent
            case "HdrDimPercent": return Mon4_HDR_Dim_Percent
            case "FadeMs": return Mon4_Fade_Ms
            case "SdrDesk": return Mon4_SDR_Desktop_Sec
            case "SdrNorm": return Mon4_SDR_Normal_Sec
            case "SdrComp": return Mon4_SDR_Comp_Sec
            case "SdrPause": return Mon4_SDR_Paused_Sec
            case "HdrDesk": return Mon4_HDR_Desktop_Sec
            case "HdrNorm": return Mon4_HDR_Normal_Sec
            case "HdrComp": return Mon4_HDR_Comp_Sec
            case "HdrPause": return Mon4_HDR_Paused_Sec
        }
    } else if (monIdx = 5) {
        switch key {
            case "Auto": return Mon5_Auto_Enabled
            case "HdrSdrMode": return Mon5_HDR_SDR_Mode_Enabled
            case "CompAutoSdr": return Mon5_Comp_Game_Auto_SDR
            case "DimPercent": return Mon5_Dim_Percent
            case "HdrDimPercent": return Mon5_HDR_Dim_Percent
            case "FadeMs": return Mon5_Fade_Ms
            case "SdrDesk": return Mon5_SDR_Desktop_Sec
            case "SdrNorm": return Mon5_SDR_Normal_Sec
            case "SdrComp": return Mon5_SDR_Comp_Sec
            case "SdrPause": return Mon5_SDR_Paused_Sec
            case "HdrDesk": return Mon5_HDR_Desktop_Sec
            case "HdrNorm": return Mon5_HDR_Normal_Sec
            case "HdrComp": return Mon5_HDR_Comp_Sec
            case "HdrPause": return Mon5_HDR_Paused_Sec
        }
    } else if (monIdx >= 6) {
        if !ExtraDynamicMonCfg.Has(monIdx) {
            ExtraDynamicMonCfg[monIdx] := Map(
                "Auto", true, "HdrSdrMode", false, "CompAutoSdr", false,
                "DimPercent", 73, "HdrDimPercent", 73, "FadeMs", 300,
                "SdrDesk", 15, "SdrNorm", 5, "SdrComp", 5, "SdrPause", 10,
                "HdrDesk", 15, "HdrNorm", 5, "HdrComp", 5, "HdrPause", 10
            )
        }
        return ExtraDynamicMonCfg[monIdx][key]
    }

    switch key {
        case "Auto": return Extra_Auto_Enabled
        case "HdrSdrMode": return Extra_HDR_SDR_Mode_Enabled
        case "CompAutoSdr": return Extra_Comp_Game_Auto_SDR
        case "DimPercent": return Extra_Dim_Percent
        case "HdrDimPercent": return Extra_HDR_Dim_Percent
        case "FadeMs": return Extra_Fade_Ms
        case "SdrDesk": return Extra_SDR_Desktop_Sec
        case "SdrNorm": return Extra_SDR_Normal_Sec
        case "SdrComp": return Extra_SDR_Comp_Sec
        case "SdrPause": return Extra_SDR_Paused_Sec
        case "HdrDesk": return Extra_HDR_Desktop_Sec
        case "HdrNorm": return Extra_HDR_Normal_Sec
        case "HdrComp": return Extra_HDR_Comp_Sec
        case "HdrPause": return Extra_HDR_Paused_Sec
    }
    return 0
}

SetExtraMonSetting(monIdx, key, val) {
    global Extra_Auto_Enabled, Extra_HDR_SDR_Mode_Enabled, Extra_Comp_Game_Auto_SDR
    global Extra_Dim_Percent, Extra_HDR_Dim_Percent, Extra_Dim_Alpha, Extra_HDR_Dim_Alpha, Extra_Fade_Ms
    global Extra_SDR_Desktop_Sec, Extra_SDR_Normal_Sec, Extra_SDR_Comp_Sec, Extra_SDR_Paused_Sec
    global Extra_HDR_Desktop_Sec, Extra_HDR_Normal_Sec, Extra_HDR_Comp_Sec, Extra_HDR_Paused_Sec
    global Mon3_Auto_Enabled, Mon3_HDR_SDR_Mode_Enabled, Mon3_Comp_Game_Auto_SDR
    global Mon3_Dim_Percent, Mon3_HDR_Dim_Percent, Mon3_Fade_Ms
    global Mon3_SDR_Desktop_Sec, Mon3_SDR_Normal_Sec, Mon3_SDR_Comp_Sec, Mon3_SDR_Paused_Sec
    global Mon3_HDR_Desktop_Sec, Mon3_HDR_Normal_Sec, Mon3_HDR_Comp_Sec, Mon3_HDR_Paused_Sec
    global Mon4_Auto_Enabled, Mon4_HDR_SDR_Mode_Enabled, Mon4_Comp_Game_Auto_SDR
    global Mon4_Dim_Percent, Mon4_HDR_Dim_Percent, Mon4_Fade_Ms
    global Mon4_SDR_Desktop_Sec, Mon4_SDR_Normal_Sec, Mon4_SDR_Comp_Sec, Mon4_SDR_Paused_Sec
    global Mon4_HDR_Desktop_Sec, Mon4_HDR_Normal_Sec, Mon4_HDR_Comp_Sec, Mon4_HDR_Paused_Sec
    global Mon5_Auto_Enabled, Mon5_HDR_SDR_Mode_Enabled, Mon5_Comp_Game_Auto_SDR
    global Mon5_Dim_Percent, Mon5_HDR_Dim_Percent, Mon5_Fade_Ms
    global Mon5_SDR_Desktop_Sec, Mon5_SDR_Normal_Sec, Mon5_SDR_Comp_Sec, Mon5_SDR_Paused_Sec
    global Mon5_HDR_Desktop_Sec, Mon5_HDR_Normal_Sec, Mon5_HDR_Comp_Sec, Mon5_HDR_Paused_Sec
    global ExtraDynamicMonCfg

    if (monIdx = 3) {
        switch key {
            case "Auto": Mon3_Auto_Enabled := !!val
            case "HdrSdrMode": Mon3_HDR_SDR_Mode_Enabled := !!val
            case "CompAutoSdr": Mon3_Comp_Game_Auto_SDR := !!val
            case "DimPercent": Mon3_Dim_Percent := Max(0, Min(100, Integer(val)))
            case "HdrDimPercent": Mon3_HDR_Dim_Percent := Max(0, Min(100, Integer(val)))
            case "FadeMs": Mon3_Fade_Ms := Max(0, Min(2000, Integer(val)))
            case "SdrDesk": Mon3_SDR_Desktop_Sec := Max(0, Integer(val))
            case "SdrNorm": Mon3_SDR_Normal_Sec := Max(0, Integer(val))
            case "SdrComp": Mon3_SDR_Comp_Sec := Max(0, Integer(val))
            case "SdrPause": Mon3_SDR_Paused_Sec := Max(0, Integer(val))
            case "HdrDesk": Mon3_HDR_Desktop_Sec := Max(0, Integer(val))
            case "HdrNorm": Mon3_HDR_Normal_Sec := Max(0, Integer(val))
            case "HdrComp": Mon3_HDR_Comp_Sec := Max(0, Integer(val))
            case "HdrPause": Mon3_HDR_Paused_Sec := Max(0, Integer(val))
        }
        return
    }
    if (monIdx = 4) {
        switch key {
            case "Auto": Mon4_Auto_Enabled := !!val
            case "HdrSdrMode": Mon4_HDR_SDR_Mode_Enabled := !!val
            case "CompAutoSdr": Mon4_Comp_Game_Auto_SDR := !!val
            case "DimPercent": Mon4_Dim_Percent := Max(0, Min(100, Integer(val)))
            case "HdrDimPercent": Mon4_HDR_Dim_Percent := Max(0, Min(100, Integer(val)))
            case "FadeMs": Mon4_Fade_Ms := Max(0, Min(2000, Integer(val)))
            case "SdrDesk": Mon4_SDR_Desktop_Sec := Max(0, Integer(val))
            case "SdrNorm": Mon4_SDR_Normal_Sec := Max(0, Integer(val))
            case "SdrComp": Mon4_SDR_Comp_Sec := Max(0, Integer(val))
            case "SdrPause": Mon4_SDR_Paused_Sec := Max(0, Integer(val))
            case "HdrDesk": Mon4_HDR_Desktop_Sec := Max(0, Integer(val))
            case "HdrNorm": Mon4_HDR_Normal_Sec := Max(0, Integer(val))
            case "HdrComp": Mon4_HDR_Comp_Sec := Max(0, Integer(val))
            case "HdrPause": Mon4_HDR_Paused_Sec := Max(0, Integer(val))
        }
        return
    }
    if (monIdx = 5) {
        switch key {
            case "Auto": Mon5_Auto_Enabled := !!val
            case "HdrSdrMode": Mon5_HDR_SDR_Mode_Enabled := !!val
            case "CompAutoSdr": Mon5_Comp_Game_Auto_SDR := !!val
            case "DimPercent": Mon5_Dim_Percent := Max(0, Min(100, Integer(val)))
            case "HdrDimPercent": Mon5_HDR_Dim_Percent := Max(0, Min(100, Integer(val)))
            case "FadeMs": Mon5_Fade_Ms := Max(0, Min(2000, Integer(val)))
            case "SdrDesk": Mon5_SDR_Desktop_Sec := Max(0, Integer(val))
            case "SdrNorm": Mon5_SDR_Normal_Sec := Max(0, Integer(val))
            case "SdrComp": Mon5_SDR_Comp_Sec := Max(0, Integer(val))
            case "SdrPause": Mon5_SDR_Paused_Sec := Max(0, Integer(val))
            case "HdrDesk": Mon5_HDR_Desktop_Sec := Max(0, Integer(val))
            case "HdrNorm": Mon5_HDR_Normal_Sec := Max(0, Integer(val))
            case "HdrComp": Mon5_HDR_Comp_Sec := Max(0, Integer(val))
            case "HdrPause": Mon5_HDR_Paused_Sec := Max(0, Integer(val))
        }
        return
    }
    if (monIdx >= 6) {
        GetExtraMonSetting(monIdx, key)
        ExtraDynamicMonCfg[monIdx][key] := val
        return
    }

    switch key {
        case "Auto": Extra_Auto_Enabled := !!val
        case "HdrSdrMode": Extra_HDR_SDR_Mode_Enabled := !!val
        case "CompAutoSdr": Extra_Comp_Game_Auto_SDR := !!val
        case "DimPercent":
            Extra_Dim_Percent := Max(0, Min(100, Integer(val)))
            Extra_Dim_Alpha := Round(Extra_Dim_Percent * 2.55)
        case "HdrDimPercent":
            Extra_HDR_Dim_Percent := Max(0, Min(100, Integer(val)))
            Extra_HDR_Dim_Alpha := Round(Extra_HDR_Dim_Percent * 2.55)
        case "FadeMs": Extra_Fade_Ms := Max(0, Min(2000, Integer(val)))
        case "SdrDesk": Extra_SDR_Desktop_Sec := Max(0, Integer(val))
        case "SdrNorm": Extra_SDR_Normal_Sec := Max(0, Integer(val))
        case "SdrComp": Extra_SDR_Comp_Sec := Max(0, Integer(val))
        case "SdrPause": Extra_SDR_Paused_Sec := Max(0, Integer(val))
        case "HdrDesk": Extra_HDR_Desktop_Sec := Max(0, Integer(val))
        case "HdrNorm": Extra_HDR_Normal_Sec := Max(0, Integer(val))
        case "HdrComp": Extra_HDR_Comp_Sec := Max(0, Integer(val))
        case "HdrPause": Extra_HDR_Paused_Sec := Max(0, Integer(val))
    }
}

IsAnyExtraMonAutoEnabled() {
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx && GetExtraMonSetting(A_Index, "Auto")) {
            return true
        }
    }
    return false
}

ReadIniInt(sec, key, def) {
    global IniPath
    val := IniRead(IniPath, sec, key, String(def))
    return IsNumber(val) ? Integer(val) : def
}

ReadIniBool(sec, key, def) {
    return !!ReadIniInt(sec, key, def ? 1 : 0)
}

LoadSettingsFromIni() {
    global IniPath, MAX_MONITORS
    global Primary_Auto_Enabled
    global UI_Dark_Mode, Debug_Log_Enabled, Debug_Log_Path
    global OLED_Refresh_Reminder_Enabled
    global Dim_Sound_Enabled, Wake_Sound_Enabled, Sound_Volume_Step
    global Desktop_Hide_Enabled, Desktop_Idle_Sec, Icon_Fade_Ms
    global Start_With_Windows, Start_Minimized, Hide_Tray_Icon

    LoadWakeModes()
    LoadGentleDims()

    if !FileExist(IniPath) {
        SaveSettingsToIni()
        return
    }

    Primary_Auto_Enabled := ReadIniBool("Monitor1", "Auto", IsSet(Primary_Auto_Enabled) ? Primary_Auto_Enabled : true)

    keys := ["Auto", "HdrSdrMode", "CompAutoSdr", "DimPercent", "HdrDimPercent", "FadeMs",
             "SdrDesk", "SdrNorm", "SdrComp", "SdrPause", "HdrDesk", "HdrNorm", "HdrComp", "HdrPause"]
    Loop (MAX_MONITORS - 1) {
        mIdx := A_Index + 1
        sec := "Monitor" mIdx
        for k in keys {
            cur := GetExtraMonSetting(mIdx, k)
            val := (k = "Auto" || k = "HdrSdrMode" || k = "CompAutoSdr")
                ? ReadIniBool(sec, k, cur)
                : ReadIniInt(sec, k, cur)
            SetExtraMonSetting(mIdx, k, val)
        }
    }

    UI_Dark_Mode                  := ReadIniBool("General", "DarkMode", IsSet(UI_Dark_Mode) ? UI_Dark_Mode : true)
    Debug_Log_Enabled             := ReadIniBool("General", "DebugLog", IsSet(Debug_Log_Enabled) ? Debug_Log_Enabled : false)
    Debug_Log_Path                := IniRead(IniPath, "General", "DebugLogPath", "")
    OLED_Refresh_Reminder_Enabled := ReadIniBool("General", "RefreshReminder", IsSet(OLED_Refresh_Reminder_Enabled) ? OLED_Refresh_Reminder_Enabled : true)
    Dim_Sound_Enabled             := ReadIniBool("General", "DimSound", IsSet(Dim_Sound_Enabled) ? Dim_Sound_Enabled : false)
    Wake_Sound_Enabled            := ReadIniBool("General", "WakeSound", IsSet(Wake_Sound_Enabled) ? Wake_Sound_Enabled : false)
    Sound_Volume_Step             := ReadIniInt("General", "SoundVol", IsSet(Sound_Volume_Step) ? Sound_Volume_Step : 50)
    Desktop_Hide_Enabled          := ReadIniBool("General", "DeskHide", IsSet(Desktop_Hide_Enabled) ? Desktop_Hide_Enabled : false)
    LoadCursorHideSetting()
    Desktop_Idle_Sec              := ReadIniInt("General", "DeskIdle", IsSet(Desktop_Idle_Sec) ? Desktop_Idle_Sec : 15)
    Icon_Fade_Ms                  := ReadIniInt("General", "IconFade", IsSet(Icon_Fade_Ms) ? Icon_Fade_Ms : 300)
    Start_With_Windows            := ReadIniBool("General", "StartWin", IsSet(Start_With_Windows) ? Start_With_Windows : false)
    Start_Minimized               := ReadIniBool("General", "StartMin", IsSet(Start_Minimized) ? Start_Minimized : false)
    Hide_Tray_Icon                := ReadIniBool("General", "HideTrayIcon", IsSet(Hide_Tray_Icon) ? Hide_Tray_Icon : false)
    LoadAppSettingsFromIni()
}

SaveSettingsToIni() {
    global IniPath, ConfigDir, MAX_MONITORS
    global Primary_Auto_Enabled
    global UI_Dark_Mode, Debug_Log_Enabled, Debug_Log_Path
    global OLED_Refresh_Reminder_Enabled
    global Dim_Sound_Enabled, Wake_Sound_Enabled, Sound_Volume_Step
    global Desktop_Hide_Enabled, Cursor_Hide_Enabled, Desktop_Idle_Sec, Icon_Fade_Ms
    global Start_With_Windows, Start_Minimized, Hide_Tray_Icon

    DirCreate(ConfigDir)

    SaveWakeModes()
    SaveGentleDims()

    IniWrite((IsSet(Primary_Auto_Enabled) && Primary_Auto_Enabled) ? 1 : 0, IniPath, "Monitor1", "Auto")

    keys := ["Auto", "HdrSdrMode", "CompAutoSdr", "DimPercent", "HdrDimPercent", "FadeMs",
             "SdrDesk", "SdrNorm", "SdrComp", "SdrPause", "HdrDesk", "HdrNorm", "HdrComp", "HdrPause"]
    Loop (MAX_MONITORS - 1) {
        mIdx := A_Index + 1
        sec := "Monitor" mIdx
        for k in keys {
            v := GetExtraMonSetting(mIdx, k)
            if (k = "Auto" || k = "HdrSdrMode" || k = "CompAutoSdr") {
                v := v ? 1 : 0
            }
            IniWrite(v, IniPath, sec, k)
        }
    }

    IniWrite((IsSet(UI_Dark_Mode) && UI_Dark_Mode) ? 1 : 0,                                   IniPath, "General", "DarkMode")
    IniWrite((IsSet(Debug_Log_Enabled) && Debug_Log_Enabled) ? 1 : 0,                         IniPath, "General", "DebugLog")
    IniWrite(IsSet(Debug_Log_Path) ? Debug_Log_Path : "",                                     IniPath, "General", "DebugLogPath")
    IniWrite((IsSet(OLED_Refresh_Reminder_Enabled) && OLED_Refresh_Reminder_Enabled) ? 1 : 0, IniPath, "General", "RefreshReminder")
    IniWrite((IsSet(Dim_Sound_Enabled) && Dim_Sound_Enabled) ? 1 : 0,                         IniPath, "General", "DimSound")
    IniWrite((IsSet(Wake_Sound_Enabled) && Wake_Sound_Enabled) ? 1 : 0,                       IniPath, "General", "WakeSound")
    IniWrite(IsSet(Sound_Volume_Step) ? Sound_Volume_Step : 50,                               IniPath, "General", "SoundVol")
    IniWrite((IsSet(Desktop_Hide_Enabled) && Desktop_Hide_Enabled) ? 1 : 0,                   IniPath, "General", "DeskHide")
    IniWrite((IsSet(Cursor_Hide_Enabled) && Cursor_Hide_Enabled) ? 1 : 0,                     IniPath, "General", "CursorHide")
    IniWrite(IsSet(Desktop_Idle_Sec) ? Desktop_Idle_Sec : 15,                                 IniPath, "General", "DeskIdle")
    IniWrite(IsSet(Icon_Fade_Ms) ? Icon_Fade_Ms : 300,                                        IniPath, "General", "IconFade")
    IniWrite((IsSet(Start_With_Windows) && Start_With_Windows) ? 1 : 0,                       IniPath, "General", "StartWin")
    IniWrite((IsSet(Start_Minimized) && Start_Minimized) ? 1 : 0,                             IniPath, "General", "StartMin")
    IniWrite((IsSet(Hide_Tray_Icon) && Hide_Tray_Icon) ? 1 : 0,                               IniPath, "General", "HideTrayIcon")
    SaveAppSettingsToIni()
}

; ------------------------------------------------------------------------------
; The settings below are stored inside the script text when you run the .ahk, which a compiled .exe
; cannot do (and the older INI code above used different variable names for most of Monitor 1).
; They are kept in settings.ini under [App]. The .exe reads them back at startup; the .ahk keeps
; using the values written into the script, so editing PART 1 by hand still works there.
; ------------------------------------------------------------------------------
LoadAppSettingsFromIni(force := false) {
    global IniPath
    global OLED_HDR_SDR_Mode_Enabled, Comp_Game_Auto_SDR_Enabled
    global Primary_Dim_Percent, Primary_HDR_Dim_Percent, Primary_Fade_Ms
    global Primary_SDR_Desktop_Sec, Primary_SDR_Normal_Sec, Primary_SDR_Comp_Sec, Primary_SDR_Paused_Sec
    global Primary_HDR_Desktop_Sec, Primary_HDR_Normal_Sec, Primary_HDR_Comp_Sec, Primary_HDR_Paused_Sec
    global OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    global OLED_Refresh_Popup_Monitor, OLED_Refresh_Alert_Style, OLED_Refresh_Popup_Sound
    global Dim_Sound_Name, Wake_Sound_Name, UI_Custom_Color, UI_Accent_Mode, UI_Accent_Color, UI_Backdrop
    global Comp_Games_List, Excluded_Processes_List, Media_Players_List, Browsers_List, Tray_Menu_Config, Default_Browser_Processes
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey, Util_ToggleAll_Hotkey, Util_OpenSettings_Hotkey

    if ((!A_IsCompiled && SETTINGS_IN_SCRIPT && !force) || !FileExist(IniPath)) {
        return
    }

    OLED_HDR_SDR_Mode_Enabled   := ReadIniBool("App", "HdrSdrMode", OLED_HDR_SDR_Mode_Enabled)
    Comp_Game_Auto_SDR_Enabled  := ReadIniBool("App", "CompAutoSdr", Comp_Game_Auto_SDR_Enabled)
    Primary_Dim_Percent         := Max(0, Min(100, ReadIniInt("App", "DimPercent", Primary_Dim_Percent)))
    Primary_HDR_Dim_Percent     := Max(0, Min(100, ReadIniInt("App", "HdrDimPercent", Primary_HDR_Dim_Percent)))
    Primary_Fade_Ms             := Max(0, Min(2000, ReadIniInt("App", "FadeMs", Primary_Fade_Ms)))
    Primary_SDR_Desktop_Sec     := Max(0, ReadIniInt("App", "SdrDesk", Primary_SDR_Desktop_Sec))
    Primary_SDR_Normal_Sec      := Max(0, ReadIniInt("App", "SdrNorm", Primary_SDR_Normal_Sec))
    Primary_SDR_Comp_Sec        := Max(0, ReadIniInt("App", "SdrComp", Primary_SDR_Comp_Sec))
    Primary_SDR_Paused_Sec      := Max(0, ReadIniInt("App", "SdrPause", Primary_SDR_Paused_Sec))
    Primary_HDR_Desktop_Sec     := Max(0, ReadIniInt("App", "HdrDesk", Primary_HDR_Desktop_Sec))
    Primary_HDR_Normal_Sec      := Max(0, ReadIniInt("App", "HdrNorm", Primary_HDR_Normal_Sec))
    Primary_HDR_Comp_Sec        := Max(0, ReadIniInt("App", "HdrComp", Primary_HDR_Comp_Sec))
    Primary_HDR_Paused_Sec      := Max(0, ReadIniInt("App", "HdrPause", Primary_HDR_Paused_Sec))

    OLED_Refresh_Reminder_Days    := Max(0, Min(365, ReadIniInt("App", "RefreshDays", OLED_Refresh_Reminder_Days)))
    OLED_Refresh_Reminder_Hours   := Max(0, Min(23, ReadIniInt("App", "RefreshHours", OLED_Refresh_Reminder_Hours)))
    OLED_Refresh_Reminder_Minutes := Max(0, Min(59, ReadIniInt("App", "RefreshMins", OLED_Refresh_Reminder_Minutes)))
    OLED_Refresh_Popup_Monitor    := Max(1, Min(5, ReadIniInt("App", "PopupMonitor", OLED_Refresh_Popup_Monitor)))
    OLED_Refresh_Alert_Style      := IniRead(IniPath, "App", "AlertStyle", OLED_Refresh_Alert_Style)
    OLED_Refresh_Popup_Sound      := IniRead(IniPath, "App", "PopupSound", OLED_Refresh_Popup_Sound)

    Dim_Sound_Name              := IniRead(IniPath, "App", "DimSoundName", Dim_Sound_Name)
    Wake_Sound_Name             := IniRead(IniPath, "App", "WakeSoundName", Wake_Sound_Name)
    UI_Custom_Color             := IniRead(IniPath, "App", "CustomColor", UI_Custom_Color)
    UI_Accent_Mode              := IniRead(IniPath, "App", "AccentMode", UI_Accent_Mode)
    UI_Accent_Color             := IniRead(IniPath, "App", "AccentColor", UI_Accent_Color)
    UI_Backdrop                 := IniRead(IniPath, "App", "Backdrop", UI_Backdrop)

    Comp_Games_List             := IniRead(IniPath, "App", "CompGamesList", Comp_Games_List)
    Excluded_Processes_List     := IniRead(IniPath, "App", "ExcludedList", Excluded_Processes_List)
    Media_Players_List          := IniRead(IniPath, "App", "MediaPlayersList", Media_Players_List)
    Browsers_List               := IniRead(IniPath, "App", "BrowsersList", Browsers_List)
    ; [more-browsers] One time: a browser list saved by an older version gets the built-in browsers it lacks (Yandex, Zen, ...).
    ; The version mark stops it from running again, so a browser you remove later stays removed.
    if (Trim(Browsers_List) != "" && Integer(IniRead(IniPath, "App", "BrowsersListVer", "0")) < 2) {
        haveBr := Map()
        haveBr.CaseSense := "Off"
        for item in StrSplit(Browsers_List, ",") {
            haveBr[Trim(item)] := true
        }
        for exe in Default_Browser_Processes {
            if !haveBr.Has(exe) {
                Browsers_List := RTrim(Trim(Browsers_List), ", ") ", " exe
            }
        }
        try IniWrite(Browsers_List, IniPath, "App", "BrowsersList")
        try IniWrite(2, IniPath, "App", "BrowsersListVer")
    }
    Tray_Menu_Config            := IniRead(IniPath, "App", "TrayMenuConfig", Tray_Menu_Config)

    Mon1_Hotkey                 := IniRead(IniPath, "App", "Mon1Hotkey", Mon1_Hotkey)
    Mon2_Hotkey                 := IniRead(IniPath, "App", "Mon2Hotkey", Mon2_Hotkey)
    Mon3_Hotkey                 := IniRead(IniPath, "App", "Mon3Hotkey", Mon3_Hotkey)
    Mon4_Hotkey                 := IniRead(IniPath, "App", "Mon4Hotkey", Mon4_Hotkey)
    Mon5_Hotkey                 := IniRead(IniPath, "App", "Mon5Hotkey", Mon5_Hotkey)
    Util_CursorRestore_Hotkey   := IniRead(IniPath, "App", "UtilCursorRestoreHotkey", Util_CursorRestore_Hotkey)
    Util_Diagnostics_Hotkey     := IniRead(IniPath, "App", "UtilDiagnosticsHotkey", Util_Diagnostics_Hotkey)
    Util_DevReload_Hotkey       := IniRead(IniPath, "App", "UtilDevReloadHotkey", Util_DevReload_Hotkey)
    Util_ToggleAll_Hotkey       := IniRead(IniPath, "App", "UtilToggleAllHotkey", Util_ToggleAll_Hotkey)
    Util_OpenSettings_Hotkey    := IniRead(IniPath, "App", "UtilOpenSettingsHotkey", Util_OpenSettings_Hotkey)
}

SaveAppSettingsToIni() {
    global IniPath
    global OLED_HDR_SDR_Mode_Enabled, Comp_Game_Auto_SDR_Enabled
    global Primary_Dim_Percent, Primary_HDR_Dim_Percent, Primary_Fade_Ms
    global Primary_SDR_Desktop_Sec, Primary_SDR_Normal_Sec, Primary_SDR_Comp_Sec, Primary_SDR_Paused_Sec
    global Primary_HDR_Desktop_Sec, Primary_HDR_Normal_Sec, Primary_HDR_Comp_Sec, Primary_HDR_Paused_Sec
    global OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    global OLED_Refresh_Popup_Monitor, OLED_Refresh_Alert_Style, OLED_Refresh_Popup_Sound
    global Dim_Sound_Name, Wake_Sound_Name, UI_Custom_Color, UI_Accent_Mode, UI_Accent_Color, UI_Backdrop
    global Comp_Games_List, Excluded_Processes_List, Media_Players_List, Browsers_List, Tray_Menu_Config
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey, Util_ToggleAll_Hotkey, Util_OpenSettings_Hotkey

    IniWrite(OLED_HDR_SDR_Mode_Enabled ? 1 : 0,  IniPath, "App", "HdrSdrMode")
    IniWrite(Comp_Game_Auto_SDR_Enabled ? 1 : 0, IniPath, "App", "CompAutoSdr")
    IniWrite(Primary_Dim_Percent,      IniPath, "App", "DimPercent")
    IniWrite(Primary_HDR_Dim_Percent,  IniPath, "App", "HdrDimPercent")
    IniWrite(Primary_Fade_Ms,          IniPath, "App", "FadeMs")
    IniWrite(Primary_SDR_Desktop_Sec,  IniPath, "App", "SdrDesk")
    IniWrite(Primary_SDR_Normal_Sec,   IniPath, "App", "SdrNorm")
    IniWrite(Primary_SDR_Comp_Sec,     IniPath, "App", "SdrComp")
    IniWrite(Primary_SDR_Paused_Sec,   IniPath, "App", "SdrPause")
    IniWrite(Primary_HDR_Desktop_Sec,  IniPath, "App", "HdrDesk")
    IniWrite(Primary_HDR_Normal_Sec,   IniPath, "App", "HdrNorm")
    IniWrite(Primary_HDR_Comp_Sec,     IniPath, "App", "HdrComp")
    IniWrite(Primary_HDR_Paused_Sec,   IniPath, "App", "HdrPause")

    IniWrite(OLED_Refresh_Reminder_Days,    IniPath, "App", "RefreshDays")
    IniWrite(OLED_Refresh_Reminder_Hours,   IniPath, "App", "RefreshHours")
    IniWrite(OLED_Refresh_Reminder_Minutes, IniPath, "App", "RefreshMins")
    IniWrite(OLED_Refresh_Popup_Monitor,    IniPath, "App", "PopupMonitor")
    IniWrite(OLED_Refresh_Alert_Style,      IniPath, "App", "AlertStyle")
    IniWrite(OLED_Refresh_Popup_Sound,      IniPath, "App", "PopupSound")

    IniWrite(Dim_Sound_Name,   IniPath, "App", "DimSoundName")
    IniWrite(Wake_Sound_Name,  IniPath, "App", "WakeSoundName")
    IniWrite(UI_Custom_Color,  IniPath, "App", "CustomColor")
    IniWrite(UI_Accent_Mode,   IniPath, "App", "AccentMode")
    IniWrite(UI_Accent_Color,  IniPath, "App", "AccentColor")
    IniWrite(UI_Backdrop,      IniPath, "App", "Backdrop")

    IniWrite(Comp_Games_List,         IniPath, "App", "CompGamesList")
    IniWrite(Excluded_Processes_List, IniPath, "App", "ExcludedList")
    IniWrite(Media_Players_List,      IniPath, "App", "MediaPlayersList")
    IniWrite(Browsers_List,           IniPath, "App", "BrowsersList")
    IniWrite(Tray_Menu_Config,        IniPath, "App", "TrayMenuConfig")

    IniWrite(Mon1_Hotkey, IniPath, "App", "Mon1Hotkey")
    IniWrite(Mon2_Hotkey, IniPath, "App", "Mon2Hotkey")
    IniWrite(Mon3_Hotkey, IniPath, "App", "Mon3Hotkey")
    IniWrite(Mon4_Hotkey, IniPath, "App", "Mon4Hotkey")
    IniWrite(Mon5_Hotkey, IniPath, "App", "Mon5Hotkey")
    IniWrite(Util_CursorRestore_Hotkey, IniPath, "App", "UtilCursorRestoreHotkey")
    IniWrite(Util_Diagnostics_Hotkey,   IniPath, "App", "UtilDiagnosticsHotkey")
    IniWrite(Util_DevReload_Hotkey,     IniPath, "App", "UtilDevReloadHotkey")
    IniWrite(Util_ToggleAll_Hotkey,     IniPath, "App", "UtilToggleAllHotkey")
    IniWrite(Util_OpenSettings_Hotkey,  IniPath, "App", "UtilOpenSettingsHotkey")
}

SaveSettingsToScript() {
      global UI_Dark_Mode, UI_Custom_Color, Debug_Log_Enabled, Debug_Log_Path, UI_Accent_Mode, UI_Accent_Color, UI_Backdrop
    global Primary_Auto_Enabled, OLED_HDR_SDR_Mode_Enabled, Comp_Game_Auto_SDR_Enabled, Active_HDR_Mode, Primary_Dim_Percent, Primary_HDR_Dim_Percent, Primary_Fade_Ms
    global OLED_Refresh_Reminder_Enabled, OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    global OLED_Refresh_Popup_Monitor, OLED_Refresh_Alert_Style, OLED_Refresh_Popup_Sound
    global Dim_Sound_Enabled, Wake_Sound_Enabled, Dim_Sound_Name, Wake_Sound_Name, Sound_Volume_Step
    global Primary_SDR_Desktop_Sec, Primary_SDR_Normal_Sec, Primary_SDR_Comp_Sec, Primary_SDR_Paused_Sec
    global Primary_HDR_Desktop_Sec, Primary_HDR_Normal_Sec, Primary_HDR_Comp_Sec, Primary_HDR_Paused_Sec
    global Extra_Auto_Enabled, Extra_HDR_SDR_Mode_Enabled, Extra_Comp_Game_Auto_SDR
    global Extra_Dim_Percent, Extra_HDR_Dim_Percent, Extra_Fade_Ms
    global Extra_SDR_Desktop_Sec, Extra_SDR_Normal_Sec, Extra_SDR_Comp_Sec, Extra_SDR_Paused_Sec
    global Extra_HDR_Desktop_Sec, Extra_HDR_Normal_Sec, Extra_HDR_Comp_Sec, Extra_HDR_Paused_Sec
    global Mon3_Auto_Enabled, Mon3_HDR_SDR_Mode_Enabled, Mon3_Comp_Game_Auto_SDR, Mon3_Dim_Percent, Mon3_HDR_Dim_Percent, Mon3_Fade_Ms
    global Mon3_SDR_Desktop_Sec, Mon3_SDR_Normal_Sec, Mon3_SDR_Comp_Sec, Mon3_SDR_Paused_Sec, Mon3_HDR_Desktop_Sec, Mon3_HDR_Normal_Sec, Mon3_HDR_Comp_Sec, Mon3_HDR_Paused_Sec
    global Mon4_Auto_Enabled, Mon4_HDR_SDR_Mode_Enabled, Mon4_Comp_Game_Auto_SDR, Mon4_Dim_Percent, Mon4_HDR_Dim_Percent, Mon4_Fade_Ms
    global Mon4_SDR_Desktop_Sec, Mon4_SDR_Normal_Sec, Mon4_SDR_Comp_Sec, Mon4_SDR_Paused_Sec, Mon4_HDR_Desktop_Sec, Mon4_HDR_Normal_Sec, Mon4_HDR_Comp_Sec, Mon4_HDR_Paused_Sec
    global Mon5_Auto_Enabled, Mon5_HDR_SDR_Mode_Enabled, Mon5_Comp_Game_Auto_SDR, Mon5_Dim_Percent, Mon5_HDR_Dim_Percent, Mon5_Fade_Ms
    global Mon5_SDR_Desktop_Sec, Mon5_SDR_Normal_Sec, Mon5_SDR_Comp_Sec, Mon5_SDR_Paused_Sec, Mon5_HDR_Desktop_Sec, Mon5_HDR_Normal_Sec, Mon5_HDR_Comp_Sec, Mon5_HDR_Paused_Sec

    SaveSettingsToIni()
    DebugLogEvent("Save 1/5: ini written", "DEBUG")
    if (A_IsCompiled || !SETTINGS_IN_SCRIPT)
        return
    global Desktop_Hide_Enabled, Desktop_Idle_Sec, Icon_Fade_Ms, Start_With_Windows, Start_Minimized, Hide_Tray_Icon, Cursor_Hide_Enabled
    global Comp_Games_List, Excluded_Processes_List, Tray_Menu_Config
    global Media_Players_List, Browsers_List
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey, Util_ToggleAll_Hotkey, Util_OpenSettings_Hotkey

    try {
        code := FileRead(A_ScriptFullPath, "UTF-8")
        ; Backups: last good copy, plus one per day (kept 14 days)
        if InStr(code, "INTERNAL SCRIPT ENGINE") {
            autoDir := A_ScriptDir "\backups\auto"
            try DirCreate(autoDir)
            try FileCopy(A_ScriptFullPath, autoDir "\" A_ScriptName ".bak", 1)
            dayBak := autoDir "\" A_ScriptName "." A_YYYY A_MM A_DD ".bak"
            if !FileExist(dayBak) {
                try FileCopy(A_ScriptFullPath, dayBak)
            }
            Loop Files, autoDir "\*.bak" {
                if (A_LoopFileName != A_ScriptName ".bak" && DateDiff(A_Now, A_LoopFileTimeModified, "Days") > 14) {
                    try FileDelete(A_LoopFilePath)
                }
            }
        }

        DebugLogEvent("Save 2/5: script read, backups done", "DEBUG")
        SetScriptVar(&code, "Primary_Auto_Enabled",          Primary_Auto_Enabled ? "true" : "false")
        SetScriptVar(&code, "OLED_HDR_SDR_Mode_Enabled",     OLED_HDR_SDR_Mode_Enabled ? "true" : "false")
        SetScriptVar(&code, "Comp_Game_Auto_SDR_Enabled",    Comp_Game_Auto_SDR_Enabled ? "true" : "false")
        SetScriptVar(&code, "Active_HDR_Mode",               Active_HDR_Mode ? "true" : "false")
        SetScriptVar(&code, "Primary_Dim_Percent",           Primary_Dim_Percent)
        SetScriptVar(&code, "Primary_HDR_Dim_Percent",       Primary_HDR_Dim_Percent)
        SetScriptVar(&code, "Primary_Fade_Ms",               Primary_Fade_Ms)

        SetScriptVar(&code, "UI_Dark_Mode",                  UI_Dark_Mode ? "true" : "false")
        SetScriptVar(&code, "UI_Custom_Color",               UI_Custom_Color, true)
        SetScriptVar(&code, "UI_Backdrop",                   UI_Backdrop, true)
        SetScriptVar(&code, "UI_Accent_Mode",                UI_Accent_Mode, true)
        SetScriptVar(&code, "UI_Accent_Color",               UI_Accent_Color, true)
        SetScriptVar(&code, "Debug_Log_Enabled",             Debug_Log_Enabled ? "true" : "false")
        SetScriptVar(&code, "Debug_Log_Path",                Debug_Log_Path, true)
        SetScriptVar(&code, "OLED_Refresh_Reminder_Enabled", OLED_Refresh_Reminder_Enabled ? "true" : "false")
        SetScriptVar(&code, "OLED_Refresh_Reminder_Days",    OLED_Refresh_Reminder_Days)
        SetScriptVar(&code, "OLED_Refresh_Reminder_Hours",   OLED_Refresh_Reminder_Hours)
        SetScriptVar(&code, "OLED_Refresh_Reminder_Minutes", OLED_Refresh_Reminder_Minutes)
        SetScriptVar(&code, "OLED_Refresh_Popup_Monitor",    OLED_Refresh_Popup_Monitor)
        SetScriptVar(&code, "OLED_Refresh_Alert_Style",      OLED_Refresh_Alert_Style, true)
        SetScriptVar(&code, "OLED_Refresh_Popup_Sound",      OLED_Refresh_Popup_Sound, true)

        SetScriptVar(&code, "Dim_Sound_Enabled",             Dim_Sound_Enabled ? "true" : "false")
        SetScriptVar(&code, "Wake_Sound_Enabled",            Wake_Sound_Enabled ? "true" : "false")
        SetScriptVar(&code, "Dim_Sound_Name",                Dim_Sound_Name, true)
        SetScriptVar(&code, "Wake_Sound_Name",               Wake_Sound_Name, true)
        SetScriptVar(&code, "Sound_Volume_Step",             Sound_Volume_Step)

        SetScriptVar(&code, "Primary_SDR_Desktop_Sec",       Primary_SDR_Desktop_Sec)
        SetScriptVar(&code, "Primary_SDR_Normal_Sec",        Primary_SDR_Normal_Sec)
        SetScriptVar(&code, "Primary_SDR_Comp_Sec",          Primary_SDR_Comp_Sec)
        SetScriptVar(&code, "Primary_SDR_Paused_Sec",        Primary_SDR_Paused_Sec)
        SetScriptVar(&code, "Primary_HDR_Desktop_Sec",       Primary_HDR_Desktop_Sec)
        SetScriptVar(&code, "Primary_HDR_Normal_Sec",        Primary_HDR_Normal_Sec)
        SetScriptVar(&code, "Primary_HDR_Comp_Sec",          Primary_HDR_Comp_Sec)
        SetScriptVar(&code, "Primary_HDR_Paused_Sec",        Primary_HDR_Paused_Sec)

        SetScriptVar(&code, "Extra_Auto_Enabled",            Extra_Auto_Enabled ? "true" : "false")
        SetScriptVar(&code, "Extra_HDR_SDR_Mode_Enabled",    Extra_HDR_SDR_Mode_Enabled ? "true" : "false")
        SetScriptVar(&code, "Extra_Comp_Game_Auto_SDR",      Extra_Comp_Game_Auto_SDR ? "true" : "false")
        SetScriptVar(&code, "Extra_Dim_Percent",             Extra_Dim_Percent)
        SetScriptVar(&code, "Extra_HDR_Dim_Percent",         Extra_HDR_Dim_Percent)
        SetScriptVar(&code, "Extra_Fade_Ms",                 Extra_Fade_Ms)

        SetScriptVar(&code, "Extra_SDR_Desktop_Sec",         Extra_SDR_Desktop_Sec)
        SetScriptVar(&code, "Extra_SDR_Normal_Sec",          Extra_SDR_Normal_Sec)
        SetScriptVar(&code, "Extra_SDR_Comp_Sec",            Extra_SDR_Comp_Sec)
        SetScriptVar(&code, "Extra_SDR_Paused_Sec",          Extra_SDR_Paused_Sec)
        SetScriptVar(&code, "Extra_HDR_Desktop_Sec",         Extra_HDR_Desktop_Sec)
        SetScriptVar(&code, "Extra_HDR_Normal_Sec",          Extra_HDR_Normal_Sec)
        SetScriptVar(&code, "Extra_HDR_Comp_Sec",            Extra_HDR_Comp_Sec)
        SetScriptVar(&code, "Extra_HDR_Paused_Sec",          Extra_HDR_Paused_Sec)

       for mNum in [3, 4, 5] {
            SetScriptVar(&code, "Mon" mNum "_Auto_Enabled",         GetExtraMonSetting(mNum, "Auto") ? "true" : "false")
            SetScriptVar(&code, "Mon" mNum "_HDR_SDR_Mode_Enabled", GetExtraMonSetting(mNum, "HdrSdrMode") ? "true" : "false")
            SetScriptVar(&code, "Mon" mNum "_Comp_Game_Auto_SDR",   GetExtraMonSetting(mNum, "CompAutoSdr") ? "true" : "false")
            SetScriptVar(&code, "Mon" mNum "_Dim_Percent",          GetExtraMonSetting(mNum, "DimPercent"))
            SetScriptVar(&code, "Mon" mNum "_HDR_Dim_Percent",      GetExtraMonSetting(mNum, "HdrDimPercent"))
            SetScriptVar(&code, "Mon" mNum "_Fade_Ms",              GetExtraMonSetting(mNum, "FadeMs"))
            SetScriptVar(&code, "Mon" mNum "_SDR_Desktop_Sec",      GetExtraMonSetting(mNum, "SdrDesk"))
            SetScriptVar(&code, "Mon" mNum "_SDR_Normal_Sec",       GetExtraMonSetting(mNum, "SdrNorm"))
            SetScriptVar(&code, "Mon" mNum "_SDR_Comp_Sec",         GetExtraMonSetting(mNum, "SdrComp"))
            SetScriptVar(&code, "Mon" mNum "_SDR_Paused_Sec",       GetExtraMonSetting(mNum, "SdrPause"))
            SetScriptVar(&code, "Mon" mNum "_HDR_Desktop_Sec",      GetExtraMonSetting(mNum, "HdrDesk"))
            SetScriptVar(&code, "Mon" mNum "_HDR_Normal_Sec",       GetExtraMonSetting(mNum, "HdrNorm"))
            SetScriptVar(&code, "Mon" mNum "_HDR_Comp_Sec",         GetExtraMonSetting(mNum, "HdrComp"))
            SetScriptVar(&code, "Mon" mNum "_HDR_Paused_Sec",       GetExtraMonSetting(mNum, "HdrPause"))
        }

        SetScriptVar(&code, "Desktop_Hide_Enabled",          Desktop_Hide_Enabled ? "true" : "false")

        SetScriptVar(&code, "Desktop_Idle_Sec",              Desktop_Idle_Sec)
        SetScriptVar(&code, "Icon_Fade_Ms",                  Icon_Fade_Ms)
        SetScriptVar(&code, "Start_With_Windows",            Start_With_Windows ? "true" : "false")
        SetScriptVar(&code, "Start_Minimized",               Start_Minimized ? "true" : "false")
        SetScriptVar(&code, "Hide_Tray_Icon",                Hide_Tray_Icon ? "true" : "false")
        SetScriptVar(&code, "Cursor_Hide_Enabled",           Cursor_Hide_Enabled ? "true" : "false")
        SetScriptVar(&code, "Comp_Games_List",               Comp_Games_List, true)
        SetScriptVar(&code, "Excluded_Processes_List",       Excluded_Processes_List, true)
        SetScriptVar(&code, "Media_Players_List",            Media_Players_List, true)
        SetScriptVar(&code, "Browsers_List",                 Browsers_List, true)
        SetScriptVar(&code, "Tray_Menu_Config",              Tray_Menu_Config, true)

        SetScriptVar(&code, "Mon1_Hotkey",                   Mon1_Hotkey, true)
        SetScriptVar(&code, "Mon2_Hotkey",                   Mon2_Hotkey, true)
        SetScriptVar(&code, "Mon3_Hotkey",                   Mon3_Hotkey, true)
        SetScriptVar(&code, "Mon4_Hotkey",                   Mon4_Hotkey, true)
        SetScriptVar(&code, "Mon5_Hotkey",                   Mon5_Hotkey, true)
        SetScriptVar(&code, "Util_CursorRestore_Hotkey",     Util_CursorRestore_Hotkey, true)
        SetScriptVar(&code, "Util_Diagnostics_Hotkey",       Util_Diagnostics_Hotkey, true)
        SetScriptVar(&code, "Util_DevReload_Hotkey",         Util_DevReload_Hotkey, true)
        SetScriptVar(&code, "Util_ToggleAll_Hotkey",         Util_ToggleAll_Hotkey, true)
        SetScriptVar(&code, "Util_OpenSettings_Hotkey",      Util_OpenSettings_Hotkey, true)

                ; Safe save: write a temp copy, check it, then swap it in
        DebugLogEvent("Save 3/5: values replaced in memory", "DEBUG")
        tmpPath := A_ScriptFullPath ".tmp"
        f := FileOpen(tmpPath, "w", "UTF-8")
        f.Write(code)
        f.Close()
        DebugLogEvent("Save 4/5: temp file written", "DEBUG")
        if (InStr(code, "INTERNAL SCRIPT ENGINE") && FileGetSize(tmpPath) > 1000) {
            FileMove(tmpPath, A_ScriptFullPath, 1)
            DebugLogEvent("Save 5/5: script file replaced", "DEBUG")
        } else {
            try FileDelete(tmpPath)
            DebugLogEvent("Settings were NOT written to the script (the new copy looked incomplete)", "WARN")
        }
    }
}

SetScriptVar(&code, varName, val, isString := false) {
    formatted := isString ? '"' StrReplace(val, '"', '`"') '"' : String(val)
    safeVal   := StrReplace(formatted, "$", "$$")
    code      := RegExReplace(code, "m)^(\s*" varName "\s*:=\s*)[^;\r\n]+(.*)$", "${1}" safeVal "        ${2}", , 1)
}

ParseCompGamesList() {
    global Comp_Games_List, Comp_Game_Processes
    Comp_Game_Processes := []
    for item in StrSplit(Comp_Games_List, ",") {
        exe := Trim(item)
        if (exe != "") {
            Comp_Game_Processes.Push(exe)
        }
    }
}

ParseExcludedProcessesList() {
    global Excluded_Processes_List, Excluded_Processes
    Excluded_Processes := NeverDim.Parse(Excluded_Processes_List)
}

; Builds the live video-player / browser lists from the General tab text (blank = built-in lists)
ParseMediaBrowserLists() {
    global Media_Players_List, Browsers_List, Media_Player_Processes, Browser_Processes
    global Default_Media_Player_Processes, Default_Browser_Processes
    mp := []
    for item in StrSplit(Media_Players_List, ",") {
        exe := Trim(item)
        if (exe != "") {
            mp.Push(exe)
        }
    }
    br := []
    for item in StrSplit(Browsers_List, ",") {
        exe := Trim(item)
        if (exe != "") {
            br.Push(exe)
        }
    }
    Media_Player_Processes := (mp.Length > 0) ? mp : Default_Media_Player_Processes.Clone()
    Browser_Processes      := (br.Length > 0) ? br : Default_Browser_Processes.Clone()
}

GetMediaPlayersListText() {
    global Media_Player_Processes
    return JoinArray(Media_Player_Processes, ", ")
}

GetBrowsersListText() {
    global Browser_Processes
    return JoinArray(Browser_Processes, ", ")
}

; Tidies a typed list: commas / new lines / semicolons separate names, duplicates dropped, quotes removed
CleanExeList(txt) {
    txt := StrReplace(txt, '"', "")
    txt := StrReplace(txt, "``", "")
    for ch in ["`r`n", "`n", "`r", "`t", ";"] {
        txt := StrReplace(txt, ch, ",")
    }
    seen := Map()
    out := ""
    for item in StrSplit(txt, ",") {
        exe := Trim(item)
        key := StrLower(exe)
        if (exe = "" || seen.Has(key)) {
            continue
        }
        seen[key] := true
        out .= (out = "" ? "" : ", ") exe
    }
    return out
}

GetDefaultTrayItems() {
    return [
        { id: "pause",      enabled: true },
        { id: "auto_dim",   enabled: true },
        { id: "hdr_toggle", enabled: true },
        { id: "hdr_sdr",    enabled: false },
        { id: "refresh",    enabled: true },
        { id: "blackout",   enabled: true },
        { id: "sec_dim",    enabled: true },
        { id: "desk_hide",  enabled: true },
        { id: "presets",    enabled: true },
   ]
}

CloneTrayItems(src) {
    out := []
    for item in src {
        out.Push({ id: item.id, enabled: !!item.enabled })
    }
    return out
}

SerializeTrayItems(items) {
    parts := []
    for item in items {
        parts.Push(item.id ":" (item.enabled ? "1" : "0"))
    }
    return JoinArray(parts, ",")
}

JoinArray(arr, sep) {
    res := ""
    for idx, val in arr {
        res .= (idx > 1 ? sep : "") . val
    }
    return res
}

ParseTrayMenuConfig() {
    global Tray_Menu_Config, TrayMenuItems
    defaults := GetDefaultTrayItems()
    byId := Map()
    for d in defaults {
        byId[d.id] := d
    }

    parsed := []
    seen := Map()
    for part in StrSplit(Tray_Menu_Config, ",") {
        raw := Trim(part)
        if (raw = "") {
            continue
        }
        tokens := StrSplit(raw, ":")
        id := Trim(tokens[1])
        if !byId.Has(id) || seen.Has(id) {
            continue
        }
        en := (tokens.Length >= 2) ? (Trim(tokens[2]) != "0") : true
        parsed.Push({ id: id, enabled: en })
        seen[id] := true
    }

    for d in defaults {
        if !seen.Has(d.id) {
            parsed.Push({ id: d.id, enabled: d.enabled })
        }
    }
    TrayMenuItems := parsed
}