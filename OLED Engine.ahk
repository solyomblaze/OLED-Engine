#Requires AutoHotkey v2.0
#SingleInstance Force
; Free-spin mouse wheels (e.g. Logitech Hyper-Fast) and scrolling during startup send many wheel events per second, which
; trips AutoHotkey's runaway-hotkey warning ("71 hotkeys have been received"). Raise the limit before any hotkeys exist.
A_MaxHotkeysPerInterval := 100000
A_HotkeyInterval := 1000
; Enable Per-Monitor v2 DPI awareness before any GUI or tray icon is created
if !DllCall("SetProcessDpiAwarenessContext", "Ptr", -4, "Ptr") {
DllCall("SetProcessDPIAware")
}
;@Ahk2Exe-SetMainIcon assets\OLED Engine.ico
Persistent
ListLines False
ProcessSetPriority("BelowNormal")
; Opt out of Windows power throttling (EcoQoS) and timer coalescing so the 40-120 ms timers stay on time with Settings closed
try {
    oledThrottleCfg := Buffer(12, 0)
    NumPut("UInt", 1, oledThrottleCfg, 0)     ; Version
    NumPut("UInt", 0x5, oledThrottleCfg, 4)   ; ControlMask: EXECUTION_SPEED (0x1) | IGNORE_TIMER_RESOLUTION (0x4)
    NumPut("UInt", 0, oledThrottleCfg, 8)     ; StateMask 0 = throttling OFF for both
    DllCall("kernel32\SetProcessInformation", "Ptr", DllCall("kernel32\GetCurrentProcess", "Ptr"), "Int", 4, "Ptr", oledThrottleCfg.Ptr, "UInt", 12)
    DllCall("winmm\timeBeginPeriod", "UInt", 1)
}
SetWinDelay(-1)
SetControlDelay(-1)
; [live-fast] Live Status text refresh rate. Fast only while the Settings window is visible AND on a tab with a Live Status box.
LIVE_STATUS_FAST_MS                := 100       ; visible, on a Monitor tab (was 500)
LIVE_STATUS_TAB_MS                 := 250       ; visible, but on a tab without a Live Status box (just watches for a tab switch)
LIVE_STATUS_IDLE_MS                := 1000      ; minimized / hidden: only a cheap visibility check, no updates
LIVE_STATUS_BG_MS                  := 300       ; visible on a Monitor tab but Settings is not the active window (you are working elsewhere)
STATS_TEST_FAKE_MONITORS            := 0         ; [test] set to 2..5 to PREVIEW the Stats tab as if that many monitors were connected (layout test only, long sample numbers; 0 = off)
LIVE_FADE_MS                       := 170       ; [live-fade] length of the soft fade-in when a Live Status text changes (0 = no fade)
LIVE_FADE_START                    := 0.25      ; [live-fade] how visible the new text starts (0 = invisible, 1 = full)
LiveStatusPeriodMs                 := 0         ; period the Live Status timer is currently armed with
LiveStatusFast                     := false     ; true while the Live Status is on screen: the detection caches also shorten (see WindowContext.ahk)
#Include %A_ScriptDir%\scripts\App Automation.ahk
#Include %A_ScriptDir%\scripts\Updater.ahk
#Include scripts\TaskbarDimming.ahk
#Include scripts\NeverDim.ahk
#Include %A_ScriptDir%\scripts\SelfTest.ahk
#Include scripts\Zone Dimming.ahk
#Include scripts\PanelZones.ahk
#Include scripts\UsageStats.ahk
#Include scripts\QuickSetup.ahk
#Include scripts\StaticGuard.ahk
#Include scripts\Nebula.ahk
#Include scripts\NavRail.ahk
Browser_Dim_Fade_Ms := 350
BrowserPreviewFadeMs := 350

; ##############################################################################
; ##  @CHANGELOG  -  DEV LOG OF WHAT'S NEW / CHANGED / FIXED                   ##
; ##  (search this file for "@CHANGELOG" to jump here)                         ##
; ##############################################################################
; ------------------------------------------------------------------------------
; RELEASE 1.1.0 (next)  -  APP_VERSION below still says 1.0.0 until this is released
;   NEW   Presets section in the tray menu: switch presets quickly without opening Settings.   (separate chat, date not recorded)
;   FIX   Secondary monitors that were dimmed / blacked out MANUALLY now wake on mouse movement.   (separate chat, date not recorded)
;   FIX   Cursor flashing and desktop icons not hiding during / after a blackout - see BUILD hide-fix-4 below.   (2026-11-26)
;   CHANGE Lower background disk / CPU use - see BUILD perf-1 below.   (2026-11-26)
;   FIX   Stutter while dragging / resizing windows - see BUILD smooth-1 and smooth-2 below.   (2026-11-28)
; [tab-anim] Tab switch glide slowed from 180 to 340 ms with ease-in-out and an 8 ms timer for smoother motion.
;   FIX   Typing now wakes dimmed monitors and counts as activity for the monitor holding the active window (kb-wake).   (2026-11-28)
;   FIX   Tab glide repaints only what moved (about 60 fps); Tray Menu Items table starts with nothing selected.   (2026-11-28)
;   NEW   Optional 'Support on Ko-fi' button in Help / About (set DONATE_URL near the top).   (2026-11-28)
;   FIX   Grey / white box flashing behind the Monitor tab sliders when dragged fast (slider-box-fix: system background erase is now skipped).   (2026-11-28)
;   FIX   Monitor 2+ dim / blackout / Gentle dim snapping instantly instead of fading over the Fade Speed (extra-fade-fix: each overlay now fades on its own clock).   (2026-11-28)
;   CHANGE Tray menu: new default order with dividers between groups (Presets / Pause / Auto dim, then the do-it-now actions, then pixel refresh).   (2026-11-28)
;   CHANGE Tray "Pause Automation" is now "Pause Dimming" with a submenu: 5 min / 15 min / 30 min / 1 hour (resumes by itself; "Resume dimming now" while paused).   (2026-11-28)
;   FIX   Tray menu colour now covers the left tick / icon column too (tray-draw: rows are drawn by the script; Tray_Menu_Custom_Draw := false turns it off). Not tested on a live Windows session when written.   (2026-11-28)
;   NEW   Live Status countdown ("Dims in 12 s"): the seconds turn red once 3 s or less are left (live-red-3: the number is its own text control, see ApplyLiveStatusLines).   (2026-11-28)
;   NEW   Self-Test: the Diagnostic Report (Ctrl+Alt+H) is now a window with a "Run Self-Test" button that checks modules, settings, monitors, dim overlays, desktop icons and cursor hiding and shows PASS / FAIL for each (self-test; see scripts\SelfTest.ahk).   (2026-11-29)
;   FIX   Never Dim apps no longer stop the idle desktop-icon / cursor hide (never-dim-hide, IdleEngine.ahk). Live Status now names the app that is keeping the screen awake (e.g. "Never dim: brave.exe (running)") instead of listing every window.   (2026-11-29)
;   FIX   Monitors 2+ never auto-dimmed (or showed the Gentle heads-up) while Monitor 1 was in a manual blackout (blackout-fix, IdleEngine.ahk: RunExtraAutoDim now also runs in the blackout branch).   (2026-11-30)
;   NEW   Live Status shows the icon of the app named in the "Now:" text (live-icon).   (2026-11-30)
;   CHANGE Live Status wording tidied for every monitor: shorter delay / state text, app shown without ".exe" and with its mode in brackets, one shared separator (live-tidy).   (2026-11-30)
;   CHANGE Live Status is now an aligned grid (Now / State on the left, Dims after / Dims in on the right) with muted labels; the countdown shows only while one runs; app paths are cached (live-grid).   (2026-11-30)
;   FIX   Gentle dim now also works while a competitive game is running minimized / on the desktop (gentle-game-fix, IdleEngine.ahk: it was skipped whenever the game process existed). Live Status shows "· gentle" after the delay when it is on, and "Gentle dim" as the state during the heads-up (live-gentle).   (2026-12-01)
;   NEW   Live Status text eases in with a short fade when it changes (live-fade, LIVE_FADE_MS; 0 turns it off); refresh slows to 300 ms while Settings is not the active window (LIVE_STATUS_BG_MS).   (2026-11-30)
;   FIX   Mouse-wheel scrolling now counts as activity: it resets the idle / dim timers and wakes dimmed monitors like a click does (wheel-wake: Wake.ahk wheel hotkeys, IdleEngine.ahk, Wake.ahk FastWakePoll). Browsers no longer dim while you only scroll.   (2026-12-01)
;   NEW   Yandex Browser (browser.exe, Chromium-based) is a recognised browser: the Browser tab / toolbar dimmer and browser detection now cover it (yandex-browser). A saved browser list gets the new built-in browsers added once (SettingsStore.ahk, BrowsersListVer).   (2026-12-01)
;   NEW   More recognised browsers (more-browsers): Chromium, Waterfox, LibreWolf, Zen, Arc, Thorium, Floorp, Pale Moon, SeaMonkey, Whale, DuckDuckGo, Maxthon, QQ Browser, UC Browser, 360 Browser.   (2026-12-01)
;   FIX   Browser tab monitor choice (All monitors / Monitor 2 / ...) now works: the browser toolbar dimmer only covers browsers on the chosen monitor(s) (browser-monitor-fix, BrowserDimmer.ahk: the saved choice was never checked).   (2026-12-01)
;   NEW   Tray icon and tooltip show the dim state: Active, Gentle dim, Dimmed, Paused, Never dim. Hover the icon for the live countdown to the next dim (tray-state; the countdown is only worked out while the pointer is on the icon).   (2026-12-01)
;   NEW   Screen share / live stream detection: while an app is capturing the screen (Discord Go Live, Teams, Zoom, OBS, ...) the screens stay awake. Live Status and the tray tooltip show e.g. "Never dim: Discord (screen share)". Checkbox in Never Dim Apps (share-never-dim; NeverDim.ahk CheckShare, WindowContext.ahk IsExcludedProcessRunning).   (2026-12-01)
; ------------------------------------------------------------------------------
; BUILD smooth-2   (2026-11-28)   Settings window stutters while it is dragged
;   FIX   Dragging the Settings window runs on the script's own thread, so every timer that fired during the drag delayed it.
;         New IsScriptWindowDrag() (this thread's GUI_INMOVESIZE flag) now makes these do nothing mid-drag: DesktopClickDeselectWatch,
;         CheckIdleActivity, CheckLongIdle, LongIdleWakeWatch, FastWakePoll, CursorHideGuard, SyncSettingsLiveRefreshTimer, and the
;         1 s excluded-process re-check in IsExcludedProcessRunning (keeps its last answer).
;   KNOWN-ISSUE  Timers inside scripts\*.ahk (Zone Dimming, TaskbarDimming, PanelZones, NeverDim, App Automation) were not part of
;         this review; if the drag still stutters they need the same one-line guard.
; ------------------------------------------------------------------------------
; BUILD smooth-1   (2026-11-28)   window drag stutter
;   FIX   The all-windows video scan (GetMoviePlayingMonitors: window loop + media-session / audio-session COM calls) could land
;         in the middle of a window drag and block the script thread. It is now skipped while a drag / resize is in progress
;         (new IsWindowDragActive helper) and its cache is 1.5 s (was 0.7 s).   (where: GetMoviePlayingMonitorsCached)
;   FIX   Browser toolbar dimmer: while the browser itself is being dragged / resized its overlay is hidden at once and the
;         50 ms UI Automation + popup scans are skipped; the 500 ms browser scan is paused during any drag.   (where: BrowserChromeTick)
;   FIX   Settings window pollers (hover tooltip 80 ms, status boxes 500 ms, HDR indicators 1.5 s) do nothing during a drag.
;   KNOWN-ISSUE  Not tested on a live Windows session when written. Browser dimmer overlay now un-dims for the length of a drag by design.
; ------------------------------------------------------------------------------
; BUILD perf-1   (2026-11-26)   less background work (disk writes, display-driver queries)
;   CHANGE Settings window no longer polls the display driver (HDR state, every 750 ms) while it is minimized or hidden.
;         That poll also wiped the 5 s HDR cache, so the idle loop re-queried the driver too.   [perf-1] (where: SyncLiveHdrIndicators)
;   CHANGE HDR state is re-read from Windows every 30 s (was 5 s). Display / HDR changes are still picked up at once through
;         the display-change message and through the script's own HDR toggles.   [perf-1] (where: IsPrimaryDisplayHdrEnabled)
;   CHANGE OLED-care stats are saved every 5 minutes (was 30 s) and on exit / reload. A crash can lose at most 5 min of stats.
;         [perf-1] (where: TickOledCare)
;   CHANGE Tray tooltip text is only set when it actually changes (was every second).   [perf-1] (where: UpdateTrayRefreshVisuals)
;   TODO  Not touched on purpose: the window scan that detects playing video (GetMoviePlayingMonitors, every 0.7 s) and the
;         desktop-icon rename check (IsDesktopHoldActive). They drive auto-dim, so they cannot be limited to Settings / tray.
;         Measure first (frametime capture with the script closed vs running), then throttle if needed.
; ------------------------------------------------------------------------------
; BUILD hide-fix-4   (2026-11-26)   cursor flash + desktop icons not hiding
;   FIX   Idle hide of the cursor and desktop icons never ran while Monitor 1 was in a MANUAL
;         blackout: CheckIdleActivity returned early in that branch. It now runs the hide logic there
;         too (unless automation is paused).                      (where: CheckIdleActivity)
;   FIX   CursorHideGuard judged "is the cursor still blank?" by reading bitmap pixels. If Windows keeps
;         the replaced cursor in another format, that test always failed and the guard re-applied the
;         blank cursors again and again (visible flicker). Now it compares cursor handles, logs every
;         re-apply, and after 3 tries backs off to one try per 10 s.   (where: HideSystemCursors, CursorHideGuard)
;   FIX   The Settings colour eyedropper ended with SPI_SETCURSORS, which put the real cursors back even
;         while they were meant to be hidden. It now re-blanks them at once, and the guard stands down
;         while the eyedropper is active.                          (where: SetEyedropperSystemCursor)
;   FIX   Cursor hide/show was only re-checked every 120 ms (every 1 s during competitive games), so the
;         pointer could show on a black screen. The 40 ms wake poll now re-checks too, and a busy flag
;         stops two timers overlapping a hide/restore.             (where: FastWakePoll, UpdateCursorVisibility)
;   CHANGE Hidden desktop icons are re-asserted every 100 ms (was 500 ms) and immediately after the
;         Settings window closes.                                  (where: ICON_ENFORCE_MS, CloseSettingsGui)
;   NEW   BUILD_ID constant, printed in the startup log and in Ctrl+Alt+H; diagnostics also show how
;         often the cursor guard had to re-apply.                  (where: section 1, ShowHideDiagnostics)
;   NEW   This @CHANGELOG block.
;   KNOWN-ISSUE  Not tested on a live Windows session when written. If the flash or the icons come back,
;         turn on Debug_Log_Enabled and press Ctrl+Alt+H WHILE it is happening; send both to the next chat.
;   KNOWN-ISSUE  scripts\App Automation.ahk and scripts\Updater.ahk were not part of this review.
;
; BUILD hide-fix-3   (date not recorded; reconstructed from code comments)
;   NEW   Ctrl+Alt+H hide diagnostics.            NEW  CursorHideGuard (re-blank cursors if Windows restores them).
;   FIX   Stale rename / context-menu "hold" no longer keeps icons visible after 30 s idle.
;   CHANGE Typing no longer brings the hidden cursor back (only real mouse movement / clicks do).
;   FIX   Help cursor (32651) added to the list of cursors that get blanked.
; ------------------------------------------------------------------------------

; ##############################################################################
; ##                                                                          ##
; ##                  PART 1: DEFAULT SETTINGS (FORK DEFAULTS)                ##
; ##                                                                          ##
; ##  - Every adjustable setting is grouped below by monitor and feature.     ##
; ##  - These are only the defaults for a fresh config\settings.ini.          ##
; ##  - The Settings window saves to config\settings.ini, never to this file. ##
; ##                                                                          ##
; ##############################################################################

; ==============================================================================
; [1] MONITOR 1 (PRIMARY DISPLAY) & INTERFACE
; ==============================================================================
Primary_Auto_Enabled          := true        ; [true / false] Enable automatic Monitor 1 idle dim / blackout
OLED_HDR_SDR_Mode_Enabled     := true        ; [true / false] true = Separate HDR & SDR profiles, false = Unified profile
Active_HDR_Mode               := false        ; [true / false] Tracks / sets Monitor 1 HDR vs SDR display output state
Comp_Game_Auto_SDR_Enabled    := true        ; [true / false] Switch Monitor 1 to SDR when a competitive game starts
Primary_Dim_Percent           := 100        ; [Percent 0-100] SDR / Unified dim level (100 = pure #000000 blackout, 0 = off)
Primary_HDR_Dim_Percent       := 100        ; [Percent 0-100] HDR dim level (100 = pure #000000 blackout, 0 = off)
Primary_Fade_Ms               := 757        ; [Milliseconds] Smooth fade speed for Monitor 1 (0 = instant)

; --- Display Care, Sounds, Theme & Debug Log ---
UI_Dark_Mode                  := true        ; [true / false] true = Dark Mode, false = Light Mode
Debug_Log_Enabled             := false        ; [true / false] Default OFF; write live state/context/HDR/dim telemetry to log file
Debug_Log_Path                := ""        ; [File path] Custom log file path (blank = logs\debug.log next to the app)
Sound_Volume_Step             := 1        ; 0, 1, 2, 3 (4 click positions total)
UI_Custom_Color               := "000000"        ; [Blank or RRGGBB hex] Custom background color for the menu / Settings UI (blank = plain Dark or Light mode)
UI_Accent_Mode                := "custom"        ; ["windows" / "custom"] windows = follow the Windows accent color
UI_Backdrop                   := "none"        ; ["none" / "mica" / "micaalt" / "acrylic"] Windows 11 (22H2+) window material for the menu / Settings UI. While it is on, the window background comes from the material and the custom background color is not used.
UI_Accent_Color               := "00C4C4"        ; [RRGGBB hex] used when UI_Accent_Mode is "custom"
OLED_Refresh_Reminder_Enabled := false        ; [true / false] Optional toggle for manual OSD pixel refresh reminders
OLED_Refresh_Reminder_Days    := 7        ; [Days] Days part of reminder interval
OLED_Refresh_Reminder_Hours   := 0        ; [Hours] Hours part of reminder interval
OLED_Refresh_Reminder_Minutes := 0        ; [Minutes 0-59] Minutes part of reminder interval
OLED_Refresh_Popup_Monitor    := 2        ; [Monitor 1-5] Target monitor for pixel refresh popup (defaults to main monitor)
OLED_Refresh_Alert_Style      := "Popup"        ; ["Popup" / "Notification"] Alert mode for pixel refresh reminder
OLED_Refresh_Popup_Sound      := "Calm Rise"        ; ["None" / "Soft Chime" / "Gentle Bell" / "Glass Drop" / "Calm Rise" / "Calm Fall" / "Windows Default" / "Windows Notify" / "Windows Ding"] Sound for the Popup alert

Dim_Sound_Enabled             := false        ; [true / false] Play a sound when a monitor dims or blacks out
Wake_Sound_Enabled            := false        ; [true / false] Play a sound when a monitor wakes
Dim_Sound_Name                := "Gentle Bell"        ; [Sound name, same list as above] Sound played on dim / blackout
Wake_Sound_Name               := "Calm Rise"        ; [Sound name, same list as above] Sound played on wake
; --- Monitor 1 SDR / Unified Idle Delays ---
Primary_SDR_Desktop_Sec       := 90        ; [Seconds] Monitor 1 idle delay on Desktop
Primary_SDR_Normal_Sec        := 35        ; [Seconds] Monitor 1 idle delay in Standard Games
Primary_SDR_Comp_Sec          := 90        ; [Seconds] Monitor 1 idle delay in Competitive Games
Primary_SDR_Paused_Sec        := 10        ; [Seconds] Monitor 1 idle delay when a Video is PAUSED

; --- Monitor 1 HDR Idle Delays (Used when Separate HDR & SDR Profiles is ON and in HDR) ---
Primary_HDR_Desktop_Sec       := 90        ; [Seconds] Monitor 1 idle delay on Desktop in HDR
Primary_HDR_Normal_Sec        := 23        ; [Seconds] Monitor 1 idle delay in Standard Games in HDR
Primary_HDR_Comp_Sec          := 23        ; [Seconds] Monitor 1 idle delay in Competitive Games in HDR
Primary_HDR_Paused_Sec        := 10        ; [Seconds] Monitor 1 idle delay when a Video is PAUSED in HDR

; ==============================================================================
; [2] ADDITIONAL MONITORS (PER-MONITOR DELAYS, DIM LEVELS & HDR PROFILES)
; ==============================================================================
; --- Monitor 2 ---
Extra_Auto_Enabled            := false        ; [true / false] Enable automatic idle dim / blackout on Monitor 2
Extra_HDR_SDR_Mode_Enabled    := false        ; [true / false] true = Separate HDR & SDR profiles (when HDR supported), false = Unified
Extra_Comp_Game_Auto_SDR      := false        ; [true / false] Switch Monitor 2 to SDR when a competitive game starts
Extra_Dim_Percent             := 73        ; [Percent 0-100] Monitor 2 SDR / Unified dim level (100 = pure #000000 blackout)
Extra_HDR_Dim_Percent         := 73        ; [Percent 0-100] Monitor 2 HDR dim level (100 = pure #000000 blackout)
Extra_Fade_Ms                 := 653        ; [Milliseconds] Smooth fade speed for Monitor 2 (0 = instant)
Extra_SDR_Desktop_Sec         := 15        ; [Seconds] Monitor 2 SDR idle delay on Desktop
Extra_SDR_Normal_Sec          := 13        ; [Seconds] Monitor 2 SDR idle delay in Standard Games
Extra_SDR_Comp_Sec            := 8        ; [Seconds] Monitor 2 SDR idle delay in Competitive Games
Extra_SDR_Paused_Sec          := 10        ; [Seconds] Monitor 2 SDR idle delay when a Video is PAUSED
Extra_HDR_Desktop_Sec         := 15        ; [Seconds] Monitor 2 HDR idle delay on Desktop in HDR
Extra_HDR_Normal_Sec          := 5        ; [Seconds] Monitor 2 HDR idle delay in Standard Games in HDR
Extra_HDR_Comp_Sec            := 5        ; [Seconds] Monitor 2 HDR idle delay in Competitive Games in HDR
Extra_HDR_Paused_Sec          := 10        ; [Seconds] Monitor 2 HDR idle delay when a Video is PAUSED in HDR
Extra_Game_Carryover_Enabled  := true        ; [true / false] true = Monitors 2-5 use their Game delays while a game runs on ANOTHER monitor (their Live Status says so); false = every monitor only uses its own window

; --- Monitor 3 ---
Mon3_Auto_Enabled             := false        
Mon3_HDR_SDR_Mode_Enabled     := false        
Mon3_Comp_Game_Auto_SDR       := false        
Mon3_Dim_Percent              := 73        
Mon3_HDR_Dim_Percent          := 73        
Mon3_Fade_Ms                  := 300        
Mon3_SDR_Desktop_Sec          := 15        
Mon3_SDR_Normal_Sec           := 5        
Mon3_SDR_Comp_Sec             := 5        
Mon3_SDR_Paused_Sec           := 10        
Mon3_HDR_Desktop_Sec          := 15        
Mon3_HDR_Normal_Sec           := 5        
Mon3_HDR_Comp_Sec             := 5        
Mon3_HDR_Paused_Sec           := 10        

; --- Monitor 4 ---
Mon4_Auto_Enabled             := false        
Mon4_HDR_SDR_Mode_Enabled     := false        
Mon4_Comp_Game_Auto_SDR       := false        
Mon4_Dim_Percent              := 73        
Mon4_HDR_Dim_Percent          := 73        
Mon4_Fade_Ms                  := 300        
Mon4_SDR_Desktop_Sec          := 15        
Mon4_SDR_Normal_Sec           := 5        
Mon4_SDR_Comp_Sec             := 5        
Mon4_SDR_Paused_Sec           := 10        
Mon4_HDR_Desktop_Sec          := 15        
Mon4_HDR_Normal_Sec           := 5        
Mon4_HDR_Comp_Sec             := 5        
Mon4_HDR_Paused_Sec           := 10        

; --- Monitor 5 ---
Mon5_Auto_Enabled             := false        
Mon5_HDR_SDR_Mode_Enabled     := false        
Mon5_Comp_Game_Auto_SDR       := false        
Mon5_Dim_Percent              := 73        
Mon5_HDR_Dim_Percent          := 73        
Mon5_Fade_Ms                  := 300        
Mon5_SDR_Desktop_Sec          := 15        
Mon5_SDR_Normal_Sec           := 5        
Mon5_SDR_Comp_Sec             := 5        
Mon5_SDR_Paused_Sec           := 10        
Mon5_HDR_Desktop_Sec          := 15        
Mon5_HDR_Normal_Sec           := 5        
Mon5_HDR_Comp_Sec             := 5        
Mon5_HDR_Paused_Sec           := 10        

; ==============================================================================
; [3] DESKTOP ICONS, CURSOR & STARTUP
; ==============================================================================
Desktop_Hide_Enabled          := true        ; [true / false] Hide desktop icons on idle
Cursor_Hide_Enabled           := true        ; [true / false] Hide the mouse cursor on idle
Desktop_Idle_Sec              := 10        ; [Seconds] Idle delay before hiding cursor & fading desktop icons
Icon_Fade_Ms                  := 892        ; [Milliseconds] Smooth fade speed for desktop icons (0 = instant)
Start_With_Windows            := false        ; [true / false] Launch automatically when signing in to Windows
Start_Minimized               := false        ; [true / false] Start silently in the system tray without opening Settings
Hide_Tray_Icon                := false        ; [true / false] Hide the tray icon. Open Settings with its hotkey (default Left Ctrl+Left Alt+S) instead

; ==============================================================================
; [4] COMPETITIVE GAMES & NEVER-DIM EXCLUSIONS LIST
; ==============================================================================
Comp_Games_List               := "RainbowSix.exe"        ; [Comma-separated .exe names]
Excluded_Processes_List       := ""        ; [Comma-separated .exe names] Pause auto-dim/blackout while any listed process is running

; ==============================================================================
; [5] TRAY MENU ORDER & VISIBILITY (Settings & Exit are fixed; IDs: pause, auto_dim, hdr_toggle, hdr_sdr, refresh, blackout, sec_dim, desk_hide, presets, edit, reload)
; ==============================================================================
Tray_Menu_Config              := "presets:1,pause:1,auto_dim:1,blackout:1,sec_dim:1,desk_hide:1,hdr_toggle:1,hdr_sdr:0,refresh:1"        ; [Ordered comma-separated item:enabled(1/0)]
Tray_Menu_Custom_Draw         := true        ; [true / false] true = the tray menu is drawn by the script so the custom colour also covers the left tick / icon column (only with a custom colour set). Set false if the menu ever looks wrong

; ==============================================================================
; [6] PER-MONITOR HOTKEYS (BLANK = DISABLED; RESPECTS EACH MONITOR'S DIM LEVEL)
; ==============================================================================
Mon1_Hotkey                   := "Insert"        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 1
Mon2_Hotkey                   := "PgUp"        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 2
Mon3_Hotkey                   := ""        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 3
Mon4_Hotkey                   := ""        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 4
Mon5_Hotkey                   := ""        ; [AHK Hotkey] Toggle Dim / Blackout on Monitor 5
Util_CursorRestore_Hotkey     := ""        ; [AHK Hotkey] Custom Restore Cursor shortcut (blank = Left Ctrl+Left Alt+C)
Util_Diagnostics_Hotkey       := ""        ; [AHK Hotkey] Custom Diagnostic Report shortcut (blank = Left Ctrl+Left Alt+H)
Util_DevReload_Hotkey         := ""        ; [AHK Hotkey] Custom Reload Script shortcut (blank = Left Ctrl+Left Alt+R)
Util_Peek_Hotkey              := ""        ; [AHK Hotkey] Peek: HOLD to undim every screen, release to dim again at once (blank = off)
Util_ToggleAll_Hotkey         := ""        ; [AHK Hotkey] Toggle Dim / Blackout on ALL monitors with one key (blank = off)
Util_OpenSettings_Hotkey      := ""        ; [AHK Hotkey] Custom Open Settings shortcut (blank = Left Ctrl+Left Alt+S). Works while the tray icon is hidden
UtilityHkCtrls                := Map()

; ==============================================================================
; [6b] LONG-IDLE DISPLAY OFF, ADMIN & PRESETS (managed on the Presets tab)
; ==============================================================================
; These are saved by the Presets tab into <script>.presets.ini, which overrides these defaults at startup.
Taskbar_AutoHide_Enabled      := false
LongIdle_Off_Enabled          := false
LongIdle_Off_Min              := 10
LongIdle_Off_Monitors         := "all"        ; "all" or a comma list of monitor numbers (for example 1,3) that the long-idle display-off applies to
longIdleDdcOff                := Map()        ; monitors this script switched off through DDC/CI (monitor number -> failed wake attempts)
longIdleOffTick               := 0
Run_As_Admin                  := false
Presets                       := []
presetActiveIdx               := 0
presetCacheTick               := 0
presetPinned                  := ""        ; preset switched on by hand from the Presets tab (session only)
TrayPresetsMenu               := Menu()    ; Presets submenu of the tray menu
TrayHideMenu                  := Menu()    ; Hide Cursor / Desktop Icons submenu of the tray menu
TrayPauseMenu                 := Menu()    ; Pause Dimming submenu of the tray menu (5 min / 15 min / 30 min / 1 hour)
pauseResumeAtTick             := 0         ; A_TickCount when a timed pause ends itself (0 = no timed pause running)
TrayOdTexts                   := []        ; text / kind of every tray menu row the script draws itself (see TrayOdDraw)
presetFgExe                   := ""        ; last known focused program, used by focus-only presets
originalTaskbarAutoHide       := ""
taskbarChangedByScript        := false
PresetsIniPath                := ""

; ==============================================================================
; [6c] BROWSER TABS & TOOLBAR DIMMER (managed on the Browser tab, saved in the presets ini)
; ==============================================================================
Browser_Dim_Enabled           := true
Browser_Dim_Percent           := 100        ; 0-100 (100 = pure black)
Browser_Dim_Delay_Sec         := 4
Browser_Dim_VideoOnly         := false
Browser_Dim_FallbackH         := 90         ; no longer used: the fallback height box is built and saved by Zone Dimming (shown on the top row of the Browser tab)
BrowserOverlays               := Map()
BrowserPreviewUntil           := 0
BrowserPreviewPct             := 100
BrowserPreviewH               := 90
BrowserScanTick               := 0
Browser_Dim_UseUIA            := false      ; true = ask Windows UI Automation which control has focus. Can lag / freeze the browser - leave OFF
BrowserUi                     := ""         ; controls of the Browser tab while Settings is open

; ==============================================================================
; [7] RECOGNIZED VIDEO PLAYERS & BROWSERS (editable on the General tab; blank = built-in list)
; ==============================================================================
Media_Players_List            := "mpc-hc64.exe, mpc-hc.exe, mpc-be64.exe, mpc-be.exe, stremio.exe, vlc.exe, mpv.exe, potplayermini64.exe, potplayermini.exe, kodi.exe, plex.exe, plexhtpc.exe, ApplicationFrameHost.exe"        ; [Comma-separated .exe names] Video players (blank = built-in list below)
Browsers_List                 := "chrome.exe, msedge.exe, firefox.exe, brave.exe, opera.exe, vivaldi.exe, browser.exe, chromium.exe, waterfox.exe, librewolf.exe, zen.exe, arc.exe, thorium.exe, floorp.exe, palemoon.exe, seamonkey.exe, whale.exe, duckduckgo.exe, maxthon.exe, qqbrowser.exe, ucbrowser.exe, 360chrome.exe"        ; [Comma-separated .exe names] Browsers (blank = built-in list below)

Media_Player_Processes := [
    "mpc-hc64.exe", "mpc-hc.exe", "mpc-be64.exe", "mpc-be.exe",
    "stremio.exe", "vlc.exe", "mpv.exe",
    "potplayermini64.exe", "potplayermini.exe",
    "kodi.exe", "plex.exe", "plexhtpc.exe", "ApplicationFrameHost.exe"
]

Browser_Processes := [
    "chrome.exe", "msedge.exe", "firefox.exe", "brave.exe", "opera.exe", "vivaldi.exe", "browser.exe",    ; browser.exe = Yandex Browser
    "chromium.exe", "waterfox.exe", "librewolf.exe", "zen.exe", "arc.exe", "thorium.exe", "floorp.exe", "palemoon.exe", "seamonkey.exe", "whale.exe", "duckduckgo.exe", "maxthon.exe", "qqbrowser.exe", "ucbrowser.exe", "360chrome.exe"
]

; Built-in lists kept aside so a blank box on the General tab can always fall back to them
Default_Media_Player_Processes := Media_Player_Processes.Clone()
Default_Browser_Processes      := Browser_Processes.Clone()

; ##############################################################################
; ##                                                                          ##
; ##            PART 2: INTERNAL SCRIPT ENGINE (NO NEED TO EDIT)              ##
; ##                                                                          ##
; ##############################################################################

; ==============================================================================
; 1. CONSTANTS & DERIVED RUNTIME VALUES
; ==============================================================================
APP_VERSION           := "2.4.0"
BUILD_ID              := "browser-1"   ; dev build name, keep in step with the newest @CHANGELOG entry
MAX_MONITORS          := 8
ExtraDynamicMonCfg    := Map()

; ---- Folder layout: everything the app creates lives in one of these folders next to the exe / script ----
;   config\    settings.ini, presets, OLED-care stats
;   logs\      errors.log, debug log
;   backups\   manual backups; backups\auto\ holds the script copies made on every save
;   updates\   temporary staging area used by the updater
ConfigDir             := A_ScriptDir "\config"
LogsDir               := A_ScriptDir "\logs"
BackupsDir            := A_ScriptDir "\backups"
UpdatesDir            := A_ScriptDir "\updates"
IniPath               := ConfigDir "\settings.ini"
SETTINGS_IN_SCRIPT    := false   ; [fork] false = the .ahk keeps every setting in config\settings.ini like the .exe does, and never rewrites its own source (Part 1 above is only the defaults)

InitAppDirectoriesAndAssets()
LoadSettingsFromIni()

TaskbarDimming.Init()
StaticGuardCtl.Init()    ; [fork] automatic static-element dimming (scripts\StaticGuard.ahk, runs in its own process)
NebulaCtl.Init()         ; [fork] "Porfelhő": a moving dust cloud instead of plain black (scripts\Nebula.ahk, own process)

ZoneDimming.Init(
    BrowserLivePreview,
    BrowserChromeApplySettings,
    (monIdx) => (monIdx = MonitorGetPrimary() ? Primary_Auto_Enabled : !!GetExtraMonSetting(monIdx, "Auto"))
)

PanelZones.Init(MarkSettingsDirty)

if !IsSet(RING_LOG_MAX) {
    RING_LOG_MAX := 50
}
if !IsSet(RingLogBuffer) {
    RingLogBuffer := []
}
ScriptBasePath        := ConfigDir "\OLED Engine"
ErrorLogPath          := LogsDir "\errors.log"
CareStateIniPath      := ScriptBasePath . ".oledcare.ini"
DefaultDebugLogPath   := LogsDir "\debug.log"
StartupRegKey         := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
StartupRegValueName   := "OLEDEngine"

Primary_Dim_Alpha     := Round(Max(0, Min(100, Primary_Dim_Percent)) * 2.55)
Primary_HDR_Dim_Alpha := Round(Max(0, Min(100, Primary_HDR_Dim_Percent)) * 2.55)
Extra_Dim_Alpha       := Round(Max(0, Min(100, Extra_Dim_Percent)) * 2.55)
Extra_HDR_Dim_Alpha   := Round(Max(0, Min(100, Extra_HDR_Dim_Percent)) * 2.55)
Comp_Game_Processes   := []
Excluded_Processes    := []
Never_Dim_On_Share    := true    ; [share-never-dim] an app that is sharing the screen / live streaming counts as a Never Dim app (checkbox in Never Dim Apps, saved to settings.ini)
try Never_Dim_On_Share := (IniRead(IniPath, "NeverDim", "OnShare", "1") != "0")
Share_Fullscreen_Apps := "discord.exe, discordptb.exe, discordcanary.exe, vesktop.exe, root.exe, teams.exe, ms-teams.exe, zoom.exe, ciscocollabhost.exe, slack.exe, skype.exe, obs64.exe, parsec.exe, anydesk.exe, teamviewer.exe"    ; [share-fullscreen] while one of these is FULLSCREEN the screens stay awake (needs the Never dim during screen share checkbox); add your own .exe names, comma separated
TrayMenuItems         := []
RegisteredHotkeysList := []
MANUAL_WAKE_GRACE_MS  := 750     ; Post-toggle grace window before a manual dim can be woken by activity
MONITOR_HOTKEY_QUIET_MS := 1000  ; After a Monitor dim / wake hotkey, its own key presses must not wake the other monitors
lastMonitorHotkeyTick := 0
MANUAL_WAKE_MOVE_PX   := 8       ; Cursor travel (px) from the toggle anchor that counts as interaction
PRIMARY_POSTDIM_MS    := 150     ; Settle window after Monitor 1 auto-dims before it may wake again
PRIMARY_REDIM_MS      := 1500    ; Minimum time after a wake before Monitor 1 may auto-dim again (stops dim/wake bouncing)
WAKE_FADE_MS          := 120     ; [wake-fast] Waking fades back in at most this long (dimming keeps the slower Fade Speed you set)
DONATE_URL            := ""    ; [donate] empty = no Support button in Help / About (own build)
BUGREPORT_URL         := "https://github.com/solyomblaze/OLED-Engine/issues/new/choose"    ; [bugs] GitHub issues page opened by the Report a Bug button in Help / About
FEATUREREQ_URL        := "https://github.com/solyomblaze/OLED-Engine/issues/new/choose"    ; [features] same issue template picker as the bug button; the Submit a Feature button in Help / About opens it (pick "Feature request" there)
GENTLE_LEAD_MS        := 4000    ; [gentle] How long before a full auto-dim the Gentle pre-dim starts (never more than half the idle delay)
GENTLE_LEVEL          := 0.45    ; [gentle] The pre-dim drops to this share of the monitor's dim level
DISPLAY_SETTLE_MS     := 1500    ; Settle window after a display / HDR topology change
ICON_ENFORCE_MS       := 100     ; How often hidden desktop icons get re-asserted if Explorer shows them again [hide-fix-4: was 500]

                                 ; Wake hooks (must exist before anything calls SyncWakeHooks during startup)
wakeHookInitX         := 0
wakeHookInitY         := 0


GentleTip(monLabel) {
    return "Gentle dim: a few seconds before " monLabel " dims fully, the screen drops partway as a heads-up. Move the mouse and it comes straight back, so nothing is lost. Works with Auto dim, so it is only available while Auto dim is on."
}

SameKeySet(a, b) {
    if (a.Count != b.Count) {
        return false
    }
    for k, _ in a {
        if !b.Has(k) {
            return false
        }
    }
    return true
}

; [wake-all] "Wake all monitors" checkbox, one per monitor tab. They all mirror each other: ticking one ticks / unticks the rest,
; and Apply saves the shared value. Sits at the top right, to the right of the Wake dropdown.
WakeAllChecks() {
    static arr := []
    return arr
}
AddWakeAllCheckbox(g, lay, darkMode, reset := false) {
    arr := WakeAllChecks()
    if reset {
        arr.Length := 0
    }
    chk := g.AddCheckbox("x" (lay.bx + lay.bw - 8 - 124) " y45 w124 h23 Checked" GetWakeAllMonitors(), "All monitors")
    StyleControlTheme(chk, darkMode)
    RegisterTip(chk, "When ticked, moving or clicking the mouse (as set in each monitor's Wake dropdown) wakes ALL dimmed monitors, not only the one the cursor is on. This setting is shared: it is the same on every monitor tab. Takes effect with Apply.")
    chk.OnEvent("Click", SyncWakeAllChecks)
    arr.Push(chk)
    return chk
}
SyncWakeAllChecks(src, *) {
    v := src.Value
    for c in WakeAllChecks() {
        if (c.Hwnd != src.Hwnd) {
            try c.Value := v
        }
    }
    MarkSettingsDirty()
}

; Builds the "Wake: [Move | Click | Move + Click]" control on a monitor tab (identical on every tab)
AddWakeDropdown(g, lay, darkMode, monIdx, monLabel) {
    ddlW := 104
    lblW := 44
    ddlX := lay.bx + lay.bw - 8 - 124 - 6 - ddlW    ; [wake-all] leaves room on the right for the "All monitors" checkbox
    lbl := g.AddText("x" (ddlX - lblW - 4) " y45 h23 w" lblW " Right +0x200 +0x100", "Wake:")
    StyleControlTheme(lbl, darkMode)
    ddl := g.AddDropDownList("x" ddlX " y45 w" ddlW " Choose" GetWakeMode(monIdx), ["Move", "Click", "Move + Click"])
    StyleControlTheme(ddl, darkMode)
    RegisterTip(ddl, "What wakes a dimmed " monLabel ": mouse movement, a left/right click, or both. Only input while the cursor is on this monitor counts.")
    ddl.OnEvent("Change", MarkSettingsDirty)
    return ddl
}
      
ParseCompGamesList()
ParseExcludedProcessesList()
ParseMediaBrowserLists()
ParseTrayMenuConfig()
SyncStartupRegistry(Start_With_Windows)
OLED_Refresh_Popup_Sound := NormalizeSoundName(OLED_Refresh_Popup_Sound)    ; old names (Chime, Ding...) map to the new gentle sounds
Dim_Sound_Name           := NormalizeSoundName(Dim_Sound_Name)
Wake_Sound_Name          := NormalizeSoundName(Wake_Sound_Name)

; ==============================================================================
; 2. RUNTIME STATE, CARE, STATS, OVERLAYS & TIMERS
; ==============================================================================
isAutomationPaused                 := false
isPeekActive                       := false    ; [peek] true while the Peek key is held
peekSavedPrimary                   := 0        ; [peek] Monitor 1 overlay target before the peek
peekSavedExtra                     := 0        ; [peek] Monitor 2-5 overlay target before the peek
isSessionLocked                    := false
scriptStartTick                    := A_TickCount
lastDebugStateSig                  := ""

isManualBlackoutOn                 := false
isManualPrimaryDimOn               := false
isAutoPrimaryDimmed                := false
isTestingPrimaryDim                := false
currentPrimaryAlpha                := 0
targetPrimaryAlpha                 := 0
primaryFadeActive                  := false
primaryFadeFrom                    := 0
primaryFadeStartTick               := 0
primaryFadeMs                      := 1
primaryLastWakeTick                := 0
primaryLastWakeWhy                 := ""
primaryDimLogTick                  := 0
primaryPreDimAlpha                 := 0        ; [gentle] alpha of Monitor 1's pre-dim while it is showing (0 = none)

oledActiveMsSinceRefresh           := 0
primaryDimmedMs                    := 0
primaryUndimmedMs                  := 0
secondaryDimmedMs                  := 0
secondaryUndimmedMs                := 0
primaryWakeCount                   := 0
secondaryWakeCount                 := 0
primaryDimBlackoutTriggers         := 0
secondaryDimBlackoutTriggers       := 0
wasPrimaryDimOrBlackoutStat        := false
wasSecondaryDimStat                := false
lastOledCareTick                   := A_TickCount
lastRefreshPromptTick              := 0
pendingRefreshReminder             := false
RefreshPromptGui                   := ""

isCursorIdleHidden                 := false
areCursorsHidden                   := false
blankCursorHandles                 := Map()          ; [hide-fix-4] cursor id -> handle Windows reported right after we blanked it (CursorHideGuard compares against it)
eyedropperCursorActive             := false          ; [hide-fix-4] true while the Settings colour eyedropper owns the system cursors
cursorGuardReapplyCount            := 0
desktopLvHwndCache                 := 0              ; [hide-fix-5] last desktop list view handle found (used by the WinEvent hook)
iconWinEventHook                   := 0              ; [hide-fix-5]
iconWinEventCb                     := 0              ; [hide-fix-5]
lastIconAlphaMismatchTick          := 0              ; [hide-fix-5]              ; [hide-fix-4] how many times CursorHideGuard had to re-blank the cursors (shown in Ctrl+Alt+H)

areDesktopIconsHidden              := false
currentIconAlpha                   := 255
CursorHideChkCtrl                  := ""
targetIconAlpha                    := 255
activeIconFadeStep                 := 15

isAutoExtraDimmed                  := false
isManualExtraDimOn                 := false
isTestingExtraDim                  := false
manualExtraStartTick               := 0
currentExtraAlpha                  := 0
targetExtraAlpha                   := 0
manualExtraMonSet                  := Map()
extraMonDimmedSet                  := Map()
extraMonPreDimSet                  := Map()    ; [gentle] other monitors currently showing their pre-dim
extraMonLastActiveTick             := Map()

manualPrimaryStartTick             := 0
manualExtraMonStartTick            := Map()
manualExtraMonAnchorPt             := Map()
primaryAutoDimTick                 := 0
lastDisplayChangeTick              := 0
lastPrimaryRealInputTick           := 0
lastCursorInputTick                := A_TickCount
lastCursorMoveTick                 := A_TickCount    ; last REAL mouse move / click (drives the cursor-hide timer; typing and background input do not count)
cursorAnchorX                      := -99999
cursorAnchorY                      := -99999
lastIconEnforceTick                := 0
primaryFadeTimerFn                 := StepPrimaryOverlayFade
iconFadeTimerFn                    := StepDesktopIconFade
extraFadeTimerFn                   := ""
extraFadeProgress                  := 1.0
CareTabIdx                         := 0
manualPrimaryAnchorX                    := -99999
manualPrimaryAnchorY                    := -99999

lastPrimaryActiveTick              := A_TickCount
lastDesktopIconActiveTick          := A_TickCount
lastExtraActiveTick                := A_TickCount
wasOnExtraMonitor                  := false
prevTimeIdle                       := A_TimeIdle
prevLButtonDown                    := false
lastWheelTick                      := 0    ; [wheel-wake] A_TickCount of the last physical mouse-wheel tick (set by the wheel hotkeys in Wake.ahk)
prevRButtonDown                    := false
lastMouseX                         := -99999
lastMouseY                         := -99999
lastGamepadPackets                 := [0, 0, 0, 0]

cachedDisplayTopo                  := ""
lastDisplayTopoTick                := 0
cachedHdrState                     := QueryWindowsPrimaryHdrState()
Active_HDR_Mode                    := cachedHdrState
lastHdrCheckTick                   := A_TickCount
isTogglingHdr                      := false
wwasCompGameRunning                 := false
switchedToSdrForCompGame           := false
wasCompGameForDebug                := false
DebugLogChkCtrl                    := ""
cachedCompRunning                  := false
lastCompCheckTick                  := 0
cachedExcludedRunning              := false
lastExcludedCheckTick              := 0
lastConnectedMonitorCount          := GetDetectedMonitorCount()

ExtraDimmerGuis                    := []
SettingsGui                        := ""
SettingsTabsCtrl                   := ""
SectionBoxTitles                   := Map()
SettingsTabDefaultBanner           := Map()
SettingsTabTipMap                  := Map()
SettingsApplyBtn                   := ""
SettingsHintCtrl                   := ""
SettingsLastBannerText             := ""
SettingsActiveTab                  := 1
ReleaseNotesGui                    := ""
HdrSwitchMap                       := Map()
CareUiRefs                         := Map()
StatsPromptGui                     := ""
StatsTimerActive                   := false
StatsTabRefs                        := ""       ; Settings > Stats tab labels refreshed by StatsTabLiveTick (live while that tab is on screen)

HoverTipMap                        := Map()
GroupTitleTips                     := []
LiveStatusRefs                     := []        ; Live Status boxes on the Monitor tabs (refreshed once a second while Settings is open)
LiveFadeMap                         := Map()     ; hwnd of a Live Status text that is fading in -> its current visibility 0..1 (read by OnCtlColor)
LiveFadeStart                       := Map()     ; hwnd -> tick the fade started
LiveMutedMap                        := Map()     ; hwnd of a Live Status label -> true (painted muted by OnCtlColor)
LiveCountdownRedMap                := Map()     ; hwnd of a Live Status countdown ("12 s") -> true while it is 3 s or less (painted red by OnCtlColor)
lastHoveredKey                     := ""
dragTraySourceRow                  := 0
dragTrayHighlightRow               := 0
isDraggingTrayRow                  := false
trayListViewCtrl                   := ""
trayDraftRef                       := []
trayRefreshFn                      := ""

ThemeBgRgb                         := 0
ThemeSurfaceRgb                    := 0
ThemeTextRgb                       := 0xFFFFFF
ThemeMutedRgb                      := 0xB0B0B0
ThemeDisabledRgb                   := 0x777777
ThemeBorderRgb                     := 0x555555
ThemeAccentRgb                     := ""
; --- Look & feel switches for the Settings window (set any to false to go back to the old look) ---
SectionTitleHwnds                  := Map()
UI_Modern_Look                     := true     ; EXPERIMENT: calmer colors, borderless pill tabs, accent headings (false = old look)
UI_Flat_Tabs                       := true     ; true = no square frame around the tab pages (matches the rounded tabs)
UI_Soft_Look                       := true     ; true = softer, thinner outlines on tabs and group boxes
UI_Smooth_Paint                    := false    ; true = double-buffered window painting. Known to hide / flicker the tab contents, keep OFF
ThemeRebuilding                    := false
ColorDialogOpen                    := false
ThemeBackdropActive                := false    ; true while Mica / Mica Alt / Acrylic is applied (window background paints black = see-through)
ThemeReapplyPending                := false
; Safe start: hold Shift while launching, or run with /safe, to force the plain window style (no Mica / Acrylic)
safeStart := GetKeyState("Shift", "P")
for arg in A_Args {
    if (arg = "/safe" || arg = "--safe")
        safeStart := true
}
if safeStart
    UI_Backdrop := "none"
RefreshThemeColors()                ; builds the Dark / Light / custom-color palette used by every window

currentTrayBadgeState              := -1
trayHoverActive                    := false    ; [tray-state] the pointer is on the tray icon (set by the hover message, cleared by TrayStateWatch)
trayHoverTick                      := 0
trayTipStale                       := false    ; [tray-state] the shell shows a hover tooltip that SetTrayTip's cache does not know about
currentTrayDimState                := -1    ; [tray-state] 0 Active, 1 Gentle dim, 2 Dimmed, 3 Paused, 4 Never dim
hActiveTrayIcon                    := 0
hMenuAlertIcon                     := 0
hMinimalMonitorIcon                := CreateMinimalistMonitorIcon(0)

if hMinimalMonitorIcon {
    try TraySetIcon("HICON:" hMinimalMonitorIcon)
}

LoadOledCareState()
ResetAllIdleTimers()

RestoreDesktopIconsImmediate()
RestoreSystemCursors()
SetTimer(DesktopClickDeselectWatch, 30)    ; clears the icon selection when empty desktop space is clicked (see-through icon list)

initPt := Buffer(8, 0)
if DllCall("GetCursorPos", "Ptr", initPt.Ptr) {
    lastMouseX        := NumGet(initPt, 0, "Int")
    lastMouseY        := NumGet(initPt, 4, "Int")
    wasOnExtraMonitor := IsPointOnExtraMonitor(lastMouseX, lastMouseY)
}

PrimaryOverlayGui := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x20 +E0x80000", "")
PrimaryOverlayGui.BackColor := "000000"

RegisterAllMonitorHotkeys()
RegisterSessionLockHook()

OnError(OnScriptRuntimeError)
OnMessage(0x007E, OnDisplayOrPowerChange)
OnMessage(0x0218, OnDisplayOrPowerChange)
OnMessage(0x02B1, OnSessionChangeMsg)
OnMessage(0x0138, OnCtlColor)           ; WM_CTLCOLORSTATIC
OnMessage(0x0133, OnCtlColor)           ; WM_CTLCOLOREDIT
OnMessage(0x0134, OnCtlColor)           ; WM_CTLCOLORLISTBOX
OnMessage(0x0135, OnCtlColor)           ; WM_CTLCOLORBTN
OnMessage(0x0200, OnMouseMoveMsg)       ; WM_MOUSEMOVE
OnMessage(0x002C, TrayOdMeasure)           ; WM_MEASUREITEM  (tray menu rows drawn by the script, see "TRAY MENU: CUSTOM DRAWING")
OnMessage(0x002B, TrayOdDraw)              ; WM_DRAWITEM
OnMessage(0x0404, OnTrayIconMsg)        ; tray icon clicks (refreshes the Presets submenu right before the menu opens)
OnMessage(0x0232, OnSettingsExitSizeMove)   ; WM_EXITSIZEMOVE: re-apply the backdrop after the Settings window moved to another monitor
OnMessage(0x0231, OnSettingsEnterSizeMove)  ; WM_ENTERSIZEMOVE: remember the Settings window is being dragged (backdrop swap waits for the drop)
OnMessage(0x02E0, OnSettingsDpiChanged)     ; WM_DPICHANGED: the window landed on a monitor with another scale
OnMessage(0x0047, OnSettingsPosChanged)     ; WM_WINDOWPOSCHANGED: switch the Settings window style mid-drag when it reaches another monitor
OnMessage(0x0202, OnLeftButtonUp)
OnMessage(0x002B, OnTabDrawItem)        ; WM_DRAWITEM (rounded pill tabs)
OnMessage(0x001A, OnSettingChangeMsg)   ; [hide-fix-5] WM_SETTINGCHANGE (SPI_SETCURSORS from other programs)
OnMessage(0x031A, OnSettingChangeMsg)   ; [hide-fix-5] WM_THEMECHANGED
StartDesktopIconWinEventHook()          ; [hide-fix-5] re-hide desktop icons the moment Explorer shows them
PresetsIniPath := ScriptBasePath ".presets.ini"
LoadPresetsFromIni()
BrowserChromeApplySettings()
StartGameAutomation()
if (Run_As_Admin && !A_IsAdmin) {
    try {
        startupFlag := HasStartupArg() ? " /startup" : ""
        if A_IsCompiled {
            Run('*RunAs "' A_ScriptFullPath '"' startupFlag)
        } else {
            Run('*RunAs "' A_AhkPath '" "' A_ScriptFullPath '"' startupFlag)
        }
        ExitApp()
    }
}
SyncWindowsTaskbarAutoHide(PresetTaskbarTarget(), true)
SetTimer(CheckLongIdle, 5000)
OnExit(CleanupOnExit)

InitUpdater()
DebugLogEvent("================ OLED Engine started (build " BUILD_ID ") ================")
DebugLogEvent("Monitors detected: " GetDetectedMonitorCount() " | Monitor 1 is in " (QueryWindowsPrimaryHdrState() ? "HDR" : "SDR") " mode | Auto-dim Monitor 1: " OnOff(Primary_Auto_Enabled) ", other monitors: " OnOff(Extra_Auto_Enabled))
StartGameDebugLogWatcher()    ; [game-debug-off] turns the debug log off once when a game launches (scripts\Logging.ahk)

ApplyMenuTheme(UI_Dark_Mode)
ApplyTrayMenuColor()
UpdateTrayRefreshVisuals(true)
; GUI -> logic: tray menu + its click handlers. They call IdleEngine.ahk, MonitorOverlays.ahk, Wake.ahk, Cursor.ahk, DesktopIcons.ahk, Presets.ahk, Sounds.ahk
SetupTrayMenu()
SetTimer(CheckIdleActivity, 120)
SetTimer(TickOledCare, 1000)
SetTimer(TrayStateWatch, 1000)    ; [tray-state]
SetTimer(CheckStartupOledRefreshReminder, -800)

if !(Start_Minimized && HasStartupArg()) {
    OpenSettingsGui(1)
}

; ==============================================================================
; FEATURE MODULES  (scripts\*.ahk)
;   The feature code lives in these files; this file keeps the settings, start-up, and all UI.
;   They are included HERE, after the start-up block, so top-level code in them runs in the same
;   order it used to. Keep Hotkeys.ahk last: it ends with the utility-hotkey start-up lines.
; ==============================================================================
;   Logging.ahk                 - Error handler, ring-buffer log, debug log file and the Ctrl+Alt+H hide diagnostics
;   AppLifecycle.ahk            - Start-with-Windows registry entry, session lock / unlock hook, clean-up on exit
;   SettingsStore.ahk           - Loading / saving settings: settings.ini, the Part 1 lines in OLED_Engine.ahk, per-monitor settings, wake modes, gentle dim, list parsing
;   Monitors.ahk                - Monitor count / topology cache, friendly names, refresh rate, point-on-monitor tests, display & power change handling
;   HdrControl.ahk              - Reading and switching the Windows HDR state of each monitor
;   WindowContext.ahk           - What is on each monitor right now: window classification, video / media / game detection, drag detection, exclusions
;   DimLevels.ahk               - Which dim level, overlay alpha and idle timeout applies to each monitor right now
;   Presets.ahk                 - Per-app presets: data model, matching the running / focused app, reading and writing the presets ini
;   OledCare.ahk                - OLED care: active-time stats, saving them, pixel-refresh reminder timing and alerts
;   Sounds.ahk                  - Built-in synthesized tones, Windows sounds and the dim / wake sound notifications
;   Wake.ahk                    - Waking dimmed monitors: mouse hook, fast wake poll, instant wake, manual-dim wake, gamepad activity
;   IdleEngine.ahk              - The main idle loop (CheckIdleActivity) that decides when each monitor dims / blacks out, and the idle timer resets
;   MonitorOverlays.ahk         - The black overlay windows: Monitor 1 and Monitors 2-5 dim / blackout, fades, manual blackout
;   DesktopIcons.ahk            - Desktop icon hiding: shell / rename / context-menu detection, smooth fade, icon opacity, re-hide hook
;   Cursor.ahk                  - Hiding the mouse cursor when idle: blank system cursors, guard / watchdog, restore
;   TaskbarAutoHide.ahk         - Turning the Windows taskbar auto-hide on / off from presets (the taskbar dimmer itself is TaskbarDimming.ahk)
;   LongIdle.ahk                - Long-idle display off: picks monitors, DDC power off, wake watch
;   BrowserDimmer.ahk           - Browser tab / toolbar dimmer: one click-through overlay per browser window
;   Hotkeys.ahk                 - Per-monitor hotkeys and the utility hotkeys (restore cursor / diagnostics / dev reload)
; ------------------------------------------------------------------------------
#Include %A_ScriptDir%\scripts\Logging.ahk
#Include %A_ScriptDir%\scripts\AppLifecycle.ahk
#Include %A_ScriptDir%\scripts\SettingsStore.ahk
#Include %A_ScriptDir%\scripts\Monitors.ahk
#Include %A_ScriptDir%\scripts\HdrControl.ahk
#Include %A_ScriptDir%\scripts\WindowContext.ahk
#Include %A_ScriptDir%\scripts\DimLevels.ahk
#Include %A_ScriptDir%\scripts\Presets.ahk
#Include %A_ScriptDir%\scripts\OledCare.ahk
#Include %A_ScriptDir%\scripts\Sounds.ahk
#Include %A_ScriptDir%\scripts\Wake.ahk
#Include %A_ScriptDir%\scripts\IdleEngine.ahk
#Include %A_ScriptDir%\scripts\MonitorOverlays.ahk
#Include %A_ScriptDir%\scripts\DesktopIcons.ahk
#Include %A_ScriptDir%\scripts\Cursor.ahk
#Include %A_ScriptDir%\scripts\TaskbarAutoHide.ahk
#Include %A_ScriptDir%\scripts\LongIdle.ahk
#Include %A_ScriptDir%\scripts\BrowserDimmer.ahk
#Include %A_ScriptDir%\scripts\Hotkeys.ahk
#Include %A_ScriptDir%\scripts\SettingsPortability.ahk

; ==============================================================================
; GUI -> SCRIPT MAP   (where to look when you want to change what a tab / tray item DOES)
;   The windows, tabs and menus are built in THIS file. The logic behind them is in scripts\.
;   Settings every tab edits are the Part 1 variables above; scripts\SettingsStore.ahk loads and saves them.
;
;   Monitor 1 tab ........ when / how it dims: IdleEngine.ahk | levels + timeouts: DimLevels.ahk
;                          overlay + fade: MonitorOverlays.ahk | HDR / SDR switch: HdrControl.ahk
;                          what wakes it: Wake.ahk
;   Monitor 2+ tabs ...... same files as Monitor 1 (built by BuildExtraMonitorTab in this file)
;   General tab .......... Start with Windows: AppLifecycle.ahk | competitive-game / never-dim / media / browser
;                          lists: parsed in SettingsStore.ahk, used by WindowContext.ahk
;   Presets tab .......... Presets.ahk (BuildPresetsTab, the tab itself, is in this file)
;   Automation tab ....... scripts\App Automation.ahk          (existing script, InitGameAutomation)
;   Hotkeys tab .......... Hotkeys.ahk
;   Browser tab .......... BrowserDimmer.ahk  and  scripts\Zone Dimming.ahk (BuildBrowserTabUI)
;   Zones tab ............ scripts\PanelZones.ahk              (existing script, PanelZones.BuildTab)
;   OLED Care tab ........ pixel-refresh reminder: OledCare.ahk | dim / wake sounds: Sounds.ahk
;                          long-idle display off: LongIdle.ahk | desktop icons: DesktopIcons.ahk
;                          cursor hiding: Cursor.ahk
;   Stats tab ............ OledCare.ahk (stats, resets) | debug log: Logging.ahk
;   Help / About tab ..... error log: Logging.ahk
;   Tray menu ............ SetupTrayMenu (this file). Its actions call IdleEngine.ahk, MonitorOverlays.ahk,
;                          Wake.ahk, Cursor.ahk, DesktopIcons.ahk, Presets.ahk, Sounds.ahk, DimLevels.ahk
;
; "WHERE IS THE CODE THAT ..."
;   decides a monitor should dim / black out ......... IdleEngine.ahk   (CheckIdleActivity)
;   decides what is on a screen (video, game, ...) ... WindowContext.ahk
;   draws the dim overlay / fades it ................. MonitorOverlays.ahk
;   brings a dimmed monitor back ..................... Wake.ahk
;   hides icons / cursor when idle ................... DesktopIcons.ahk / Cursor.ahk
;   per-app presets (which settings apply to which app) Presets.ahk
;   saves a setting to settings.ini / this file ...... SettingsStore.ahk
;   writes the debug log / error log ................. Logging.ahk
; ==============================================================================


BrowseDebugLogPath(edtPathCtrl) {
    curPath := GetEffectiveDebugLogPath(edtPathCtrl.Value)
    selected := FileSelect("S24", curPath, "Select Debug Log File", "Log Files (*.log; *.txt)")
    if (selected != "") {
        edtPathCtrl.Value := selected
        MarkSettingsDirty()
    }
}

; ==============================================================================
; 3. STARTUP REGISTRY, MONITOR ICON, ACCENT COLOR, DETECTION & HOTKEYS
; ==============================================================================
CreateMinimalistMonitorIcon(badgeState := 0, dimState := 0) {    ; [tray-state] dimState: 0 Active, 1 Gentle dim (half-dark screen + light-blue dot), 2 Dimmed (dark screen + blue dot), 3 Paused (grey dot with bars), 4 Never dim (green dot); the dot sits top right, the pixel-refresh dot bottom right
    w := 32
    h := 32
    bi := Buffer(40, 0)
    NumPut("UInt", 40, bi, 0)
    NumPut("Int", w, bi, 4)
    NumPut("Int", -h, bi, 8)
    NumPut("UShort", 1, bi, 12)
    NumPut("UShort", 32, bi, 14)
    NumPut("UInt", 0, bi, 16)

    pBits := 0
    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    hbmColor := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi.Ptr, "UInt", 0, "Ptr*", &pBits, "Ptr", 0, "UInt", 0, "Ptr")
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    if (!hbmColor || !pBits) {
        return 0
    }

    DllCall("RtlZeroMemory", "Ptr", pBits, "UPtr", w * h * 4)

    accentBgr := GetWindowsAccentColorBGR()
    accR := accentBgr & 0xFF
    accG := (accentBgr >> 8) & 0xFF
    accB := (accentBgr >> 16) & 0xFF

    bezelCol  := 0xFFF2F4F8
    dimDiv    := (dimState = 2) ? 12 : ((dimState = 1) ? 2 : 1)
    screenCol := (0xFF << 24) | ((Max(18, accR // 3) // dimDiv) << 16) | ((Max(22, accG // 3) // dimDiv) << 8) | (Max(28, accB // 3) // dimDiv)
    glowCol   := (0xFF << 24) | ((accR // dimDiv) << 16) | ((accG // dimDiv) << 8) | (accB // dimDiv)
    standCol  := 0xFFD8DEE9
    badgeFill := (badgeState = 2) ? 0xFFFF3B30 : 0xFFFFD60A
    badgeRing := 0xFF141414
    dimBadgeFill := (dimState = 1) ? 0xFF5AC8FA : ((dimState = 2) ? 0xFF0A84FF : ((dimState = 3) ? 0xFF8E8E93 : 0xFF30D158))

    Loop h {
        y := A_Index - 1
        Loop w {
            x := A_Index - 1
            col := 0

            if (x >= 2 && x <= 29 && y >= 4 && y <= 21) {
                isCorner := ((x = 2 || x = 29) && (y = 4 || y = 21))
                if !isCorner {
                    if (x >= 4 && x <= 27 && y >= 6 && y <= 19) {
                        col := screenCol
                        if (y = 18 && x >= 6 && x <= 14) {
                            col := glowCol
                        }
                    } else {
                        col := bezelCol
                    }
                }
            }
            else if (x >= 14 && x <= 17 && y >= 22 && y <= 25) {
                col := standCol
            }
            else if (x >= 9 && x <= 22 && y >= 26 && y <= 27) {
                col := bezelCol
            }

            if (badgeState > 0) {
                dx := x - 23
                dy := y - 24
                distSq := (dx * dx) + (dy * dy)
                if (distSq <= 64) {    ; [tray-state] bigger dot (radius 8, was 6)
                    col := (distSq >= 49) ? badgeRing : badgeFill
                }
            }

            if (dimState > 0) {    ; [tray-state] dim-state dot, top right
                dx := x - 23
                dy := y - 8
                distSq := (dx * dx) + (dy * dy)
                if (distSq <= 64) {
                    col := (distSq >= 49) ? badgeRing : dimBadgeFill
                    if (dimState = 3 && distSq < 49 && y >= 4 && y <= 11 && ((x >= 20 && x <= 21) || (x >= 25 && x <= 26))) {
                        col := 0xFFFFFFFF
                    }
                }
            }

            if (col != 0) {
                NumPut("UInt", col, pBits + ((y * w + x) * 4), 0)
            }
        }
    }

    hbmMask := DllCall("CreateBitmap", "Int", w, "Int", h, "UInt", 1, "UInt", 1, "Ptr", 0, "Ptr")
    ii := Buffer(A_PtrSize = 8 ? 32 : 20, 0)
    NumPut("Int", 1, ii, 0)
    NumPut("Ptr", hbmMask, ii, A_PtrSize = 8 ? 16 : 12)
    NumPut("Ptr", hbmColor, ii, A_PtrSize = 8 ? 24 : 16)

    hIcon := DllCall("CreateIconIndirect", "Ptr", ii.Ptr, "Ptr")
    DllCall("DeleteObject", "Ptr", hbmColor)
    DllCall("DeleteObject", "Ptr", hbmMask)
    return hIcon
}

CreateStatusCircleIcon(badgeState := 1) {
    w := 16
    h := 16
    bi := Buffer(40, 0)
    NumPut("UInt", 40, bi, 0)
    NumPut("Int", w, bi, 4)
    NumPut("Int", -h, bi, 8)
    NumPut("UShort", 1, bi, 12)
    NumPut("UShort", 32, bi, 14)
    NumPut("UInt", 0, bi, 16)

    pBits := 0
    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    hbmColor := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi.Ptr, "UInt", 0, "Ptr*", &pBits, "Ptr", 0, "UInt", 0, "Ptr")
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    if (!hbmColor || !pBits) {
        return 0
    }
    DllCall("RtlZeroMemory", "Ptr", pBits, "UPtr", w * h * 4)

    fillCol := (badgeState = 2) ? 0xFFFF3B30 : 0xFFFFD60A
    ringCol := 0xFF1E1E1E
    Loop h {
        y := A_Index - 1
        Loop w {
            x := A_Index - 1
            dx := x - 7.5
            dy := y - 7.5
            distSq := (dx * dx) + (dy * dy)
            if (distSq <= 36) {
                col := (distSq >= 25) ? ringCol : fillCol
                NumPut("UInt", col, pBits + ((y * w + x) * 4), 0)
            }
        }
    }

    hbmMask := DllCall("CreateBitmap", "Int", w, "Int", h, "UInt", 1, "UInt", 1, "Ptr", 0, "Ptr")
    ii := Buffer(A_PtrSize = 8 ? 32 : 20, 0)
    NumPut("Int", 1, ii, 0)
    NumPut("Ptr", hbmMask, ii, A_PtrSize = 8 ? 16 : 12)
    NumPut("Ptr", hbmColor, ii, A_PtrSize = 8 ? 24 : 16)
    hIcon := DllCall("CreateIconIndirect", "Ptr", ii.Ptr, "Ptr")
    DllCall("DeleteObject", "Ptr", hbmColor)
    DllCall("DeleteObject", "Ptr", hbmMask)
    return hIcon
}

UpdateTrayRefreshVisuals(force := false) {
    global currentTrayBadgeState, currentTrayDimState, hActiveTrayIcon, hMinimalMonitorIcon, oledActiveMsSinceRefresh, trayHoverActive
    st := GetOledRefreshStatus()
    dimState := GetTrayDimState()    ; [tray-state]
    badgeChanged := (st.state != currentTrayBadgeState)
    stateChanged := (force || badgeChanged || dimState != currentTrayDimState)

    if stateChanged {
        currentTrayBadgeState := st.state
        currentTrayDimState := dimState
        applied := false
        try {
            newIcon := (st.state = 0 && dimState = 0) ? hMinimalMonitorIcon : CreateMinimalistMonitorIcon(st.state, dimState)
            if newIcon {
                TraySetIcon("HICON:" newIcon)
                if (hActiveTrayIcon && hActiveTrayIcon != hMinimalMonitorIcon) {
                    try DllCall("DestroyIcon", "Ptr", hActiveTrayIcon)
                }
                hActiveTrayIcon := newIcon
                applied := true
            }
        }
        ; Backup plan if custom GDI icon fails
        if !applied {
            try {
                if (st.state = 2) {
                    TraySetIcon("imageres.dll", 94)
                } else if (st.state = 1) {
                    TraySetIcon("imageres.dll", 80)
                } else {
                    TraySetIcon("imageres.dll", 110)
                }
            }
        }
        if (force || badgeChanged) {    ; [tray-state] a dim-state change alone does not rebuild the menu (dim / wake already do)
            SetupTrayMenu()
            UpdateOledCareAlertUi()
        }
    }
    ; [tray-state] While the pointer is on the icon TrayHoverStep owns the tooltip (live countdown); a real state change still updates it.
    ; Otherwise the plain text is kept, and comes back once the pointer leaves.
    if (!trayHoverActive || stateChanged) {
        SetTrayTip(BuildTrayTip(st, dimState, trayHoverActive))
    }
}

; [tray-state] Dim state of the whole engine, from flags that already exist (no window scan, safe to call every second).
; 0 Active, 1 Gentle dim, 2 Dimmed (any monitor, idle or manual, blackout included), 3 Paused, 4 Never dim
GetTrayDimState() {
    global isAutomationPaused, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, isAutoExtraDimmed, isManualExtraDimOn
    global manualExtraMonSet, extraMonDimmedSet, primaryPreDimAlpha, extraMonPreDimSet
    if isAutomationPaused {
        return 3
    }
    if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed || isAutoExtraDimmed || isManualExtraDimOn
        || manualExtraMonSet.Count > 0 || extraMonDimmedSet.Count > 0) {
        return 2
    }
    neverDim := false
    try neverDim := IsExcludedProcessRunning()
    if neverDim {
        return 4
    }
    if (primaryPreDimAlpha > 0 || extraMonPreDimSet.Count > 0) {
        return 1
    }
    return 0
}

; [tray-state] Seconds until the soonest auto dim over all monitors, -1 when none is counting down.
; Uses the Live Status numbers, so it is only called while the pointer is on the tray icon.
TrayNextDimSeconds() {
    best := -1
    try {
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            c := GetLiveStatusParts(A_Index, A_Index = priIdx).countdown
            if (c >= 0 && (best < 0 || c < best)) {
                best := c
            }
        }
    }
    return best
}

; [tray-state] Which monitors are dimmed right now, e.g. "Monitor 1, 3" (flags only, no scan)
TrayDimmedMonitorsText() {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet, extraMonDimmedSet
    mons := Map()
    if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
        mons[MonitorGetPrimary()] := true
    }
    for m, _ in extraMonDimmedSet {
        mons[m] := true
    }
    for m, _ in manualExtraMonSet {
        mons[m] := true
    }
    if (isManualExtraDimOn || (isAutoExtraDimmed && extraMonDimmedSet.Count = 0)) {
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            if (A_Index != priIdx) {
                mons[A_Index] := true
            }
        }
    }
    list := ""
    Loop GetDetectedMonitorCount() {
        if mons.Has(A_Index) {
            list .= (list = "" ? "" : ", ") A_Index
        }
    }
    return list = "" ? "screen" : "Monitor " list
}

BuildTrayTip(st, dimState, withCountdown := false) {
    global pauseResumeAtTick
    if (dimState = 1) {
        line := "Gentle dim"
    } else if (dimState = 2) {
        line := "Dimmed: " TrayDimmedMonitorsText()
    } else if (dimState = 3) {
        line := "Dimming paused"
        if (withCountdown && pauseResumeAtTick > 0) {
            line .= " · Resumes in " Max(1, Ceil((pauseResumeAtTick - A_TickCount) / 60000)) " min"
        }
    } else if (dimState = 4) {
        line := "Never dim"
        why := PresetNeverDimActive() ? "Preset active" : LiveWhy(NeverDim.Why)
        if (why != "") {
            line .= ": " why
        }
    } else {
        line := "Active"
    }
    if (withCountdown && (dimState = 0 || dimState = 1)) {
        sec := TrayNextDimSeconds()
        if (sec >= 0) {
            line .= " · dims in " (sec >= 60 ? Format("{}:{:02d}", sec // 60, Mod(sec, 60)) : sec " s")
        }
    }
    tip := "OLED Engine — " line
    if (st.state = 2) {
        tip .= "`nPixel refresh DUE (overdue by " FormatDuration(st.overdueMs, false) ")"
    } else if (st.state = 1) {
        tip .= "`nPixel refresh due soon (" FormatDuration(st.remainingMs, false) " left)"
    }
    return SubStr(tip, 1, 127)    ; the tray tooltip holds 127 characters
}

; [perf-1] only touch the tray icon when the text really changed
SetTrayTip(tip) {
    global trayHoverActive, trayTipStale
    static lastTip := ""
    if trayHoverActive {    ; [tray-state] tooltip is on screen: change only its text, in place
        if TrayPushTip(tip) {
            return
        }
    }
    if (tip != lastTip || trayTipStale) {
        lastTip := tip
        trayTipStale := false
        A_IconTip := tip
    }
}

; [tray-state] Changes ONLY the tooltip text of the tray icon (NIM_MODIFY with NIF_TIP). A_IconTip also re-sends the icon and
; callback, which makes a tooltip that is on screen blink. Returns false when Windows refuses, then A_IconTip is used instead.
TrayPushTip(tip) {
    static nid := Buffer(A_PtrSize = 8 ? 976 : 956, 0), lastPushed := ""
    if (tip = lastPushed) {
        return true
    }
    NumPut("UInt", nid.Size, nid, 0)
    NumPut("Ptr", A_ScriptHwnd, nid, A_PtrSize)
    NumPut("UInt", 0x404, nid, A_PtrSize * 2)       ; the tray icon's id (AHK uses its notify message number)
    NumPut("UInt", 0x4, nid, A_PtrSize * 2 + 4)     ; NIF_TIP
    StrPut(tip, nid.Ptr + (A_PtrSize = 8 ? 40 : 24), 127, "UTF-16")
    if DllCall("shell32\Shell_NotifyIconW", "UInt", 1, "Ptr", nid.Ptr, "Int") {
        lastPushed := tip
        return true
    }
    return false
}

; [tray-state] Is the pointer on the tray icon right now? Falls back to "moved over it within the last 4 s" if Windows can't say.
TrayPointerOnIcon() {
    global trayHoverTick
    static nii := Buffer(A_PtrSize = 8 ? 40 : 28, 0), rc := Buffer(16, 0), pt := Buffer(8, 0)
    NumPut("UInt", nii.Size, nii, 0)
    NumPut("Ptr", A_ScriptHwnd, nii, A_PtrSize)
    NumPut("UInt", 0x404, nii, A_PtrSize * 2)
    if (DllCall("shell32\Shell_NotifyIconGetRect", "Ptr", nii.Ptr, "Ptr", rc.Ptr, "Int") != 0
        || !DllCall("GetCursorPos", "Ptr", pt.Ptr)) {
        return (A_TickCount - trayHoverTick) < 4000
    }
    x := NumGet(pt, 0, "Int")
    y := NumGet(pt, 4, "Int")
    return (x >= NumGet(rc, 0, "Int") - 2 && x < NumGet(rc, 8, "Int") + 2 && y >= NumGet(rc, 4, "Int") - 2 && y < NumGet(rc, 12, "Int") + 2)
}

; Pointer over the tray icon (OnTrayIconMsg, fires on every pointer move): start the live tooltip. The text is written before
; Windows shows it, then refreshed once a second by TrayHoverStep, only while the pointer stays on the icon.
TrayHoverTip() {
    global trayHoverActive, trayHoverTick, trayTipStale
    trayHoverTick := A_TickCount
    if trayHoverActive {
        return
    }
    trayHoverActive := true
    trayTipStale := true
    SetTimer(TrayHoverStep, 1000)
    try SetTrayTip(BuildTrayTip(GetOledRefreshStatus(), GetTrayDimState(), true))
}

TrayHoverStep() {
    global trayHoverActive
    if (trayHoverActive && TrayPointerOnIcon()) {
        try SetTrayTip(BuildTrayTip(GetOledRefreshStatus(), GetTrayDimState(), true))
        return
    }
    SetTimer(TrayHoverStep, 0)
    trayHoverActive := false
    UpdateTrayRefreshVisuals()    ; plain tooltip back (the stale flag forces the write)
}

; Once a second: redraw the icon when the dim state really changed (Gentle dim has no other hook)
TrayStateWatch() {
    global currentTrayDimState
    if (GetTrayDimState() != currentTrayDimState) {
        UpdateTrayRefreshVisuals()
    }
}

ApplyWindowMonitorIcon(hwnd) {
    global hMinimalMonitorIcon
    if (hMinimalMonitorIcon && hwnd) {
        DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x0080, "Ptr", 0, "Ptr", hMinimalMonitorIcon)
        DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x0080, "Ptr", 1, "Ptr", hMinimalMonitorIcon)
    }
}

; App accent as BGR (0xBBGGRR): custom color or Windows accent, nudged so it stays visible on the current background
GetWindowsAccentColorBGR() {
    global ThemeAccentRgb
    if IsInteger(ThemeAccentRgb) {
        return RgbToBgr(ThemeAccentRgb)
    }
    return GetSystemAccentColorBGR()
}

GetSystemAccentColorBGR() {
    try {
        abgr := RegRead("HKCU\Software\Microsoft\Windows\DWM", "AccentColor")
        return abgr & 0x00FFFFFF
    }
    try {
        argb := RegRead("HKCU\Software\Microsoft\Windows\DWM", "ColorizationColor")
        r := (argb >> 16) & 0xFF
        g := (argb >> 8) & 0xFF
        b := argb & 0xFF
        return (b << 16) | (g << 8) | r
    }
    return 0xD47800
}
AddUtilityHkCtrl(key, ctrl) {
    global UtilityHkCtrls
    UtilityHkCtrls[key] := ctrl
}

ResetUtilityHotkeyControls() {
    global UtilityHkCtrls
    for key, ctrl in UtilityHkCtrls {
        try ctrl.Value := ""
    }
}

CommitUtilityHotkeys() {
    global UtilityHkCtrls
    for key, ctrl in UtilityHkCtrls {
        try SetUtilityHotkeyVar(key, ctrl.Value)
    }
    RegisterUtilityHotkeys()
}

ApplyMenuTheme(darkMode) {
    ; [flicker-fix] Apply called this every time. The undocumented uxtheme flush repaints menus / windows (a brief dark flash),
    ; so it only runs when the dark / light mode really changed.
    static lastMode := ""
    if (lastMode !== "" && lastMode = !!darkMode) {
        return
    }
    lastMode := !!darkMode
    try {
        hUx := DllCall("GetModuleHandle", "Str", "uxtheme.dll", "Ptr")
        if !hUx {
            hUx := DllCall("LoadLibrary", "Str", "uxtheme.dll", "Ptr")
        }
        if hUx {
            pSetMode := DllCall("GetProcAddress", "Ptr", hUx, "Ptr", 135, "Ptr")
            pFlush   := DllCall("GetProcAddress", "Ptr", hUx, "Ptr", 136, "Ptr")
            if pSetMode {
                DllCall(pSetMode, "Int", darkMode ? 2 : 3)
            }
            if pFlush {
                DllCall(pFlush)
            }
        }
    }
}

RegisterTip(ctrl, tipText) {
    global HoverTipMap
    if IsObject(ctrl) && (tipText != "") {
        HoverTipMap[ctrl.Hwnd] := tipText
    }
}

RegisterGroupTitleTip(grpCtrl, titleWidthPx, tipText) {
    global GroupTitleTips
    if IsObject(grpCtrl) && (tipText != "") {
        GroupTitleTips.Push({ ctrl: grpCtrl, titleW: titleWidthPx, tip: tipText })
    }
}

; [anim] The status line fades out, swaps its text while invisible, then fades back in (~90 ms each way). It only fades while the
; window is on screen; building / rebuilding the window sets the text instantly. The colour comes from OnCtlColor (BannerFadeState().prog).
BannerFadeState() {
    static s := {pending: "", prog: 1.0, dir: 0, last: 0, on: false}
    return s
}

SetStatusBannerText(text) {
    global SettingsHintCtrl, SettingsLastBannerText
    if (text = SettingsLastBannerText) {
        return
    }
    SettingsLastBannerText := text
    if !IsObject(SettingsHintCtrl) {
        return
    }
    s := BannerFadeState()
    shown := false
    try shown := DllCall("IsWindowVisible", "Ptr", SettingsHintCtrl.Hwnd, "Int")
    if !shown {
        s.prog := 1.0
        s.dir := 0
        try {
            SettingsHintCtrl.Visible := (text != "")
            SettingsHintCtrl.Text := text
        }
        return
    }
    s.pending := text
    s.dir := -1
    s.last := A_TickCount
    if !s.on {
        s.on := true
        SetTimer(BannerFadeTick, 15)
    }
}

BannerFadeTick() {
    global SettingsHintCtrl
    s := BannerFadeState()
    now := A_TickCount
    step := Min(60, now - s.last) / 90
    s.last := now
    if !IsObject(SettingsHintCtrl) {
        s.prog := 1.0
        s.dir := 0
        s.on := false
        SetTimer(BannerFadeTick, 0)
        return
    }
    if (s.dir < 0) {
        s.prog := Max(0.0, s.prog - step)
        if (s.prog <= 0) {
            try {
                SettingsHintCtrl.Visible := (s.pending != "")
                SettingsHintCtrl.Text := s.pending
            }
            s.dir := 1
        }
    } else {
        s.prog := Min(1.0, s.prog + step)
        if (s.prog >= 1.0) {
            s.dir := 0
            s.on := false
            SetTimer(BannerFadeTick, 0)
        }
    }
    try {
        DllCall("InvalidateRect", "Ptr", SettingsHintCtrl.Hwnd, "Ptr", 0, "Int", 1)
        DllCall("UpdateWindow", "Ptr", SettingsHintCtrl.Hwnd)
    }
}

GetDefaultBannerForTab(tabIdx) {
    global SettingsTabDefaultBanner
    if SettingsTabDefaultBanner.Has(tabIdx) {
        return SettingsTabDefaultBanner[tabIdx]
    }
    return ""
}

; ---- Tab hover animation -----------------------------------------------------------------------------------------
; The tab under the mouse grows by a couple of pixels and tints toward the accent, then eases back when the mouse leaves.
; One 15 ms timer that only exists while a tab is hovered or still easing back; it stops itself afterwards.
TabHoverState() {
    static st := {prog: Map(), timerOn: false}
    return st
}

StartTabHoverAnim() {
    st := TabHoverState()
    if !st.timerOn {
        st.timerOn := true
        SetTimer(TabHoverTick, 15)
    }
}

TabHoverTick() {
    global SettingsGui, SettingsTabsCtrl
    st := TabHoverState()
    hover := 0
    tabHwnd := 0
    try {
        if (IsObject(SettingsGui) && IsObject(SettingsTabsCtrl)) {
            tabHwnd := SettingsTabsCtrl.Hwnd
        }
    }
    if (tabHwnd && DllCall("IsWindowVisible", "Ptr", tabHwnd, "Int") && !DllCall("IsIconic", "Ptr", SettingsGui.Hwnd, "Int")) {
        pt := Buffer(8, 0)
        if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
            cx := NumGet(pt, 0, "Int"), cy := NumGet(pt, 4, "Int")
            if (DllCall("WindowFromPoint", "Int64", (cx & 0xFFFFFFFF) | (cy << 32), "Ptr") = tabHwnd) {
                DllCall("ScreenToClient", "Ptr", tabHwnd, "Ptr", pt.Ptr)
                hover := GetTabIndexAtClientPoint(tabHwnd, NumGet(pt, 0, "Int"), NumGet(pt, 4, "Int"))
            }
        }
    }
    if (hover && !st.prog.Has(hover)) {
        st.prog[hover] := 0
    }
    done := []
    for idx, cur in st.prog {
        target := (idx = hover) ? 1 : 0
        nxt := cur
        if (cur < target) {
            nxt := Min(1, cur + 0.25)
        } else if (cur > target) {
            nxt := Max(0, cur - 0.15)
        }
        if (nxt != cur) {
            st.prog[idx] := nxt
            if tabHwnd {
                rc := Buffer(16, 0)
                if DllCall("SendMessage", "Ptr", tabHwnd, "UInt", 0x130A, "Ptr", idx - 1, "Ptr", rc.Ptr, "Int") {
                    NumPut("Int", NumGet(rc, 0, "Int") - 2, "Int", NumGet(rc, 4, "Int") - 2, "Int", NumGet(rc, 8, "Int") + 2, "Int", NumGet(rc, 12, "Int") + 2, rc)
                    DllCall("InvalidateRect", "Ptr", tabHwnd, "Ptr", rc.Ptr, "Int", 0)
                    DllCall("UpdateWindow", "Ptr", tabHwnd)
                }
            }
        }
        if (nxt <= 0 && target = 0) {
            done.Push(idx)
        }
    }
    for idx in done {
        st.prog.Delete(idx)
    }
    if (!hover && st.prog.Count = 0) {
        SetTimer(TabHoverTick, 0)
        st.timerOn := false
    }
}

; ---- Sliding tab pill ---------------------------------------------------------------------------------------------
; Picking a tab makes the highlighted pill glide from the old tab to the new one (~290 ms, smootherstep, repainted at up to 60+ fps) instead of jumping.
; Only the tab strip is repainted (the tab contents are never touched, so nothing flickers). One 6 ms timer, only while gliding.
TabPillState() {
    static st := {anim: false, t0: 0, fromL: 0, fromR: 0, toL: 0, toR: 0, curL: 0, curR: 0, top: 0, bottom: 0, timerOn: false}
    return st
}

StartTabPill(oldIdx, newIdx) {
    global SettingsTabsCtrl
    st := TabPillState()
    if (oldIdx = newIdx || !IsObject(SettingsTabsCtrl)) {
        return
    }
    hTab := SettingsTabsCtrl.Hwnd
    a := Buffer(16, 0)
    b := Buffer(16, 0)
    if (!DllCall("SendMessage", "Ptr", hTab, "UInt", 0x130A, "Ptr", oldIdx - 1, "Ptr", a.Ptr, "Int")
        || !DllCall("SendMessage", "Ptr", hTab, "UInt", 0x130A, "Ptr", newIdx - 1, "Ptr", b.Ptr, "Int")) {
        return
    }
    if (Abs(NumGet(a, 4, "Int") - NumGet(b, 4, "Int")) > 2) {    ; tabs on different rows: no glide
        return
    }
    ; a click mid-glide continues from where the pill is right now; the new tab is already hovered, so the pill lands with its hover size
    hov := TabHoverState().prog.Get(newIdx, 0)
    hov := hov * hov * (3 - 2 * hov)
    grow := Round(2 * hov)
    vgrow := (hov > 0.5) ? 1 : 0
    st.fromL := st.anim ? st.curL : NumGet(a, 0, "Int") + 2
    st.fromR := st.anim ? st.curR : NumGet(a, 8, "Int") - 2
    st.toL := NumGet(b, 0, "Int") + 2 - grow
    st.toR := NumGet(b, 8, "Int") - 2 + grow
    st.top := NumGet(b, 4, "Int") + 2 - vgrow
    st.bottom := NumGet(b, 12, "Int") - 1 + vgrow
    st.curL := st.fromL
    st.curR := st.fromR
    st.t0 := A_TickCount
    st.first := true    ; [tab-anim] first and last frames repaint the whole span; the frames between only repaint what moved
    st.anim := true
    if !st.timerOn {
        st.timerOn := true
        SetTimer(TabPillTick, 5)
    }
    TabPillTick()    ; [tab-anim] paint the pill at its start spot right now so the strip never shows a gap
}

; [tab-anim] Windows lights the clicked tab the instant it is selected, BEFORE the Change event fires, so the old code showed a jump
; to the new tab and then the pill glided from the old tab again (the quick left-right flick). TCN_SELCHANGING fires before that
; repaint: the pill starts gliding from the old tab to the tab under the cursor first, so the only motion is old -> new.
TabSelChanging(tabCtrl, lParam) {
    hTab := tabCtrl.Hwnd
    oldIdx := DllCall("SendMessage", "Ptr", hTab, "UInt", 0x130B, "Ptr", 0, "Ptr", 0, "Int") + 1
    pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt.Ptr)
    DllCall("ScreenToClient", "Ptr", hTab, "Ptr", pt.Ptr)
    newIdx := GetTabIndexAtClientPoint(hTab, NumGet(pt, 0, "Int"), NumGet(pt, 4, "Int"))
    if (newIdx > 0 && oldIdx > 0 && newIdx != oldIdx) {
        StartTabPill(oldIdx, newIdx)
    }
    return 0
}

TabPillTick() {
    global SettingsTabsCtrl
    st := TabPillState()
    hTab := 0
    try hTab := SettingsTabsCtrl.Hwnd
    if (!hTab || !DllCall("IsWindow", "Ptr", hTab, "Int")) {
        st.anim := false
        st.timerOn := false
        SetTimer(TabPillTick, 0)
        return
    }
    p := Min(1.0, (A_TickCount - st.t0) / 290)    ; [tab-anim] glide length in ms (was 180)
    e := p * p * p * (p * (p * 6 - 15) + 10)    ; smootherstep: the gentlest start and landing
    oldL := st.curL
    oldR := st.curR
    st.curL := Round(st.fromL + (st.toL - st.fromL) * e)
    st.curR := Round(st.fromR + (st.toR - st.fromR) * e)
    fullSpan := (!st.HasProp("first") || st.first || p >= 1.0)
    st.first := false
    if (p >= 1.0) {
        st.anim := false
        st.timerOn := false
        SetTimer(TabPillTick, 0)
    }
    rc := Buffer(16, 0)
    ; [tab-anim] was: the whole strip between the old and new tab on every frame (every tab in the way redrew, ~20 fps).
    ; Now only the strip the pill actually moved over is repainted, which is what makes 60 fps possible.
    if fullSpan {
        NumPut("Int", Min(st.fromL, st.toL, st.curL) - 8, "Int", st.top - 6, "Int", Max(st.fromR, st.toR, st.curR) + 8, "Int", st.bottom + 6, rc)
    } else {
        NumPut("Int", Min(oldL, st.curL) - 4, "Int", st.top - 6, "Int", Max(oldR, st.curR) + 4, "Int", st.bottom + 6, rc)
    }
    DllCall("InvalidateRect", "Ptr", hTab, "Ptr", rc.Ptr, "Int", 0)
    DllCall("UpdateWindow", "Ptr", hTab)
}

GetTabIndexAtClientPoint(hTab, cx, cy) {
    hti := Buffer(12, 0)
    NumPut("Int", cx, hti, 0)
    NumPut("Int", cy, hti, 4)
    idx := DllCall("SendMessage", "Ptr", hTab, "UInt", 0x130D, "Ptr", 0, "Ptr", hti.Ptr, "Int")
    return (idx >= 0) ? (idx + 1) : 0
}

PollHoverTooltip() {
    static busy := false
    global ThemeRebuilding, ThemeReapplyPending, ColorDialogOpen
    if (busy || ThemeRebuilding || ThemeReapplyPending || ColorDialogOpen) {
        return
    }
    busy := true
    try {
        PollHoverTooltipInner()
    } catch {
        try ToolTip()
    } finally {
        busy := false
    }
}

PollHoverTooltipInner() {
    if IsWindowDragActive() {    ; [smooth-1]
        return
    }
    global HoverTipMap, GroupTitleTips, lastHoveredKey, SettingsGui, StatsPromptGui, RefreshPromptGui, SettingsTabsCtrl, SettingsTabTipMap
    activeGuiHwnd := 0
    if IsObject(SettingsGui) {
        try activeGuiHwnd := SettingsGui.Hwnd
    }
    if (!activeGuiHwnd && IsObject(StatsPromptGui)) {
        try activeGuiHwnd := StatsPromptGui.gui.Hwnd
    }
    if (!activeGuiHwnd && IsObject(RefreshPromptGui)) {
        try activeGuiHwnd := RefreshPromptGui.Hwnd
    }
    if !activeGuiHwnd {
        if (lastHoveredKey != "") {
            lastHoveredKey := ""
            ToolTip()
        }
        SetTimer(PollHoverTooltip, 0)
        return
    }

    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return
    }
    cx := NumGet(pt, 0, "Int")
    cy := NumGet(pt, 4, "Int")
    packedPt := (cx & 0xFFFFFFFF) | (cy << 32)
    hUnder := DllCall("WindowFromPoint", "Int64", packedPt, "Ptr")
    if !hUnder {
        if (lastHoveredKey != "") {
            lastHoveredKey := ""
            ToolTip()
        }
        return
    }

    try {
        if (IsObject(SettingsTabsCtrl) && hUnder = SettingsTabsCtrl.Hwnd) {
            StartTabHoverAnim()    ; backup trigger in case the mouse-move message did not reach the handler
        }
    }
    hRoot := DllCall("GetAncestor", "Ptr", hUnder, "UInt", 2, "Ptr")
    if (hRoot != activeGuiHwnd && hUnder != activeGuiHwnd) {
        if (lastHoveredKey != "") {
            lastHoveredKey := ""
            ToolTip()
        }
        return
    }

    for item in GroupTitleTips {
        try {
            if !DllCall("IsWindowVisible", "Ptr", item.ctrl.Hwnd) {
                continue
            }
            rc := Buffer(16, 0)
            if DllCall("GetWindowRect", "Ptr", item.ctrl.Hwnd, "Ptr", rc.Ptr) {
                gL := NumGet(rc, 0, "Int")
                gT := NumGet(rc, 4, "Int")
                if (cx >= gL + 6 && cx <= gL + item.titleW && cy >= gT - 2 && cy <= gT + 20) {
                    key := "grp_" item.ctrl.Hwnd
                    if (key != lastHoveredKey) {
                        lastHoveredKey := key
                        ToolTip(item.tip)
                    }
                    return
                }
            }
        }
    }

    if (IsObject(SettingsGui) && IsObject(SettingsTabsCtrl) && hUnder = SettingsTabsCtrl.Hwnd) {
        tabPt := Buffer(8, 0)
        NumPut("Int", cx, tabPt, 0)
        NumPut("Int", cy, tabPt, 4)
        DllCall("ScreenToClient", "Ptr", SettingsTabsCtrl.Hwnd, "Ptr", tabPt.Ptr)
        tabNum := GetTabIndexAtClientPoint(SettingsTabsCtrl.Hwnd, NumGet(tabPt, 0, "Int"), NumGet(tabPt, 4, "Int"))
        if (tabNum >= 1 && SettingsTabTipMap.Has(tabNum)) {
            key := "tab_" tabNum
            if (key != lastHoveredKey) {
                lastHoveredKey := key
                ToolTip(SettingsTabTipMap[tabNum])
            }
            return
        }
    }

    if HoverTipMap.Has(hUnder) {
        key := "hwnd_" hUnder
        if (key != lastHoveredKey) {
            lastHoveredKey := key
            ToolTip(HoverTipMap[hUnder])
        }
    } else if (lastHoveredKey != "") {
        lastHoveredKey := ""
        ToolTip()
    }
}

; ==============================================================================
; 4. LIVE COLORED SDR/HDR TEXT BOXES, CHECKBOXES & SMOOTH ACCENT SLIDERS
; ==============================================================================
EnsureHdrSwitchEntry(swCtrl, monIdx := 1, isSupported := false, isHdrOn := false, isMasterEnabled := true) {
    global HdrSwitchMap
    if !IsObject(swCtrl) {
        return ""
    }
    if !HdrSwitchMap.Has(swCtrl.Hwnd) {
        HdrSwitchMap[swCtrl.Hwnd] := {
            ctrl: swCtrl,
            monIdx: monIdx,
            supported: !!isSupported,
            enabled: !!isHdrOn,
            masterEnabled: !!isMasterEnabled,
            statusCtrl: "",
            masterChk: ""
        }
    }
    return HdrSwitchMap[swCtrl.Hwnd]
}

; Clean segmented SDR | HDR toggle. It is a normal button that we paint ourselves (see OnSdrHdrSwitchDraw),
; so every existing Click handler keeps working.
CreateSdrHdrSwitch(guiObj, x, y, w, h, monIdx, isSupported, isHdrOn, isMasterEnabled) {
    ctrl := guiObj.AddButton("x" x " y" y " w" w " h" h, "")
    EnsureHdrSwitchEntry(ctrl, monIdx, isSupported, isHdrOn, isMasterEnabled)
    ctrl.OnNotify(-12, OnSdrHdrSwitchDraw)
    return ctrl
}

BindSdrHdrStatusCtrl(swCtrl, statusCtrl) {
    entry := EnsureHdrSwitchEntry(swCtrl)
    if IsObject(entry) {
        entry.statusCtrl := statusCtrl
    }
}

; Greys the SDR | HDR switch out (and makes it unclickable) while that monitor's "Auto dim when idle" is off
SyncHdrSwitchMaster(swCtrl) {
    entry := EnsureHdrSwitchEntry(swCtrl)
    if !IsObject(entry) {
        return
    }
    masterOn := true
    if IsObject(entry.masterChk) {
        masterOn := !!entry.masterChk.Value
    }
    try swCtrl.Enabled := (masterOn && entry.supported)
    UpdateSdrHdrSwitchVisual(swCtrl, entry.supported, entry.enabled, masterOn)
    try swCtrl.Redraw()
}

UpdateSdrHdrSwitchVisual(swCtrl, isSupported, isHdrOn, isMasterEnabled) {
    entry := EnsureHdrSwitchEntry(swCtrl)
    if !IsObject(entry) {
        return
    }
    changed := (entry.supported != !!isSupported || entry.enabled != !!isHdrOn || entry.masterEnabled != !!isMasterEnabled)
    entry.supported := !!isSupported
    entry.enabled := !!isHdrOn
    entry.masterEnabled := !!isMasterEnabled
    if (IsObject(entry.statusCtrl) && entry.supported) {
        newStatus := "Monitor " entry.monIdx " output is " (entry.enabled ? "HDR" : "SDR")
        if (entry.statusCtrl.Text != newStatus) {
            entry.statusCtrl.Text := newStatus
        }
    }
    if changed {
        swCtrl.Redraw()
    }
}

SyncLiveHdrIndicators(*) {
    if IsWindowDragActive() {    ; [smooth-1]
        return
    }
    global HdrSwitchMap, SettingsGui, Active_HDR_Mode, cachedHdrState, lastHdrCheckTick
    if !IsObject(SettingsGui) || HdrSwitchMap.Count = 0 {
        return
    }
    ; [perf-1] Minimized or hidden Settings: nothing is visible, so do not query the display driver
    try {
        if (WinGetMinMax("ahk_id " SettingsGui.Hwnd) = -1 || !DllCall("IsWindowVisible", "Ptr", SettingsGui.Hwnd, "Int")) {
            return
        }
    }
    visibleSw := []
    for hwnd, info in HdrSwitchMap {
        try {
            if DllCall("IsWindowVisible", "Ptr", info.ctrl.Hwnd, "Int") {
                visibleSw.Push(info)
            }
        }
    }
    if (visibleSw.Length = 0) {
        return    ; switches on other tabs are not visible: skip the display-driver query entirely
    }
    InvalidateDisplayTopoCache()
    priIdx := MonitorGetPrimary()
    for info in visibleSw {
        mInfo := GetMonitorHdrInfo(info.monIdx)
        masterEn := true
        if IsObject(info.masterChk) {
            masterEn := !!info.masterChk.Value
        }
        UpdateSdrHdrSwitchVisual(info.ctrl, mInfo.supported, mInfo.enabled, masterEn)
        if (info.monIdx = priIdx) {
            cachedHdrState := mInfo.enabled
            Active_HDR_Mode := mInfo.enabled
            lastHdrCheckTick := A_TickCount
BackdropCheckMonitorNow(SettingsGui.Hwnd, false)
        }
    }
}

; ---- Live Status box (Monitor tabs) -------------------------------------------
; Settings is the active window while it is open, so the foreground app is always "OLED Engine". In that
; case the first normal window behind it is used, which is the app the engine would see if Settings were closed.
GetLiveStatusSnapshot() {
    ownPid := DllCall("GetCurrentProcessId", "UInt")
    snap := GetForegroundWindowSnapshot()
    if (snap.pid != ownPid) {
        return snap
    }
    hwnd := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
    Loop 300 {
        if !hwnd {
            break
        }
        try {
            if (DllCall("IsWindowVisible", "Ptr", hwnd) && !DllCall("IsIconic", "Ptr", hwnd)) {
                pid    := WinGetPID("ahk_id " hwnd)
                title  := WinGetTitle("ahk_id " hwnd)
                cls    := WinGetClass("ahk_id " hwnd)
                exStyle := WinGetExStyle("ahk_id " hwnd)
                cloaked := 0
                DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
                if (pid != ownPid && title != "" && !cloaked && !(exStyle & 0x80)
                    && cls != "Progman" && cls != "WorkerW" && cls != "Shell_TrayWnd" && cls != "Shell_SecondaryTrayWnd") {
                    return { hwnd: hwnd, class: cls, exe: WinGetProcessName("ahk_id " hwnd), pid: pid, title: title, valid: true }
                }
            }
        }
        hwnd := DllCall("GetWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
    }
    return { hwnd: 0, class: "", exe: "", pid: 0, title: "", valid: false }
}

; [live-tidy] The one separator used between the two halves of every Live Status line (the countdown prefix measures it too)
LiveStatusSep() {
    return "   |   "
}

; [live-case] Live Status / tray wording: first letter of a text upper case ("never while video plays" -> "Never while video plays")
LiveCap(s) {
    if (s = "") {
        return s
    }
    return StrUpper(SubStr(s, 1, 1)) SubStr(s, 2)
}

; [live-case] Process name for display: no ".exe", known apps get their proper name, any other all-lower-case name gets a capital ("brave.exe" -> "Brave")
LiveAppName(exe) {
    name := RegExReplace(exe, "i)\.exe$")
    known := Map()
    known.CaseSense := "Off"
    known.Set("vlc", "VLC", "mpv", "MPV", "mpc-hc", "MPC-HC", "mpc-hc64", "MPC-HC", "mpc-be", "MPC-BE", "mpc-be64", "MPC-BE"
        , "obs64", "OBS", "obs32", "OBS", "msedge", "Edge", "chrome", "Chrome", "firefox", "Firefox", "brave", "Brave", "browser", "Yandex", "duckduckgo", "DuckDuckGo", "librewolf", "LibreWolf", "palemoon", "Pale Moon"
        , "seamonkey", "SeaMonkey", "qqbrowser", "QQ Browser", "ucbrowser", "UC Browser", "360chrome", "360 Browser")
    if known.Has(name) {
        return known[name]
    }
    return (name == StrLower(name)) ? LiveCap(name) : name
}

; [live-case] A "why" text that may name processes ("brave.exe (running)" -> "Brave (running)"), first letter upper case
LiveWhy(s) {
    out := ""
    pos := 1
    while RegExMatch(s, "i)[\w\-]+\.exe", &m, pos) {
        out .= SubStr(s, pos, m.Pos - pos) LiveAppName(m[0])
        pos := m.Pos + m.Len
    }
    return LiveCap(out SubStr(s, pos))
}

; [live-grid] Returns the Live Status parts for one monitor as an object: now (activity + app), after (the idle delay or why it never dims),
; state, countdown (seconds to the next dim, -1 for none) and icon (exe path of the app named in "now", "" for none).
GetLiveStatusParts(monIdx, isPrimary) {
    global Primary_Auto_Enabled, isAutomationPaused, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, Debug_Log_Enabled
    global manualExtraMonSet, isManualExtraDimOn, extraMonDimmedSet, lastPrimaryActiveTick, lastExtraActiveTick, extraMonLastActiveTick
    global primaryPreDimAlpha, extraMonPreDimSet

    ; Each monitor reports ITS OWN top window (never Monitor 1's / the foreground app's)
    info := GetMonitorContextInfo(monIdx)
    ctx  := info.ctx
    snap := info.snap
    movieMons := Map()
    try movieMons := GetMoviePlayingMonitorsCached()

    if isPrimary {
        autoOn := !!Primary_Auto_Enabled
        alpha  := GetActivePrimaryDimAlpha()
    } else {
        autoOn := !!GetExtraMonSetting(monIdx, "Auto")
        alpha  := GetEffectiveExtraMonAlpha(monIdx)
    }
    if (movieMons.Has(monIdx) && ctx != "movie_paused") {
        ctx := "movie_playing"
    }
    sec := isPrimary ? GetPrimaryTimeoutSeconds(ctx) : GetEffectiveExtraMonTimeoutSec(monIdx, ctx)

    if !autoOn {
        delayTxt := "Never (auto dim off)"
    } else if (alpha <= 0) {
        delayTxt := "Never (dim level 0%)"
    } else if (ctx = "movie_playing") {
        delayTxt := "Never while video plays"
    } else if (sec <= 0) {
        delayTxt := "Never (delay is 0)"
    } else {
        delayTxt := sec " s idle"
        ; [live-gentle] Gentle dim is on for this monitor: say so, in the same " · " style as the rest of the box
        if (GetGentleDim(monIdx) && (isPrimary || GetWakeMode(monIdx) != 2)) {
            delayTxt .= " · Gentle"
        }
    }

    appTxt := ""
    iconPath := ""    ; [live-icon] exe of the app shown in the "Now:" text, "" when no app is named
    if (info.carried = -1) {
        appTxt := " · Game running"
    } else if (info.carried > 0) {
        appTxt := " · Game on Monitor " info.carried
    } else if (ctx != "desktop" && IsObject(snap) && snap.exe != "") {
        ; [live-mode] say how the window is shown: "Video playing · brave (fullscreen)"
        modeTxt := ""
        try {
            if IsWindowFullscreenOnMonitor(snap.hwnd, monIdx) {
                modeTxt := "Fullscreen"
            } else if IsWindowMaximizedOnMonitor(snap.hwnd, monIdx) {
                modeTxt := "Maximized"
            }
        }
        appTxt := " · " LiveAppName(snap.exe) (modeTxt != "" ? " (" modeTxt ")" : "")
        iconPath := GetSnapExePath(snap)
    }
    nowTxt := LiveCap(FriendlyCtx(ctx)) appTxt

    if isAutomationPaused {
        state := "Dimming paused"
        if (pauseResumeAtTick > 0) {
            state .= LiveStatusSep() "Resumes in " Max(1, Ceil((pauseResumeAtTick - A_TickCount) / 60000)) " min"
        }
    } else if IsExcludedProcessRunning() {
        blocker := PresetNeverDimActive() ? "Preset active" : (NeverDim.Why != "" ? LiveWhy(NeverDim.Why) : "App running")
        state := "Never dim: " blocker
    } else if isPrimary {
        state := isManualBlackoutOn ? "Blackout (manual)" : (isManualPrimaryDimOn ? "Dimmed (manual)" : (isAutoPrimaryDimmed ? "Dimmed (idle)" : (primaryPreDimAlpha > 0 ? "Gentle dim" : "Active")))
    } else {
        state := (isManualExtraDimOn || manualExtraMonSet.Has(monIdx)) ? "Dimmed (manual)" : (extraMonDimmedSet.Has(monIdx) ? "Dimmed (idle)" : (extraMonPreDimSet.Has(monIdx) ? "Gentle dim" : "Active"))
    }
    ; Live countdown (only computed while Settings is open: this function is only called by the Live Status boxes)
    countdown := -1    ; seconds left, or -1 when there is no countdown; the box draws the number in its own control so it can turn red
    if ((state = "Active" || state = "Gentle dim") && autoOn && alpha > 0 && ctx != "movie_playing" && sec > 0) {
        lastTick := isPrimary ? lastPrimaryActiveTick : (extraMonLastActiveTick.Has(monIdx) ? extraMonLastActiveTick[monIdx] : lastExtraActiveTick)
        remaining := Max(0, Ceil(sec - (A_TickCount - lastTick) / 1000))
        countdown := remaining
    }
    return { now: nowTxt, after: delayTxt, state: state, countdown: countdown, icon: iconPath }
}

; Old two-line form of the same information (kept for anything else that still asks for it, e.g. diagnostics)
GetLiveStatusLines(monIdx, isPrimary) {
    p := GetLiveStatusParts(monIdx, isPrimary)
    line2 := "State: " p.state (p.countdown >= 0 ? LiveStatusSep() "Dims in " p.countdown " s" : "")
    return ["Now: " p.now LiveStatusSep() "Dims after: " p.after, line2, p.countdown, p.icon]
}

; [live-fade] Changes a Live Status text. When the text really changes, the new text eases in from the background colour
; (OnCtlColor reads LiveFadeMap) instead of snapping. Not used for the first fill, for the off-mode message or for the countdown.
SetLiveText(ctrl, txt, fade := true) {
    global LiveFadeMap, LiveFadeStart, LIVE_FADE_MS, LIVE_FADE_START
    if (ctrl.Text = txt) {
        return
    }
    if (fade && LIVE_FADE_MS > 0 && ctrl.Text != "" && txt != "") {
        LiveFadeMap[ctrl.Hwnd] := LIVE_FADE_START    ; set before the text changes, so the repaint already uses the starting colour
        LiveFadeStart[ctrl.Hwnd] := A_TickCount
        ctrl.Text := txt
        SetTimer(StepLiveFade, 16)
    } else {
        ctrl.Text := txt
    }
}

; Runs only while a fade is going (about 10 steps), then switches itself off. Time based, so a busy moment just skips frames.
StepLiveFade() {
    global LiveFadeMap, LiveFadeStart, LIVE_FADE_MS, LIVE_FADE_START
    if IsWindowDragActive() {
        return
    }
    now := A_TickCount
    finished := []
    for hwnd, startTick in LiveFadeStart {
        p := Min(1.0, (now - startTick) / LIVE_FADE_MS)
        eased := p * p * (3 - 2 * p)
        LiveFadeMap[hwnd] := LIVE_FADE_START + ((1.0 - LIVE_FADE_START) * eased)
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1)
        if (p >= 1.0) {
            finished.Push(hwnd)
        }
    }
    for hwnd in finished {
        LiveFadeStart.Delete(hwnd)
        LiveFadeMap.Delete(hwnd)
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1)
    }
    if (LiveFadeStart.Count = 0) {
        SetTimer(StepLiveFade, 0)
    }
}

AddLiveStatusBox(g, darkMode, monIdx, isPrimary, tabIdx) {
    global SettingsLayout, LiveStatusRefs, LiveMutedMap
    lay := SettingsLayout
    box := AddSectionBox(g, lay.bx, 538, lay.bw, 78, "Live Status", darkMode)
    RegisterGroupTitleTip(box, 110, "What OLED Engine is doing for this monitor right now, refreshed every second.`n`n"
        . "Now: the activity it detects (Desktop, Video playing / paused, Game, Competitive game), with the app and its icon. While Settings is open it looks at the app behind this window.`n"
        . "Dims after: the idle time that applies to that activity (or why it never dims).`n"
        . "State: Active, Gentle dim (the heads-up before a full dim), Dimmed (idle or manual), Blackout, or why dimming is paused.`n"
        . "Dims in: the live countdown to the next dim, shown in red for the last 3 seconds.")
    ; [live-grid] Two aligned columns. Left: Now / State. Right: Dims after / Dims in. Labels are muted, values are normal text.
    leftW  := Round(lay.iw * 0.6)
    lblW   := 44                      ; width of the "Now" / "State" label column
    rx     := lay.ix + leftW          ; right column: label x
    rvx    := rx + 72                 ; right column: value x
    lvx    := lay.ix + lblW           ; left column: value x
    lvW    := leftW - lblW - 12
    rvW    := lay.ir - rvx
    lblNow   := g.AddText("x" lay.ix " y562 w" (lblW - 4) " +0x100", "Now")
    lblState := g.AddText("x" lay.ix " y586 w" (lblW - 4) " +0x100", "State")
    lblAfter := g.AddText("x" rx " y562 w68 +0x100", "Dims after")
    lblIn    := g.AddText("x" rx " y586 w68 +0x100 Hidden", "Dims in")
    t1 := g.AddText("x" lvx " y562 w" lvW " +0x100 +0x4000", "")     ; Now (+0x4000 = trim with ... instead of overflowing)
    t2 := g.AddText("x" lvx " y586 w" lvW " +0x100 +0x4000", "")     ; State
    t4 := g.AddText("x" rvx " y562 w" rvW " +0x100 +0x4000", "")     ; Dims after
    t3 := g.AddText("x" rvx " y586 w80 +0x100 Hidden", "")           ; Dims in (own control so the seconds can turn red at 3 s or less)
    for c in [lblNow, lblState, lblAfter, lblIn, t1, t2, t3, t4] {
        StyleControlTheme(c, darkMode)
    }
    for c in [lblNow, lblState, lblAfter, lblIn] {
        LiveMutedMap[c.Hwnd] := true    ; painted in the muted theme colour by OnCtlColor
    }
    ; [live-icon] small app icon in front of the Now text (SS_ICON static; the icon itself is set with STM_SETIMAGE)
    pic := g.AddText("x" lvx " y563 w16 h16 +0x3 Hidden", "")
    ref := { t1: t1, t2: t2, t3: t3, t4: t4, lblNow: lblNow, lblState: lblState, lblAfter: lblAfter, lblIn: lblIn, pic: pic,
             picShown: false, iconPath: "", iconW: 20, ix: lay.ix, fullW: lay.iw, lvx: lvx, lvW: lvW,
             t3shown: false, offMode: false, mon: monIdx, primary: isPrimary, tab: tabIdx }
    LiveStatusRefs.Push(ref)
    try {
        lines := AnyMonitorAutoEnabled() ? GetLiveStatusParts(monIdx, isPrimary) : LiveStatusOffLines()
        ApplyLiveStatusLines(ref, lines)
    }
}

; Writes the Live Status grid. "lines" is the object from GetLiveStatusParts, or the two plain sentences from LiveStatusOffLines (an Array),
; which are shown full width without labels. The countdown ("Dims in") only shows while one runs; its seconds turn red at 3 s or less (LiveCountdownRedMap).
ApplyLiveStatusLines(ref, lines) {
    global LiveCountdownRedMap
    if (lines is Array) {
        if !ref.offMode {
            ref.offMode := true
            for c in [ref.lblNow, ref.lblState, ref.lblAfter, ref.lblIn, ref.t3, ref.t4, ref.pic] {
                c.Visible := false
            }
            ref.picShown := false
            ref.iconPath := ""
            ref.t3shown := false
            LiveCountdownRedMap[ref.t3.Hwnd] := false
            ref.t1.Move(ref.ix, , ref.fullW)
            ref.t2.Move(ref.ix, , ref.fullW)
        }
        SetLiveText(ref.t1, lines[1], false)
        SetLiveText(ref.t2, lines[2], false)
        return
    }
    if ref.offMode {
        ref.offMode := false
        for c in [ref.lblNow, ref.lblState, ref.lblAfter, ref.t4] {
            c.Visible := true
        }
        ref.t1.Move(ref.lvx, , ref.lvW)
        ref.t2.Move(ref.lvx, , ref.lvW)
    }
    ; [live-icon] icon of the app named in Now (the text shifts right to make room); hidden when there is none
    hIcon := (lines.icon != "") ? GetExeIconHandle(lines.icon) : 0
    if hIcon {
        if (ref.iconPath != lines.icon) {
            SendMessage(0x172, 1, hIcon, ref.pic)    ; STM_SETIMAGE, IMAGE_ICON (does not take ownership: the icon stays in the cache)
            ref.iconPath := lines.icon
        }
        if !ref.picShown {
            ref.t1.Move(ref.lvx + ref.iconW, , ref.lvW - ref.iconW)
            ref.pic.Visible := true
            ref.picShown := true
        }
    } else if ref.picShown {
        ref.pic.Visible := false
        ref.picShown := false
        ref.iconPath := ""
        ref.t1.Move(ref.lvx, , ref.lvW)
    }
    SetLiveText(ref.t1, lines.now)
    SetLiveText(ref.t2, lines.state)
    SetLiveText(ref.t4, lines.after)
    if (lines.countdown >= 0) {
        LiveCountdownRedMap[ref.t3.Hwnd] := (lines.countdown <= 3)    ; set before the text changes, so the repaint already uses the right colour
        numTxt := lines.countdown " s"
        if (ref.t3.Text != numTxt) {
            ref.t3.Text := numTxt
        }
        if !ref.t3shown {
            ref.lblIn.Visible := true
            ref.t3.Visible := true
            ref.t3shown := true
        }
    } else if ref.t3shown {
        LiveCountdownRedMap[ref.t3.Hwnd] := false
        ref.lblIn.Visible := false
        ref.t3.Visible := false
        ref.t3shown := false
    }
}
; [live-icon] Full path of the exe behind a foreground-window snapshot ("" when Windows will not tell, e.g. some elevated apps)
GetSnapExePath(snap) {
    static pathCache := Map()    ; window + process id -> exe path, so Windows is not asked again every second
    key := snap.hwnd "|" snap.pid
    if pathCache.Has(key) {
        return pathCache[key]
    }
    path := ""
    try path := WinGetProcessPath("ahk_id " snap.hwnd)
    if (path = "") {
        try path := ProcessGetPath(snap.pid)
    }
    if (path != "") {
        if (pathCache.Count > 128) {
            pathCache := Map()
        }
        pathCache[key] := path
    }
    return path
}

; [live-icon] Small icon handle for an exe, cached per path (the handles live as long as the script, one per app ever shown)
GetExeIconHandle(path) {
    static cache := Map()
    if (path = "") {
        return 0
    }
    if cache.Has(path) {
        return cache[path]
    }
    hSmall := 0
    try {
        hLarge := 0
        DllCall("shell32\ExtractIconExW", "Str", path, "Int", 0, "Ptr*", &hLarge, "Ptr*", &hSmall, "UInt", 1, "UInt")
        if hLarge {
            DllCall("DestroyIcon", "Ptr", hLarge)
        }
    }
    if !hSmall {    ; no icon resource in the exe: ask the shell (gives the generic app icon)
        try {
            sfi := Buffer(A_PtrSize + 8 + 520 + 160 + 8, 0)
            DllCall("shell32\SHGetFileInfoW", "Str", path, "UInt", 0, "Ptr", sfi, "UInt", sfi.Size, "UInt", 0x101, "UPtr")    ; SHGFI_ICON | SHGFI_SMALLICON
            hSmall := NumGet(sfi, 0, "Ptr")
        }
    }
    if hSmall {
        cache[path] := hSmall
    }
    return hSmall
}

; True when at least one detected monitor has "Auto dim when idle" turned on
AnyMonitorAutoEnabled() {
    global Primary_Auto_Enabled
    if Primary_Auto_Enabled {
        return true
    }
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx && GetExtraMonSetting(A_Index, "Auto")) {
            return true
        }
    }
    return false
}

; What the Live Status boxes show while it is switched off
LiveStatusOffLines() {
    return ["Live Status is off", "Turn on auto dim on a monitor to use it (saves CPU)."]
}

; [live-fast] The Live Status timer runs fast only while it can be seen. Hidden / minimized it just re-checks visibility once a
; second; on a tab without a Live Status box it re-checks every 250 ms (so a switch to a Monitor tab is picked up quickly).
StartLiveStatusTimer() {
    global LiveStatusPeriodMs, LIVE_STATUS_FAST_MS
    LiveStatusPeriodMs := LIVE_STATUS_FAST_MS
    SetTimer(SyncLiveStatusBoxes, LIVE_STATUS_FAST_MS)
}

StopLiveStatusTimer() {
    global LiveStatusPeriodMs, LiveStatusFast
    SetTimer(SyncLiveStatusBoxes, 0)
    LiveStatusPeriodMs := 0
    LiveStatusFast := false
}

SyncLiveStatusBoxes(*) {
    if IsWindowDragActive() {    ; [smooth-1]
        return
    }
    global SettingsGui, SettingsTabsCtrl, LiveStatusRefs, LiveStatusFast, LiveStatusPeriodMs
    global LIVE_STATUS_FAST_MS, LIVE_STATUS_TAB_MS, LIVE_STATUS_IDLE_MS, LIVE_STATUS_BG_MS
    if (!IsObject(SettingsGui) || LiveStatusRefs.Length = 0) {
        StopLiveStatusTimer()
        return
    }
    ; Settings minimized or hidden: nothing is visible, so skip all work
    visible := true
    try {
        if (WinGetMinMax("ahk_id " SettingsGui.Hwnd) = -1 || !DllCall("IsWindowVisible", "Ptr", SettingsGui.Hwnd, "Int")) {
            visible := false
        }
    }
    curTab := 0
    try curTab := SettingsTabsCtrl.Value
    onLiveTab := false
    if visible {
        for ref in LiveStatusRefs {
            if (ref.tab = curTab) {
                onLiveTab := true
                break
            }
        }
    }
    LiveStatusFast := (visible && onLiveTab)
    wantMs := !visible ? LIVE_STATUS_IDLE_MS : (onLiveTab ? (WinActive("ahk_id " SettingsGui.Hwnd) ? LIVE_STATUS_FAST_MS : LIVE_STATUS_BG_MS) : LIVE_STATUS_TAB_MS)
    if (wantMs != LiveStatusPeriodMs) {
        LiveStatusPeriodMs := wantMs
        SetTimer(SyncLiveStatusBoxes, wantMs)
    }
    if (!visible || !onLiveTab) {
        return
    }
      if !AnyMonitorAutoEnabled() {
        off := LiveStatusOffLines()
        for ref in LiveStatusRefs {
            try ApplyLiveStatusLines(ref, off)
        }
        return
    }
    curTab := 0
    try curTab := SettingsTabsCtrl.Value
    for ref in LiveStatusRefs {
        if (ref.tab != curTab) {
            continue
        }
        try {
            lines := GetLiveStatusParts(ref.mon, ref.primary)
            ApplyLiveStatusLines(ref, lines)
        }
    }
}

; ---- GDI+ helpers (anti-aliased toggle drawing) ------------------------------
GdipStart() {
    static token := 0
    if !token {
        si := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
        NumPut("UInt", 1, si, 0)
        DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0)
    }
    return token
}

GdipFillPill(gfx, x, y, w, h, argb) {
    br := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &br)
    DllCall("gdiplus\GdipFillEllipseI", "Ptr", gfx, "Ptr", br, "Int", x, "Int", y, "Int", h, "Int", h)
    DllCall("gdiplus\GdipFillEllipseI", "Ptr", gfx, "Ptr", br, "Int", x + w - h, "Int", y, "Int", h, "Int", h)
    DllCall("gdiplus\GdipFillRectangleI", "Ptr", gfx, "Ptr", br, "Int", x + h // 2, "Int", y, "Int", w - h, "Int", h)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", br)
}

GdipFillCircle(gfx, x, y, d, argb) {
    br := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argb, "Ptr*", &br)
    DllCall("gdiplus\GdipFillEllipseI", "Ptr", gfx, "Ptr", br, "Int", x, "Int", y, "Int", d, "Int", d)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", br)
}

BgrToArgb(bgr, alpha := 0xFF) {
    return (alpha << 24) | ((bgr & 0xFF) << 16) | (bgr & 0xFF00) | ((bgr >> 16) & 0xFF)
}

; ---- Settings window animation engine -------------------------------------------------------------------------------
; Any custom-drawn control in the Settings window can animate by asking UiAnimTrack(hwnd, target) for its current progress
; (0..1, eased) while it draws. target is where the control should end up (0 = off / left, 1 = on / right). The first time a
; control is seen it simply sits at its target (no animation on open). When the target changes, one shared 15 ms timer moves
; the progress over ~120 ms, repaints only that control each step, and stops itself when nothing is moving (zero idle cost).
UiAnimStore() {
    static s := {m: Map(), on: false, last: 0}
    return s
}

UiAnimTrack(hwnd, target) {
    global SettingsGui
    ; only controls inside the Settings window animate
    try {
        if (!IsObject(SettingsGui) || DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") != SettingsGui.Hwnd) {
            return target
        }
    } catch {
        return target
    }
    s := UiAnimStore()
    if !s.m.Has(hwnd) {
        s.m[hwnd] := {cur: target, tgt: target}
        return target
    }
    e := s.m[hwnd]
    if (e.tgt != target) {
        e.tgt := target
        if !s.on {
            s.on := true
            s.last := A_TickCount
            SetTimer(UiAnimTick, 15)
        }
    }
    return e.cur * e.cur * (3 - 2 * e.cur)
}

UiAnimTick() {
    s := UiAnimStore()
    now := A_TickCount
    step := Min(60, now - s.last) / 120    ; toggles slide + blend in ~120 ms
    s.last := now
    moving := false
    dead := []
    for hwnd, e in s.m {
        if !DllCall("IsWindow", "Ptr", hwnd, "Int") {
            dead.Push(hwnd)
            continue
        }
        if (e.cur = e.tgt) {
            continue
        }
        e.cur := (e.cur < e.tgt) ? Min(e.tgt, e.cur + step) : Max(e.tgt, e.cur - step)
        if (e.cur != e.tgt) {
            moving := true
        }
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
        DllCall("UpdateWindow", "Ptr", hwnd)
    }
    for hwnd in dead {
        s.m.Delete(hwnd)
    }
    if !moving {
        SetTimer(UiAnimTick, 0)
        s.on := false
    }
}

; Blends two 0xAARRGGBB colours (p = 0 gives a, p = 1 gives b)
BlendArgb(a, b, p) {
    out := 0
    for sh in [24, 16, 8, 0] {
        ca := (a >> sh) & 0xFF
        cb := (b >> sh) & 0xFF
        out |= (Round(ca + (cb - ca) * p) & 0xFF) << sh
    }
    return out
}

; [flicker-fix] Off-screen painting for the custom-drawn controls. Drawing the background, track, knob and text straight onto the
; screen showed every step on every click / hover / drag (the flicker). Now each control is drawn into a memory bitmap and copied once.
BufferedPaintBegin(hdc, l, t, r, b, &bp) {
    bp := {mem: 0, bmp: 0, old: 0, screen: hdc, x: l, y: t, w: r - l, h: b - t}
    if (bp.w <= 0 || bp.h <= 0) {
        return hdc
    }
    mem := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
    if !mem {
        return hdc
    }
    bmp := DllCall("CreateCompatibleBitmap", "Ptr", hdc, "Int", bp.w, "Int", bp.h, "Ptr")
    if !bmp {
        DllCall("DeleteDC", "Ptr", mem)
        return hdc
    }
    bp.old := DllCall("SelectObject", "Ptr", mem, "Ptr", bmp, "Ptr")
    bp.mem := mem
    bp.bmp := bmp
    return mem
}

BufferedPaintEnd(bp) {
    if !IsObject(bp) || !bp.mem {
        return
    }
    DllCall("BitBlt", "Ptr", bp.screen, "Int", bp.x, "Int", bp.y, "Int", bp.w, "Int", bp.h, "Ptr", bp.mem, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
    DllCall("SelectObject", "Ptr", bp.mem, "Ptr", bp.old)
    DllCall("DeleteObject", "Ptr", bp.bmp)
    DllCall("DeleteDC", "Ptr", bp.mem)
    bp.mem := 0
}

; Paints the NM_CUSTOMDRAW checkbox as a modern on/off switch followed by its label.
OnCheckboxCustomDraw(chkCtrl, lParam) {
    global UI_Dark_Mode
    static nmh := (A_PtrSize = 8) ? 24 : 12
    stage := NumGet(lParam + nmh, 0, "UInt")
    if (stage != 0x00000001) {
        return 0
    }
    hdcOff := nmh + A_PtrSize
    rcOff  := hdcOff + A_PtrSize
    hdc    := NumGet(lParam, hdcOff, "Ptr")
    l := NumGet(lParam, rcOff, "Int")
    t := NumGet(lParam, rcOff + 4, "Int")
    r := NumGet(lParam, rcOff + 8, "Int")
    b := NumGet(lParam, rcOff + 12, "Int")
    state := NumGet(lParam, rcOff + 16 + A_PtrSize, "UInt")

    enabled := DllCall("IsWindowEnabled", "Ptr", chkCtrl.Hwnd, "Int")
    checked := DllCall("SendMessage", "Ptr", chkCtrl.Hwnd, "UInt", 0x00F0, "Ptr", 0, "Ptr", 0, "Ptr") = 1

    ; [flicker-fix] draw off-screen, copy once at the end
    bp := ""
    hdc := BufferedPaintBegin(hdc, l, t, r, b, &bp)
    if bp.mem {
        l := 0, t := 0, r := bp.w, b := bp.h
    }
    ; background (same colour the page uses)
    bgRc := Buffer(16, 0)
    NumPut("Int", l, "Int", t, "Int", r, "Int", b, bgRc)
    bgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
    DllCall("FillRect", "Ptr", hdc, "Ptr", bgRc.Ptr, "Ptr", bgBrush)
    DllCall("DeleteObject", "Ptr", bgBrush)

    ; switch geometry
    tw := 32, th := 18
    tx := l + 1
    ty := ((t + b) // 2) - (th // 2)

    accent := BgrToArgb(GetWindowsAccentColorBGR())
    if enabled {
        offCol := UI_Dark_Mode ? 0xFF4A4A52 : 0xFFC4C7CE
        onCol  := accent
        knobCol  := 0xFFFFFFFF
    } else {
        offCol := UI_Dark_Mode ? 0xFF2F2F34 : 0xFFE2E4E8
        onCol  := BgrToArgb(GetWindowsAccentColorBGR(), 0x55)
        knobCol  := UI_Dark_Mode ? 0xFF6B6B74 : 0xFFF4F4F6
    }
    ; [anim] knob slides and the track colour blends instead of snapping (progress 0 = off, 1 = on)
    prog := UiAnimTrack(chkCtrl.Hwnd, checked ? 1 : 0)
    trackCol := BlendArgb(offCol, onCol, prog)

    GdipStart()
    gfx := 0
    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &gfx)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)
    if (state & 0x0010) && enabled {
        GdipFillPill(gfx, tx - 2, ty - 2, tw + 4, th + 4, BgrToArgb(GetWindowsAccentColorBGR(), 0x55))
    }
    GdipFillPill(gfx, tx, ty, tw, th, trackCol)
    knobD := th - 6
    knobX := Round((tx + 3) + ((tx + tw - knobD - 3) - (tx + 3)) * prog)
    GdipFillCircle(gfx, knobX, ty + 3, knobD, knobCol)
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)

; label
    hFont := DllCall("SendMessage", "Ptr", chkCtrl.Hwnd, "UInt", 0x0031, "Ptr", 0, "Ptr", 0, "Ptr")
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    txtCol := enabled ? (UI_Dark_Mode ? 0xFFFFFF : 0x000000) : (UI_Dark_Mode ? 0x776E6E : 0x9A9EA6)
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", txtCol)
    textRc := Buffer(16, 0)
    NumPut("Int", l + tw + 10, "Int", t, "Int", r, "Int", b, textRc)
    DllCall("DrawTextW", "Ptr", hdc, "Str", chkCtrl.Text, "Int", -1, "Ptr", textRc.Ptr, "UInt", 0x8024)   ; LEFT|VCENTER|SINGLELINE|END_ELLIPSIS
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
    BufferedPaintEnd(bp)
    return 0x00000004   ; CDRF_SKIPDEFAULT
}

; Paints the SDR | HDR button as a two-segment pill: the active side is highlighted.
OnSdrHdrSwitchDraw(swCtrl, lParam) {
    global UI_Dark_Mode, HdrSwitchMap
    static nmh := (A_PtrSize = 8) ? 24 : 12
    stage := NumGet(lParam + nmh, 0, "UInt")
    if (stage != 0x00000001) {
        return 0
    }
    hdcOff := nmh + A_PtrSize
    rcOff  := hdcOff + A_PtrSize
    hdc    := NumGet(lParam, hdcOff, "Ptr")
    l := NumGet(lParam, rcOff, "Int")
    t := NumGet(lParam, rcOff + 4, "Int")
    r := NumGet(lParam, rcOff + 8, "Int")
    b := NumGet(lParam, rcOff + 12, "Int")

    info := HdrSwitchMap.Has(swCtrl.Hwnd) ? HdrSwitchMap[swCtrl.Hwnd] : ""
    supported := IsObject(info) ? info.supported : false
    isHdr     := IsObject(info) ? (info.supported && info.enabled) : false
    active    := IsObject(info) ? (info.supported && info.masterEnabled) : false
    clickable := DllCall("IsWindowEnabled", "Ptr", swCtrl.Hwnd, "Int") && active

    ; [flicker-fix] draw off-screen, copy once at the end
    bp := ""
    hdc := BufferedPaintBegin(hdc, l, t, r, b, &bp)
    if bp.mem {
        l := 0, t := 0, r := bp.w, b := bp.h
    }
    bgRc := Buffer(16, 0)
    NumPut("Int", l, "Int", t, "Int", r, "Int", b, bgRc)
    bgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
    DllCall("FillRect", "Ptr", hdc, "Ptr", bgRc.Ptr, "Ptr", bgBrush)
    DllCall("DeleteObject", "Ptr", bgBrush)

    w := r - l
    h := b - t
    half := w // 2
    GdipStart()
    gfx := 0
    DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &gfx)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)
    GdipFillPill(gfx, l, t, w, h, UI_Dark_Mode ? 0xFF303036 : 0xFFE3E6EB)
    ; [anim] the highlighted segment slides between SDR and HDR and blends its colour (progress 0 = SDR, 1 = HDR)
    prog := UiAnimTrack(swCtrl.Hwnd, isHdr ? 1 : 0)
    segX := Round((l + 2) + ((l + half) - (l + 2)) * prog)
    if clickable {
        sdrCol := UI_Dark_Mode ? 0xFF3F7FD9 : 0xFF2F6FE0
        hdrCol := UI_Dark_Mode ? 0xFF3E9A62 : 0xFF2F8F57
        GdipFillPill(gfx, segX, t + 2, half - 2, h - 4, BlendArgb(sdrCol, hdrCol, prog))
    } else if supported {
        GdipFillPill(gfx, segX, t + 2, half - 2, h - 4, UI_Dark_Mode ? 0xFF4A4A52 : 0xFFC9CDD4)
    }
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)

    hFont := DllCall("SendMessage", "Ptr", swCtrl.Hwnd, "UInt", 0x0031, "Ptr", 0, "Ptr", 0, "Ptr")
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    mutedCol := UI_Dark_Mode ? 0x9A9A9A : 0x6B6B6B
    for idx, label in ["SDR", "HDR"] {
        segActive := supported && ((idx = 2) = (prog > 0.5))
        DllCall("SetTextColor", "Ptr", hdc, "UInt", (segActive && clickable) ? 0xFFFFFF : mutedCol)
        rc := Buffer(16, 0)
        NumPut("Int", l + (idx - 1) * half, "Int", t, "Int", l + idx * half, "Int", b, rc)
        DllCall("DrawTextW", "Ptr", hdc, "Str", label, "Int", -1, "Ptr", rc.Ptr, "UInt", 0x25)   ; CENTER|VCENTER|SINGLELINE
    }
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
    BufferedPaintEnd(bp)
    return 0x00000004
}

; [slider-box-fix] The custom slider paint already fills its whole area off-screen (OnSliderCustomDraw), so the system's own
; background erase is never needed. It used to run first, in the default light / grey brush, and flashed as a box behind the
; slider whenever it was dragged quickly. SliderSwallowErase turns that erase off; SliderRedrawNoErase repaints without it.
SliderSwallowErase(hwnd) {
    static cb := 0
    if !cb {
        cb := CallbackCreate(SliderEraseSubclassProc, "Fast", 6)
    }
    DllCall("comctl32\SetWindowSubclass", "Ptr", hwnd, "Ptr", cb, "UPtr", 0x534C44, "UPtr", 0)
}

SliderEraseSubclassProc(hwnd, msg, wParam, lParam, idSubclass, refData) {
    if (msg = 0x0014) {    ; WM_ERASEBKGND: claim it is already done
        return 1
    }
    return DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
}

SliderRedrawNoErase(ctrl) {
    ; RDW_INVALIDATE | RDW_UPDATENOW, no RDW_ERASE
    DllCall("RedrawWindow", "Ptr", ctrl.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0101)
}

OnSliderCustomDraw(sldCtrl, lParam) {
    global UI_Dark_Mode
    nmhdrSize := (A_PtrSize = 8) ? 24 : 12
    drawStage := NumGet(lParam + nmhdrSize, 0, "UInt")

    if (drawStage = 0x00000001) {
        ; [flicker-fix] draw channel + thumb together into one off-screen bitmap (was: background fill, then channel, then thumb, each visible)
        hdc0 := NumGet(lParam + nmhdrSize + 8, 0, "Ptr")
        cliRc0 := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", sldCtrl.Hwnd, "Ptr", cliRc0.Ptr)
        bp := ""
        hdc := BufferedPaintBegin(hdc0, 0, 0, NumGet(cliRc0, 8, "Int"), NumGet(cliRc0, 12, "Int"), &bp)
        if !bp.mem {
            return 0x00000020    ; could not make a bitmap: fall back to the old per-part drawing
        }
        isEnabled := DllCall("IsWindowEnabled", "Ptr", sldCtrl.Hwnd, "Int")
        accentCol := isEnabled ? GetWindowsAccentColorBGR() : (UI_Dark_Mode ? 0x52525B : 0xB4B8C0)
        bgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
        DllCall("FillRect", "Ptr", hdc, "Ptr", cliRc0.Ptr, "Ptr", bgBrush)
        DllCall("DeleteObject", "Ptr", bgBrush)
        chRc := Buffer(16, 0)
        DllCall("SendMessage", "Ptr", sldCtrl.Hwnd, "UInt", 0x041A, "Ptr", 0, "Ptr", chRc.Ptr)
        cL := NumGet(chRc, 0, "Int")
        cR := NumGet(chRc, 8, "Int")
        midY := (NumGet(chRc, 4, "Int") + NumGet(chRc, 12, "Int")) // 2
        thRc := Buffer(16, 0)
        DllCall("SendMessage", "Ptr", sldCtrl.Hwnd, "UInt", 0x0419, "Ptr", 0, "Ptr", thRc.Ptr)
        thMidX := (NumGet(thRc, 0, "Int") + NumGet(thRc, 8, "Int")) // 2
        thMidY := (NumGet(thRc, 4, "Int") + NumGet(thRc, 12, "Int")) // 2
        tMidX := Max(cL, Min(cR, thMidX))
        trackBg := UI_Dark_Mode ? 0x3F3F46 : 0xD4D4D8
        DrawRoundedFillRect(hdc, cL, midY - 2, cR, midY + 2, 4, trackBg)
        if (tMidX > cL) {
            DrawRoundedFillRect(hdc, cL, midY - 2, tMidX, midY + 2, 4, accentCol)
        }
        outerBg := UI_Dark_Mode ? 0x2B2B30 : 0xFFFFFF
        outerBd := UI_Dark_Mode ? 0x52525B : 0xC4C7CE
        DrawRoundedRectWithBorder(hdc, thMidX - 7, thMidY - 7, thMidX + 7, thMidY + 7, 14, outerBg, outerBd)
        DrawRoundedFillRect(hdc, thMidX - 4, thMidY - 4, thMidX + 4, thMidY + 4, 8, accentCol)
        BufferedPaintEnd(bp)
        return 0x00000004
    }
    if (drawStage = 0x00010001) {
        hdc      := NumGet(lParam + nmhdrSize + 8, 0, "Ptr")
        rcPtr    := lParam + nmhdrSize + 8 + A_PtrSize
        left     := NumGet(rcPtr, 0, "Int")
        top      := NumGet(rcPtr, 4, "Int")
        right    := NumGet(rcPtr, 8, "Int")
        bottom   := NumGet(rcPtr, 12, "Int")
        itemSpec := NumGet(lParam + nmhdrSize + 8 + A_PtrSize + 16, 0, "UPtr")

        isEnabled := DllCall("IsWindowEnabled", "Ptr", sldCtrl.Hwnd, "Int")
        accentCol := isEnabled ? GetWindowsAccentColorBGR() : (UI_Dark_Mode ? 0x52525B : 0xB4B8C0)

        if (itemSpec = 3) {
            cliRc := Buffer(16, 0)
            DllCall("GetClientRect", "Ptr", sldCtrl.Hwnd, "Ptr", cliRc.Ptr)
            bgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
            DllCall("FillRect", "Ptr", hdc, "Ptr", cliRc.Ptr, "Ptr", bgBrush)
            DllCall("DeleteObject", "Ptr", bgBrush)

            chRc := Buffer(16, 0)
            DllCall("SendMessage", "Ptr", sldCtrl.Hwnd, "UInt", 0x041A, "Ptr", 0, "Ptr", chRc.Ptr)
            cL := NumGet(chRc, 0, "Int")
            cR := NumGet(chRc, 8, "Int")
            midY := (top + bottom) // 2

            thRc := Buffer(16, 0)
            DllCall("SendMessage", "Ptr", sldCtrl.Hwnd, "UInt", 0x0419, "Ptr", 0, "Ptr", thRc.Ptr)
            tMidX := (NumGet(thRc, 0, "Int") + NumGet(thRc, 8, "Int")) // 2
            tMidX := Max(cL, Min(cR, tMidX))

            trackBg := UI_Dark_Mode ? 0x3F3F46 : 0xD4D4D8
            DrawRoundedFillRect(hdc, cL, midY - 2, cR, midY + 2, 4, trackBg)
            if (tMidX > cL) {
                DrawRoundedFillRect(hdc, cL, midY - 2, tMidX, midY + 2, 4, accentCol)
            }
            return 0x00000004
        }
        if (itemSpec = 2) {
            cx := (left + right) // 2
            cy := (top + bottom) // 2
            outerBg := UI_Dark_Mode ? 0x2B2B30 : 0xFFFFFF
            outerBd := UI_Dark_Mode ? 0x52525B : 0xC4C7CE
            DrawRoundedRectWithBorder(hdc, cx - 7, cy - 7, cx + 7, cy + 7, 14, outerBg, outerBd)
            DrawRoundedFillRect(hdc, cx - 4, cy - 4, cx + 4, cy + 4, 8, accentCol)
            return 0x00000004
        }
    }
    return 0
}

DrawRoundedFillRect(hdc, l, t, r, b, radius, fillCol) {
    hPen   := DllCall("CreatePen", "Int", 0, "Int", 1, "UInt", fillCol, "Ptr")
    hBrush := DllCall("CreateSolidBrush", "UInt", fillCol, "Ptr")
    oldP   := DllCall("SelectObject", "Ptr", hdc, "Ptr", hPen, "Ptr")
    oldB   := DllCall("SelectObject", "Ptr", hdc, "Ptr", hBrush, "Ptr")
    DllCall("RoundRect", "Ptr", hdc, "Int", l, "Int", t, "Int", r, "Int", b, "Int", radius, "Int", radius)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldP)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldB)
    DllCall("DeleteObject", "Ptr", hPen)
    DllCall("DeleteObject", "Ptr", hBrush)
}

DrawRoundedRectWithBorder(hdc, l, t, r, b, radius, fillCol, borderCol) {
    hPen   := DllCall("CreatePen", "Int", 0, "Int", 1, "UInt", borderCol, "Ptr")
    hBrush := DllCall("CreateSolidBrush", "UInt", fillCol, "Ptr")
    oldP   := DllCall("SelectObject", "Ptr", hdc, "Ptr", hPen, "Ptr")
    oldB   := DllCall("SelectObject", "Ptr", hdc, "Ptr", hBrush, "Ptr")
    DllCall("RoundRect", "Ptr", hdc, "Int", l, "Int", t, "Int", r, "Int", b, "Int", radius, "Int", radius)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldP)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldB)
    DllCall("DeleteObject", "Ptr", hPen)
    DllCall("DeleteObject", "Ptr", hBrush)
}

OnTabDrawItem(wParam, lParam, msg, hwnd) {
         global SettingsTabsCtrl, SectionBoxTitles, UI_Dark_Mode, ThemeBgRgb, ThemeSurfaceRgb, ThemeTextRgb, ThemeBorderRgb, ThemeAccentRgb
    ctype := NumGet(lParam, 0, "UInt")               ; 101 = tab item, 5 = static
    if (ctype != 101 && ctype != 5) {
        return
    }
    o := (A_PtrSize = 8) ? 24 : 20
    hwndItem := NumGet(lParam, o, "Ptr")
    hdc := NumGet(lParam, o + A_PtrSize, "Ptr")
    rc  := lParam + o + 2 * A_PtrSize
    l := NumGet(rc, 0, "Int"), t := NumGet(rc, 4, "Int"), r := NumGet(rc, 8, "Int"), b := NumGet(rc, 12, "Int")

    ; ---------- rounded section box ----------
    if (ctype = 5) {
        if !SectionBoxTitles.Has(hwndItem) {
            return
        }
        title := StrReplace(SectionBoxTitles[hwndItem], "&&", "&")
        hFont := SendMessage(0x31, 0, 0, hwndItem)
        oldF := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
        trc := Buffer(16, 0)
        DllCall("DrawTextW", "Ptr", hdc, "Str", title, "Int", -1, "Ptr", trc.Ptr, "UInt", 0x800 | 0x400 | 0x20)
        tw := NumGet(trc, 8, "Int"), th := NumGet(trc, 12, "Int")
                borderCol := ThemeBorderRgb
        saved := DllCall("SaveDC", "Ptr", hdc)
        DllCall("ExcludeClipRect", "Ptr", hdc, "Int", l + 10, "Int", t, "Int", l + 18 + tw, "Int", t + th + 2)
        hPen := DllCall("CreatePen", "Int", 0, "Int", 1, "UInt", RgbToBgr(borderCol), "Ptr")
        DllCall("SelectObject", "Ptr", hdc, "Ptr", hPen)
        DllCall("SelectObject", "Ptr", hdc, "Ptr", DllCall("GetStockObject", "Int", 5, "Ptr"))   ; NULL_BRUSH
        DllCall("RoundRect", "Ptr", hdc, "Int", l, "Int", t + th // 2, "Int", r - 1, "Int", b - 1, "Int", 12, "Int", 12)
        DllCall("RestoreDC", "Ptr", hdc, "Int", saved)
        DllCall("DeleteObject", "Ptr", hPen)
        DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
                DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(UI_Modern_Look ? MixRgb(ThemeTextRgb, ThemeAccentRgb, 0.40) : ThemeTextRgb))    ; accent-tinted headings
        NumPut("Int", l + 14, trc, 0), NumPut("Int", t, trc, 4), NumPut("Int", r, trc, 8), NumPut("Int", t + th, trc, 12)
        DllCall("DrawTextW", "Ptr", hdc, "Str", title, "Int", -1, "Ptr", trc.Ptr, "UInt", 0x800 | 0x20)
        if oldF {
            DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)
        }
        return 1
    }

    ; ---------- rounded pill tab ----------
    if !IsObject(SettingsTabsCtrl) {
        return
    }
    try {
        if (hwndItem != SettingsTabsCtrl.Hwnd) {
            return
        }
    } catch {
        return
    }
    itemId := NumGet(lParam, 8, "UInt")
    state  := NumGet(lParam, 16, "UInt")

    tciOff := (A_PtrSize = 8) ? 16 : 12
    tci := Buffer((A_PtrSize = 8) ? 40 : 28, 0)
    txt := Buffer(512, 0)
    NumPut("UInt", 1, tci, 0)
    NumPut("Ptr", txt.Ptr, tci, tciOff)
    NumPut("Int", 256, tci, tciOff + A_PtrSize)
    SendMessage(0x133C, itemId, tci.Ptr, hwndItem)
    label := StrGet(txt, "UTF-16")

    ; [flicker-fix] draw the tab off-screen and copy it once; hover progress (0..1) comes from the hover animation
    tabProg := TabHoverState().prog.Get(itemId + 1, 0)
    hov := tabProg * tabProg * (3 - 2 * tabProg)
    bp := ""
    ox := l - 2, oy := t - 2
    hdc := BufferedPaintBegin(hdc, ox, oy, r + 2, b + 2, &bp)
    if bp.mem {
        l -= ox, t -= oy, r -= ox, b -= oy
    }
    pill := TabPillState()
    selected := (state & 1) && !pill.anim    ; while the pill glides, every tab draws as unselected and the pill is painted over them
    bg := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
    fillRc := Buffer(16, 0)
    NumPut("Int", l - 2, fillRc, 0), NumPut("Int", t - 2, fillRc, 4), NumPut("Int", r + 2, fillRc, 8), NumPut("Int", b + 2, fillRc, 12)
    DllCall("FillRect", "Ptr", hdc, "Ptr", fillRc.Ptr, "Ptr", bg)
    DllCall("DeleteObject", "Ptr", bg)

        if selected {
        fillCol   := MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, UI_Modern_Look ? 0.90 : (UI_Dark_Mode ? 0.65 : 0.80))
        borderCol := MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, 0.92)
    } else {
        fillCol   := hov > 0 ? MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, 0.16 * hov) : ThemeSurfaceRgb
        borderCol := MixRgb(ThemeBgRgb, UI_Dark_Mode ? 0xFFFFFF : 0x000000, 0.16)
    }
    if UI_Soft_Look {
        borderCol := fillCol    ; no outline around the pill
    }
    grow := Round(2 * hov)
    vgrow := (hov > 0.5) ? 1 : 0
    DrawRoundedRectWithBorder(hdc, l + 2 - grow, t + 2 - vgrow, r - 2 + grow, b - 1 + vgrow, 14, RgbToBgr(fillCol), RgbToBgr(borderCol))

    ; [anim] the gliding pill is painted over every tab it passes; each tab only keeps the part inside its own bitmap
    pillOv := 0
    pFill := 0
    if pill.anim {
        pFill   := MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, UI_Modern_Look ? 0.90 : (UI_Dark_Mode ? 0.65 : 0.80))
        pBorder := UI_Soft_Look ? pFill : MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, 0.92)
        pl := pill.curL - (bp.mem ? ox : 0)
        pr := pill.curR - (bp.mem ? ox : 0)
        DrawRoundedRectWithBorder(hdc, pl, pill.top - (bp.mem ? oy : 0), pr, pill.bottom - (bp.mem ? oy : 0), 14, RgbToBgr(pFill), RgbToBgr(pBorder))
        pillOv := Max(0, Min(pr, r - 2) - Max(pl, l + 2)) / Max(1, r - l - 4)
    }

    ; smaller font so long names fit
    hFont := SendMessage(0x31, 0, 0, hwndItem)
    small := 0
    static smallKey := 0, smallFont := 0    ; [tab-anim] the 84% font is built once per tab font, not on every frame of every tab
    if hFont {
        if (hFont != smallKey || !smallFont) {
            if smallFont {
                DllCall("DeleteObject", "Ptr", smallFont)
                smallFont := 0
            }
            lf := Buffer(92, 0)
            if DllCall("GetObject", "Ptr", hFont, "Int", 92, "Ptr", lf.Ptr) {
                NumPut("Int", Round(NumGet(lf, 0, "Int") * 0.84), lf, 0)
                smallFont := DllCall("CreateFontIndirectW", "Ptr", lf.Ptr, "Ptr")
            }
            smallKey := hFont
        }
        small := smallFont
    }
    oldF := DllCall("SelectObject", "Ptr", hdc, "Ptr", small ? small : hFont, "Ptr")
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)

    if (selected || pillOv > 0.5) {
        litCol := selected ? fillCol : pFill
        fillLum := (((litCol >> 16) & 0xFF) * 299 + ((litCol >> 8) & 0xFF) * 587 + (litCol & 0xFF) * 114) / 1000
        tabTxtCol := (fillLum < 145) ? 0xFFFFFF : 0x111111
    } else {
        tabTxtCol := UI_Dark_Mode ? 0xD8D8D8 : 0x202020
    }
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(tabTxtCol))

    txtRc := Buffer(16, 0)
    NumPut("Int", l + 2, txtRc, 0), NumPut("Int", t, txtRc, 4), NumPut("Int", r - 2, txtRc, 8), NumPut("Int", b, txtRc, 12)
    DllCall("DrawTextW", "Ptr", hdc, "Str", label, "Int", -1, "Ptr", txtRc.Ptr, "UInt", 0x8825)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)
    BufferedPaintEnd(bp)
    return 1
}

OnLvCustomDraw(lvCtrl, lParam) {
    global trayDraftRef, UI_Dark_Mode
    nmhdrSize := (A_PtrSize = 8) ? 24 : 12
    drawStage := NumGet(lParam + nmhdrSize, 0, "UInt")

    if (drawStage = 0x00000001) {
        return 0x00000020
    }
    if (drawStage = 0x00010001) {
        rowIdx := NumGet(lParam + nmhdrSize + 8 + A_PtrSize, 0, "UPtr") + 1
        if (rowIdx >= 1 && rowIdx <= trayDraftRef.Length) {
            isEnabled := trayDraftRef[rowIdx].enabled
            if !isEnabled {
                NumPut("UInt", UI_Dark_Mode ? 0x7A7A80 : 0x8C8C94, lParam + nmhdrSize + 8 + (A_PtrSize * 3), 0)
            } else {
                NumPut("UInt", UI_Dark_Mode ? 0xFFFFFF : 0x000000, lParam + nmhdrSize + 8 + (A_PtrSize * 3), 0)
            }
        }
        return 0x00000002
    }
    return 0
}

OnCtlColor(wParam, lParam, msg, hwnd) {
    global UI_Dark_Mode, SettingsGui, StatsPromptGui, RefreshPromptGui, HdrSwitchMap, CareUiRefs
    global themeBgBrush, themeSurfaceBrush, SectionTitleHwnds, ThemeAccentRgb, SettingsHintCtrl, LiveCountdownRedMap, LiveMutedMap, LiveFadeMap

    isOurWindow := false
    if (IsObject(SettingsGui) && hwnd = SettingsGui.Hwnd) {
        isOurWindow := true
    } else if (IsObject(StatsPromptGui) && hwnd = StatsPromptGui.gui.Hwnd) {
        isOurWindow := true
    } else if (IsObject(RefreshPromptGui) && hwnd = RefreshPromptGui.Hwnd) {
        isOurWindow := true
    } else if (IsObject(NeverDim.Dlg) && hwnd = NeverDim.Dlg.Hwnd) {
        isOurWindow := true
    }
    if !isOurWindow {
        return
    }

    hdc := wParam
    ; windows built elsewhere (e.g. Never Dim) get their boxes styled on first paint
    if !DllCall("GetPropW", "Ptr", hwnd, "Str", "OEBoxQueued", "Ptr") {
        DllCall("SetPropW", "Ptr", hwnd, "Str", "OEBoxQueued", "Ptr", 1)
        SetTimer(SkinWindow.Bind(hwnd), -60)
    }

    isRedAlertText := false
    if lParam {
        if (CareUiRefs.Has("secBang") && IsObject(CareUiRefs["secBang"]) && lParam = CareUiRefs["secBang"].Hwnd) {
            isRedAlertText := true
        } else if (CareUiRefs.Has("btnBang") && IsObject(CareUiRefs["btnBang"]) && lParam = CareUiRefs["btnBang"].Hwnd) {
            isRedAlertText := true
        } else if (LiveCountdownRedMap.Has(lParam) && LiveCountdownRedMap[lParam]) {    ; Live Status countdown at 3 s or less
            isRedAlertText := true
        }
    }

    isCtrlEnabled := lParam ? DllCall("IsWindowEnabled", "Ptr", lParam, "Int") : true

       textColor := isRedAlertText ? RgbToBgr(EnsureContrast(0xFF3B30, ThemeBgRgb, 3.0)) : RgbToBgr(isCtrlEnabled ? ThemeTextRgb : ThemeDisabledRgb)
    if (lParam && LiveMutedMap.Has(lParam)) {    ; [live-grid] Live Status labels ("Now", "State", ...) in the muted colour
        textColor := RgbToBgr(ThemeMutedRgb)
    }
    if (lParam && LiveFadeMap.Has(lParam)) {    ; [live-fade] new Live Status text easing in from the background colour
        textColor := RgbToBgr(MixRgb(PaintBgRgb(), (LiveMutedMap.Has(lParam) ? ThemeMutedRgb : ThemeTextRgb), LiveFadeMap[lParam]))
    }
    if (UI_Modern_Look && lParam && isCtrlEnabled && SectionTitleHwnds.Has(lParam)) {
        textColor := RgbToBgr(MixRgb(ThemeTextRgb, ThemeAccentRgb, 0.45))    ; accent-tinted section heading
    }
    if (lParam && IsObject(SettingsHintCtrl) && lParam = SettingsHintCtrl.Hwnd) {    ; [anim] status line cross-fade
        textColor := RgbToBgr(MixRgb(ThemeBgRgb, ThemeTextRgb, BannerFadeState().prog))
    }
    DllCall("SetTextColor", "Ptr", hdc, "UInt", textColor)
  if (msg = 0x0133 || msg = 0x0134) {
        surfRgb := (ThemeSurfaceRgb = 0x000000) ? 0x121212 : ThemeSurfaceRgb
        DllCall("SetBkColor", "Ptr", hdc, "UInt", RgbToBgr(surfRgb))
        DllCall("SetBkMode", "Ptr", hdc, "Int", 2)
        return (ThemeSurfaceRgb = 0x000000) ? DllCall("GetStockObject", "Int", 4, "Ptr") : themeSurfaceBrush    ; DKGRAY_BRUSH fallback prevents DWM alpha=0 punch-through on pure black
    }
    DllCall("SetBkColor", "Ptr", hdc, "UInt", RgbToBgr(PaintBgRgb()))
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    return themeBgBrush
}

; ------------------------------------------------------------------------------
; Adaptive boxes: buttons, dropdowns, spin arrows and edit borders use a shade of the theme background
; (lighter on dark themes, darker on light themes). Colours are read at paint time, so they follow theme changes.
; ------------------------------------------------------------------------------
BoxColor(amount) {
    global ThemeBgRgb, UI_Dark_Mode
    return MixRgb(ThemeBgRgb, UI_Dark_Mode ? 0xFFFFFF : 0x000000, amount)
}

SkinWindow(hwnd) {
    child := DllCall("GetWindow", "Ptr", hwnd, "UInt", 5, "Ptr")        ; GW_CHILD
    while child {
        SkinControl(child)
        SkinWindow(child)
        child := DllCall("GetWindow", "Ptr", child, "UInt", 2, "Ptr")   ; GW_HWNDNEXT
    }
}

BoxSubclassCb() {
    static cb := CallbackCreate(BoxSubclassProc, , 6)
    return cb
}

SkinControl(hwnd) {
    global HdrSwitchMap
    if DllCall("GetPropW", "Ptr", hwnd, "Str", "OEBoxSkin", "Ptr") {
        return
    }
    cls := Buffer(128, 0)
    DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", cls, "Int", 64)
    name := StrLower(StrGet(cls, "UTF-16"))
    style := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "Int")
    if (name = "button") {
        if ((style & 0xF) > 1 || HdrSwitchMap.Has(hwnd)) {    ; only normal push buttons
            return
        }
        ctrl := ""
        try ctrl := GuiCtrlFromHwnd(hwnd)
        if !IsObject(ctrl) {
            return
        }
        ctrl.OnNotify(-12, OnPushButtonDraw)
    } else if (name = "combobox" || name = "msctls_updown32" || name = "edit" || name = "listbox"
        || name = "syslistview32" || name = "msctls_hotkey32") {
        if (name = "combobox" && (style & 0x3) < 2) {
            return
        }
        if (name = "edit" || name = "listbox") {
            exStyle := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -20, "Int")
            if !((style & 0x00800000) || (exStyle & 0x200)) {    ; borderless edits stay as they are
                return
            }
        }
        kind := (name = "combobox") ? 1 : (name = "msctls_updown32") ? 2 : (name = "syslistview32") ? 4
            : (name = "msctls_hotkey32") ? 5 : 3
        if (kind = 4) {    ; the white system grid lines cannot be recoloured, so they are switched off
            SendMessage(0x1036, 0x0001, 0, hwnd)    ; LVM_SETEXTENDEDLISTVIEWSTYLE, LVS_EX_GRIDLINES off
        }
        DllCall("comctl32\SetWindowSubclass", "Ptr", hwnd, "Ptr", BoxSubclassCb(), "UPtr", 0x424F58, "UPtr", kind)
    } else {
        return
    }
    DllCall("SetPropW", "Ptr", hwnd, "Str", "OEBoxSkin", "Ptr", 1)
    DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0401)    ; INVALIDATE | FRAME
}
OnPushButtonDraw(btnCtrl, lParam) {
    global ThemeBgRgb, ThemeTextRgb, ThemeDisabledRgb, ThemeAccentRgb, HdrSwitchMap
    if HdrSwitchMap.Has(btnCtrl.Hwnd) {    ; the SDR | HDR switch paints itself
        return ""
    }
    static nmh := (A_PtrSize = 8) ? 24 : 12
    if (NumGet(lParam + nmh, 0, "UInt") != 0x00000001) {    ; CDDS_PREPAINT
        return 0
    }
    if !DllCall("IsWindowVisible", "Ptr", btnCtrl.Hwnd, "Int") {
        return 0
    }
    hdcOff := nmh + A_PtrSize
    rcOff  := hdcOff + A_PtrSize
    hdc := NumGet(lParam, hdcOff, "Ptr")
    l := NumGet(lParam, rcOff, "Int"), t := NumGet(lParam, rcOff + 4, "Int")
    r := NumGet(lParam, rcOff + 8, "Int"), b := NumGet(lParam, rcOff + 12, "Int")
    state := NumGet(lParam, rcOff + 16 + A_PtrSize, "UInt")
    enabled := DllCall("IsWindowEnabled", "Ptr", btnCtrl.Hwnd, "Int")

    bp := ""
    hdc := BufferedPaintBegin(hdc, l, t, r, b, &bp)
    if bp.mem {
        l := 0, t := 0, r := bp.w, b := bp.h
    }
    DrawRoundedFillRect(hdc, l, t, r + 1, b + 1, 0, RgbToBgr(PaintBgRgb()))
    amount := !enabled ? 0.05 : (state & 0x0001) ? 0.26 : (state & 0x0040) ? 0.19 : 0.12    ; pressed / hover / normal
    fill := BoxColor(amount)
    border := (enabled && (state & 0x0010)) ? ThemeAccentRgb : BoxColor(enabled ? 0.28 : 0.14)
    DrawRoundedRectWithBorder(hdc, l + 1, t + 1, r - 1, b - 1, 8, RgbToBgr(fill), RgbToBgr(border))

    hFont := SendMessage(0x31, 0, 0, btnCtrl.Hwnd)
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(enabled ? ThemeTextRgb : ThemeDisabledRgb))
    rc := Buffer(16, 0)
    NumPut("Int", l + 4, "Int", t, "Int", r - 4, "Int", b, rc)
    DllCall("DrawTextW", "Ptr", hdc, "Str", btnCtrl.Text, "Int", -1, "Ptr", rc, "UInt", 0x8025)    ; CENTER|VCENTER|SINGLELINE|END_ELLIPSIS
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
    BufferedPaintEnd(bp)
    return 0x00000004    ; CDRF_SKIPDEFAULT
}

BoxSubclassProc(hwnd, msg, wParam, lParam, idSubclass, kind) {
    static inPaint := Map()
    hasMap := false
    try hasMap := IsSet(inPaint) && IsObject(inPaint)
    if !hasMap {
        inPaint := Map()
    }
    if (msg = 0x0082) {    ; WM_NCDESTROY
        if inPaint.Has(hwnd) {
            inPaint.Delete(hwnd)
        }
        DllCall("RemovePropW", "Ptr", hwnd, "Str", "OEBoxSkin", "Ptr")
        result := DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
        DllCall("comctl32\RemoveWindowSubclass", "Ptr", hwnd, "Ptr", BoxSubclassCb(), "UPtr", 0x424F58)
        return result
    }
    if (kind = 1 || kind = 2 || kind = 5) {
        if (msg = 0x0014) {    ; WM_ERASEBKGND
            return 1
        }
        if (msg = 0x000F) {    ; WM_PAINT
            ps := Buffer(80, 0)
            hdc := DllCall("BeginPaint", "Ptr", hwnd, "Ptr", ps, "Ptr")
            if (!inPaint.Has(hwnd) && DllCall("IsWindowVisible", "Ptr", hwnd, "Int")) {
                inPaint[hwnd] := true
                try {
                    PaintBox(hwnd, hdc, kind)
                } finally {
                    try inPaint.Delete(hwnd)
                }
            }
            DllCall("EndPaint", "Ptr", hwnd, "Ptr", ps)
            return 0
        }
    }
    if (kind = 4 && msg = 0x004E) {    ; WM_NOTIFY from the column header inside a table
        drawn := ""
        try drawn := DrawListHeader(hwnd, lParam)
        if (drawn != "") {
            return drawn
        }
    }
    result := DllCall("comctl32\DefSubclassProc", "Ptr", hwnd, "UInt", msg, "UPtr", wParam, "Ptr", lParam, "Ptr")
    if (msg = 0x0085 && kind >= 3) {    ; WM_NCPAINT: draw our border over the system one
        if (!inPaint.Has(hwnd) && DllCall("IsWindowVisible", "Ptr", hwnd, "Int")) {
            inPaint[hwnd] := true
            try PaintEditBorder(hwnd)
            inPaint.Delete(hwnd)
        }
    }
    if (kind = 5) {
        switch msg {
            case 0x0007, 0x0008, 0x000A, 0x0100, 0x0101, 0x0102, 0x0104, 0x0105, 0x0106, 0x0201, 0x0202, 0x0401:
                DllCall("HideCaret", "Ptr", hwnd)
                DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
        }
    } else if (kind < 3) {
        switch msg {
            ; these can make Windows draw the control directly, so paint over it again
            case 0x0007, 0x0008, 0x000A, 0x0100, 0x0101, 0x014D, 0x014E, 0x014F, 0x0200, 0x0201, 0x0202, 0x020A, 0x02A3, 0x0469, 0x0471:
                DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
        }
    }
    return result
}

PaintBox(hwnd, hdc, kind) {
    global ThemeBgRgb, ThemeTextRgb, ThemeDisabledRgb, ThemeAccentRgb
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc)
    w := NumGet(rc, 8, "Int"), h := NumGet(rc, 12, "Int")
    enabled := DllCall("IsWindowEnabled", "Ptr", hwnd, "Int")
    editable := false
    if (kind = 1) {
        editable := (DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -16, "Int") & 0x3) = 2
    }
    saved := DllCall("SaveDC", "Ptr", hdc)
    if editable {    ; never paint over the text field inside a typeable dropdown
        child := DllCall("GetWindow", "Ptr", hwnd, "UInt", 5, "Ptr")
        if child {
            cr := Buffer(16, 0)
            DllCall("GetWindowRect", "Ptr", child, "Ptr", cr)
            DllCall("MapWindowPoints", "Ptr", 0, "Ptr", hwnd, "Ptr", cr, "UInt", 2)
            DllCall("ExcludeClipRect", "Ptr", hdc, "Int", NumGet(cr, 0, "Int"), "Int", NumGet(cr, 4, "Int"), "Int", NumGet(cr, 8, "Int"), "Int", NumGet(cr, 12, "Int"))
        }
    }
    bp := ""
    dc := BufferedPaintBegin(hdc, 0, 0, w, h, &bp)
    DrawRoundedFillRect(dc, 0, 0, w + 1, h + 1, 0, RgbToBgr(PaintBgRgb()))
    textCol := enabled ? ThemeTextRgb : ThemeDisabledRgb
    fill := BoxColor(enabled ? 0.12 : 0.05)
    border := BoxColor(enabled ? 0.28 : 0.14)
    pt := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", pt)
    DllCall("ScreenToClient", "Ptr", hwnd, "Ptr", pt)
    mx := NumGet(pt, 0, "Int"), my := NumGet(pt, 4, "Int")
    hot := enabled && mx >= 0 && my >= 0 && mx < w && my < h
    if (kind = 5) {    ; hotkey box
        edge := (DllCall("GetFocus", "Ptr") = hwnd) ? ThemeAccentRgb : fill
        DrawRoundedRectWithBorder(dc, 0, 0, w, h, 0, RgbToBgr(fill), RgbToBgr(edge))
        DrawBoxText(dc, hwnd, HotkeyLabel(hwnd), 7, 0, w - 4, h, textCol)
    } else if (kind = 1) {    ; dropdown
        if hot {
            fill := BoxColor(0.18)
        }
        if (DllCall("GetFocus", "Ptr") = hwnd) {
            border := ThemeAccentRgb
        }
        if editable {
            DrawRoundedRectWithBorder(dc, 0, 0, w, h, 0, RgbToBgr(fill), RgbToBgr(border))
        } else {
            DrawRoundedRectWithBorder(dc, 0, 0, w, h, 8, RgbToBgr(fill), RgbToBgr(border))
            sel := SendMessage(0x0147, 0, 0, hwnd)    ; CB_GETCURSEL
            if (sel >= 0 && sel < 0x7FFFFFFF) {
                len := SendMessage(0x0149, sel, 0, hwnd)
                if (len > 0 && len < 4096) {
                    txt := Buffer((len + 1) * 2, 0)
                    SendMessage(0x0148, sel, txt.Ptr, hwnd)
                    hFont := SendMessage(0x31, 0, 0, hwnd)
                    oldFont := hFont ? DllCall("SelectObject", "Ptr", dc, "Ptr", hFont, "Ptr") : 0
                    DllCall("SetBkMode", "Ptr", dc, "Int", 1)
                    DllCall("SetTextColor", "Ptr", dc, "UInt", RgbToBgr(textCol))
                    tr := Buffer(16, 0)
                    NumPut("Int", 7, "Int", 0, "Int", w - h, "Int", h, tr)
                    DllCall("DrawTextW", "Ptr", dc, "Ptr", txt, "Int", -1, "Ptr", tr, "UInt", 0x8824)    ; NOPREFIX|VCENTER|SINGLELINE|END_ELLIPSIS
                    if oldFont {
                        DllCall("SelectObject", "Ptr", dc, "Ptr", oldFont)
                    }
                }
            }
        }
        DrawBoxArrow(dc, w - Min(h, 24) // 2 - 2, h // 2, Max(3, Min(h, 24) // 6), false, textCol)
    } else {    ; up / down spin arrows
        half := h // 2
        down := enabled && DllCall("GetKeyState", "Int", 1, "Short") < 0
        for isUp in [true, false] {
            top := isUp ? 0 : half
            bot := isUp ? half : h
            over := hot && my >= top && my < bot
            f := over ? BoxColor(down ? 0.28 : 0.20) : fill
            DrawRoundedRectWithBorder(dc, 0, top, w, bot, 4, RgbToBgr(f), RgbToBgr(border))
            DrawBoxArrow(dc, w // 2, (top + bot) // 2, Max(2, Min(w, bot - top) // 4), isUp, textCol)
        }
    }
    BufferedPaintEnd(bp)
    DllCall("RestoreDC", "Ptr", hdc, "Int", saved)
}

DrawBoxText(hdc, hwnd, text, l, t, r, b, rgb) {
    hFont := SendMessage(0x31, 0, 0, hwnd)
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(rgb))
    rc := Buffer(16, 0)
    NumPut("Int", l, "Int", t, "Int", r, "Int", b, rc)
    DllCall("DrawTextW", "Ptr", hdc, "Str", text, "Int", -1, "Ptr", rc, "UInt", 0x8824)    ; NOPREFIX|VCENTER|SINGLELINE|END_ELLIPSIS
    if oldFont {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
    }
}

; Turns the hotkey box value (for example ^!c) into readable text
HotkeyLabel(hwnd) {
    value := ""
    try value := GuiCtrlFromHwnd(hwnd).Value
    if (value = "") {
        return "None"
    }
  label := ""
    while (StrLen(value) >= 1) {
        ch := SubStr(value, 1, 1)
        part := (ch = "^") ? "Ctrl" : (ch = "!") ? "Alt" : (ch = "+") ? "Shift" : (ch = "#") ? "Win" : ""
        if (part = "") {
            break
        }
        label .= part " + "
        value := SubStr(value, 2)
    }
    return (value = "") ? RTrim(label, " +") : (label (StrLen(value) = 1 ? StrUpper(value) : value))
}

; Themed column headers for tables. Returns "" for notifications that are not ours.
DrawListHeader(lvHwnd, lParam) {
    global ThemeTextRgb
    static nmh := (A_PtrSize = 8) ? 24 : 12
    header := SendMessage(0x101F, 0, 0, lvHwnd)    ; LVM_GETHEADER
    if (!header || NumGet(lParam, 0, "Ptr") != header || NumGet(lParam, 2 * A_PtrSize, "Int") != -12) {
        return ""
    }
    stage := NumGet(lParam, nmh, "UInt")
    hdc := NumGet(lParam, nmh + A_PtrSize, "Ptr")
    rcOff := nmh + 2 * A_PtrSize
    if (stage = 0x00000001) {    ; CDDS_PREPAINT: ask for each column and a final pass
        return 0x00000030
    }
    if (stage = 0x00010001) {    ; one column
        l := NumGet(lParam, rcOff, "Int"), t := NumGet(lParam, rcOff + 4, "Int")
        r := NumGet(lParam, rcOff + 8, "Int"), b := NumGet(lParam, rcOff + 12, "Int")
        index := NumGet(lParam, rcOff + 16, "UPtr")
        DrawRoundedRectWithBorder(hdc, l, t, r + 1, b, 0, RgbToBgr(BoxColor(0.12)), RgbToBgr(BoxColor(0.28)))
        txt := Buffer(512, 0)
        item := Buffer(96, 0)
        NumPut("UInt", 0x0002, item, 0)    ; HDI_TEXT
        NumPut("Ptr", txt.Ptr, item, 8)
        NumPut("Int", 255, item, 8 + 2 * A_PtrSize)
        SendMessage(0x120B, index, item.Ptr, header)    ; HDM_GETITEMW
        DrawBoxText(hdc, header, StrGet(txt, "UTF-16"), l + 7, t, r - 4, b, ThemeTextRgb)
        return 0x00000004    ; CDRF_SKIPDEFAULT
    }
    if (stage = 0x00000002) {    ; CDDS_POSTPAINT: fill the empty strip after the last column
        client := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", header, "Ptr", client)
        used := 0
        Loop SendMessage(0x1200, 0, 0, header) {    ; HDM_GETITEMCOUNT
            rc := Buffer(16, 0)
            SendMessage(0x1207, A_Index - 1, rc.Ptr, header)    ; HDM_GETITEMRECT
            used := Max(used, NumGet(rc, 8, "Int"))
        }
        w := NumGet(client, 8, "Int"), h := NumGet(client, 12, "Int")
        if (used < w) {
            DrawRoundedRectWithBorder(hdc, used, 0, w, h, 0, RgbToBgr(BoxColor(0.12)), RgbToBgr(BoxColor(0.28)))
        }
        return 0
    }
    return ""
}

DrawBoxArrow(hdc, cx, cy, s, pointUp, rgb) {
    dy := (s + 1) // 2
    pts := Buffer(24, 0)
    baseY := pointUp ? cy + dy : cy - dy
    tipY  := pointUp ? cy - dy : cy + dy
    NumPut("Int", cx - s, "Int", baseY, "Int", cx + s, "Int", baseY, "Int", cx, "Int", tipY, pts)
    pen := DllCall("CreatePen", "Int", 0, "Int", 1, "UInt", RgbToBgr(rgb), "Ptr")
    brush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(rgb), "Ptr")
    oldP := DllCall("SelectObject", "Ptr", hdc, "Ptr", pen, "Ptr")
    oldB := DllCall("SelectObject", "Ptr", hdc, "Ptr", brush, "Ptr")
    DllCall("Polygon", "Ptr", hdc, "Ptr", pts, "Int", 3)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldP)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldB)
    DllCall("DeleteObject", "Ptr", pen)
    DllCall("DeleteObject", "Ptr", brush)
}

PaintEditBorder(hwnd) {
    global ThemeSurfaceRgb
    wr := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", wr)
    w := NumGet(wr, 8, "Int") - NumGet(wr, 0, "Int")
    h := NumGet(wr, 12, "Int") - NumGet(wr, 4, "Int")
    exStyle := DllCall("GetWindowLongW", "Ptr", hwnd, "Int", -20, "Int")
    rings := (exStyle & 0x200) ? 2 : 1
    hdc := DllCall("GetWindowDC", "Ptr", hwnd, "Ptr")
    if !hdc {
        return
    }
    Loop rings {
        i := A_Index - 1
        rc := Buffer(16, 0)
        NumPut("Int", i, "Int", i, "Int", w - i, "Int", h - i, rc)
        brush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(i = 0 ? BoxColor(0.28) : ThemeSurfaceRgb), "Ptr")
        DllCall("FrameRect", "Ptr", hdc, "Ptr", rc, "Ptr", brush)
        DllCall("DeleteObject", "Ptr", brush)
    }
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
}

ShowWithFade(guiObj, opts := "", ms := 160) {
    global ThemeRebuilding, ThemeBackdropActive
    hwnd := guiObj.Hwnd
    DebugLogEvent("Settings build C: skinning controls", "DEBUG")
    SkinWindow(hwnd)
    DebugLogEvent("Settings build D: controls skinned", "DEBUG")
    ; Theme rebuilds: no alpha fade (a layered window at alpha 0 leaves boxes/lines unpainted)
    ; Backdrop (Mica / Mica Alt / Acrylic) windows: no fade either, a layered window does not mix with the backdrop
  if (ThemeRebuilding || ThemeBackdropActive) {
        guiObj.Show(opts)
        DebugLogEvent("Settings build E: window shown, repainting", "DEBUG")
        ForceFullRepaint(hwnd, !ThemeBackdropActive)
        DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", ThemeBackdropActive ? 0x0181 : 0x0585)
        DebugLogEvent("Settings build F: repaint done", "DEBUG")
        return
    }
    WinSetTransparent(0, hwnd)
    guiObj.Show(opts)
    DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0485)
    start := A_TickCount
    Loop {
        p := Min(1.0, (A_TickCount - start) / ms)
        WinSetTransparent(Round(255 * p * p * (3 - 2 * p)), hwnd)
        if (p >= 1.0) {
            break
        }
        Sleep(8)
    }
    WinSetTransparent("Off", hwnd)
    ForceFullRepaint(hwnd)
    SetTimer(() => (WinExist(hwnd) ? ForceFullRepaint(hwnd, false) : 0), -120)
}

; Repaints every child bottom-to-top (tab first, then boxes, then controls on top)
; [flicker-fix] erase := false repaints without wiping the background first, so already-correct controls do not blink.
; Only the first repaint after showing a window needs the erase; the delayed follow-up repaints do not.
ForceFullRepaint(hwnd, erase := true) {
    global ThemeBackdropActive
    static inRepaint := Map()
    if (!hwnd || !DllCall("IsWindow", "Ptr", hwnd, "Int") || inRepaint.Has(hwnd)) {
        return
    }
    inRepaint[hwnd] := true
    doErase := (erase && !ThemeBackdropActive)
    try {
        DebugLogEvent("ForceFullRepaint 1/3: SkinWindow", "DEBUG")
        SkinWindow(hwnd)
        DebugLogEvent("ForceFullRepaint 2/3: RedrawWindow", "DEBUG")
        DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", doErase ? 0x0485 : 0x0081)
        DebugLogEvent("ForceFullRepaint 3/3: child loop", "DEBUG")
        _seenChildren := Map()
        child := DllCall("GetWindow", "Ptr", hwnd, "UInt", 1, "Ptr")        ; GW_HWNDLAST
        while child {
            if _seenChildren.Has(child) {
                DebugLogEvent(Format("ForceFullRepaint loop broken on child 0x{:X}", child), "DEBUG")
                break
            }
            _seenChildren[child] := true
            DllCall("InvalidateRect", "Ptr", child, "Ptr", 0, "Int", doErase ? 1 : 0)
            child := DllCall("GetWindow", "Ptr", child, "UInt", 3, "Ptr")   ; GW_HWNDPREV
        }
    } finally {
        inRepaint.Delete(hwnd)
    }
}

ApplyGuiTheme(guiObj, darkMode) {
    global ThemeBgRgb, ThemeTextRgb, ThemeBorderRgb
    ApplyWindowMonitorIcon(guiObj.Hwnd)
    SetTimer(SkinWindow.Bind(guiObj.Hwnd), -60)    ; after the caller has added its controls
    global ThemeBackdropActive, UI_Backdrop
    guiObj.BackColor := Format("{:06X}", PaintBgRgb())
    guiObj.SetFont("s9.5 c" Format("{:06X}", ThemeTextRgb), "Segoe UI")
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 20, "Int*", darkMode ? 1 : 0, "UInt", 4)
    if ThemeBackdropActive {
        ; In HDR mode, DWM drops GDI-drawn controls on extended glass surfaces, so use solid dark until back in SDR.
        if QueryWindowsPrimaryHdrState() {
            ApplyBackdropSolid(guiObj.Hwnd)
            BackdropSetCachedMode(guiObj.Hwnd, "solid")
            return
        }
        backdropType := (UI_Backdrop = "mica") ? 2 : (UI_Backdrop = "acrylic") ? 3 : 4    ; DWMSBT_MAINWINDOW / TRANSIENTWINDOW / TABBEDWINDOW
        margins := Buffer(16, 0xFF)                                                      ; all four margins = -1 (sheet of glass)
        try DllCall("dwmapi\DwmExtendFrameIntoClientArea", "Ptr", guiObj.Hwnd, "Ptr", margins)
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 38, "Int*", backdropType, "UInt", 4)
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 35, "UInt*", 0xFFFFFFFE, "UInt", 4)    ; DWMWA_COLOR_NONE: no accent-coloured title bar when focused, the material shows through
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 36, "UInt*", RgbToBgr(ThemeTextRgb), "UInt", 4)
        try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 34, "UInt*", 0xFFFFFFFE, "UInt", 4)    ; DWMWA_COLOR_NONE: no accent-coloured border / line under the title bar, the material runs straight through
        BackdropSetCachedMode(guiObj.Hwnd, "glass")
        return
    }
    ; Windows 11 only (silently ignored on Windows 10): title bar and border follow the theme
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 35, "UInt*", RgbToBgr(ThemeBgRgb), "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 36, "UInt*", RgbToBgr(ThemeTextRgb), "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 34, "UInt*", RgbToBgr(ThemeBorderRgb), "UInt", 4)
}

; Colour used to paint "window background" areas. A backdrop shows through wherever the app paints pure black.
PaintBgRgb() {
    global ThemeBackdropActive, ThemeBgRgb
    return ThemeBackdropActive ? 0x000000 : ThemeBgRgb
}

BackdropSupported() {
    static ok := ""
    if (ok = "") {
        ok := (VerCompare(A_OSVersion, "10.0.22621") >= 0)    ; Windows 11 22H2 or newer
    }
    return ok
}

ResetWindowStyleFromTray() {
    global UI_Backdrop, SettingsGui
    UI_Backdrop := "none"
    if IsObject(SettingsGui) {
        ReapplyUiTheme()      ; Settings is open: it gets rebuilt without the backdrop
        return
    }
    DoReapplyUiTheme()        ; refresh palette, menus and tray right now, and queue the save
    OpenSettingsGui()         ; then show Settings with the plain style
}BackdropModes() {
    return ["none", "mica", "micaalt", "acrylic"]
}

BackdropIndex() {
    global UI_Backdrop
    for i, m in BackdropModes() {
        if (m = UI_Backdrop) {
            return i
        }
    }
    return 1
}

OnBackdropDropdownChange(ddl) {
    global UI_Backdrop
    mode := BackdropModes()[ddl.Value]
    if (UI_Backdrop = "none" && mode != "none") {
        msg := "Window backdrops (Mica / Mica Alt / Acrylic) are experimental.`n`n"
        msg .= "On some systems the text in this window may not display.`n`n"
        msg .= "If that happens:`n"
        msg .= "  - Hold Shift while launching OLED Engine to start with the backdrop off, or`n"
        msg .= "  - Right-click the tray icon and choose 'Reset Window Style (Backdrop Off)'.`n`n"
        msg .= "Turn the backdrop on?"
        if (MsgBox(msg, "OLED Engine - Backdrop (experimental)", "YesNo Icon! 262144") != "Yes") {
            ddl.Choose(1)
            return
        }
    }
    ApplyBackdropChoice(mode)
}

; Mica / Mica Alt / Acrylic can fail to draw when the window lands on another monitor (different HDR mode, scale or graphics
; adapter). The app paints black on glass, so the window then turns see-through. After a move to another monitor, ask Windows
; to build the backdrop again for the new monitor.
OnSettingsEnterSizeMove(wParam, lParam, msg, hwnd) {
    global ThemeBackdropActive, SettingsGui
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    BackdropDragMap()[hwnd] := true
}

OnSettingsExitSizeMove(wParam, lParam, msg, hwnd) {
    global ThemeBackdropActive, SettingsGui
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    BackdropDragMap()[hwnd] := false
    BackdropCheckMonitorNow(hwnd, true)    ; re-check once when the drag ends (also refreshes the cached monitor layout)
}

OnSettingsDpiChanged(wParam, lParam, msg, hwnd) {
    global ThemeBackdropActive, SettingsGui
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    BackdropCheckMonitorNow(hwnd, true)
}

; WM_WINDOWPOSCHANGED: arrives on every step of a drag (and on Win+Shift+Arrow moves). It runs INSIDE the drag loop, so it must be
; nearly free: it is throttled to ~30 ms and the check itself only reads cached monitor data. A trailing check catches the last step.
OnSettingsPosChanged(wParam, lParam, msg, hwnd) {
    global ThemeBackdropActive, SettingsGui
    static lastTick := 0
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui) || hwnd != SettingsGui.Hwnd) {
        return
    }
    now := A_TickCount
    if (now - lastTick < 30) {
        SetTimer(BackdropTrailingCheck, -80)
        return
    }
    lastTick := now
    BackdropCheckMonitorNow(hwnd)
}

BackdropTrailingCheck() {
    global ThemeBackdropActive, SettingsGui
    if (!IsSet(ThemeBackdropActive) || !ThemeBackdropActive || !IsSet(SettingsGui) || !IsObject(SettingsGui)) {
        return
    }
    try BackdropCheckMonitorNow(SettingsGui.Hwnd)
}

BackdropDragMap() {
    static d := Map()    ; hwnd -> true between WM_ENTERSIZEMOVE and WM_EXITSIZEMOVE
    return d
}

BackdropIsDragging(hwnd) {
    d := BackdropDragMap()
    return (d.Has(hwnd) && d[hwnd] && GetKeyState("LButton", "P"))    ; the button check un-sticks the flag if EXITSIZEMOVE never came
}

; Mica / Mica Alt / Acrylic over GDI-drawn controls does not survive on every monitor (observed: the controls vanish on a second
; monitor with another refresh rate, while a screenshot still shows them). So the glass is only used while the window is fully
; inside the MAIN monitor. As soon as any part of it reaches another monitor (any non-main monitor, however many there are), the
; SAME window switches to the plain solid style in place: no material, no extended glass. The app already paints every background
; black, so it simply becomes a solid black window with everything visible. No rebuild, so the window does not jump back to the
; center and unsaved edits are kept. Once it is fully back on the main monitor the backdrop returns.
BackdropModeCache() {
    static mode := Map()    ; hwnd -> "glass" / "solid"
    return mode
}

BackdropFadeCache() {
    static fades := Map()    ; hwnd -> active fade state
    return fades
}

BackdropCoverPool() {
    static pool := Map()     ; hwnd -> reusable hidden overlay Gui
    return pool
}

BackdropEnsureCover(hwnd) {
    pool := BackdropCoverPool()
    if pool.Has(hwnd) {
        existing := pool[hwnd]
        if (IsObject(existing) && DllCall("IsWindow", "Ptr", existing.Hwnd, "Int")) {
            return existing
        }
        pool.Delete(hwnd)
    }
    baseBg := PaintBgRgb()
    isDark := ((baseBg & 0xFF) < 0x80)
    cover := Gui("-Caption +ToolWindow +E0x08080020 +Owner" hwnd)    ; WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE
    cover.BackColor := isDark ? "161616" : "F3F3F3"
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", cover.Hwnd, "UInt", 33, "Int*", 2, "UInt", 4)    ; DWMWCP_ROUND
    DllCall("SetLayeredWindowAttributes", "Ptr", cover.Hwnd, "UInt", 0, "UChar", 0, "UInt", 0x2)
    cover.Show("x0 y0 w1 h1 Hide")
    pool[hwnd] := cover
    return cover
}

BackdropGetVisibleRect(hwnd, &x, &y, &w, &h) {
    rect := Buffer(16, 0)
    if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", rect, "UInt", 16) = 0) {
        x := NumGet(rect, 0, "Int")
        y := NumGet(rect, 4, "Int")
        w := NumGet(rect, 8, "Int") - x
        h := NumGet(rect, 12, "Int") - y
        return true
    }
    try {
        WinGetPos(&x, &y, &w, &h, hwnd)
        return true
    }
    return false
}

BackdropSyncCoverPos(state, showNow := false) {
    if (!IsObject(state) || !DllCall("IsWindow", "Ptr", state.hwnd, "Int") || !DllCall("IsWindow", "Ptr", state.cover.Hwnd, "Int")) {
        return
    }
    if BackdropGetVisibleRect(state.hwnd, &x, &y, &w, &h) {
        key := x "," y "," w "," h
        if (!showNow && key = state.lastRect) {    ; window did not move: no SetWindowPos
            return
        }
        state.lastRect := key
        flags := showNow ? 0x0054 : 0x0014    ; SWP_SHOWWINDOW | SWP_NOACTIVATE | SWP_NOZORDER
        DllCall("SetWindowPos", "Ptr", state.cover.Hwnd, "Ptr", 0, "Int", x, "Int", y, "Int", w, "Int", h, "UInt", flags)
    }
}

BackdropHideCover(cover) {
    if (IsObject(cover) && DllCall("IsWindow", "Ptr", cover.Hwnd, "Int")) {
        DllCall("SetLayeredWindowAttributes", "Ptr", cover.Hwnd, "UInt", 0, "UChar", 0, "UInt", 0x2)
        DllCall("SetWindowPos", "Ptr", cover.Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0097)    ; SWP_HIDEWINDOW | SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOMOVE | SWP_NOSIZE
    }
}

; Glass <-> solid switch hidden behind a short dip: the cover fades in (time based, eased), the style is swapped while it is nearly
; opaque, it holds a beat so the repaint finishes unseen, then fades out. Everything is driven by the clock (not by tick counts), so a
; slow frame just skips ahead instead of making the fade look choppy.
BackdropFadeTransition(hwnd, targetMode) {
    static IN_MS := 140, HOLD_MS := 40, OUT_MS := 260, PEAK := 130
    fades := BackdropFadeCache()
    if fades.Has(hwnd) {
        state := fades[hwnd]
        if (state.target = targetMode) {
            return
        }
        state.target := targetMode
        if (state.swapped) {    ; already swapped to the old style: dip again from where the fade is now
            state.phase := "in"
            state.swapped := false
            state.t0 := A_TickCount
            state.a0 := state.alpha
        }
        return
    }

    cover := BackdropEnsureCover(hwnd)
    state := {
        hwnd: hwnd,
        cover: cover,
        target: targetMode,
        phase: "in",
        alpha: 0,
        a0: 0,
        t0: A_TickCount,
        swapped: false,
        lastRect: "",
        shown: -1,
        timer: 0
    }
    DllCall("SetLayeredWindowAttributes", "Ptr", cover.Hwnd, "UInt", 0, "UChar", 0, "UInt", 0x2)
    BackdropSyncCoverPos(state, true)

    tickFn := (*) => BackdropFadeTick(state)
    state.timer := tickFn
    fades[hwnd] := state
    SetTimer(tickFn, 15)
}

BackdropFadeTick(state) {
    static IN_MS := 140, HOLD_MS := 40, OUT_MS := 260, PEAK := 130
    fades := BackdropFadeCache()
    hwnd := state.hwnd
    cover := state.cover

    if (!DllCall("IsWindow", "Ptr", hwnd, "Int") || !IsObject(cover) || !DllCall("IsWindow", "Ptr", cover.Hwnd, "Int")) {
        SetTimer(state.timer, 0)
        if fades.Has(hwnd) {
            fades.Delete(hwnd)
        }
        return
    }

    BackdropSyncCoverPos(state, false)
    now := A_TickCount

    if (state.phase = "in") {
        p := Min(1.0, (now - state.t0) / IN_MS)
        e := p * (2 - p)    ; ease-out
        state.alpha := Round(state.a0 + (PEAK - state.a0) * e)
        if (p >= 1.0) {
            state.alpha := PEAK
            if !state.swapped {
                state.swapped := true
                if (state.target = "solid") {
                    ApplyBackdropSolid(hwnd)
                } else {
                    ApplyBackdropGlass(hwnd)
                }
            }
            state.phase := "hold"
            state.t0 := A_TickCount
        }
    } else if (state.phase = "hold") {
        if (now - state.t0 >= HOLD_MS) {
            state.phase := "out"
            state.t0 := now
        }
    } else {
        p := Min(1.0, (now - state.t0) / OUT_MS)
        e := p * p * (3 - 2 * p)    ; smoothstep
        state.alpha := Round(PEAK * (1.0 - e))
        if (p >= 1.0) {
            SetTimer(state.timer, 0)
            BackdropHideCover(cover)
            if fades.Has(hwnd) {
                fades.Delete(hwnd)
            }
            return
        }
    }
    if (state.alpha != state.shown) {    ; only touch the cover when its opacity really changed
        state.shown := state.alpha
        DllCall("SetLayeredWindowAttributes", "Ptr", cover.Hwnd, "UInt", 0, "UChar", state.alpha, "UInt", 0x2)
    }
}
BackdropSetCachedMode(hwnd, val) {
    mode := BackdropModeCache()
    fades := BackdropFadeCache()
    pool := BackdropCoverPool()
    if (val = "") {
        if fades.Has(hwnd) {
            SetTimer(fades[hwnd].timer, 0)
            fades.Delete(hwnd)
        }
        if pool.Has(hwnd) {
            try pool[hwnd].Destroy()
            pool.Delete(hwnd)
        }
        if mode.Has(hwnd) {
            mode.Delete(hwnd)
        }
    } else {
        mode[hwnd] := val
    }
}

BackdropCheckMonitorNow(hwnd, refreshHdr := false) {
    global ThemeBackdropActive, cachedHdrState, lastHdrCheckTick
    static monTick := 0, monCount := 1, pl := 0, pt := 0, pr := 0, pb := 0
    mode := BackdropModeCache()
    fades := BackdropFadeCache()
    if (!ThemeBackdropActive || !hwnd || !DllCall("IsWindow", "Ptr", hwnd, "Int") || DllCall("IsIconic", "Ptr", hwnd, "Int")) {
        return
    }
    if refreshHdr {
        cachedHdrState := QueryWindowsPrimaryHdrState()
        lastHdrCheckTick := A_TickCount
    }
    ; Monitor layout is cached (refreshed at most once a second, and on every drop / DPI change) so the per-drag-step cost is tiny.
    if (refreshHdr || A_TickCount - monTick > 1000) {
        try {
            monCount := MonitorGetCount()
            MonitorGet(MonitorGetPrimary(), &pl, &pt, &pr, &pb)
        } catch {
            return
        }
        monTick := A_TickCount
    }
    onPrimaryOnly := true
    if (monCount > 1) {    ; single monitor: nothing to switch, the glass always stays
        if !BackdropGetVisibleRect(hwnd, &wx, &wy, &ww, &wh) {
            return
        }
        onPrimaryOnly := (wx >= pl && wy >= pt && wx + ww <= pr && wy + wh <= pb)    ; visible frame only, not the invisible resize border
        if (!BackdropCoverPool().Has(hwnd) && !BackdropIsDragging(hwnd)) {
            BackdropEnsureCover(hwnd)    ; built before it is needed, never in the middle of a drag
        }
    }
    want := (!cachedHdrState && onPrimaryOnly) ? "glass" : "solid"
    have := mode.Has(hwnd) ? mode[hwnd] : "glass"
    if (want = have) {
        return
    }
    ; Leaving the main monitor switches at once (otherwise the controls vanish). Coming back waits for the drop, so the heavy
    ; style swap never runs inside the drag loop (that was the stutter) and the window cannot flap at the screen edge.
    if (want = "glass" && BackdropIsDragging(hwnd)) {
        SetTimer(BackdropTrailingCheck, -150)
        return
    }
    mode[hwnd] := want
    BackdropFadeTransition(hwnd, want)
}

ApplyBackdropSolid(hwnd) {
    global ThemeBorderRgb
    noMargins := Buffer(16, 0)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 38, "Int*", 1, "UInt", 4)    ; DWMSBT_NONE
    try DllCall("dwmapi\DwmExtendFrameIntoClientArea", "Ptr", hwnd, "Ptr", noMargins)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 35, "UInt*", 0x000000, "UInt", 4)    ; black title bar
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 34, "UInt*", RgbToBgr(ThemeBorderRgb), "UInt", 4)
    DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)
}
ApplyBackdropGlass(hwnd) {
    global UI_Backdrop, ThemeTextRgb
    backdropType := (UI_Backdrop = "mica") ? 2 : (UI_Backdrop = "acrylic") ? 3 : 4
    margins := Buffer(16, 0xFF)
    try DllCall("dwmapi\DwmExtendFrameIntoClientArea", "Ptr", hwnd, "Ptr", margins)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 38, "Int*", backdropType, "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 35, "UInt*", 0xFFFFFFFE, "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 36, "UInt*", RgbToBgr(ThemeTextRgb), "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 34, "UInt*", 0xFFFFFFFE, "UInt", 4)
    SetTimer(() => (DllCall("IsWindow", "Ptr", hwnd, "Int") ? DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0581) : 0), -20)    ; one no-erase repaint, outside the move message
}

ApplyBackdropChoice(mode) {
    global UI_Backdrop, SettingsGui, StatsPromptGui, RefreshPromptGui
    prev := UI_Backdrop
    UI_Backdrop := mode
    DebugLogEvent("Window backdrop set to " mode)
    if (prev != "none" && mode != "none" && BackdropSupported()) {
        hwnds := []
        try {
            if IsObject(SettingsGui)
                hwnds.Push(SettingsGui.Hwnd)
        }
        try {
            if IsObject(StatsPromptGui)
                hwnds.Push(StatsPromptGui.gui.Hwnd)
        }
        try {
            if IsObject(RefreshPromptGui)
                hwnds.Push(RefreshPromptGui.Hwnd)
        }
        for h in hwnds {
            BackdropSetCachedMode(h, "solid")
            BackdropCheckMonitorNow(h, true)
        }
        QueueSettingsSave()
        return
    }
    ReapplyUiTheme()
}
; Theme settings are stored in the script text when running the .ahk, so every save rewrites the script file. Doing that
; once per click (or inside a window rebuild) is slow and can stall, so saves are collected: only the last request in a
; burst runs, ~1.5 s after the last change, and never while a rebuild / color dialog is active.
QueueSettingsSave() {
    SetTimer(SaveSettingsDeferred, -1500)
}

SaveSettingsDeferred() {
    global ThemeRebuilding, ColorDialogOpen
    if (ThemeRebuilding || ColorDialogOpen || IsWindowDragActive()) {
        SetTimer(SaveSettingsDeferred, -1500)
        return
    }
    try {
        DebugLogEvent("Deferred save: start", "DEBUG")
        SaveSettingsToScript()
        DebugLogEvent("Deferred save: done", "DEBUG")
    } catch as e {
        try DebugLogEvent("Deferred settings save failed: " e.Message " (line " e.Line ")", "ERROR")
    }
}

StyleControlTheme(ctrl, darkMode, muted := false) {
    global UI_Custom_Color, ThemeSurfaceRgb, ThemeTextRgb, ThemeMutedRgb
    try {
        modeStr := darkMode ? "DarkMode_Explorer" : "Explorer"
        cfdStr  := darkMode ? "DarkMode_CFD" : "CFD"          ; the theme class Windows itself uses for dark / light edits + combos
        txtHex  := Format("{:06X}", muted ? ThemeMutedRgb : ThemeTextRgb)
        if (ctrl.Type = "CheckBox") {
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", modeStr, "Ptr", 0)
            ctrl.OnNotify(-12, OnCheckboxCustomDraw)
        } else if (ctrl.Type = "Slider") {
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", modeStr, "Ptr", 0)
            ctrl.OnNotify(-12, OnSliderCustomDraw)
            SliderSwallowErase(ctrl.Hwnd)
        } else if (ctrl.Type = "Button") {
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", "Explorer", "Ptr", 0)
        } else if (ctrl.Type = "Edit" || ctrl.Type = "ListBox" || ctrl.Type = "ComboBox" || ctrl.Type = "DDL" || ctrl.Type = "Hotkey") {
            if (UI_Custom_Color != "") {
                ; OnCtlColor paints the exact computed surface color. Dark mode: the dark Explorer theme keeps that
                ; (borders are drawn by BoxSubclassProc) and gives dark scrollbars instead of the white classic ones.
                DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", darkMode ? "DarkMode_Explorer" : "", "Ptr", darkMode ? 0 : StrPtr(""))
            } else {
                DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", cfdStr, "Ptr", 0)
            }
        } else if (ctrl.Type = "Tab3") {
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", modeStr, "Ptr", 0)
        } else if (ctrl.Type = "ListView") {
            ; dark Explorer theme = dark scrollbars (the table colors / header are still painted by the script)
            DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", darkMode ? "DarkMode_Explorer" : "", "Ptr", darkMode ? 0 : StrPtr(""))
            ctrl.Opt("c" Format("{:06X}", ThemeTextRgb) " Background" Format("{:06X}", ThemeSurfaceRgb))
            return
        }
        ctrl.SetFont("s9.5 c" txtHex, "Segoe UI")
    }
}

; Group container built from real 1px line controls + a title, so no repaint can make the borders disappear
AddSectionBox(guiObj, x, y, w, h, titleText, darkMode) {
    return SectionBox(guiObj, x, y, w, h, titleText)
}

class SectionBox {
    __New(g, x, y, w, h, titleText) {
        global ThemeTextRgb, ThemeBorderRgb, ThemeBgRgb, SectionTitleHwnds
        ; Modern look: the box outline lines take the window background color, so sections are separated by
        ; spacing and an accent heading instead of a square frame (geometry is kept, so nothing else changes).
        opt := "x" x " y" y " w1 h1 -E0x20000 Background" Format("{:06X}", UI_Modern_Look ? PaintBgRgb() : ThemeBorderRgb)
        this.topL := g.AddProgress(opt)
        this.topR := g.AddProgress(opt)
        this.lft  := g.AddProgress(opt)
        this.rgt  := g.AddProgress(opt)
        this.btm  := g.AddProgress(opt)
        this.title := g.AddText("x" (x + 12) " y" y " w10 h18 +0x100", titleText)
        this.title.SetFont("s9.5 bold c" Format("{:06X}", ThemeTextRgb), "Segoe UI")
        SectionTitleHwnds[this.title.Hwnd] := true
        this.Layout(x, y, w, h)
    }

    Layout(x, y, w, h) {
        label := StrReplace(this.title.Text, "&&", "&")
        ; GUI units to pixels (works for both +DPIScale and -DPIScale windows)
        this.title.Move(, , 100)
        rc := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", this.title.Hwnd, "Ptr", rc)
        scale := NumGet(rc, 8, "Int") / 100
        ; Width of the bold title text
        hdc := DllCall("GetDC", "Ptr", this.title.Hwnd, "Ptr")
        hFont := SendMessage(0x31, 0, 0, this.title)
        oldFont := DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr")
        size := Buffer(8, 0)
        DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", label, "Int", StrLen(label), "Ptr", size)
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
        DllCall("ReleaseDC", "Ptr", this.title.Hwnd, "Ptr", hdc)
        tw := Ceil(NumGet(size, 0, "Int") / scale) + 4

        top := y + 8
        this.title.Move(x + 12, y, tw, 18)
        this.topL.Move(x, top, 8, 1)
        this.topR.Move(x + 16 + tw, top, Max(1, w - 16 - tw), 1)
        this.lft.Move(x, top, 1, h - 8)
        this.rgt.Move(x + w - 1, top, 1, h - 8)
        this.btm.Move(x, y + h - 1, w, 1)
    }

    GetPos(&x?, &y?, &w?, &h?) {
        this.lft.GetPos(&lx, &ly, , &lh)
        this.btm.GetPos(, , &bw)
        x := lx, y := ly - 8, w := bw, h := lh + 8
    }

    Move(x?, y?, w?, h?) {
        this.GetPos(&cx, &cy, &cw, &ch)
        this.Layout(x ?? cx, y ?? cy, w ?? cw, h ?? ch)
    }

    Hwnd => this.title.Hwnd
    Type => "SectionBox"

    Text {
        get => this.title.Text
        set {
            this.title.Text := value
            this.Move()
        }
    }

    Visible {
        get => this.title.Visible
        set {
            for part in [this.topL, this.topR, this.lft, this.rgt, this.btm, this.title] {
                part.Visible := value
            }
        }
    }

    Enabled {
        get => this.title.Enabled
        set => this.title.Enabled := value
    }

    Redraw() => this.title.Redraw()
    SetFont(*) => 0
    OnEvent(name, callback) => this.title.OnEvent(name, callback)
}
; ==============================================================================
; SOUNDS: gentle synthesized tones (built in memory, no files needed) + Windows' own sounds
; ==============================================================================

; One row of the Sound Alerts box: checkbox + sound picker (plays when you pick) + Play button
AddSoundRow(g, y, label, enabled, current) {
    global UI_Dark_Mode, SettingsLayout
    lay := SettingsLayout
    ddlX := lay.ix + 206
    btnX := lay.ir - 84
    chk := g.AddCheckbox("x42 y" (y + 4) " w" (ddlX - 42 - 6) " Checked" enabled, label)
    ddl := g.AddDropDownList("x" ddlX " y" y " w" (btnX - 6 - ddlX), GetSoundChoices())
    ddl.Text := NormalizeSoundName(current)
    btn := g.AddButton("x" btnX " y" y " w84 h24", "Play")
    for c in [chk, ddl, btn] {
        StyleControlTheme(c, UI_Dark_Mode)
    }
    ddl.OnEvent("Change", (*) => (
        PlaySoundByName(ddl.Text),
        chk.Value := (ddl.Text != "None"),
        chk.Redraw(),
        MarkSettingsDirty()
    ))
    btn.OnEvent("Click", (*) => PlaySoundByName(ddl.Text))
    chk.OnEvent("Click", MarkSettingsDirty)
    RegisterTip(ddl, "Pick a sound to hear it right away. 'Windows Default' uses your normal Windows sound scheme. 'None' turns this sound off.")
    RegisterTip(btn, "Plays the selected sound again.")
    return { chk: chk, ddl: ddl }
}

SetSoundSelections(dimName, wakeName) {
    global Dim_Sound_Name, Wake_Sound_Name
    Dim_Sound_Name  := NormalizeSoundName(dimName)
    Wake_Sound_Name := NormalizeSoundName(wakeName)
}

OnRunAdminToggle(ctrl, *) {
    global Run_As_Admin, SettingsGui
    Run_As_Admin := !!ctrl.Value
    MarkSettingsDirty()
    SetTimer(SavePresetsToIni, -500)
    if (!Run_As_Admin || A_IsAdmin) {
        return
    }
    ; Turned ON while not elevated: offer to restart right now so the UAC prompt appears immediately
    if IsObject(SettingsGui) {
        SettingsGui.Opt("+OwnDialogs")
    }
    ask := "Restart OLED Engine now to run as administrator?`n`nWindows will ask for permission. Changes on other tabs that you have not applied yet will be discarded, so click Apply first if you have any."
    if (MsgBox(ask, "Run as administrator", "YesNo Icon?") != "Yes") {
        return
    }
    SetTimer(SavePresetsToIni, 0)
    SavePresetsToIni()
    try {
        startupFlag := HasStartupArg() ? " /startup" : ""
        if A_IsCompiled {
            Run('*RunAs "' A_ScriptFullPath '"' startupFlag)
        } else {
            Run('*RunAs "' A_AhkPath '" "' A_ScriptFullPath '"' startupFlag)
        }
        ExitApp()
    } catch {
        ; UAC prompt was declined: keep running as before (the setting stays saved for the next start)
    }
}

MarkSettingsDirty(*) {
    global SettingsApplyBtn
    if IsObject(SettingsApplyBtn) {
        SettingsApplyBtn.Enabled := true
    }
}

SetSettingsClean() {
    global SettingsApplyBtn
    if IsObject(SettingsApplyBtn) {
        SettingsApplyBtn.Enabled := false
    }
}

; [anim] "Saved" confirmation: an accent ring flashes inside the Apply button and fades out (~400 ms). One 15 ms timer while it runs.
ApplyPulseState() {
    static s := {t0: 0, on: false}
    return s
}

PulseApplyButton() {
    global SettingsApplyBtn
    if !IsObject(SettingsApplyBtn) {
        return
    }
    s := ApplyPulseState()
    s.t0 := A_TickCount
    if !s.on {
        s.on := true
        SetTimer(ApplyPulseTick, 15)
    }
    ApplyPulseTick()
}

ApplyPulseTick() {
    global SettingsApplyBtn, ThemeSurfaceRgb, ThemeAccentRgb
    s := ApplyPulseState()
    hwnd := 0
    try hwnd := SettingsApplyBtn.Hwnd
    if (!hwnd || !DllCall("IsWindow", "Ptr", hwnd, "Int")) {
        s.on := false
        SetTimer(ApplyPulseTick, 0)
        return
    }
    p := (A_TickCount - s.t0) / 400
    if (p >= 1.0) {
        s.on := false
        SetTimer(ApplyPulseTick, 0)
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 0)    ; the button repaints itself, which wipes the ring (no erase: on a Mica / Acrylic window the erase paints pure black = flashing black blocks)
        DllCall("UpdateWindow", "Ptr", hwnd)
        return
    }
    k := (p < 0.2) ? (p / 0.2) : ((1 - p) / 0.8)
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rc.Ptr)
    w := NumGet(rc, 8, "Int")
    h := NumGet(rc, 12, "Int")
    hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
    if !hdc {
        return
    }
    pen := DllCall("CreatePen", "Int", 0, "Int", 3, "UInt", RgbToBgr(MixRgb(ThemeSurfaceRgb, ThemeAccentRgb, k)), "Ptr")
    oldPen := DllCall("SelectObject", "Ptr", hdc, "Ptr", pen, "Ptr")
    oldBr := DllCall("SelectObject", "Ptr", hdc, "Ptr", DllCall("GetStockObject", "Int", 5, "Ptr"), "Ptr")    ; NULL_BRUSH
    DllCall("RoundRect", "Ptr", hdc, "Int", 1, "Int", 1, "Int", w - 1, "Int", h - 1, "Int", 8, "Int", 8)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldBr)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldPen)
    DllCall("DeleteObject", "Ptr", pen)
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
}

; [anim] The window fades out (110 ms) to match its fade-in. Only for closes the person asked for (Cancel, X, Esc, Save && Close);
; internal close-and-reopen rebuilds use CloseSettingsGui directly and stay instant.
FadeOutWindow(guiObj, ms := 110) {
    global ThemeBackdropActive
    if ThemeBackdropActive {    ; a layered window does not mix with Mica / Acrylic, so no fade
        return
    }
    hwnd := guiObj.Hwnd
    if (!DllCall("IsWindowVisible", "Ptr", hwnd, "Int") || DllCall("IsIconic", "Ptr", hwnd, "Int")) {
        return
    }
    start := A_TickCount
    Loop {
        p := Min(1.0, (A_TickCount - start) / ms)
        WinSetTransparent(Round(255 * (1 - p * p * (3 - 2 * p))), hwnd)
        if (p >= 1.0) {
            break
        }
        Sleep(8)
    }
}

CloseSettingsGuiFaded(*) {
    global SettingsGui
    static closing := false
    if closing {
        return
    }
    if IsObject(SettingsGui) {
        closing := true
        try FadeOutWindow(SettingsGui, 110)
        closing := false
    }
    CloseSettingsGui()
}
; ==============================================================================
; 5. UNIFIED MULTI-MONITOR SETTINGS GUI
; ==============================================================================
; Single source of truth for the Settings window geometry (unscaled GUI units).
; The window is as wide as the tab strip, so every tab is laid out from these numbers
; instead of fixed pixel sizes. Add new controls with these values, not with literals.
SetSettingsLayout(tabW) {
    global SettingsLayout
    lay := {}
    lay.bx := 28                                  ; section box left
    lay.bw := Max(496, tabW - 24)                 ; section box width (12 px margin each side of the tab)
    lay.ix := lay.bx + 14                         ; inner left edge
    lay.iw := lay.bw - 28                         ; inner width
    lay.ir := lay.ix + lay.iw                     ; inner right edge
    lay.colGap := 16
    lay.colW := Floor((lay.iw - lay.colGap) / 2)  ; two-column grid
    lay.c2x := lay.ix + lay.colW + lay.colGap     ; second column left
    lay.edW := 52                                 ; number box width
    lay.edOff := lay.colW - lay.edW - 24          ; number box offset inside a column
    lay.lblW := lay.edOff - 6                     ; label width in front of a number box
    lay.e1 := lay.ix + lay.edOff                  ; number box x, column 1
    lay.e2 := lay.c2x + lay.edOff                 ; number box x, column 2
    lay.dLblW := 112                              ; "HDR Dim Level" label
    lay.dSldX := lay.ix + 114                     ; dim slider x
    lay.dChkW := 100                              ; "Blackout" checkbox
    lay.dChkX := lay.ir - lay.dChkW
    lay.dPctX := lay.dChkX - 50                   ; "100%" readout
    lay.dSldW := lay.dPctX - 6 - lay.dSldX        ; dim slider width
    lay.rstW := 104                               ; "Reset Defaults" button
    SettingsLayout := lay
}

; Controls that another script file (App Automation.ahk) adds to this window were laid out for the
; old 496 px section boxes. Stretch / move them with the same rules so that tab fills the window too.
; Read-only rich text box for the changelog: a centered version number, then one heading per section
; with its items as bullets underneath. An entry ["Version", "x.y.z"] starts a new version block.
AddChangelogRichEdit(g, x, y, w, h, entries, dark) {
    global ThemeSurfaceRgb
    static hLib := DllCall("LoadLibrary", "Str", "Msftedit.dll", "Ptr")
       re := g.AddCustom("ClassRICHEDIT50W x" x " y" y " w" w " h" h " +0x4 +0x40 +0x800 +0x200000 +E0x200 -Tabstop")
    hwnd := re.Hwnd
    try DllCall("uxtheme\SetWindowTheme", "Ptr", hwnd, "Str", dark ? "DarkMode_Explorer" : "Explorer", "Ptr", 0)

    ; Group the entries by version, then by section (in the order each section first appears)
    blocks := []
    for e in entries {
        if (e[1] = "Version") {
            blocks.Push({ver: e[2], names: [], items: Map()})
            continue
        }
        if !blocks.Length {
            blocks.Push({ver: "", names: [], items: Map()})
        }
        cur := blocks[blocks.Length]
        if !cur.items.Has(e[1]) {
            cur.names.Push(e[1])
            cur.items[e[1]] := []
        }
        cur.items[e[1]].Push(e[2])
    }

    rows := []
    for blk in blocks {
        if (A_Index > 1) {
            rows.Push(["gap", ""])
        }
        if (blk.ver != "") {
            rows.Push(["ver", "Version " blk.ver])
        }
        for secName in blk.names {
            if (A_Index > 1) {
                rows.Push(["gap", ""])
            }
            rows.Push(["head", secName])
            for item in blk.items[secName] {
                rows.Push(["item", "• " item])
            }
        }
    }

    ; Rich edit counts a line break as ONE character, so separate lines with `r only
    text := ""
    ranges := []
    for row in rows {
        ranges.Push([StrLen(text), StrLen(text) + StrLen(row[2]), row[1]])
        text .= row[2] ((A_Index < rows.Length) ? "`r" : "")
    }
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0C, "Ptr", 0, "Str", text)            ; WM_SETTEXT
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x443, "Ptr", 0, "Int", RgbToBgr(ThemeSurfaceRgb))  ; EM_SETBKGNDCOLOR

    SetFmt(start, end, effects, rgb, twips := 190) {
        cf := Buffer(92, 0)
        NumPut("UInt", 92, cf, 0)
        NumPut("UInt", 0xE0000001, cf, 4)                  ; CFM_SIZE|CFM_FACE|CFM_COLOR|CFM_BOLD
        NumPut("UInt", effects, cf, 8)
        NumPut("Int", twips, cf, 12)                       ; 190 twips = 9.5 pt
        NumPut("UInt", RgbToBgr(rgb), cf, 20)
        StrPut("Segoe UI", cf.Ptr + 26, 32, "UTF-16")
        DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0B1, "Ptr", start, "Ptr", end)  ; EM_SETSEL
        DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x444, "Ptr", 1, "Ptr", cf.Ptr)   ; EM_SETCHARFORMAT (selection)
    }
    ; Paragraph layout of the selected line (align: 1 = left, 3 = center; indents in twips)
    SetPara(align, indent, hang) {
        pf := Buffer(188, 0)
        NumPut("UInt", 188, pf, 0)
        NumPut("UInt", 0x0D, pf, 4)                        ; PFM_STARTINDENT|PFM_OFFSET|PFM_ALIGNMENT
        NumPut("Int", indent, pf, 12)
        NumPut("Int", hang, pf, 20)
        NumPut("UShort", align, pf, 24)
        DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x447, "Ptr", 0, "Ptr", pf.Ptr)   ; EM_SETPARAFORMAT
    }

    plain := dark ? 0xFFFFFF : 0x000000
    accent := dark ? 0x6EE7B7 : 0x1D4ED8
    SetFmt(0, -1, 0, plain)
    for r in ranges {
        if (r[3] = "ver") {
            SetFmt(r[1], r[2], 1, plain, 230)              ; bold, larger
            SetPara(3, 0, 0)
        } else if (r[3] = "head") {
            SetFmt(r[1], r[2], 1, accent, 200)
            SetPara(1, 0, 0)
               } else if (r[3] = "item") {
            SetFmt(r[1], r[2], 0, plain)
            SetPara(1, 160, 150)                           ; wrapped lines line up under the text
            ; Bold the lead-in label, e.g. "Added toolbar dimming:" (skips the "• " bullet)
            itemTxt := SubStr(text, r[1] + 1, r[2] - r[1])
            colonPos := InStr(itemTxt, ":")
            if (colonPos > 3 && colonPos <= 70) {
                SetFmt(r[1] + 2, r[1] + colonPos, 1, plain)
            }
        }
    }
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0B1, "Ptr", 0, "Ptr", 0)   ; caret to top
    DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0B7, "Ptr", 0, "Ptr", 0)   ; EM_SCROLLCARET
    return re
}

; Large, resizable release notes window (reuses the same RichEdit builder, so bolding and colors match)
OpenReleaseNotesWindow(entries) {
    global UI_Dark_Mode, ReleaseNotesGui
    if IsObject(ReleaseNotesGui) {
        try {
            ReleaseNotesGui.Show()
            return
        }
    }
    rg := Gui("+Resize +MinSize480x320 +DPIScale", "OLED Engine - Release Notes")
    ApplyGuiTheme(rg, UI_Dark_Mode)
    rg.MarginX := 0
    rg.MarginY := 0
    rg.AddButton("x-60 y-60 w1 h1", "")      ; invisible focus holder: Windows gives it the first focus instead of selecting the notes
    bigRe := AddChangelogRichEdit(rg, 12, 12, 760, 560, entries, UI_Dark_Mode)
    rg.OnEvent("Size", (gObj, minMax, w, h) => (minMax = -1) ? 0 : bigRe.Move(12, 12, w - 24, h - 24))
    CloseReleaseNotes(*) {
        global ReleaseNotesGui
        try ReleaseNotesGui.Destroy()
        ReleaseNotesGui := ""
    }
    rg.OnEvent("Close", CloseReleaseNotes)
    rg.OnEvent("Escape", CloseReleaseNotes)
    ReleaseNotesGui := rg
        ; Hide the selection highlight while the window fades in (Windows selects everything when it gives the box focus)
    DllCall("SendMessageW", "Ptr", bigRe.Hwnd, "UInt", 0x43F, "Ptr", 1, "Ptr", 0)       ; EM_HIDESELECTION: hide
    ShowWithFade(rg, "w784 h584 Center")
    ClearNotesSel() {
        try {
            DllCall("SendMessageW", "Ptr", bigRe.Hwnd, "UInt", 0xB1, "Ptr", 0, "Ptr", 0)    ; EM_SETSEL 0,0: nothing selected
            DllCall("SendMessageW", "Ptr", bigRe.Hwnd, "UInt", 0x43F, "Ptr", 0, "Ptr", 0)   ; EM_HIDESELECTION: show again
        }
    }
    ClearNotesSel()
}

ReflowForeignTabControls(g, knownHwnds) {
    global SettingsLayout
    extra := SettingsLayout.bw - 496
    if (extra <= 0) {
        return
    }
    for ctrl in g {
        if knownHwnds.Has(ctrl.Hwnd) {
            continue
        }
        ; The Automation tab used to show a "Run as administrator - see Presets tab" note that belongs to the
        ; Presets tab (where that checkbox lives). Blank it so it no longer floats on the Automation tab.
        try {
            if (ctrl.Type = "Text") {
                noteTxt := ctrl.Text
                if (InStr(noteTxt, "admin") && InStr(noteTxt, "Presets")) {
                    ctrl.Text := ""
                    ctrl.Visible := false
                    continue
                }
            }
        }
        try {
            ctrl.GetPos(&cx, &cy, &cw, &ch)
            if (cx + cw >= 490) {
                if (cx <= 60 || cw >= 150) {
                    ctrl.Move(, , cw + extra)
                } else {
                    ctrl.Move(cx + extra)
                }
            } else if (cx >= 240) {
                ctrl.Move(cx + Round(extra / 2))
            }
        }
    }
}

; GUI -> logic: builds the Settings window and every tab. Each tab has a "GUI -> logic" note saying which scripts\ file does the work.
OpenSettingsGui(initialTab := 0) {
    static isOpeningSettingsGui := false
    if isOpeningSettingsGui {
        return
    }
    isOpeningSettingsGui := true
    try ProcessSetPriority("Normal")    ; the engine idles at BelowNormal; building the window should not wait behind other apps
    try {
        global APP_VERSION, ErrorLogPath
        global SettingsGui, SettingsTabsCtrl, SettingsTabDefaultBanner, SettingsTabTipMap, GroupTitleTips
        global SettingsApplyBtn, SettingsHintCtrl, SettingsLastBannerText, SettingsActiveTab, HdrSwitchMap, SettingsLayout
        global UI_Dark_Mode, Debug_Log_Enabled, Debug_Log_Path, Active_HDR_Mode, Comp_Game_Auto_SDR_Enabled, lastConnectedMonitorCount
        global Primary_Auto_Enabled, OLED_HDR_SDR_Mode_Enabled, Primary_Dim_Percent, Primary_HDR_Dim_Percent, Primary_Fade_Ms
        global OLED_Refresh_Reminder_Enabled, OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
        global OLED_Refresh_Popup_Monitor, OLED_Refresh_Alert_Style, OLED_Refresh_Popup_Sound, CareUiRefs, CareTabIdx
        global Dim_Sound_Enabled, Wake_Sound_Enabled, Dim_Sound_Name, Wake_Sound_Name
        global oledActiveMsSinceRefresh, primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
        global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers, scriptStartTick
        global Primary_SDR_Desktop_Sec, Primary_SDR_Normal_Sec, Primary_SDR_Comp_Sec, Primary_SDR_Paused_Sec
        global Primary_HDR_Desktop_Sec, Primary_HDR_Normal_Sec, Primary_HDR_Comp_Sec, Primary_HDR_Paused_Sec
        global Extra_Auto_Enabled, Extra_HDR_SDR_Mode_Enabled, Extra_Comp_Game_Auto_SDR
        global Extra_Dim_Percent, Extra_HDR_Dim_Percent, Extra_Fade_Ms
        global Extra_SDR_Desktop_Sec, Extra_SDR_Normal_Sec, Extra_SDR_Comp_Sec, Extra_SDR_Paused_Sec
        global Extra_HDR_Desktop_Sec, Extra_HDR_Normal_Sec, Extra_HDR_Comp_Sec, Extra_HDR_Paused_Sec
        global Extra_Mon3_Dim_Percent, Extra_Mon3_HDR_Dim_Percent, Extra_Mon3_SDR_Sec, Extra_Mon3_HDR_Sec
        global Extra_Mon4_Dim_Percent, Extra_Mon4_HDR_Dim_Percent, Extra_Mon4_SDR_Sec, Extra_Mon4_HDR_Sec
        global Extra_Mon5_Dim_Percent, Extra_Mon5_HDR_Dim_Percent, Extra_Mon5_SDR_Sec, Extra_Mon5_HDR_Sec
        global Desktop_Hide_Enabled, Desktop_Idle_Sec, Icon_Fade_Ms, Start_With_Windows, Start_Minimized, Hide_Tray_Icon
        global Comp_Games_List, Excluded_Processes_List, TrayMenuItems, trayListViewCtrl, trayDraftRef, trayRefreshFn
        global LiveStatusRefs, SectionTitleHwnds, LiveCountdownRedMap, LiveMutedMap

        if IsObject(SettingsGui) {
            try {
                if (initialTab >= 1) {
                    NavRail.Go(initialTab)    ; [fork] switches the page, the menu and the title together
                }
                SettingsGui.Show()
                SyncLiveHdrIndicators()
                StartLiveStatusTimer()
                SyncSettingsLiveRefreshTimer()
                SetTimer(SyncSettingsLiveRefreshTimer, 1000)
                return
            }
        }

        GroupTitleTips := []
        LiveStatusRefs := []
        LiveCountdownRedMap := Map()
        LiveMutedMap := Map()
        SectionTitleHwnds := Map()
        HdrSwitchMap := Map()
        monCount := GetDetectedMonitorCount()
        priIdx := MonitorGetPrimary()
        lastConnectedMonitorCount := monCount
        priHdrInfo := GetMonitorHdrInfo(priIdx)
        liveHdr := priHdrInfo.enabled
        Active_HDR_Mode := liveHdr

        extraIndices := []
        Loop monCount {
            if (A_Index != priIdx) {
                extraIndices.Push(A_Index)
            }
        }

        tabH := 680

       g := Gui("+DPIScale -MaximizeBox -MinimizeBox" ((UI_Smooth_Paint && !ThemeBackdropActive) ? " +E0x02000000" : ""), "OLED Engine")
        ApplyGuiTheme(g, UI_Dark_Mode)
        DebugLogEvent("Settings build A: window created and themed", "DEBUG")
        g.MarginX := 16
        g.MarginY := 14

        priInfo := GetMonitorHoverInfo(priIdx)
        tabNames := ["Gyors", "Monitor 1"]    ; [fork] Quick setup page first, then the detailed tabs
        quickTabIdx := 1
        priTabIdx := 2
        SettingsTabTipMap := Map()
        SettingsTabDefaultBanner := Map()
        SettingsTabDefaultBanner[quickTabIdx] := ""
        SettingsTabTipMap[priTabIdx] := priInfo
        SettingsTabDefaultBanner[priTabIdx] := priInfo

        extraTabMap := Map()
        extraInfos := []
        for mIdx in extraIndices {
            mInfo := GetMonitorHoverInfo(mIdx)
            extraInfos.Push(mInfo)
            tabNames.Push("Monitor " mIdx)
            tIdx := tabNames.Length
            extraTabMap[mIdx] := tIdx
            SettingsTabTipMap[tIdx] := mInfo
            SettingsTabDefaultBanner[tIdx] := mInfo
        }
        extraSummary := (extraInfos.Length > 0) ? JoinArray(extraInfos, "  |  ") : ""

        iconsTabIdx := tabNames.Length + 1
        tabNames.Push("General")
        SettingsTabDefaultBanner[iconsTabIdx] := ""

        presetsTabIdx := tabNames.Length + 1
        tabNames.Push("Presets")
        SettingsTabDefaultBanner[presetsTabIdx] := ""

        autoTabIdx := tabNames.Length + 1
        tabNames.Push("Automation")
        SettingsTabDefaultBanner[autoTabIdx] := ""

        hotkeysTabIdx := tabNames.Length + 1
        tabNames.Push("Hotkeys")
        SettingsTabDefaultBanner[hotkeysTabIdx] := ""

        browserTabIdx := tabNames.Length + 1
        tabNames.Push("Browser")
        SettingsTabDefaultBanner[browserTabIdx] := ""

        zonesTabIdx := tabNames.Length + 1
        tabNames.Push("Zones")
        SettingsTabDefaultBanner[zonesTabIdx] := ""

        careTabIdx := tabNames.Length + 1
        CareTabIdx := careTabIdx
        refreshStInit := GetOledRefreshStatus()
        tabNames.Push((refreshStInit.state >= 1) ? "! OLED Care" : "OLED Care")
        SettingsTabDefaultBanner[careTabIdx] := ""

        statsTabIdx := tabNames.Length + 1
        tabNames.Push("Stats")
        SettingsTabDefaultBanner[statsTabIdx] := ""

        aboutTabIdx := tabNames.Length + 1
        tabNames.Push("Help / About")
        SettingsTabDefaultBanner[aboutTabIdx] := ""

        ; [fork] The pages still live on a tab control, but its strip is never shown: the menu on the left
        ; (scripts\NavRail.ahk) picks the page. The control is built at x16 like before and moved next to the
        ; menu once every page is built (moving a Tab3 moves its pages with it). The names below stay English:
        ; other files find their tab by name (App Automation.ahk: "Automation").
        navW := 208
        tabs := g.AddTab3("x16 y14 w660 h" tabH " -Wrap +0x2000 -Tabstop" (UI_Flat_Tabs ? " +0x100" : ""), tabNames)
        SendMessage(0x1329, 0, 40 | (28 << 16), tabs)   ; TCM_SETITEMSIZE: small items, the strip is hidden anyway
        StyleControlTheme(tabs, UI_Dark_Mode)
        SettingsTabsCtrl := tabs
        exactTabW := 800
        tabs.Move(, , exactTabW)
        ; an empty region: neither the strip nor Windows' page frame is ever drawn (the pages are separate windows)
        DllCall("user32\SetWindowRgn", "Ptr", tabs.Hwnd, "Ptr", DllCall("gdi32\CreateRectRgn", "Int", 0, "Int", 0, "Int", 0, "Int", 0, "Ptr"), "Int", 1)
        SetSettingsLayout(exactTabW)
        lay := SettingsLayout

        tipDesktopSec  := "Idle delay (in seconds) before dimming or blacking out when on the Windows Desktop, browsing, or using regular apps."
        tipNormGameSec := "Idle delay (in seconds) before dimming or blacking out while playing a standard fullscreen or borderless game."
        tipCompGameSec := "Idle delay (in seconds) before dimming or blacking out while a game in your Competitive Games list is running."
        tipPausedSec   := "Idle delay (in seconds) before dimming or blacking out when a video player (MPC-HC, Stremio, VLC, mpv, etc.) is paused. Fullscreen/maximized browser videos (such as YouTube) on Monitor 1 do not dim while playing, and windowed videos are detected through the display-on request Windows exposes."
        tipDimLevel    := "Controls screen darkness when idle: 0% turns dimming off, while 100% is pure black (#000000) pixel-off blackout."
        tipBlackoutChk := "Quick toggle that sets Dim Level to 100% pure black (#000000) blackout when checked."
        tipFadeSpeed   := "Controls how smoothly the screen fades in and out (in milliseconds). Set to 0 ms for an instant switch."

        ; --------------------------------------------------------------------------
        ; TAB 1: MONITOR 1
        ; --------------------------------------------------------------------------
        ; GUI -> logic: Monitor 1 tab. Behaviour is in IdleEngine.ahk, DimLevels.ahk, MonitorOverlays.ahk, HdrControl.ahk, Wake.ahk (see GUI -> SCRIPT MAP)
        tabs.UseTab(priTabIdx)

                chkPriAuto := g.AddCheckbox("x" lay.bx " y46 w" (lay.bw - 8 - 296) " Checked" Primary_Auto_Enabled, "Auto dim when idle   (off = manual only)")
        StyleControlTheme(chkPriAuto, UI_Dark_Mode)
        chkPriAuto.SetFont("s9.5 bold " (UI_Dark_Mode ? "cFFFFFF" : "c000000"), "Segoe UI")
        RegisterTip(chkPriAuto, "Master toggle for automatic idle dimming on Monitor 1. When OFF, only manual dim / blackout (hotkey or tray) works and the Dim Level below still applies to it.")
        ddlPriWake := AddWakeDropdown(g, lay, UI_Dark_Mode, MonitorGetPrimary(), "Monitor 1")
        chkPriWakeAll := AddWakeAllCheckbox(g, lay, UI_Dark_Mode, true)

        boxHdrMode := AddSectionBox(g, lay.bx, 72, lay.bw, 84, "HDR && Display Mode", UI_Dark_Mode)
        chkHdrSdr := g.AddCheckbox("x" lay.ix " y94 w" lay.colW " Checked" (priHdrInfo.supported && OLED_HDR_SDR_Mode_Enabled), "Separate HDR/SDR profiles")
        StyleControlTheme(chkHdrSdr, UI_Dark_Mode)
        RegisterTip(chkHdrSdr, priHdrInfo.supported ? "Uses separate idle delays and dim levels depending on whether Windows HDR is currently ON or OFF." : "Monitor 1 does not support HDR.")

        chkCompSdr := g.AddCheckbox("x" lay.c2x " y94 w" lay.colW " Checked" (priHdrInfo.supported && Comp_Game_Auto_SDR_Enabled), "Auto-SDR in competitive games")
        StyleControlTheme(chkCompSdr, UI_Dark_Mode)
        RegisterTip(chkCompSdr, priHdrInfo.supported ? "Automatically switches Monitor 1 from HDR to SDR when a game from your Competitive Games list launches." : "Monitor 1 does not support HDR.")

        swPriHdr := CreateSdrHdrSwitch(g, lay.ix, 122, 98, 24, priIdx, priHdrInfo.supported, liveHdr, true)
        EnsureHdrSwitchEntry(swPriHdr).masterChk := chkPriAuto
        RegisterTip(swPriHdr, priHdrInfo.supported ? "Click to toggle between SDR and HDR for Monitor 1." : "Monitor 1 does not support HDR.")

        txtHdrStatus := g.AddText("x" (lay.ix + 106) " y126 w" (lay.iw - 106) " +0x100", priHdrInfo.supported ? ("Monitor 1 output is " (liveHdr ? "HDR" : "SDR")) : "Monitor 1 does not support HDR")
        StyleControlTheme(txtHdrStatus, UI_Dark_Mode, true)
        RegisterTip(txtHdrStatus, "Shows whether Monitor 1 supports HDR and is currently outputting an HDR or SDR signal.")

        BindSdrHdrStatusCtrl(swPriHdr, txtHdrStatus)

        if priHdrInfo.supported {
            swPriHdr.OnEvent("Click", (*) => ToggleMonitorHdrFromSwitch(priIdx, swPriHdr, txtHdrStatus))
        } else {
            chkHdrSdr.Enabled := false
            chkCompSdr.Enabled := false
            txtHdrStatus.Enabled := false
        }

        priSepInitial := priHdrInfo.supported && OLED_HDR_SDR_Mode_Enabled
        boxTimers := AddSectionBox(g, lay.bx, 164, lay.bw, 92, priSepInitial ? "SDR Idle Delay  (0 = Disabled)" : "Idle Delay  (0 = Disabled)", UI_Dark_Mode)
        t1 := g.AddText("x" lay.ix " y188 w" lay.lblW " +0x100", "Desktop (s)")
        edtSdrDesk := g.AddEdit("x" lay.e1 " y185 w" lay.edW " Number")
        udSdrDesk := g.AddUpDown("+0x80 Range0-3600", Primary_SDR_Desktop_Sec)
        RegisterTip(t1, tipDesktopSec " Set to 0 to disable.")
        RegisterTip(edtSdrDesk, tipDesktopSec " Set to 0 to disable.")

        t2 := g.AddText("x" lay.c2x " y188 w" lay.lblW " +0x100", "Standard Game (s)")
        edtSdrNorm := g.AddEdit("x" lay.e2 " y185 w" lay.edW " Number")
        udSdrNorm := g.AddUpDown("+0x80 Range0-3600", Primary_SDR_Normal_Sec)
        RegisterTip(t2, tipNormGameSec " Set to 0 to disable.")
        RegisterTip(edtSdrNorm, tipNormGameSec " Set to 0 to disable.")

        t3 := g.AddText("x" lay.ix " y218 w" lay.lblW " +0x100", "Competitive Game (s)")
        edtSdrComp := g.AddEdit("x" lay.e1 " y215 w" lay.edW " Number")
        udSdrComp := g.AddUpDown("+0x80 Range0-3600", Primary_SDR_Comp_Sec)
        RegisterTip(t3, tipCompGameSec " Set to 0 to disable.")
        RegisterTip(edtSdrComp, tipCompGameSec " Set to 0 to disable.")

        t4 := g.AddText("x" lay.c2x " y218 w" lay.lblW " +0x100", "Paused Video (s)")
        edtSdrPause := g.AddEdit("x" lay.e2 " y215 w" lay.edW " Number")
        udSdrPause := g.AddUpDown("+0x80 Range0-3600", Primary_SDR_Paused_Sec)
        RegisterTip(t4, tipPausedSec " Set to 0 to disable.")
        RegisterTip(edtSdrPause, tipPausedSec " Set to 0 to disable.")

        boxHdr := AddSectionBox(g, lay.bx, 264, lay.bw, 92, "HDR Idle Delay  (0 = Disabled)", UI_Dark_Mode)
        t5 := g.AddText("x" lay.ix " y288 w" lay.lblW " +0x100", "Desktop (s)")
        edtHdrDesk := g.AddEdit("x" lay.e1 " y285 w" lay.edW " Number")
        udHdrDesk := g.AddUpDown("+0x80 Range0-3600", Primary_HDR_Desktop_Sec)
        RegisterTip(t5, tipDesktopSec " Set to 0 to disable.")
        RegisterTip(edtHdrDesk, tipDesktopSec " Set to 0 to disable.")

        t6 := g.AddText("x" lay.c2x " y288 w" lay.lblW " +0x100", "Standard Game (s)")
        edtHdrNorm := g.AddEdit("x" lay.e2 " y285 w" lay.edW " Number")
        udHdrNorm := g.AddUpDown("+0x80 Range0-3600", Primary_HDR_Normal_Sec)
        RegisterTip(t6, tipNormGameSec " Set to 0 to disable.")
        RegisterTip(edtHdrNorm, tipNormGameSec " Set to 0 to disable.")

        t7 := g.AddText("x" lay.ix " y318 w" lay.lblW " +0x100", "Competitive Game (s)")
        edtHdrComp := g.AddEdit("x" lay.e1 " y315 w" lay.edW " Number")
        udHdrComp := g.AddUpDown("+0x80 Range0-3600", Primary_HDR_Comp_Sec)
        RegisterTip(t7, tipCompGameSec " Set to 0 to disable.")
        RegisterTip(edtHdrComp, tipCompGameSec " Set to 0 to disable.")

        t8 := g.AddText("x" lay.c2x " y318 w" lay.lblW " +0x100", "Paused Video (s)")
        edtHdrPause := g.AddEdit("x" lay.e2 " y315 w" lay.edW " Number")
        udHdrPause := g.AddUpDown("+0x80 Range0-3600", Primary_HDR_Paused_Sec)
        RegisterTip(t8, tipPausedSec " Set to 0 to disable.")
        RegisterTip(edtHdrPause, tipPausedSec " Set to 0 to disable.")

        boxDim := AddSectionBox(g, lay.bx, 364, lay.bw, 166, "Dim Level && Fade Speed  (0% = Disabled)", UI_Dark_Mode)
        priDiv1 := g.AddText("x" lay.ix " y446 w" lay.iw " h2 0x10")      ; divider: dim levels | fade speed
        priDiv2 := g.AddText("x" lay.ix " y480 w" lay.iw " h2 0x10")      ; divider: settings | action buttons
        t9 := g.AddText("x" lay.ix " y390 w" lay.dLblW " +0x100", priSepInitial ? "SDR Dim Level" : "Dim Level")
        sldPriDark := g.AddSlider("x" lay.dSldX " y388 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", Primary_Dim_Percent)
        txtPriDark := g.AddText("x" lay.dPctX " y390 w44 +0x100", Primary_Dim_Percent "%")
        chkPriSdrBlk := g.AddCheckbox("x" lay.dChkX " y389 w" lay.dChkW " Checked" (Primary_Dim_Percent = 100), "Blackout")
        RegisterTip(t9, tipDimLevel)
        RegisterTip(sldPriDark, tipDimLevel)
        RegisterTip(chkPriSdrBlk, tipBlackoutChk)

        t10 := g.AddText("x" lay.ix " y422 w" lay.dLblW " +0x100", "HDR Dim Level")
        sldPriHdrDark := g.AddSlider("x" lay.dSldX " y420 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", Primary_HDR_Dim_Percent)
        txtPriHdrDark := g.AddText("x" lay.dPctX " y422 w44 +0x100", Primary_HDR_Dim_Percent "%")
        chkPriHdrBlk := g.AddCheckbox("x" lay.dChkX " y421 w" lay.dChkW " Checked" (Primary_HDR_Dim_Percent = 100), "Blackout")
        RegisterTip(t10, tipDimLevel)
        RegisterTip(sldPriHdrDark, tipDimLevel)
        RegisterTip(chkPriHdrBlk, tipBlackoutChk)

        t11 := g.AddText("x" lay.ix " y454 w" lay.dLblW " +0x100", "Fade Speed")
        sldPriFade := g.AddSlider("x" lay.dSldX " y452 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-2000", Primary_Fade_Ms)
        txtPriFade := g.AddText("x" lay.dPctX " y454 w52 +0x100", Primary_Fade_Ms " ms")
        RegisterTip(t11, tipFadeSpeed)
        RegisterTip(sldPriFade, tipFadeSpeed)
        chkPriGentle := g.AddCheckbox("x" (lay.dChkX + 2) " y453 w" (lay.dChkW + 8) " Checked" GetGentleDim(priIdx), "Gentle dim")
        RegisterTip(chkPriGentle, GentleTip("Monitor 1"))

        btnTestPri := g.AddButton("x" lay.ix " y490 w132 h26", "Test Dim (3s)")
        RegisterTip(btnTestPri, "Previews Monitor 1's current Dim Level and Fade Speed for 3 seconds.")
        btnTestPri.OnEvent("Click", (*) => PreviewPrimaryDim(sldPriDark.Value, sldPriHdrDark.Value, sldPriFade.Value, QueryWindowsPrimaryHdrState(), priHdrInfo.supported && !!chkHdrSdr.Value))

        btnResetPri := g.AddButton("x" (lay.ir - lay.rstW) " y490 w" lay.rstW " h26", "Reset Defaults")
        RegisterTip(btnResetPri, "Restores Monitor 1 delays, dim levels, fade speed, and HDR options to their default values.")
        AddLiveStatusBox(g, UI_Dark_Mode, priIdx, true, priTabIdx)

        prevPriSdrVal := (Primary_Dim_Percent < 100) ? Primary_Dim_Percent : 75
        prevPriHdrVal := (Primary_HDR_Dim_Percent < 100) ? Primary_HDR_Dim_Percent : 75

        sldPriDark.OnEvent("Change", (*) => (
            txtPriDark.Text := sldPriDark.Value "%",
            chkPriSdrBlk.Value := (sldPriDark.Value = 100) ? 1 : 0,
            (sldPriDark.Value < 100) ? (prevPriSdrVal := sldPriDark.Value) : 0,
            SliderRedrawNoErase(sldPriDark),
            MarkSettingsDirty()
        ))
        chkPriSdrBlk.OnEvent("Click", (*) => (
            newVal := chkPriSdrBlk.Value ? 100 : prevPriSdrVal,
            sldPriDark.Value := newVal,
            txtPriDark.Text := newVal "%",
            SliderRedrawNoErase(sldPriDark),
            MarkSettingsDirty()
        ))

        sldPriHdrDark.OnEvent("Change", (*) => (
            txtPriHdrDark.Text := sldPriHdrDark.Value "%",
            chkPriHdrBlk.Value := (sldPriHdrDark.Value = 100) ? 1 : 0,
            (sldPriHdrDark.Value < 100) ? (prevPriHdrVal := sldPriHdrDark.Value) : 0,
            SliderRedrawNoErase(sldPriHdrDark),
            MarkSettingsDirty()
        ))
        chkPriHdrBlk.OnEvent("Click", (*) => (
            newVal := chkPriHdrBlk.Value ? 100 : prevPriHdrVal,
            sldPriHdrDark.Value := newVal,
            txtPriHdrDark.Text := newVal "%",
            SliderRedrawNoErase(sldPriHdrDark),
            MarkSettingsDirty()
        ))
        sldPriFade.OnEvent("Change", (*) => (txtPriFade.Text := sldPriFade.Value " ms", SliderRedrawNoErase(sldPriFade), MarkSettingsDirty()))

        hdrOnlyCtrls := [boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm, t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, t10, sldPriHdrDark, txtPriHdrDark, chkPriHdrBlk, priDiv1]
        allMainCtrls := [
            boxHdrMode, btnResetPri, boxTimers,
            t1, edtSdrDesk, udSdrDesk, t2, edtSdrNorm, udSdrNorm,
            t3, edtSdrComp, udSdrComp, t4, edtSdrPause, udSdrPause,
            boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm,
            t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, boxDim,
            t9, sldPriDark, txtPriDark, chkPriSdrBlk, t10, sldPriHdrDark, txtPriHdrDark, chkPriHdrBlk,
            t11, sldPriFade, txtPriFade, btnTestPri, chkPriGentle
        ]
        if priHdrInfo.supported {
            allMainCtrls.Push(chkHdrSdr)
            allMainCtrls.Push(chkCompSdr)
            allMainCtrls.Push(swPriHdr)
            allMainCtrls.Push(txtHdrStatus)
        }

        ; Controls that only matter for AUTOMATIC dimming. Dim level / fade / HDR options stay usable for manual dim.
        autoOnlyMain := [
            boxTimers, t1, edtSdrDesk, udSdrDesk, t2, edtSdrNorm, udSdrNorm,
            t3, edtSdrComp, udSdrComp, t4, edtSdrPause, udSdrPause,
            boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm,
            t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, chkPriGentle
        ]

        for c in allMainCtrls {
            if !HdrSwitchMap.Has(c.Hwnd) {
                StyleControlTheme(c, UI_Dark_Mode, (c = txtHdrStatus))
            }
            if (c.Type = "Edit") {
                c.OnEvent("Change", MarkSettingsDirty)
            } else if (c.Type = "CheckBox") {
                c.OnEvent("Click", MarkSettingsDirty)
            }
        }

        ApplyProfileLayout(*) {
            ox := 0, oy := 0
            try {
                boxHdrMode.GetPos(&bx, &by)
                ox := bx - lay.bx
                oy := by - 72
            }
            ; [fork] WM_SETREDRAW TRUE makes a hidden window visible (Windows does that), so it is only used once the
            ; window is on screen: during the build it used to pop up half-built ~2 s before its fade-in
            shown := DllCall("IsWindowVisible", "Ptr", g.Hwnd, "Int")
            if shown {
                DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 0, "Ptr", 0)
            }
            sep := priHdrInfo.supported && !!chkHdrSdr.Value
            boxTimers.Text := sep ? "SDR Idle Delay  (0 = Disabled)" : "Idle Delay  (0 = Disabled)"
            t9.Text := sep ? "SDR Dim Level" : "Dim Level"
            for hc in hdrOnlyCtrls {
                hc.Visible := sep
            }
            rstX := lay.ir - lay.rstW
            if sep {
                boxDim.Move(lay.bx + ox, 364 + oy, lay.bw, 166)
                t9.Move(lay.ix + ox, 390 + oy)
                sldPriDark.Move(lay.dSldX + ox, 388 + oy, lay.dSldW, 24)
                txtPriDark.Move(lay.dPctX + ox, 390 + oy)
                chkPriSdrBlk.Move(lay.dChkX + ox, 389 + oy)
                t10.Move(lay.ix + ox, 422 + oy)
                sldPriHdrDark.Move(lay.dSldX + ox, 420 + oy, lay.dSldW, 24)
                txtPriHdrDark.Move(lay.dPctX + ox, 422 + oy)
                chkPriHdrBlk.Move(lay.dChkX + ox, 421 + oy)
                priDiv1.Move(lay.ix + ox, 446 + oy)
                t11.Move(lay.ix + ox, 454 + oy)
                sldPriFade.Move(lay.dSldX + ox, 452 + oy, lay.dSldW, 24)
                txtPriFade.Move(lay.dPctX + ox, 454 + oy)
                chkPriGentle.Move(lay.dChkX + 2 + ox, 453 + oy)
                priDiv2.Move(lay.ix + ox, 480 + oy)
                btnTestPri.Move(lay.ix + ox, 490 + oy)
                btnResetPri.Move(rstX + ox, 490 + oy)
            } else {
                boxDim.Move(lay.bx + ox, 264 + oy, lay.bw, 134)
                t9.Move(lay.ix + ox, 290 + oy)
                sldPriDark.Move(lay.dSldX + ox, 288 + oy, lay.dSldW, 24)
                txtPriDark.Move(lay.dPctX + ox, 290 + oy)
                chkPriSdrBlk.Move(lay.dChkX + ox, 289 + oy)
                t11.Move(lay.ix + ox, 322 + oy)
                sldPriFade.Move(lay.dSldX + ox, 320 + oy, lay.dSldW, 24)
                txtPriFade.Move(lay.dPctX + ox, 322 + oy)
                chkPriGentle.Move(lay.dChkX + 2 + ox, 321 + oy)
                priDiv2.Move(lay.ix + ox, 348 + oy)
                btnTestPri.Move(lay.ix + ox, 358 + oy)
                btnResetPri.Move(rstX + ox, 358 + oy)
            }
            if shown {
                DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 1, "Ptr", 0)
                DllCall("RedrawWindow", "Ptr", g.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0085)
            }
            MarkSettingsDirty()
        }

        btnResetPri.OnEvent("Click", (*) => ( chkPriAuto.Value := 1,
            udSdrDesk.Value := 23,
            udSdrNorm.Value := 35,
            udSdrComp.Value := 45,
            udSdrPause.Value := 10,
            udHdrDesk.Value := 15,
            udHdrNorm.Value := 23,
            udHdrComp.Value := 23,
            udHdrPause.Value := 10,
            sldPriDark.Value := 100,
            txtPriDark.Text := "100%",
            chkPriSdrBlk.Value := 1,
            sldPriHdrDark.Value := 100,
            txtPriHdrDark.Text := "100%",
            chkPriHdrBlk.Value := 1,
            sldPriFade.Value := 350,
            txtPriFade.Text := "350 ms",
            chkPriGentle.Value := 0,
            chkPriWakeAll.Value := 0,
            SyncWakeAllChecks(chkPriWakeAll),
            SetControlsEnabled(allMainCtrls, true),
            swEntry := EnsureHdrSwitchEntry(swPriHdr, priIdx, priHdrInfo.supported, liveHdr, true),
            UpdateSdrHdrSwitchVisual(swPriHdr, priHdrInfo.supported, IsObject(swEntry) ? swEntry.enabled : liveHdr, true),
            SetControlsEnabled(autoOnlyMain, !!chkPriAuto.Value),
            SyncHdrSwitchMaster(swPriHdr),
            MarkSettingsDirty()
        ))

        syncMainAutoState(*) {
            SetControlsEnabled(autoOnlyMain, !!chkPriAuto.Value)
            SyncHdrSwitchMaster(swPriHdr)
            MarkSettingsDirty()
        }
        chkHdrSdr.OnEvent("Click", ApplyProfileLayout)
        chkPriAuto.OnEvent("Click", syncMainAutoState)

        ApplyProfileLayout()
        SetControlsEnabled(autoOnlyMain, !!Primary_Auto_Enabled)
        SyncHdrSwitchMaster(swPriHdr)

        ; --------------------------------------------------------------------------
        ; OPTIONAL TABS: MONITOR 2, 3, 4, 5+ (IDENTICAL LAYOUT PER CONNECTED MONITOR)
        ; --------------------------------------------------------------------------
        extraMonTabCtrls := Map()
        for mIdx in extraIndices {
            extraMonTabCtrls[mIdx] := BuildExtraMonitorTab(g, tabs, extraTabMap[mIdx], mIdx, UI_Dark_Mode)
        }

        ; --------------------------------------------------------------------------
        ; TAB: OLED CARE
        ; --------------------------------------------------------------------------
        ; GUI -> logic: OLED Care tab. OledCare.ahk (reminder), Sounds.ahk, Cursor.ahk, DesktopIcons.ahk; long-idle rows: BuildLongIdleCareRows -> LongIdle.ahk
        tabs.UseTab(careTabIdx)
        careSt := GetOledRefreshStatus()
        isCareAlert := (careSt.state >= 1)

        AddSectionBox(g, lay.bx, 46, lay.bw, 84, "Desktop Icons && Cursor  (0 = Disabled)", UI_Dark_Mode)
               chkDeskHide := g.AddCheckbox("x42 y68 w" ((lay.iw - 156) // 2) " Checked" Desktop_Hide_Enabled, "Hide desktop icons on idle")
        StyleControlTheme(chkDeskHide, UI_Dark_Mode)
        chkCursorHide := g.AddCheckbox("x" (42 + (lay.iw - 156) // 2) " y68 w" ((lay.iw - 156) // 2) " Checked" Cursor_Hide_Enabled, "Hide cursor on idle")
        StyleControlTheme(chkCursorHide, UI_Dark_Mode)
        CursorHideChkCtrl := chkCursorHide
       RegisterTip(chkDeskHide, "Hides the mouse cursor and desktop icons when idle. Press Ctrl+Alt+C anytime to bring the cursor back.")

        t21 := g.AddText("x" (lay.ir - 148) " y70 w86 +0x100", "Idle Delay (s)")
        StyleControlTheme(t21, UI_Dark_Mode)
        edtDeskIdle := g.AddEdit("x" (lay.ir - 54) " y66 w54 Number")
        StyleControlTheme(edtDeskIdle, UI_Dark_Mode)
        edtDeskIdle.OnEvent("Change", MarkSettingsDirty)
        udDesk := g.AddUpDown("+0x80 Range0-3600", Desktop_Idle_Sec)
                tIconFade := g.AddText("x" lay.ix " y95 w72 +0x100", "Fade")
        StyleControlTheme(tIconFade, UI_Dark_Mode)
        sldIconFade := g.AddSlider("x" (lay.ix + 74) " y93 w" (lay.colW - 74 - 58) " NoTicks ToolTip +AltSubmit Range0-2000", Icon_Fade_Ms)
        txtIconFade := g.AddText("x" (lay.ix + lay.colW - 54) " y95 w54 +0x100", Icon_Fade_Ms " ms")
        StyleControlTheme(sldIconFade, UI_Dark_Mode)
        sldIconFade.OnEvent("Change", (*) => (txtIconFade.Text := sldIconFade.Value " ms", DllCall("RedrawWindow", "Ptr", sldIconFade.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0101), MarkSettingsDirty()))
                for c in [tIconFade, sldIconFade, txtIconFade] {
            c.Visible := false    ; icons now hide instantly (a fade flashed black), so the fade slider is hidden
        }
        RegisterTip(t21, "Idle delay (in seconds) before hiding the mouse cursor and hiding desktop icons.")
        RegisterTip(edtDeskIdle, "Idle delay (in seconds) before hiding the mouse cursor and fading out desktop icons.")

               deskIconCtrls  := [tIconFade, sldIconFade, txtIconFade]
        deskDelayCtrls := [t21, edtDeskIdle, udDesk]
        syncDeskHideState := (markDirty := true) => (
            SetControlsEnabled(deskIconCtrls, !!chkDeskHide.Value),
            SetControlsEnabled(deskDelayCtrls, !!chkDeskHide.Value || !!chkCursorHide.Value),
            (markDirty ? MarkSettingsDirty() : 0)
        )
        chkDeskHide.OnEvent("Click", (*) => syncDeskHideState(true))
        chkCursorHide.OnEvent("Click", (*) => syncDeskHideState(true))
        syncDeskHideState(false)

        boxCareRefresh := AddSectionBox(g, lay.bx, 138, lay.bw, 180, "Pixel Refresh", UI_Dark_Mode)
        tipPixelRefresh := "OLED screens slowly develop uneven wear. Most OLED monitors have a built-in 'Pixel Refresh' (or 'Panel Care') routine in their own on-screen menu that evens it out. This reminder tracks how long the screen has been on and NOT dimmed, and nudges you to run that routine once the interval below has passed."
        RegisterGroupTitleTip(boxCareRefresh, 110, tipPixelRefresh)
        txtCareSecBang := g.AddText("x" (lay.ir - 24) " y137 w24 +0x100", isCareAlert ? "!" : "")
        txtCareSecBang.SetFont("s11 bold cFF3B30", "Segoe UI")

        chkRefreshRem := g.AddCheckbox("x42 y160 w" (lay.iw - 158) " Checked" OLED_Refresh_Reminder_Enabled, "Remind me to run manual pixel refresh")
        StyleControlTheme(chkRefreshRem, UI_Dark_Mode)
        RegisterTip(chkRefreshRem, tipPixelRefresh)

        t14 := g.AddText("x42 y190 +0x100", "Interval")
        StyleControlTheme(t14, UI_Dark_Mode)
        RegisterTip(t14, "How much undimmed screen time (days / hours / minutes) must pass after a pixel refresh before you get reminded again.")

        edtRefreshDays := g.AddEdit("x96 y187 w46 Number")
        StyleControlTheme(edtRefreshDays, UI_Dark_Mode)
        edtRefreshDays.OnEvent("Change", MarkSettingsDirty)
        udRefD := g.AddUpDown("Range0-365", OLED_Refresh_Reminder_Days)
        tDayLbl := g.AddText("x146 y190 +0x100", "d")
        StyleControlTheme(tDayLbl, UI_Dark_Mode)

        edtRefreshHours := g.AddEdit("x164 y187 w46 Number")
        StyleControlTheme(edtRefreshHours, UI_Dark_Mode)
        edtRefreshHours.OnEvent("Change", MarkSettingsDirty)
        udRefH := g.AddUpDown("Range0-23", OLED_Refresh_Reminder_Hours)
        t15 := g.AddText("x214 y190 +0x100", "hr")
        StyleControlTheme(t15, UI_Dark_Mode)

        edtRefreshMins := g.AddEdit("x236 y187 w46 Number")
        StyleControlTheme(edtRefreshMins, UI_Dark_Mode)
        edtRefreshMins.OnEvent("Change", MarkSettingsDirty)
        udRefM := g.AddUpDown("Range0-59", OLED_Refresh_Reminder_Minutes)
        t16 := g.AddText("x286 y190 +0x100", "min")
        StyleControlTheme(t16, UI_Dark_Mode)

        tAlertStyle := g.AddText("x42 y220 +0x100", "Alert Style")
        StyleControlTheme(tAlertStyle, UI_Dark_Mode)
        RegisterTip(tAlertStyle, "Popup: a small window on the chosen monitor. Notification: a Windows tray notification. While you are in a game or fullscreen app the reminder waits until you leave it.")
        ddlAlertStyle := g.AddDropDownList("x126 y216 w" (lay.c2x - 16 - 126), ["Popup", "Notification"])
        ddlAlertStyle.Text := (OLED_Refresh_Alert_Style = "Notification") ? "Notification" : "Popup"
        StyleControlTheme(ddlAlertStyle, UI_Dark_Mode)

        tPopupSound := g.AddText("x" lay.c2x " y220 +0x100", "Popup Sound")
        StyleControlTheme(tPopupSound, UI_Dark_Mode)
        ddlPopupSound := g.AddDropDownList("x" (lay.c2x + 90) " y216 w" (lay.ir - lay.c2x - 90), GetSoundChoices())
        ddlPopupSound.Text := NormalizeSoundName(OLED_Refresh_Popup_Sound)
        StyleControlTheme(ddlPopupSound, UI_Dark_Mode)
        ddlPopupSound.OnEvent("Change", (*) => (PlaySoundByName(ddlPopupSound.Text), MarkSettingsDirty()))
        RegisterTip(ddlPopupSound, "Sound played when the Popup reminder appears. Pick one to hear it right away.")

    tPopupMon := g.AddText("x42 y250 +0x100", "Popup Monitor")
        StyleControlTheme(tPopupMon, UI_Dark_Mode)
        connectedCount := GetDetectedMonitorCount()
        monChoices := []
        Loop connectedCount {
            mIdx := A_Index
            mainTag := (mIdx = priIdx) ? " [Main]" : ""
            monChoices.Push("Monitor " mIdx mainTag " (" GetFriendlyMonitorName(mIdx) ")")
        }
        defaultPopupMon := (OLED_Refresh_Popup_Monitor >= 1 && OLED_Refresh_Popup_Monitor <= connectedCount)
            ? OLED_Refresh_Popup_Monitor
            : priIdx
        ddlPopupMon := g.AddDropDownList("x136 y246 w" (lay.ir - 136) " Choose" defaultPopupMon, monChoices)
        StyleControlTheme(ddlPopupMon, UI_Dark_Mode)
        RegisterTip(ddlPopupMon, "Select which connected monitor displays the Pixel Refresh popup (defaults to the main monitor).")
        ddlPopupMon.OnEvent("Change", MarkSettingsDirty)

        btnTestPopupSound := g.AddButton("x42 y280 w122 h24", "Test Popup")
        StyleControlTheme(btnTestPopupSound, UI_Dark_Mode)
        RegisterTip(btnTestPopupSound, "Shows the reminder popup right now so you can see how it looks and sounds.")
        btnTestPopupSound.OnEvent("Click", (*) => (
            OLED_Refresh_Popup_Monitor := ddlPopupMon.Value,
            OLED_Refresh_Popup_Sound := ddlPopupSound.Text,
            CloseRefreshPromptGui(),
            ShowRefreshReminderPopup()
        ))

        txtOledHours := g.AddText("x174 y284 w" (lay.ir - 174 - 8 - 190) " +0x100", "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh))
        StyleControlTheme(txtOledHours, UI_Dark_Mode, true)
        RegisterTip(txtOledHours, "Time Monitor 1 has been on and undimmed since the last pixel refresh. Dimmed or blacked-out time does not count.")

        btnLogRefresh := g.AddButton("x" (lay.ir - 190) " y278 w190 h28", isCareAlert ? "[!] Mark Pixel Refreshed" : "Mark Pixel Refreshed")
        StyleControlTheme(btnLogRefresh, UI_Dark_Mode)
        if isCareAlert {
            btnLogRefresh.SetFont("s9.5 bold cFF3B30", "Segoe UI")
        }
        RegisterTip(btnLogRefresh, "Click this AFTER you have run the pixel refresh from your monitor's own menu. It sets the active-time counter back to zero and clears the reminder. It does not start a refresh itself.")
        txtBtnCareBang := g.AddText("x" (lay.ir - 154) " y164 w150 +0x100 +0x2", isCareAlert ? "! Pixel refresh is due" : "")
        txtBtnCareBang.SetFont("s9.5 bold cFF3B30", "Segoe UI")

        CareUiRefs := Map(
            "box", boxCareRefresh,
            "secBang", txtCareSecBang,
            "btn", btnLogRefresh,
            "btnBang", txtBtnCareBang,
            "hoursTxt", txtOledHours
        )

        btnLogRefresh.OnEvent("Click", (*) => (
            MarkPixelRefreshed(),
            txtOledHours.Text := "Active time since refresh: 0m 0s"
        ))

        refreshDependentCtrls := [
            t14, edtRefreshDays, udRefD, tDayLbl, edtRefreshHours, udRefH, t15, edtRefreshMins, udRefM, t16,
            tAlertStyle, ddlAlertStyle, tPopupSound, ddlPopupSound, tPopupMon, ddlPopupMon,
            btnTestPopupSound, txtOledHours, btnLogRefresh
        ]
        popupOnlyCtrls := [tPopupSound, ddlPopupSound, tPopupMon, ddlPopupMon, btnTestPopupSound]

        syncRefreshRemState := (markDirty := true) => (
            remOn := !!chkRefreshRem.Value,
            SetControlsEnabled(refreshDependentCtrls, remOn),
            (remOn ? SetControlsEnabled(popupOnlyCtrls, ddlAlertStyle.Text = "Popup") : 0),
            (markDirty ? MarkSettingsDirty() : 0)
        )

        chkRefreshRem.OnEvent("Click", (*) => syncRefreshRemState(true))
        ddlAlertStyle.OnEvent("Change", (*) => syncRefreshRemState(true))
        syncRefreshRemState(false)

        ; Turn displays off after a long idle (all monitors, one, or several) - its own section under Pixel Refresh
        boxLongIdle := AddSectionBox(g, lay.bx, 326, lay.bw, 92, "Display Off After Long Idle", UI_Dark_Mode)
        RegisterGroupTitleTip(boxLongIdle, 210, "Turns your screens completely off after a long time without input, so an OLED can rest and run its own care cycle.")
        BuildLongIdleCareRows(g, UI_Dark_Mode, 350, 382)

        AddSectionBox(g, lay.bx, 426, lay.bw, 144, "Sound Alerts", UI_Dark_Mode)
        dimRow  := AddSoundRow(g, 448, "Sound on Dim / Blackout", Dim_Sound_Enabled, Dim_Sound_Name)
        wakeRow := AddSoundRow(g, 482, "Sound on Wake", Wake_Sound_Enabled, Wake_Sound_Name)
        chkDimSound  := dimRow.chk
        ddlDimSound  := dimRow.ddl
        chkWakeSound := wakeRow.chk
        ddlWakeSound := wakeRow.ddl

        sndSldX := lay.ix + 202
        sndBtnX := lay.ir - 84
        tSoundVol  := g.AddText("x42 y522 w" (sndSldX - 42 - 4) " +0x100", "Notification Volume")
        sldSoundVol := g.AddSlider("x" sndSldX " y519 w" (sndBtnX - 6 - sndSldX) " NoTicks +AltSubmit Range0-3 TickInterval1 Page1", Sound_Volume_Step)
        txtSoundVol := g.AddText("x" sndBtnX " y522 w84 +0x100", (Max(0, Min(3, Integer(Sound_Volume_Step))) + 1) " / 4")
        for c in [tSoundVol, sldSoundVol, txtSoundVol] {
            StyleControlTheme(c, UI_Dark_Mode)
        }
        RegisterTip(sldSoundVol, "4-click volume level (1 to 4) for popup, dim, and wake sounds.")
        sldSoundVol.OnEvent("Change", (*) => (
            txtSoundVol.Text := (Max(0, Min(3, Integer(sldSoundVol.Value))) + 1) " / 4",
            SliderRedrawNoErase(sldSoundVol),
            MarkSettingsDirty()
        ))

                       AddSectionBox(g, lay.bx, 576, lay.bw, 92, "Taskbar (OLED Burn-In Protection)", UI_Dark_Mode)
        chkCareTbar := TaskbarDimming.BuildCareUI(g, lay, UI_Dark_Mode, 600, Taskbar_AutoHide_Enabled)
        RegisterTip(chkCareTbar, "Enables or disables Windows' built-in 'Automatically hide the taskbar' setting when you click Apply or Save & Close. Greyed out while 'Dim the taskbar' is on.")
        chkCareTbar.OnEvent("Click", MarkSettingsDirty)

        ; --------------------------------------------------------------------------
        ; TAB: ICONS, MENU & GAMES (WITH NEVER-DIM EXCLUDED PROCESSES)
        ; --------------------------------------------------------------------------
        ; GUI -> logic: General tab. AppLifecycle.ahk (start with Windows); lists: SettingsStore.ahk + WindowContext.ahk
        tabs.UseTab(iconsTabIdx)

                AddSectionBox(g, lay.bx, 44, lay.bw, 62, "Theme", UI_Dark_Mode)
        chkDarkMode := g.AddCheckbox("x42 y68 w110 Checked" UI_Dark_Mode, "Dark Mode")
        StyleControlTheme(chkDarkMode, UI_Dark_Mode)
        chkDarkMode.OnEvent("Click", (*) => ToggleDarkModeLive(chkDarkMode.Value))
        btnCustomColor := g.AddButton("x156 y65 w100 h26", "Custom Color")
        btnEyedropper  := g.AddButton("x260 y65 w88 h26", "Eyedropper")
        btnAccent      := g.AddButton("x352 y65 w62 h26", "Accent")
        btnResetColor  := g.AddButton("x418 y65 w52 h26", "Reset")
                ddlW := 160
        ddlBackdrop    := g.AddDropDownList("x" Max(478, lay.ir - ddlW) " y66 w" ddlW " Choose" BackdropIndex(), ["Backdrop: None", "Backdrop: Mica", "Backdrop: Mica Alt", "Backdrop: Acrylic"])
        colorNow := ((UI_Custom_Color != "") ? ("#" UI_Custom_Color) : "Default") " / " ((UI_Accent_Mode = "custom" && UI_Accent_Color != "") ? ("#" UI_Accent_Color) : "Windows")
        StyleControlTheme(ddlBackdrop, UI_Dark_Mode)
        if !BackdropSupported() {
            ddlBackdrop.Enabled := false
        }
        StyleControlTheme(btnCustomColor, UI_Dark_Mode)
        StyleControlTheme(btnEyedropper, UI_Dark_Mode)
        StyleControlTheme(btnAccent, UI_Dark_Mode)
        StyleControlTheme(btnResetColor, UI_Dark_Mode)
        if ThemeBackdropActive {
        chkDarkMode.Enabled    := false
        btnCustomColor.Enabled := false
        btnEyedropper.Enabled  := false
        }
        ddlBackdrop.OnEvent("Change", (*) => OnBackdropDropdownChange(ddlBackdrop))
        btnCustomColor.OnEvent("Click", (*) => PickCustomUiColor())
        btnEyedropper.OnEvent("Click", (*) => StartColorEyedropper())
        btnAccent.OnEvent("Click", (*) => ShowAccentMenu(btnAccent))
        btnResetColor.OnEvent("Click", (*) => ApplyCustomUiColor(""))
        RegisterTip(btnCustomColor, "Opens the Windows color picker. Your color becomes the background; inputs, dropdowns and text adapt to stay readable. Not used while a backdrop is on. Now: " colorNow)
        RegisterTip(btnEyedropper, "Sample any pixel color on your screen as the background. Left-click to pick, Right-click or Esc to cancel.")
        RegisterTip(btnAccent, "Choose the accent color (sliders, checkboxes, selected tab): follow Windows, or pick your own.")
        RegisterTip(btnResetColor, "Goes back to the plain Dark or Light theme.")
                        RegisterTip(ddlBackdrop, BackdropSupported()
            ? "EXPERIMENTAL. Window material behind the menu / Settings UI. On some systems text may not display. If that happens, hold Shift while launching the app or use the tray item 'Reset Window Style'. While a backdrop is on, the window stays in Dark mode and the custom background color is off (the accent color still works)."
            : "Needs Windows 11 version 22H2 (build 22621) or newer.")

        AddSectionBox(g, lay.bx, 112, lay.bw, 56, "Startup", UI_Dark_Mode)
        stW1 := Round(lay.iw * 0.27)
        stW2 := Round(lay.iw * 0.23)
        stW3 := Round(lay.iw * 0.27)
        stW4 := lay.iw - stW1 - stW2 - stW3
        chkStartWin := g.AddCheckbox("x" lay.ix " y136 w" stW1 " Checked" (Start_With_Windows || IsStartupRegistryEnabled()), "Start with Windows")
        StyleControlTheme(chkStartWin, UI_Dark_Mode)
        RegisterTip(chkStartWin, "Automatically runs OLED Engine when you sign in to Windows.")
        chkStartWin.OnEvent("Click", MarkSettingsDirty)

        chkStartMin := g.AddCheckbox("x" (lay.ix + stW1) " y136 w" stW2 " Checked" Start_Minimized, "Start minimized")
        StyleControlTheme(chkStartMin, UI_Dark_Mode)
        RegisterTip(chkStartMin, "Starts silently in the system tray without opening the Settings window on launch.")
        chkStartMin.OnEvent("Click", MarkSettingsDirty)

        chkRunAdmin := g.AddCheckbox("x" (lay.ix + stW1 + stW2) " y136 w" stW3 " Checked" Run_As_Admin, "Run as administrator")
        StyleControlTheme(chkRunAdmin, UI_Dark_Mode)
        RegisterTip(chkRunAdmin, "Starts OLED Engine with administrator rights (Windows asks for permission at each start). Needed only if it must control windows of apps that run as administrator.")
        chkRunAdmin.OnEvent("Click", OnRunAdminToggle)

        chkHideTray := g.AddCheckbox("x" (lay.ix + stW1 + stW2 + stW3) " y136 w" stW4 " Checked" Hide_Tray_Icon, "Hide tray icon")
        StyleControlTheme(chkHideTray, UI_Dark_Mode)
        RegisterTip(chkHideTray, "Hides the OLED Engine tray icon. Open Settings with the Open Settings hotkey (Hotkeys tab, default Left Ctrl+Left Alt+S). The icon is only hidden while that hotkey is registered.")
        chkHideTray.OnEvent("Click", MarkSettingsDirty)

        AddSectionBox(g, lay.bx, 174, lay.bw, 144, "Tray Menu Items", UI_Dark_Mode)
        lvColors := (UI_Dark_Mode ? "cFFFFFF" : "c000000") " Background" Format("{:06X}", ThemeSurfaceRgb)
        trayBtnX := lay.ir - 110
        lvTray := g.AddListView("x42 y196 w" (trayBtnX - 10 - 42) " h112 -Multi -HScroll NoSortHdr Grid " lvColors, ["State", "Tray Item"])
        StyleControlTheme(lvTray, UI_Dark_Mode)

        btnTrayUp     := g.AddButton("x" trayBtnX " y196 w110 h25", "Move Up")
        btnTrayDown   := g.AddButton("x" trayBtnX " y224 w110 h25", "Move Down")
        btnTrayToggle := g.AddButton("x" trayBtnX " y252 w110 h25", "Keep / Hide")
        btnTrayReset  := g.AddButton("x" trayBtnX " y282 w110 h25", "Reset Order")
        StyleControlTheme(btnTrayUp, UI_Dark_Mode)
        StyleControlTheme(btnTrayDown, UI_Dark_Mode)
        StyleControlTheme(btnTrayToggle, UI_Dark_Mode)
        StyleControlTheme(btnTrayReset, UI_Dark_Mode)

        draftTrayItems := CloneTrayItems(TrayMenuItems)
        refreshTrayListView := (selectRow := 0) => (
            lvTray.Delete(),
            PopulateTrayListView(lvTray, draftTrayItems),
            StyleControlTheme(lvTray, UI_Dark_Mode),
            (selectRow >= 1) ? lvTray.Modify(Min(draftTrayItems.Length, selectRow), "Select Focus") : 0    ; no row is selected until the user clicks one
        )
        refreshTrayListView(0)

        trayListViewCtrl := lvTray
        trayDraftRef     := draftTrayItems
        trayRefreshFn    := refreshTrayListView

        lvTray.OnNotify(-108, OnLvBeginDrag)
        lvTray.OnNotify(-12, OnLvCustomDraw)

        btnTrayUp.OnEvent("Click", (*) => (
            row := lvTray.GetNext(0, "Focused"),
            (row < 1) ? row := lvTray.GetNext(0) : 0,
            (row >= 2 && row <= draftTrayItems.Length) ? (
                moved := draftTrayItems.RemoveAt(row),
                draftTrayItems.InsertAt(row - 1, moved),
                refreshTrayListView(row - 1),
                MarkSettingsDirty()
            ) : 0
        ))
        btnTrayDown.OnEvent("Click", (*) => (
            row := lvTray.GetNext(0, "Focused"),
            (row < 1) ? row := lvTray.GetNext(0) : 0,
            (row >= 1 && row < draftTrayItems.Length) ? (
                moved := draftTrayItems.RemoveAt(row),
                draftTrayItems.InsertAt(row + 1, moved),
                refreshTrayListView(row + 1),
                MarkSettingsDirty()
            ) : 0
        ))
        btnTrayToggle.OnEvent("Click", (*) => (
            row := lvTray.GetNext(0, "Focused"),
            (row < 1) ? row := lvTray.GetNext(0) : 0,
            (row >= 1 && row <= draftTrayItems.Length) ? (
                draftTrayItems[row].enabled := !draftTrayItems[row].enabled,
                refreshTrayListView(row),
                MarkSettingsDirty()
            ) : 0
        ))
        btnTrayReset.OnEvent("Click", (*) => (
            draftTrayItems := GetDefaultTrayItems(),
            trayDraftRef := draftTrayItems,
            refreshTrayListView(0),
            MarkSettingsDirty()
        ))

       boxCompGames := AddSectionBox(g, lay.bx, 324, lay.bw, 86, "Competitive Games (.exe)", UI_Dark_Mode)
        tipCompGames := "Executable names treated as Competitive Games for longer idle delays, automatic SDR switching, and automatically disabling debug logging at startup (if you re-enable debug logging manually, it stays on for that session)."
        RegisterGroupTitleTip(boxCompGames, 180, tipCompGames)
        edtCompGames := g.AddEdit("x42 y346 w" lay.iw " h54 Multi", Comp_Games_List)
        StyleControlTheme(edtCompGames, UI_Dark_Mode)
        RegisterTip(edtCompGames, "Comma-separated .exe names treated as Competitive Games for longer idle timers, automatic SDR switching, and automatically disabling debug logging at startup.")
        edtCompGames.OnEvent("Change", MarkSettingsDirty)

        AddSectionBox(g, lay.bx, 540, lay.bw, 92, "Never Dim Apps (.exe)", UI_Dark_Mode)
        edtExcludedProcs := g.AddEdit("x42 y562 w" (lay.iw - 98) " h34 Multi", Excluded_Processes_List)
        StyleControlTheme(edtExcludedProcs, UI_Dark_Mode)
        RegisterTip(edtExcludedProcs, "Comma-separated .exe names (e.g. obs64.exe, Zoom.exe). Add :F :M :W :B :N after a name to limit when it counts (F=Fullscreen, M=Maximized, W=Windowed, B=Background, N=Minimized/tray), e.g. game.exe:F. Use :- to switch a rule off. Use the Choose button for a visual picker.")
        edtExcludedProcs.OnEvent("Change", MarkSettingsDirty)
        btnNeverDimPick := g.AddButton("x" (lay.ir - 90) " y562 w90 h30", "Choose...")
        StyleControlTheme(btnNeverDimPick, UI_Dark_Mode)
        RegisterTip(btnNeverDimPick, "Pick running apps and choose when each one keeps the screen from dimming.")
        btnNeverDimPick.OnEvent("Click", (*) => NeverDim.Open(edtExcludedProcs))
        btnNeverDimReset := g.AddButton("x" (lay.ir - 90) " y596 w90 h30", "Reset")
        StyleControlTheme(btnNeverDimReset, UI_Dark_Mode)
        RegisterTip(btnNeverDimReset, "Clears the whole Never Dim Apps list. Nothing is saved until you press Apply / Save.")
        btnNeverDimReset.OnEvent("Click", (*) => (edtExcludedProcs.Value := "", MarkSettingsDirty()))
        chkShareNever := g.AddCheckbox("x42 y600 w" (lay.iw - 98) " h24 Checked" Never_Dim_On_Share, "Never dim during screen share / live stream")
        StyleControlTheme(chkShareNever, UI_Dark_Mode)
        RegisterTip(chkShareNever, "When a call app (Discord, Root, Teams, Zoom, ...) goes fullscreen, or any app is sharing your screen or live streaming, the screens stay awake so the share never goes black. Live Status shows which app. Takes effect with Apply.")
        chkShareNever.OnEvent("Click", MarkSettingsDirty)

        boxMediaBrowsers := AddSectionBox(g, lay.bx, 416, lay.bw, 118, "Video Players && Browsers (.exe)", UI_Dark_Mode)
        tipMediaBrowsers := "Tells OLED Engine which apps count as 'watching a video', so the screen isn't dimmed while you watch.`n`n"
            . "Players: when one of these is the active window, OLED Engine checks whether it is playing. Playing = no dimming; paused = your 'Paused' idle delay is used.`n"
            . "Browsers: for streaming in a tab (YouTube, Netflix...). Playing media counts as a movie; paused while fullscreen or maximized uses the 'Paused' delay.`n`n"
            . "Add the .exe name of any player or browser that is missing. Leave a box blank to use the built-in list."
        RegisterGroupTitleTip(boxMediaBrowsers, 250, tipMediaBrowsers)
        tMediaLbl := g.AddText("x42 y442 w70 +0x100", "Players")
        edtMediaPlayers := g.AddEdit("x116 y438 w" (lay.iw - 74) " h56 Multi", GetMediaPlayersListText())
        tBrowserLbl := g.AddText("x42 y504 w70 +0x100", "Browsers")
        edtBrowsers := g.AddEdit("x116 y500 w" (lay.iw - 74) " h30 Multi", GetBrowsersListText())
        for c in [tMediaLbl, edtMediaPlayers, tBrowserLbl, edtBrowsers] {
            StyleControlTheme(c, UI_Dark_Mode)
        }
        RegisterTip(edtMediaPlayers, "Comma-separated .exe names recognized as video players (used for the paused-movie timer). Leave blank to use the built-in list.")
        RegisterTip(edtBrowsers, "Comma-separated .exe names recognized as browsers (used for fullscreen video detection). Leave blank to use the built-in list.")
        edtMediaPlayers.OnEvent("Change", MarkSettingsDirty)
        edtBrowsers.OnEvent("Change", MarkSettingsDirty)

        tBackupLbl := g.AddText("x42 y643 w100 +0x100 Hidden", "Settings Backup")
        bkW := (lay.iw - 4 * 6) // 5      ; five equal buttons that fill the whole row
        btnOpenCfg    := g.AddButton("x42 y638 w" bkW " h26", "Open Config Folder")
        btnBackupNow  := g.AddButton("x+6 yp w" bkW " h26", "Back Up Now")
        btnRestoreBak := g.AddButton("x+6 yp w" bkW " h26", "Restore Backup")
        btnExport     := g.AddButton("x+6 yp w" bkW " h26", "Export Settings")
        btnImport     := g.AddButton("x+6 yp w" bkW " h26", "Import Settings")
        StyleControlTheme(tBackupLbl, UI_Dark_Mode, true)
        StyleControlTheme(btnOpenCfg, UI_Dark_Mode)
        StyleControlTheme(btnBackupNow, UI_Dark_Mode)
        StyleControlTheme(btnRestoreBak, UI_Dark_Mode)
        RegisterTip(btnOpenCfg, "Opens the folder that holds your settings files.")
        RegisterTip(btnBackupNow, "Saves a dated copy of your last saved settings (and this script) into the 'backups' folder next to the script. Click Apply first to include pending changes.")
        RegisterTip(btnRestoreBak, "Pick a backup folder to restore. A safety copy of your current settings is made first, then OLED Engine reloads.")
        btnOpenCfg.OnEvent("Click", (*) => OpenSettingsFolder())
        btnBackupNow.OnEvent("Click", (*) => BackupSettingsNow())
        btnRestoreBak.OnEvent("Click", (*) => RestoreSettingsBackup())
        StyleControlTheme(btnExport, UI_Dark_Mode)
        StyleControlTheme(btnImport, UI_Dark_Mode)
        RegisterTip(btnExport, "Saves your applied settings, presets, zones and automation lists into one file you can copy to another PC. Stats are not included.")
        RegisterTip(btnImport, "Loads an exported settings file. A safety backup is made first, then OLED Engine reloads.")
        btnExport.OnEvent("Click", (*) => ExportSettings())
        btnImport.OnEvent("Click", (*) => SetTimer(ImportSettings, -50))

        ; --------------------------------------------------------------------------
        ; TAB: STATS (WITH DEBUG TELEMETRY, LOG PATH & OPEN LOG BUTTON)
        ; --------------------------------------------------------------------------
        ; GUI -> logic: Stats tab. OledCare.ahk (stats / resets), Logging.ahk (debug log)
        tabs.UseTab(statsTabIdx)
        boxStPri := AddSectionBox(g, lay.bx, 46, lay.bw, 150, "Monitor 1 Stats", UI_Dark_Mode)
        RegisterGroupTitleTip(boxStPri, 150, priInfo)
        txtStPri1 := g.AddText("x42 y68 w" lay.iw " +0x100", "Dimmed / Blackout: " FormatDuration(primaryDimmedMs) "  |  Active: " FormatDuration(primaryUndimmedMs))
        txtStPri2 := g.AddText("x42 y92 w" lay.iw " +0x100", "Dim / Blackout Triggers: " primaryDimBlackoutTriggers "  |  Wakes: " primaryWakeCount)
        txtStPri3 := g.AddText("x42 y116 w" lay.iw " +0x100", "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh))
        txtStPri4 := g.AddText("x42 y140 w" lay.iw " +0x100", "Session uptime: " FormatDuration(A_TickCount - scriptStartTick))
        btnResetStPri := g.AddButton("x" (lay.ir - 126) " y160 w126 h26", "Reset Monitor 1")
        StyleControlTheme(txtStPri1, UI_Dark_Mode)
        StyleControlTheme(txtStPri2, UI_Dark_Mode)
        StyleControlTheme(txtStPri3, UI_Dark_Mode, true)
        StyleControlTheme(txtStPri4, UI_Dark_Mode, true)
        StyleControlTheme(btnResetStPri, UI_Dark_Mode)
        RegisterTip(btnResetStPri, "Resets Monitor 1 dimmed/active time, triggers, wakes, and active time since pixel refresh.")

        ; One compact row per extra monitor (up to 4 rows for 5 monitors); the box grows with the monitor count and everything below moves down.
        extraStatTitle := (monCount <= 1) ? "Additional Monitors Stats" : ((monCount = 2) ? "Monitor 2 Stats" : "Monitors 2–" monCount " Stats")
        extraResetLabel := (monCount <= 2) ? "Reset Monitor 2" : "Reset Monitors 2–" monCount
        extraTipForStats := (extraSummary != "") ? extraSummary : "No additional monitors connected"
        statIdxList := extraIndices
        statMonCount := monCount
        if (STATS_TEST_FAKE_MONITORS > 1) {    ; layout test: pretend there are that many monitors (Stats tab only)
            statIdxList := []
            Loop STATS_TEST_FAKE_MONITORS - 1 {
                statIdxList.Push(A_Index + 1)
            }
            statMonCount := STATS_TEST_FAKE_MONITORS
            extraStatTitle := (statMonCount = 2) ? "Monitor 2 Stats" : "Monitors 2–" statMonCount " Stats"
            extraResetLabel := (statMonCount = 2) ? "Reset Monitor 2" : "Reset Monitors 2–" statMonCount
        }
        statRows := Max(1, statIdxList.Length)
        statPitch := 26    ; row spacing of the per-monitor lines (Monitor 1 box uses 24)
        statBtnY := 224 + statPitch * statRows + 8
        statBoxH := (statBtnY + 26 + 10) - 202
        statDy := statBoxH - 118
        boxStSec := AddSectionBox(g, lay.bx, 202, lay.bw, statBoxH, extraStatTitle, UI_Dark_Mode)
        statSecRows := []
        statTips := []
        if (statIdxList.Length = 0) {
            c := g.AddText("x42 y224 w" lay.iw " +0x100", "No additional monitors connected")
            StyleControlTheme(c, UI_Dark_Mode)
            statSecRows.Push({idx: 0, ctrl: c})
        } else {
            for mIdxStat in statIdxList {
                c := g.AddText("x42 y" (224 + statPitch * (A_Index - 1)) " w" lay.iw " +0x100", StatsExtraRowText(mIdxStat))
                StyleControlTheme(c, UI_Dark_Mode)
                statSecRows.Push({idx: mIdxStat, ctrl: c})
                ; hover tip per monitor: the same text the monitor's own tab shows (name, resolution, ...)
                rowTip := ""
                if extraTabMap.Has(mIdxStat) {
                    try rowTip := SettingsTabTipMap[extraTabMap[mIdxStat]]
                }
                if (rowTip = "") {
                    try rowTip := GetMonitorHoverInfo(mIdxStat)
                }
                if (rowTip = "") {
                    rowTip := "Monitor " mIdxStat
                }
                if !InStr(rowTip, "Monitor " mIdxStat) {
                    rowTip := "Monitor " mIdxStat ": " rowTip
                }
                RegisterTip(c, rowTip)
                statTips.Push(rowTip)
            }
        }
        if (statTips.Length > 0) {    ; the box title lists every monitor, one per line
            RegisterGroupTitleTip(boxStSec, 195, JoinArray(statTips, "`n"))
        } else {
            RegisterGroupTitleTip(boxStSec, 195, extraTipForStats)
        }
        ; With more than one extra monitor the reset has a drop-down: all extra monitors (2+) or just one of them.
        ddlResetSec := ""
        if (statIdxList.Length > 1) {
            resetChoices := ["All extra monitors (" statIdxList[1] "–" statIdxList[statIdxList.Length] ")"]
            for mIdxChoice in statIdxList {
                resetChoices.Push("Monitor " mIdxChoice " only")
            }
            ddlResetSec := g.AddDropDownList("x" (lay.ir - 126 - 8 - 190) " y" (statBtnY + 1) " w190 r" resetChoices.Length " Choose1", resetChoices)
            StyleControlTheme(ddlResetSec, UI_Dark_Mode)
            RegisterTip(ddlResetSec, "Choose which monitor to reset: every extra monitor, or just one of them. Monitor 1 is never affected (it has its own Reset button above).")
            extraResetLabel := "Reset"
        }
        btnResetStSec := g.AddButton("x" (lay.ir - 126) " y" statBtnY " w126 h26", extraResetLabel)
        StyleControlTheme(btnResetStSec, UI_Dark_Mode)
        if IsObject(ddlResetSec) {
            RegisterTip(btnResetStSec, "Resets the monitor chosen in the drop-down: dimmed/active time, triggers, and wakes.")
        } else {
            RegisterTip(btnResetStSec, (monCount <= 2) ? "Resets Monitor 2 dimmed/active time, triggers, and wakes." : "Resets Monitors 2–" monCount " dimmed/active time, triggers, and wakes.")
        }

        ; ---- Weekly report + CSV export (scripts\UsageStats.ahk). Built only when a button is clicked: no background work. ----
        wkY := 326 + statDy
        boxWk := AddSectionBox(g, lay.bx, wkY, lay.bw, 76, "Weekly Report && Export", UI_Dark_Mode)
        txtWkHint := g.AddText("x42 y" (wkY + 22) " w" lay.iw " +0x100", "Per-day dim / active time, wakes and pixel refreshes. Built only when you click.")
        btnWkOpen := g.AddButton("x42 y" (wkY + 42) " w160 h26", "Open Weekly Report")
        wkExpLabels := UsageStats.ExportLabels(false)
        btnWkCsv  := g.AddButton("x+8 yp w110 h26", "Export CSV")
        ddlWkCsv  := g.AddDropDownList("x+8 yp+1 w190 r" wkExpLabels.Length " Choose" wkExpLabels.Length, wkExpLabels)
        StyleControlTheme(txtWkHint, UI_Dark_Mode, true)
        StyleControlTheme(btnWkOpen, UI_Dark_Mode)
        StyleControlTheme(ddlWkCsv, UI_Dark_Mode)
        StyleControlTheme(btnWkCsv, UI_Dark_Mode)
        RegisterTip(ddlWkCsv, "Which days to put in the CSV: today, the last 7 / 14 / 30 / 90 days, this or last month, this year, or everything recorded.")
        RegisterTip(btnWkOpen, "Opens a report for this week, last week, the last 7 / 30 days or everything recorded, with a per-day table, week-over-week comparison and pixel refresh info. Nothing is calculated until you click.")
        RegisterTip(btnWkCsv, "Saves the range chosen in the drop-down as a CSV file (one row per day and monitor) that opens in Excel or Google Sheets. The Reset buttons above do not delete this history.")
        btnWkOpen.OnEvent("Click", (*) => UsageStats.ShowReport())
        btnWkCsv.OnEvent("Click", (*) => UsageStats.ExportByIndex(ddlWkCsv.Value, false))
        statDy += 84    ; everything below moves down by the height of this box

       boxDbg := AddSectionBox(g, lay.bx, 326 + statDy, lay.bw, 120, "Debug Telemetry Log", UI_Dark_Mode)
        chkDebugLog := g.AddCheckbox("x42 y" (348 + statDy) " w276 Checked" Debug_Log_Enabled, "Write debug telemetry log")
        DebugLogChkCtrl := chkDebugLog
        StyleControlTheme(chkDebugLog, UI_Dark_Mode)
        RegisterTip(chkDebugLog, "Appends state, display mode, session lock, and dim/wake events to the configured log file.")
        chkDebugLog.OnEvent("Click", MarkSettingsDirty)

        btnOpenDbgLog := g.AddButton("x" (lay.ir - 114) " y" (345 + statDy) " w114 h26", "Open Log")
        StyleControlTheme(btnOpenDbgLog, UI_Dark_Mode)
        RegisterTip(btnOpenDbgLog, "Opens the debug log file in your default text editor.")
        btnOpenDbgLog.OnEvent("Click", (*) => OpenDebugLogFile(edtDbgLogPath.Value))

        lblDbgPath := g.AddText("x42 y" (386 + statDy) " w72 h20 +0x100", "Save To")
        edtDbgLogPath := g.AddEdit("x116 y" (382 + statDy) " w" (lay.ir - 72 - 6 - 116) " h26 -Multi", GetEffectiveDebugLogPath())
        btnBrowseDbgLog := g.AddButton("x" (lay.ir - 72) " y" (382 + statDy) " w72 h26", "Browse...")
        StyleControlTheme(lblDbgPath, UI_Dark_Mode)
        StyleControlTheme(edtDbgLogPath, UI_Dark_Mode)
        StyleControlTheme(btnBrowseDbgLog, UI_Dark_Mode)
        RegisterTip(edtDbgLogPath, "Path where debug telemetry entries are written (leave blank or use default to write next to the script).")
        RegisterTip(btnBrowseDbgLog, "Choose where to save the debug telemetry log file.")
        edtDbgLogPath.OnEvent("Change", MarkSettingsDirty)
        btnBrowseDbgLog.OnEvent("Click", (*) => BrowseDebugLogPath(edtDbgLogPath))

        txtDbgHint := g.AddText("x42 y" (414 + statDy) " w" lay.iw " h20 +0x100", "Default: logs\debug.log")
        StyleControlTheme(txtDbgHint, UI_Dark_Mode, true)

        btnStResetAll := g.AddButton("x28 y" (454 + statDy) " w126 h28", "Reset All Stats")
        StyleControlTheme(btnStResetAll, UI_Dark_Mode)
        RegisterTip(btnStResetAll, "Resets all saved statistics and pixel refresh timer for all monitors.")

        refreshStatsTabLabels := (*) => StatsTabFillLabels()

        RegisterStatsTabLive(statsTabIdx, txtStPri1, txtStPri2, txtStPri3, txtStPri4, statSecRows)
        btnResetStPri.OnEvent("Click", (*) => (
            ResetMonitor1Stats(),
            refreshStatsTabLabels()
        ))
        btnResetStSec.OnEvent("Click", (*) => (
            StatsResetExtraChoice(ddlResetSec, statIdxList),
            refreshStatsTabLabels()
        ))
        btnStResetAll.OnEvent("Click", (*) => (
            ResetAllCareAndStats(),
            refreshStatsTabLabels()
        ))

        ; --------------------------------------------------------------------------
        ; TAB: HOTKEYS
        ; --------------------------------------------------------------------------
        ; GUI -> logic: Hotkeys tab. Hotkeys.ahk
        tabs.UseTab(hotkeysTabIdx)
        hkControlsMap := Map()
        hkY := 46
        hkW := Min(300, lay.ir - 66 - 8 - 192)     ; hotkey box; the Clear button sits right after it

        Loop monCount {
            mIdx := A_Index
            roleLabel := (mIdx = priIdx) ? "Monitor " mIdx " (Primary)" : "Monitor " mIdx
            monDimPct := (mIdx = priIdx) ? Primary_Dim_Percent : GetEffectiveExtraMonDimPercent(mIdx)
            modeDesc  := (monDimPct = 100) ? "Blackout (100%)" : ("Dim (" monDimPct "%)")

            boxHk := AddSectionBox(g, lay.bx, hkY, lay.bw, 62, roleLabel " — " modeDesc, UI_Dark_Mode)
            RegisterGroupTitleTip(boxHk, 260, GetMonitorHoverInfo(mIdx))

            lblHk := g.AddText("x42 y" (hkY + 28) " w144 +0x100", "Toggle Dim / Blackout")
            hkCtrl := g.AddHotkey("x192 y" (hkY + 25) " w" hkW, GetMonitorHotkeyVar(mIdx))
            btnClr := g.AddButton("x" (192 + hkW + 8) " y" (hkY + 24) " w66 h24", "Clear")

            StyleControlTheme(lblHk, UI_Dark_Mode)
            StyleControlTheme(hkCtrl, UI_Dark_Mode)
            StyleControlTheme(btnClr, UI_Dark_Mode)

            hkTip := "Press a key or shortcut to toggle Dim / Blackout on Monitor " mIdx " using its configured Dim Level slider. The same key can be used on several monitors to toggle them together."
            RegisterTip(lblHk, hkTip)
            RegisterTip(hkCtrl, hkTip)

            hkCtrl.OnEvent("Change", MarkSettingsDirty)
            btnClr.OnEvent("Click", MakeClearHotkeyCallback(hkCtrl))

            hkControlsMap[mIdx] := hkCtrl
            hkY += 70
        }

        ; --- Utility hotkeys: empty = predefined default ---
        UtilityHkCtrls.Clear()
        boxUtil := AddSectionBox(g, lay.bx, hkY, lay.bw, 28 + 6 * 34 + 40, "Utility Hotkeys", UI_Dark_Mode)
        utilY := hkY + 28
        for utilItem in [["OpenSettings", "Open Settings", "Left Ctrl+Left Alt+S"]
                       , ["CursorRestore", "Restore Cursor", "Left Ctrl+Left Alt+C"]
                       , ["Diagnostics", "Diagnostic Report", "Left Ctrl+Left Alt+H"]
                       , ["DevReload", "Reload Script", "Left Ctrl+Left Alt+R"]
                       , ["Peek", "Peek (hold)", ""]
                       , ["ToggleAll", "Toggle All Monitors", ""]] {
            lblU := g.AddText("x42 y" (utilY + 3) " w144 +0x100", utilItem[2])
            hkU := g.AddHotkey("x192 y" utilY " w" hkW, GetUtilityHotkeyVar(utilItem[1]))
            btnU := g.AddButton("x" (192 + hkW + 8) " y" (utilY - 1) " w66 h24", "Clear")
            StyleControlTheme(lblU, UI_Dark_Mode)
            StyleControlTheme(hkU, UI_Dark_Mode)
            StyleControlTheme(btnU, UI_Dark_Mode)
            tipU := (utilItem[1] = "Peek")
                ? "Hold this key to undim every screen. When you let go, the screens dim again at once (no waiting for the idle timer). Leave empty to turn Peek off."
                : (utilItem[1] = "ToggleAll")
                ? "One key that toggles Dim / Blackout on every monitor at once, each with its own Dim Level. If any monitor is dimmed, it wakes them. Leave empty to turn it off."
                : "Custom shortcut for " utilItem[2] ". Leave empty to use the default (" utilItem[3] ")."
            RegisterTip(lblU, tipU)
            RegisterTip(hkU, tipU)
            hkU.OnEvent("Change", MarkSettingsDirty)
            btnU.OnEvent("Click", MakeClearHotkeyCallback(hkU))
            AddUtilityHkCtrl(utilItem[1], hkU)
            utilY += 34
        }
        txtUtilHint := g.AddText("x42 y" (utilY + 2) " w" lay.iw " +0x100", "Empty = default (Left Ctrl + Left Alt + S / C / H / R). Peek and Toggle All Monitors have no default: empty = off. Right Alt / AltGr is never used.")
        StyleControlTheme(txtUtilHint, UI_Dark_Mode, true)
        hkY += 28 + 6 * 34 + 40 + 8

        btnResetHk := g.AddButton("x28 y" (hkY + 6) " w116 h26", "Reset Defaults")
        StyleControlTheme(btnResetHk, UI_Dark_Mode)
        btnResetHk.OnEvent("Click", (*) => (
              ResetHotkeyControlsToDefault(hkControlsMap),
            ResetUtilityHotkeyControls(),
            MarkSettingsDirty()
        ))

        ; GUI -> logic: Presets tab. Presets.ahk (the tab itself is BuildPresetsTab, further down in this file)
        tabs.UseTab(presetsTabIdx)
        BuildPresetsTab(g, UI_Dark_Mode, presetsTabIdx)

      ; GUI -> logic: Browser tab. BrowserDimmer.ahk and scripts\Zone Dimming.ahk (BuildBrowserTab, further down in this file)
      tabs.UseTab(browserTabIdx)
        BuildBrowserTab(g, UI_Dark_Mode, browserTabIdx, tabs)

        ; GUI -> logic: Zones tab. scripts\PanelZones.ahk (PanelZones.BuildTab)
        tabs.UseTab(zonesTabIdx)
        PanelZones.BuildTab(g, UI_Dark_Mode)

        preAutoHwnds := Map()
        for preAutoCtl in g {
            preAutoHwnds[preAutoCtl.Hwnd] := 1
        }
        ; GUI -> logic: Automation tab. scripts\App Automation.ahk
        InitGameAutomation(g, tabs, "Automation")
        ReflowForeignTabControls(g, preAutoHwnds)

        ; --------------------------------------------------------------------------
        ; TAB: HELP / ABOUT
        ; --------------------------------------------------------------------------
        ; Give every tab except Help / About a little more room under the tab strip.
        for padCtl in g {
            if (padCtl.Hwnd = tabs.Hwnd) {
                continue
            }
            try {
                padCtl.GetPos(, &padY)
                padCtl.Move(, padY + 10)
            }
        }

        ; GUI -> logic: Help / About tab. Logging.ahk (error log button)
        tabs.UseTab(aboutTabIdx)

        ; Every height on this tab is measured from the real text (AddText without an h), so a line can
        ; never be cut off, whatever the DPI or font size. Sections stack from aboutY downward.
        aboutY := 54
        boxAbout := AddSectionBox(g, lay.bx, aboutY, lay.bw, 110, "About", UI_Dark_Mode)
        txtAboutTitle := g.AddText("x" lay.ix " y" (aboutY + 24) " w" (lay.iw - 340) " h26 +0x100", "Version " APP_VERSION)
        txtAboutTitle.SetFont("s10.5 bold " (UI_Dark_Mode ? "cFFFFFF" : "c000000"), "Segoe UI")
        btnCheckUpd := g.AddButton("x" (lay.ix + lay.iw - 160) " y" (aboutY + 22) " w160 h28", "Check for Updates")
        StyleControlTheme(btnCheckUpd, UI_Dark_Mode)
        RegisterTip(btnCheckUpd, "Looks for a newer OLED Engine on GitHub. Your settings are kept.")
        btnCheckUpd.OnEvent("Click", (*) => CheckForUpdates(false))
        chkAutoUpd := g.AddCheckbox("x" (lay.ix + lay.iw - 160 - 156) " y" (aboutY + 26) " w150 Checked" (IniRead(IniPath, "Updates", "AutoCheck", "0") = "1"), "Check at startup")
        StyleControlTheme(chkAutoUpd, UI_Dark_Mode)
        RegisterTip(chkAutoUpd, "Quietly checks GitHub for a newer version about 30 seconds after OLED Engine starts, and shows a tray notice if one exists. Saved instantly.")
        chkAutoUpd.OnEvent("Click", (ctl, *) => IniWrite(ctl.Value ? 1 : 0, IniPath, "Updates", "AutoCheck"))
        txtUpdStatus := g.AddText("x" (lay.ix + lay.iw - 330) " y" (aboutY + 54) " w330 h20 +Right", "")
        StyleControlTheme(txtUpdStatus, UI_Dark_Mode, true)
        SetUpdateStatusCtrl(txtUpdStatus)

        txtAboutAuthor := g.AddText("x" lay.ix " y" (aboutY + 50) " w" (lay.iw - 340) " h24 +0x100", "solyomblaze fork  ·  orig. dxrksin")
        StyleControlTheme(txtAboutAuthor, UI_Dark_Mode)
        txtAboutAuthor.SetFont("s9.5 bold " (UI_Dark_Mode ? "c6EE7B7" : "c1D4ED8"), "Segoe UI")
        if (DONATE_URL != "") {
            txtAboutAuthor.Move(, , 128)
            btnDonate := g.AddButton("x" (lay.ix + 134) " y" (aboutY + 48) " w150 h26", "☕  Support on Ko-fi")
            StyleControlTheme(btnDonate, UI_Dark_Mode)
            RegisterTip(btnDonate, "OLED Engine is free. If it saves your screens and you want to say thanks, you can buy me a coffee on Ko-fi. Totally optional, and it opens in your browser.")
            btnDonate.OnEvent("Click", (*) => Run(DONATE_URL))
        }

        txtAboutDesc := g.AddText("x" lay.ix " y" (aboutY + 78) " w" lay.iw " +0x100", "Multi-monitor OLED burn-in protection for Windows: per-category idle dimming and #000000 blackout, smart browser toolbar dimming, HDR/SDR profile switching, pixel refresh tracking, and game automation.")
        StyleControlTheme(txtAboutDesc, UI_Dark_Mode, true)
        txtAboutDesc.GetPos(, , , &aboutDescH)
        aboutBoxH := 78 + aboutDescH + 14
        boxAbout.Move(, , , aboutBoxH)
        aboutY += aboutBoxH + 8

        logEditH := 220
               logTitleText := "What's New (v" APP_VERSION ")  -  click to expand ↗"
        boxLog := AddSectionBox(g, lay.bx, aboutY, lay.bw, 24 + logEditH + 14, logTitleText, UI_Dark_Mode)
        txtLogTitle := boxLog.title
        changelogEntries := [
            ["Version", "2.4.0"],
            ["New", "Keep Taskbar Dimmed on Hover: Added a toggle in OLED Care to disable hover-to-undim and keep the taskbar dimmed continuously."],
            ["New", "Window State Rules for Custom Zones: Added window state filters (Windowed, Maximized, Fullscreen, or All) for custom zones, matching Never Dim rules so zones only appear in your chosen window modes."],
            ["Fixes", "Free-Spin / Rapid Scroll Hotkey Warning: Fixed an AutoHotkey warning (71 hotkeys received within 250 ms) triggered when scrolling rapidly with hyper-fast / free-spin scroll wheels."],
            ["Fixes", "Browser Recognition & Dimming: Fixed Yandex Browser and other newly added browsers failing to be recognized or dimmed properly."],
            ["Fixes", "Instant Custom Zone Registration: Fixed drawn or selected custom zones requiring an extra click on empty space before registering as an active zone."],
            ["Fixes", "Custom Zone Flickering on Window Interaction: Fixed custom zones briefly flickering or flashing when touching the title bar or interacting with a zoned window."],
            ["Fixes", "Taskbar Flash When Closing Start Menu: Fixed the darkened taskbar overlay briefly flashing solid black when opening or closing the Windows Start menu."],
            ["Fixes", "Taskbar Auto-Hide Support for Darken Style: Fixed the darkened taskbar overlay staying visible when the Windows taskbar is auto-hidden; it now fades in and out smoothly as the taskbar shows and hides."],
            ["Performance", "Reduced Media Detection Memory & Thread Usage: Reused a single Windows media session manager, kept at most one request in flight, and capped the audio cache so RAM (~50 MB) and thread usage stay flat over long sessions."],
            ["Improvements", "Hide Custom Zones While Dragging: Custom zones now smoothly fade out and hide while moving a window for an unobstructed view, then return once released."],
            ["Version", "2.3.1"],
            ["Fixes", "Missing Browsers in Browsers Tab: Fixed Yandex Browser and newly added browsers not appearing in the Browsers tab."],
            ["Fixes", "Browsers Tab Selection & Removal: Fixed an issue preventing browsers from being selected or removed properly in the Browsers tab."],
            ["Fixes", "Custom Zone Scaling Across Window Modes: Fixed custom zones not scaling properly when switching between windowed, maximized, and fullscreen modes."],
            ["Version", "2.3.0"],
            ["New", "Per-Monitor Browser Dimming & Custom Zones: Configure Browser Dimming and Custom Zones independently per display. Dragging a zoned window onto an unassigned monitor automatically hides its zones and restores them when moved back."],
            ["New", "Multi-Zone Selection & Per-Zone Controls: Draw or select multiple zones in a single session instead of configuring one app at a time. Each zone now supports its own exclusive Dim Level, Fade speed, Blackout toggle, edge feathering, and customizable re-dim delay after hover-clear."],
            ["New", "Browser Dimming Feathering & Expanded Browser Support: Added smooth edge feathering to Browser Dimming along with support for Yandex Browser, DuckDuckGo, and additional browsers."],
            ["New", "Mouse Scroll Activity & Wake: Scrolling the mouse wheel now resets the idle timer to prevent dimming while reading and wakes dimmed or blacked-out screens."],
            ["New", "Wake All Monitors on Input: Added an option for Move / Click / Scroll wake to wake all connected monitors simultaneously regardless of which display the cursor is on."],
            ["New", "All-Monitors Dim / Blackout Hotkey: Added a single global hotkey to toggle dim or blackout across all monitors at once."],
            ["New", "Hide Tray Icon Mode & Settings Hotkey: Added a Hide tray icon option under General that keeps all background protections running silently, paired with a dedicated hotkey to reopen the Settings window."],
            ["Fixes", "Zone Editing & Toggle Persistence: Fixed custom zone bounds, Invert states, and saved toggle options (such as Hover to Clear) failing to update or display properly until toggling the Zones feature off and back on."],
            ["Fixes", "Text Selection in Zoned Windows: Fixed mouse interaction and text selection being blocked inside zoned application windows, both inside and outside defined zone boundaries."],
            ["Fixes", "Maximized vs. Fullscreen Call & Stream Detection: Fixed communication and streaming apps (such as Microsoft Teams, Google Meet, Discord, and Root) being misidentified when maximized, properly distinguishing windowed, maximized, and fullscreen states so active calls and fullscreen live streams never dim."],
            ["Fixes", "Fullscreen App Dimming: Fixed fullscreen applications failing to auto-dim on schedule or respond to manual dim hotkeys."],
            ["Fixes", "Desktop Icon State on Startup: Fixed OLED Engine forcing desktop icons visible on launch when desktop icons are disabled in Windows."],
            ["Performance", "Zone Rendering & Input Hook Optimizations: Improved custom zone and hover transition smoothness and stability while reducing background tracking overhead."],
            ["Improvements", "Collapsible Zones Table with App Icons: Redesigned the Zones list to group zones under collapsible per-app rows with executable icons and a cleaner structured settings layout."],
            ["Version", "2.2.0"],
            ["New", "Live Tray Icon & Countdown Tooltip: The system tray icon now updates dynamically to reflect Active, Gentle Dim, Dimmed, Paused, and Never Dim states (alongside yellow and red pixel refresh reminders), with a live idle countdown in the hover tooltip."],
            ["New", "Tray Icon Visual Guide: Added a Tray Icon Guide inside Help & About -> Quick Help & Controls."],
            ["New", "Stats Graph View & CSV Export: Added an interactive graph view for visualizing usage trends and one-click CSV export for saving or analyzing stats externally."],
            ["New", "Peek Hotkey: Hold a dedicated hotkey to temporarily undim all screens for a quick glance, then release to return to dimmed immediately without waiting for the idle timer."],
            ["New", "Peek Hotkey: Hold a dedicated hotkey to temporarily undim all screens for a quick glance, then release to return to dimmed immediately without waiting for the idle timer."],
            ["New", "Meeting & Screen-Share Detection: Automatically treats active Microsoft Teams, Zoom, and OBS capture sessions as Never Dim so your display never darkens mid-call or mid-recording."],
            ["New", "Settings Export / Import & Per-Tab Reset: Back up your configuration, transfer it to another PC, or reset individual settings tabs without wiping your entire setup."],
            ["New", "Custom Zones — Invert & Per-Edge Offsets: Added an Invert option to dim the entire window except the configured zone (ideal for padded browser viewports like Zen Browser), plus individual pixel offset controls for each window edge."],
            ["New", "Redesigned Stats Tab: Overhauled the layout to show all 5 monitors at once with per-monitor filtering and multi-interval weekly reports."],
            ["New", "Taskbar Dimming — Darken Mode: Added a new Darken mode for taskbar dimming and renamed the standard dim option to Transparent mode."],
            ["New", "Revamped Live Status: Redesigned the Live Status view with a cleaner layout, clearer diagnostic breakdowns, executable icons next to active process names, and an active Gentle Dim indicator."],
            ["Fixes", "Video Detection Accuracy: Fixed fullscreen MPC-HC and MPC-BE pause detection, and eliminated false `"video playing / paused`" triggers in browsers caused by background apps, leftover states, closed tabs, or the YouTube home page."],
            ["Fixes", "Gentle Dim with Minimized Games: Fixed Gentle Dim skipping its gradual transition and fading immediately when a game is minimized on the desktop."],
            ["Fixes", "Multi-Monitor Manual Dimming: Fixed secondary monitors (Monitor 2+) failing to dim on schedule when Monitor 1 is manually dimmed or mid-Gentle Dim."],
            ["Fixes", "Fullscreen Click Wake Mode: Fixed Click wake mode failing to dismiss dim or blackout overlays during fullscreen games or after Alt+Tabbing."],
            ["Fixes", "In-Game Auto-Dim & Phantom Cursor: Fixed auto-dim wake behavior inside games (such as Rainbow Six Siege) and prevented the hidden cursor from clicking elements behind the screen."],
            ["Fixes", "Minimized Game Overlay & Desktop Icons: Fixed dim and blackout overlays getting stuck while scrolling on a secondary monitor with a game minimized, and fixed desktop icons failing to hide when launching a competitive game."],
            ["Fixes", "App Automation Reopen: Fixed configured applications not reopening properly after closing in App Automation."],
            ["Fixes", "HDR UI Visibility: Fixed invisible UI controls in HDR mode by automatically switching Mica/Acrylic glass backdrops to a solid dark background while HDR is active and restoring your chosen backdrop in SDR."],
            ["Performance", "General Code Optimizations."],
            ["Improvements", "Trigger Games Reset: Added a Reset button to quickly clear all entries in the Trigger Games table."],
            ["Improvements", "Quick Feature Requests: Added a Submit a Feature button inside Help & About."],

            ["Version", "2.1.4"],
            ["New", "Windows 11 24H2+ HDR API: Added support so Auto Color Management (WCG) is no longer misread or toggled as HDR."],
            ["New", "Secondary Monitor Cursor Hiding: Extended idle cursor hiding to dimmed secondary monitors (Monitors 2+) and updated the cursor guard to keep them hidden."],
            ["New", "Game Mode Relaunch Args: Preserved original command-line launch arguments when Game Mode reopens closed apps."],
            ["Fixes", "Idle Timer & Wake Resets: Fixed Monitor 1's idle countdown and wake logic repeatedly resetting on synthetic or background input by switching idle tracking to A_TimeIdlePhysical across IdleEngine.ahk and Wake.ahk."],
            ["Fixes", "Multi-Monitor Backdrop Dragging: Fixed the Settings window disappearing when dragged to another monitor while a backdrop is active by switching the theme in real time across monitors."],
            ["Fixes", "Idle Delays Over 1,000s: Fixed delays of 1,000+ seconds silently resetting to defaults on Apply/Save due to comma formatting."],
            ["Fixes", "Cursor Hide Toggle Timing: Fixed `"Hide cursor on idle`" toggling immediately when clicked instead of waiting for Apply/Save & Close."],
            ["Fixes", "Monitor 2 Primary Display: Fixed extra monitors failing to detect or wake when Monitor 2 is set as the Windows Primary display."],
            ["Fixes", "Browser Media Detection: Fixed false movie_playing detection when a windowed browser is covered on the same monitor or by a window dragged from an adjacent display, and tightened browser name matching."],
            ["Fixes", "Live Status & Labels: Fixed Live Status countdown text overlapping or getting covered by the red seconds counter, and updated status labels to read applied Auto-Dim settings instead of unsubmitted drafts."],
            ["Fixes", "Test Dim & Live HDR: Fixed `"Test Dim (3s)`" overlapping timers on rapid clicks and respected the live HDR toggle on Monitor 1 before Apply."],
            ["Fixes", "Browser Fade Speed: Fixed closing the Browser tab resetting saved browser fade speed back to 350 ms."],
            ["Fixes", "Pinned Presets: Fixed deleting a pinned preset leaving a broken pin reference behind."],
            ["Fixes", "Hotkey Formatting: Fixed hotkey normalization doubling < or > modifiers into invalid syntax and fixed modifier-only hotkey labels (showing Ctrl + Alt instead of Ctrl + !)."],
            ["Fixes", "UI, Tray & Startup Cleanups: Fixed disabled checkbox text swapping red and blue color channels, removed a duplicate `"Check for Updates`" tray entry, and removed a stray GUI call during startup INI loading."],
            ["Fixes", "Code & Anti-Cheat Cleanups: Fixed a syntax brace error in competitive-game polling, removed a duplicate else if block in CheckIdleActivity(), removed a misplaced code snippet in media playback detection, and stripped dead explorer.exe memory-injection calls to avoid false AV/anti-cheat flags."],
            ["Performance", "Faster Game Polling: Reduced competitive-game polling from 1000 ms to 250 ms (and bypassed throttling while extra monitors are dimmed) for faster wake response."],
            ["Performance", "Non-Blocking Browser UIA: Replaced blocking Critical `"On`" locks around browser UIA COM calls with a re-entrancy guard so stalled tabs do not freeze other timers."],
            ["Performance", "Memory & Hook Cleanup: Cleared old tray menu label buffers on rebuilds to prevent memory growth and properly released the desktop icon WinEvent hook on exit."],
            ["Improvements", "Per-Monitor Live Status: Kept Live Status active per monitor whenever at least one monitor has Auto-Dim enabled, rather than disabling it globally if one screen is set to manual."],
            ["Improvements", "DDC/CI Power-Off Settle: Added a 1.5 s settle window after DDC/CI monitor power-off so Windows PnP display events do not immediately wake the screen back up."],
            ["Improvements", "Game Mode Exit & Shutdown: Cancelled the Game Mode exit countdown if a trigger game launches mid-countdown and skipped relaunching apps during Windows shutdown or logoff."],
            ["Improvements", "Audio & DPI Scaling: Scaled built-in notification sounds (Notify and Ding) in memory with the 4-step volume setting and scaled browser toolbar popup thresholds by window DPI."],
            ["Improvements", "Update Guard, Hotkeys & Logs: Added a re-entrancy guard to update checks, persisted utility hotkey rebinds in uncompiled .ahk mode, cleaned up unused wake listeners immediately after single-monitor fades, and removed verbose stack-trace spam from logs."],
            ["Improvements", "Idle Reset Diagnostics: Added a RESET primary timer: debug trace in IdleEngine.ahk to log input, physical idle, click, movement, and cursor coordinates when a timer reset occurs."],
            ["Version", "2.1.3"],
            ["New", "Tray Check for Updates: Added a `"Check for Updates`" option directly to the system tray menu for quick access and so you can update to the latest version even if the Settings GUI is inaccessible."],
            ["New", "Report a Bug Button: Added a `"Report a Bug`" button to the right end of the Silent Crash row in Help / About, opening the GitHub issue template picker directly."],
            ["New", "Safe Launch & Tray Failsafes: Hold Shift at startup (or pass /safe) to launch with the window backdrop disabled, or use the new `"Reset Window Style (Backdrop Off)`" tray item to reopen Settings in the plain style."],
            ["Fixes", "Missing Settings Text with Window Backdrops: Disabled Mica / Mica Alt backdrops by default and marked them experimental to fix invisible GDI text on affected systems. Enabling a backdrop now forces Dark mode and disables Custom Color and Eyedropper to prevent rendering conflicts."],
            ["Performance", "General performance fixes"],
            ["Improvements", "Desktop Icon Hiding Cleanup: Hidden the inactive fade slider and renamed the setting and tray item to `"Hide desktop icons on idle`", keeping icons instant-hide without a cover-window fade to avoid HDR and selection-box issues."],
            ["Improvements", "Theme & Backdrop Layout: Moved the Backdrop dropdown to the right edge of the Theme row and removed the Yes/No experimental confirmation popup."],
            ["Version", "2.1.2"],
            ["New", "Diagnostic Self-Test: Added an automated self-test run inside the Ctrl+Alt+H diagnostic report to verify feature functionality."],
            ["Fixes", "Live Status Process Accuracy: Fixed live status displaying an incorrect line instead of the observed process."],
            ["Fixes", "Theme Color Freeze & Crash: Fixed an issue where changing any theme color could freeze or crash the app."],
            ["Fixes", "Unhandled Variable Errors: Fixed unhandled errors caused by unassigned variables in BoxSubclassProc and GaOnListBoxCommand."],
            ["Fixes", "Desktop Icon Hiding & Fade Logic: Fixed remaining desktop icon hiding and fade behavior issues."],
            ["Performance", "Core Code Optimization: Applied further code optimizations and runtime stability fixes across the codebase."],
            ["Improvements", "Clean Monitor Tab Status Output: Updated monitor tab status lines to display clean, deduplicated process names instead of raw debug entries."],
            ["Improvements", "Desktop Icon Opacity Removal: Removed the desktop icon Opacity setting so visible icons remain fully opaque, as layering breaks the marquee selection box and cannot be worked around under current transparency constraints."],
            ["Version", "2.1.1"],
            ["New", "Diagnostic Self-Test: Added an automated self-test run inside the Ctrl+Alt+H diagnostic report to verify feature functionality."],
            ["Fixes", "Live Status Process Accuracy: Fixed live status displaying an incorrect line instead of the observed process."],
            ["Fixes", "Theme Color Freeze & Crash: Fixed an issue where changing any theme color could freeze or crash the app."],
            ["Fixes", "Unhandled Variable Errors: Fixed unhandled errors caused by unassigned variables in BoxSubclassProc and GaOnListBoxCommand."],
            ["Fixes", "Desktop Icon Hiding & Fade Logic: Fixed remaining desktop icon hiding and fade behavior issues."],
            ["Performance", "Core Code Optimization: Applied further code optimizations and runtime stability fixes across the codebase."],
            ["Improvements", "Clean Monitor Tab Status Output: Updated monitor tab status lines to display clean, deduplicated process names instead of raw debug entries."],
            ["Version", "2.1.0"],
            ["New", "Backdrop Themes: Added Mica, Mica Alt, and Acrylic window backdrop options."],
            ["New", "Frameless Unified UI & Dynamic Controls: Removed the standard title bar for a unified window theme, with dynamic light mode, dark mode, and custom accent color support across boxes and buttons."],
            ["New", "Never-Dim List Reset: Added a reset button to quickly clear all entries from the never-dim apps table."],
            ["New", "Timed Dimming Pause Presets: Replaced the pause automation toggle in the tray menu with timed dimming pause presets."],
            ["New", "Dynamic Multi-Monitor Tray Hotkeys: Updated the tray menu to display the exact connected monitor count alongside their individual hotkeys instead of limiting to two monitors."],
            ["Fixes", "Tray Icon Custom Color Consistency: Fixed an issue where custom colors were not applying evenly across the tray icon."],
            ["Fixes", "Desktop Icon Fade & Dimming Behavior: Fixed an issue causing the background or desktop to fade or dim when desktop icons appeared."],
            ["Performance", "Core Code Optimization: Optimized the codebase for faster feature handling and responsiveness."],
            ["Improvements", "Live Status Countdown Warning: Updated the live status `"dims in`" timer text to turn red once the countdown reaches 3 seconds."],
            ["Version", "2.0.1"],
            ["Fixes", "Cursor-Restore Hotkey Startup Error: Fixed an unassigned local variable error on Util_CursorRestore_Hotkey that caused OLED Engine to crash on launch or immediately after updating to v2.0.0."],
            ["Version", "2.0.0"],
            ["New", "Revamped Settings UI & Animations: Redesigned the Settings interface from the ground up with a cleaner layout, smoother animations, and refined theme controls."],
            ["New", "Custom App Dimming Zones: Added a dedicated Zones tab allowing you to draw custom dim rectangles over static panels, sidebars, or HUD elements in any application with Per-Monitor v2 DPI awareness and automatic hover-clearing."],
            ["New", "Windows Taskbar Dimming: Added a click-through dim overlay for primary and secondary taskbars that smoothly clears on hover or fullscreen apps, working even when Windows taskbar auto-hide is enabled."],
            ["New", "Context-Aware Never Dim Manager: Revamped the app exclusion system with a running-process picker and per-app window state rules (Fullscreen, Maximized, Windowed, Background, or Minimized) where the frontmost window takes priority."],
            ["New", "Per-Monitor Wake Modes: Added options in the monitor settings to wake dimmed displays on mouse movement, mouse click, or both."],
            ["New", "Gentle Pre-Dim Stage: Added a smooth, subtle pre-dim transition right before monitors reach their full dim or blackout level."],
            ["New", "Custom Theme & Accent Color Picker: Added an accent color control to customize text and slider colors using a color picker, screen eyedropper, or your Windows accent color, paired with adaptive dark mode contrast for all inputs, dropdowns, and group boxes."],
            ["New", "Per-Browser Toolbar Heights & Monitor Awareness: Browser toolbar dimming now respects per-monitor dimming toggles and supports custom toolbar height overrides per browser executable."],
            ["New", "Tray HDR/SDR Status Badge: Added a live HDR ON / SDR ON indicator directly next to the display mode toggle in the system tray menu."],
            ["New", "Customizable In-App Hotkeys & Support Link: Added dedicated customizable hotkeys inside the app, including a rebindable cursor-restore hotkey replacing the hardcoded Ctrl + Alt + C shortcut, along with a Ko-fi support button."],
            ["Fixes", "Desktop Drag-Selection Marquee: Fixed an issue where holding left-click and dragging on empty desktop space failed to render the selection box while desktop icons were hidden."],
            ["Fixes", "AltGr / International Keyboard Conflict: Replaced the hardcoded Ctrl + Alt + C shortcut with a configurable hotkey so it no longer blocks Right Alt + C (ć) on Polish and international keyboards."],
            ["Fixes", "Startup & Restart Persistence: Fixed app triggers and G-SYNC automation settings not staying enabled after restarting the app or rebooting Windows."],
            ["Fixes", "Click-Mode Overlay Dismissal: Fixed an issue where opening another window prevented click-to-wake from dismissing an active dim overlay."],
            ["Fixes", "Competitive Gaming Cursor Visibility: Fixed the mouse cursor being hidden while a competitive game is running before the screen actually dims."],
            ["Fixes", "Unfocused Browser Toolbar Dimming: Fixed browser toolbars failing to fade in when the browser window was not focused."],
            ["Fixes", "Browser Slider Rendering Artifact: Fixed faint white artifact boxes appearing when dragging sliders on the Browser tab."],
            ["Fixes", "What's New Text Auto-Highlight: Fixed the What's New section in Help & About automatically highlighting all text when expanded."],
            ["Performance", "Idle Polling Optimization: Disabled Live Status polling when auto-idle toggles are turned off to reduce background CPU usage."],
            ["Performance", "Accelerated Wake Response & Smooth Dragging: Sped up wake fade-out transitions for immediate responsiveness while preserving dim fade times, and eliminated window dragging stutter."],
            ["Improvements", "Settings Layout & Responsiveness: Reorganized control spacing and visual contrast across tabs for easier navigation and readability."],
            ["Version", "1.2.0"],
            ["New", "Browser Toolbar Dimming: Integrated smart auto-dimming and blackout for browser toolbars across all major browsers, supporting fullscreen/maximized windows, any resolution, and both horizontal and vertical monitors."],
            ["New", "Window-Tracked Toolbar Overlays: Browser toolbar overlays now anchor directly to the active browser window and follow its position smoothly as you move or resize it."],
            ["New", "Desktop Icon Opacity & Fade Controls: Added a fade-transition slider for desktop icons along with an opacity slider to control icon visibility levels."],
            ["New", "Cursor Restore Hotkey: Added a global Ctrl + Alt + C hotkey to immediately restore the mouse cursor if it becomes hidden or goes missing."],
            ["New", "Independent Cursor & Icon Toggles: Separated cursor hiding and desktop icon hiding into standalone toggles so each feature operates independently."],
            ["Fixes", "Secondary Monitor Wake Failure: Fixed an issue where secondary displays dimmed properly but failed to wake when the primary display was not indexed as Monitor 1; all monitors now wake reliably at manual-dim speed with a failsafe to clear stuck overlays."],
            ["Fixes", "Settings UI Blur & Scaling: Fixed DPI scaling and rendering issues that caused the Settings GUI to look blurry or pixelated."],
            ["Fixes", "Persistent Hidden Cursor on Launch & Exit: Disabled cursor hiding by default on fresh installs and ensured the system cursor always restores cleanly when exiting the app."],
            ["Fixes", "Mid-Session Cursor Flicker & Icon Hiding: Decoupled cursor and desktop icon hiding into separate feature loops to reduce mid-session flickering and visibility issues."],
            ["Performance", "General Performance & Wake Speed: Applied general runtime optimizations and accelerated secondary monitor wake routines so dimming overlays clear instantaneously."],
            ["Improvements", "Help & About Layout: Resized and reorganized the Help / About tab for a cleaner, less cluttered release notes display."],
            ["Version", "1.1.0"],
            ["New", "Presets in the tray menu let you switch without opening Settings."],
            ["New", "Press Ctrl+Alt+H for a diagnostic report on dimming, automation, presets, games, video, cursor and desktop icons, copied to your clipboard."],
            ["Fixes", "Manually dimmed or blacked-out monitors now wake on mouse movement."],
            ["Fixes", "Resolved cursor flashing and desktop icons not hiding during blackouts."],
            ["Performance", "Reduced background disk and CPU use."],
            ["Version", "1.0.0"],
            ["First Release", "Multi-monitor OLED burn-in protection with idle dimming, HDR/SDR switching, pixel refresh tracking, game automation and in-app updates."]
        ]
        edtChangelog := AddChangelogRichEdit(g, lay.ix, aboutY + 24, lay.iw, logEditH, changelogEntries, UI_Dark_Mode)
        txtLogTitle.OnEvent("Click", (*) => OpenReleaseNotesWindow(changelogEntries))
        RegisterTip(txtLogTitle, "Click to open the release notes in a large, resizable window.")
        aboutY += 24 + logEditH + 14 + 8

              helpLines := [
            "• 0 = Disabled: an idle delay (s) or dim level (%) of 0 turns that category off.",
            "• Monitors 2–5: each display is independent; activity wakes only that display.",
            "• Hotkeys: none by default. Record one per monitor in the Hotkeys tab.",
            "• Cursor missing? Press Ctrl+Alt+C to bring it back instantly.",
            "• Diagnostics: press Ctrl+Alt+H anytime to open the live state and self-test report.",
            "• Tray icon, top-right dot = dim state (light blue: Gentle, blue: Dimmed, grey: Paused, green: Never dim). Hover it for a live countdown.",
            "• Tray icon, bottom-right dot = pixel refresh (yellow: due soon, red: overdue)."
             ]

        aboutLater := []
        boxHelp := AddSectionBox(g, lay.bx, aboutY, lay.bw, 100, "Quick Help && Controls", UI_Dark_Mode)
        aboutLater.Push(boxHelp)
        helpY := aboutY + 24
        for helpLine in helpLines {
            helpCtl := g.AddText("x" lay.ix " y" helpY " w" lay.iw " +0x100", helpLine)
            StyleControlTheme(helpCtl, UI_Dark_Mode)
            helpCtl.GetPos(, , , &helpLineH)
            aboutLater.Push(helpCtl)
            helpY += helpLineH + 4
        }
        helpBoxH := helpY - aboutY + 4
        boxHelp.Move(, , , helpBoxH)
        aboutY += helpBoxH + 8

        boxCrash := AddSectionBox(g, lay.bx, aboutY, lay.bw, 100, "Silent Crash && State Diagnostics", UI_Dark_Mode)
        aboutLater.Push(boxCrash)
        txtErrInfo := g.AddText("x" lay.ix " y" (aboutY + 24) " w" lay.iw " +0x100", "Unexpected errors are captured quietly in logs\errors.log, with the last " RING_LOG_MAX " events leading up to each one, and never interrupt you with popups. Newest entries are always at the top.")
        StyleControlTheme(txtErrInfo, UI_Dark_Mode, true)
        txtErrInfo.GetPos(, , , &errInfoH)
        aboutLater.Push(txtErrInfo)

        crashBtnY := aboutY + 24 + errInfoH + 8
        btnOpenErrLog := g.AddButton("x" lay.ix " y" crashBtnY " w150 h26", "Open Error Log")
        btnOpenLogsDir := g.AddButton("x" (lay.ix + 158) " y" crashBtnY " w150 h26", "Open Logs Folder")
        StyleControlTheme(btnOpenErrLog, UI_Dark_Mode)
        StyleControlTheme(btnOpenLogsDir, UI_Dark_Mode)
        aboutLater.Push(btnOpenErrLog)
        aboutLater.Push(btnOpenLogsDir)
        btnOpenErrLog.OnEvent("Click", (*) => OpenErrorLogFile())
        btnOpenLogsDir.OnEvent("Click", (*) => (
            DirCreate(A_ScriptDir "\logs"),
            Run('"' A_ScriptDir '\logs"')
        ))
        btnBugReport := g.AddButton("x" (lay.ir - 150) " y" crashBtnY " w150 h26", "🐞  Report a Bug")
        StyleControlTheme(btnBugReport, UI_Dark_Mode)
        aboutLater.Push(btnBugReport)
        RegisterTip(btnBugReport, "Opens the OLED Engine GitHub issues page in your browser so you can report a bug. Please include your version (v" APP_VERSION ") and your Windows build.")
        btnBugReport.OnEvent("Click", (*) => Run(BUGREPORT_URL))
        btnFeatureReq := g.AddButton("x" (lay.ir - 150 - 8 - 160) " y" crashBtnY " w160 h26", "💡  Submit a Feature")
        StyleControlTheme(btnFeatureReq, UI_Dark_Mode)
        aboutLater.Push(btnFeatureReq)
        RegisterTip(btnFeatureReq, "Opens the OLED Engine GitHub issues page in your browser: click New issue, then choose the feature request option to suggest an idea. Please include your version (v" APP_VERSION ").")
        btnFeatureReq.OnEvent("Click", (*) => Run(FEATUREREQ_URL))

        crashBoxH := crashBtnY - aboutY + 26 + 14
        boxCrash.Move(, , , crashBoxH)
        aboutY += crashBoxH

               ; Fit the What's New box to the room the other sections leave: grows when there is space, shrinks when tight.
        aboutOverflow := aboutY - (14 + tabH - 12)
        newLogH := Max(130, logEditH - aboutOverflow)
        aboutShift := newLogH - logEditH
        if (aboutShift != 0) {
            edtChangelog.Move(, , , newLogH)
            boxLog.Move(, , , 24 + newLogH + 14)
            for aboutCtl in aboutLater {
                aboutCtl.GetPos(, &aboutCy)
                aboutCtl.Move(, aboutCy + aboutShift)
            }
        }

        ; --------------------------------------------------------------------------
        ; TAB: GYORS (quick setup, scripts\QuickSetup.ahk). Built last: its switches drive the controls of the
        ; detailed tabs above, so Apply / Save & Close / Cancel keep working unchanged.
        ; --------------------------------------------------------------------------
        tabs.UseTab(quickTabIdx)
        ; [fork] every page switch (menu click, quick setup links, reopening on a tab) goes through here
        syncPage := (idx) => (
            SettingsActiveTab := idx,
            SetStatusBannerText(GetDefaultBannerForTab(idx)),
            UpdateResetTabButton(btnResetTab, idx),
            pageTitle.Text := NavRail.TitleOf(idx),
            NavRail.Select(idx),
            (idx = quickTabIdx) ? quickRefresh() : 0
        )
        quickOpenTab := (idx) => (tabs.Value := idx, syncPage(idx))
        quickRefresh := QuickSetup.Build(g, lay, UI_Dark_Mode, {
            auto: chkPriAuto, autoSync: syncMainAutoState, sdrDesk: edtSdrDesk, hdrDesk: edtHdrDesk,
            deskHide: chkDeskHide, cursorHide: chkCursorHide, deskIdle: edtDeskIdle, deskSync: syncDeskHideState,
            startWin: chkStartWin, tb: TaskbarDimming.Ui, br: BrowserUi,
            openTab: quickOpenTab, zonesTab: zonesTabIdx })

        tabs.UseTab()
        tabs.Move(16 + navW)    ; [fork] next to the menu; the pages move with the tab

        startTab := (initialTab >= 1 && initialTab <= tabNames.Length) ? initialTab : 1
        tabs.Value := startTab
        SettingsActiveTab := startTab

        bannerY := 14 + tabH + 6
        buttonsY := bannerY + 26

        SettingsLastBannerText := ""
        hintBar := g.AddText("x" (28 + navW) " y" bannerY " w" (exactTabW - 24) " +0x100", "")
        hintBar.SetFont("s9 " (UI_Dark_Mode ? "cFFFFFF" : "c000000"), "Segoe UI")
        SettingsHintCtrl := hintBar
        SetStatusBannerText(GetDefaultBannerForTab(startTab))

        tabs.OnEvent("Change", (*) => syncPage(tabs.Value))    ; keyboard page switches (Ctrl+Tab) keep the menu in step

        ; page title where the tab strip used to be
        pageTitle := g.AddText("x" (16 + navW + 12) " y12 w" (exactTabW - 24) " h30 +0x200", "")
        StyleControlTheme(pageTitle, UI_Dark_Mode)
        pageTitle.SetFont("s14 c" Format("{:06X}", ThemeTextRgb), "Segoe UI Semibold")

        btnStartX := 16 + navW + exactTabW - 12 - 344    ; right edge lines up with the section boxes
        btnApply := g.AddButton("x" btnStartX " y" buttonsY " w96 h30 Disabled", "Alkalmaz")
        btnSave  := g.AddButton("x+8 yp w146 h30 Default", "Mentés és bezárás")
        btnQuit  := g.AddButton("x+8 yp w86 h30", "Mégse")
        StyleControlTheme(btnApply, UI_Dark_Mode)
        StyleControlTheme(btnSave, UI_Dark_Mode)
        StyleControlTheme(btnQuit, UI_Dark_Mode)
        SettingsApplyBtn := btnApply
        resetStore := TabResetStore()
        resetStore.Clear()
        genUi := {startWin: chkStartWin, startMin: chkStartMin, share: chkShareNever, comp: edtCompGames
            , excluded: edtExcludedProcs, players: edtMediaPlayers, browsers: edtBrowsers}
        careUi := {deskHide: chkDeskHide, cursorHide: chkCursorHide, deskIdle: edtDeskIdle, remind: chkRefreshRem
            , days: edtRefreshDays, hours: edtRefreshHours, mins: edtRefreshMins, style: ddlAlertStyle
            , popupSound: ddlPopupSound, popupMon: ddlPopupMon, dimChk: chkDimSound, wakeChk: chkWakeSound
            , dimSound: ddlDimSound, wakeSound: ddlWakeSound, volume: sldSoundVol, volumeTxt: txtSoundVol
            , syncDesk: syncDeskHideState, syncRemind: syncRefreshRemState}
        resetStore[iconsTabIdx] := {name: "Általános", fn: ResetGeneralTab.Bind(genUi)
            , note: "Visszaáll az indítás, az alkalmazáslisták és a tálcamenü. Az alkalmazáslisták kiürülnek. A téma és a rendszergazdaként futtatás nem változik."}
        resetStore[careTabIdx] := {name: "OLED-gondozás", fn: ResetCareTab.Bind(careUi)
            , note: "Visszaállnak az ikonok és a kurzor, a pixelfrissítés-emlékeztető, a hangok és a tálca. A hosszú tétlenség utáni kijelző-kikapcsolás és a statisztika nem változik."}
        resetStore[zonesTabIdx] := {name: "Zónák", fn: ResetZonesTab
            , note: "A zónák kikapcsolnak, a sötétítés mértéke és az áttűnés visszaáll. A megrajzolt zónák megmaradnak."}
        resetStore[autoTabIdx] := {name: "Automatizálás", fn: ResetAutomationTab
            , note: "Az automatizálás kikapcsol, a kilépési késleltetés visszaáll. A játékok, alkalmazások és fájlútvonalak megmaradnak."}
        btnResetTab := g.AddButton("x" (28 + navW) " y" buttonsY " w150 h30", "Oldal alaphelyzetbe")
        StyleControlTheme(btnResetTab, UI_Dark_Mode)
        btnResetTab.OnEvent("Click", (*) => ResetCurrentTab(tabs.Value))
        UpdateResetTabButton(btnResetTab, startTab)

        ; [fork] the menu on the left (scripts\NavRail.ahk); labels are what the user sees, the tab names stay internal
        glyph := (cp) => Chr(cp)
        navItems := [{group: "VÉDELEM"}, {text: "Gyorsbeállítás", glyph: glyph(0xE80F), tab: quickTabIdx}
            , {text: tabNames[priTabIdx], glyph: glyph(0xE7F4), tab: priTabIdx}]
        for mIdx, tIdx in extraTabMap {
            navItems.Push({text: tabNames[tIdx], glyph: glyph(0xE7F4), tab: tIdx})
        }
        for item in [{text: "Böngésző", glyph: glyph(0xE774), tab: browserTabIdx}, {text: "Zónák", glyph: glyph(0xE8A9), tab: zonesTabIdx}
            , {text: "OLED-gondozás", glyph: glyph(0xE95E), tab: careTabIdx}
            , {group: "TESTRESZABÁS"}, {text: "Profilok", glyph: glyph(0xE8F1), tab: presetsTabIdx}
            , {text: "Automatizálás", glyph: glyph(0xE945), tab: autoTabIdx}, {text: "Billentyűk", glyph: glyph(0xE765), tab: hotkeysTabIdx}
            , {group: "RENDSZER"}, {text: "Általános", glyph: glyph(0xE713), tab: iconsTabIdx}
            , {text: "Statisztika", glyph: glyph(0xE9D2), tab: statsTabIdx}, {text: "Súgó és névjegy", glyph: glyph(0xE946), tab: aboutTabIdx}] {
            navItems.Push(item)
        }
        winW := 16 + navW + exactTabW + 4
        winH := buttonsY + 30 + 14
        NavRail.Build(g, navW, winH, navItems, "OLED Engine", "v" APP_VERSION, quickOpenTab)
        NavRail.SetAlert(careTabIdx, refreshStInit.state >= 1)
        NavRail.Select(startTab, false)
        pageTitle.Text := NavRail.TitleOf(startTab)

          collectAndApply := (closeAfter) => (
            SetSoundSelections(ddlDimSound.Text, ddlWakeSound.Text),
            SetWakeMode(MonitorGetPrimary(), ddlPriWake.Value),
            SetWakeAllMonitors(chkPriWakeAll.Value),
            SetGentleDim(MonitorGetPrimary(), chkPriGentle.Value),
            CommitBrowserTab(),
            NeverDim.SetShare(chkShareNever.Value),
            ZoneDimming.ApplyAndSave(),
            PanelZones.ApplyAndSave(),
            TaskbarDimming.ApplyAndSave(),
            StaticGuardCtl.CommitUi(),
            NebulaCtl.CommitUi(),
            CommitSettingsFromGui(
                closeAfter,
                chkDarkMode.Value, chkDebugLog.Value, edtDbgLogPath.Value,
                chkPriAuto.Value, chkHdrSdr.Value, chkCompSdr.Value, QueryWindowsPrimaryHdrState(), sldPriDark.Value, sldPriHdrDark.Value, sldPriFade.Value,
                chkRefreshRem.Value, edtRefreshDays.Value, edtRefreshHours.Value, edtRefreshMins.Value,
                ddlPopupMon.Value, ddlAlertStyle.Text, ddlPopupSound.Text,
                chkDimSound.Value, chkWakeSound.Value, sldSoundVol.Value,
                edtSdrDesk.Value, edtSdrNorm.Value, edtSdrComp.Value, edtSdrPause.Value,
                edtHdrDesk.Value, edtHdrNorm.Value, edtHdrComp.Value, edtHdrPause.Value,
             extraMonTabCtrls,
                chkDeskHide.Value, chkCursorHide.Value, edtDeskIdle.Value, sldIconFade.Value,
                chkStartWin.Value, chkStartMin.Value, chkCareTbar.Value,
                edtCompGames.Value, edtExcludedProcs.Value, trayDraftRef, hkControlsMap,
                edtMediaPlayers.Value, edtBrowsers.Value, chkHideTray.Value
            )
        )

        btnApply.OnEvent("Click", (*) => collectAndApply(false))
        btnSave.OnEvent("Click", (*) => collectAndApply(true))
        btnQuit.OnEvent("Click", CloseSettingsGuiFaded)
        g.OnEvent("Close", CloseSettingsGuiFaded)
        g.OnEvent("Escape", CloseSettingsGuiFaded)

        SettingsGui := g
        DebugLogEvent("Settings build B: all controls built, about to show", "DEBUG")
        ; the window is shown BEFORE its live-update timers are armed, so none of them can fire in the middle of Show
        ShowWithFade(g, "w" winW " h" winH " Center", 70)
        SetTimer(SyncLiveHdrIndicators, 1500)
        StartLiveStatusTimer()
        SetTimer(PollHoverTooltip, 80)
        SyncSettingsLiveRefreshTimer()
        SetTimer(SyncSettingsLiveRefreshTimer, 1000)
        SetTimer(StatsTabLiveTick, 1000)    ; Stats tab numbers (armed after Show, like the timers above)
} catch as err {
        try DebugLogEvent(Format("OpenSettingsGui error: {} ({}:{})", err.Message, err.File, err.Line), "ERROR")
        MsgBox(Format("OpenSettingsGui failed:`n{}`n{}:{}", err.Message, err.File, err.Line), "OLED Engine", "Icon!")
    } finally {
        isOpeningSettingsGui := false
        try ProcessSetPriority("BelowNormal")
    }
}

; GUI -> logic: Monitor 2+ tabs. Same logic files as Monitor 1: IdleEngine.ahk, DimLevels.ahk, MonitorOverlays.ahk, HdrControl.ahk, Wake.ahk
BuildExtraMonitorTab(g, tabs, tabIdx, mIdx, darkMode) {
    global SettingsLayout
    lay := SettingsLayout
    tabs.UseTab(tabIdx)
    mHdr := GetMonitorHdrInfo(mIdx)
    monLabel := "Monitor " mIdx

    tipDesktopSec  := "Idle delay (in seconds) before dimming or blacking out when on the Windows Desktop, browsing, or using regular apps."
    tipNormGameSec := "Idle delay (in seconds) before dimming or blacking out while playing a standard fullscreen or borderless game."
    tipCompGameSec := "Idle delay (in seconds) before dimming or blacking out while a game in your Competitive Games list is running."
    tipPausedSec   := "Idle delay (in seconds) before dimming or blacking out when a video player (MPC-HC, Stremio, VLC, mpv, etc.) is paused."
    tipDimLevel    := "Controls screen darkness when idle: 0% turns dimming off, while 100% is pure black (#000000) pixel-off blackout."
    tipBlackoutChk := "Quick toggle that sets Dim Level to 100% pure black (#000000) blackout when checked."
    tipFadeSpeed   := "Controls how smoothly the screen fades in and out (in milliseconds). Set to 0 ms for an instant switch."

    autoInit     := GetExtraMonSetting(mIdx, "Auto")
    hdrSdrInit   := mHdr.supported && GetExtraMonSetting(mIdx, "HdrSdrMode")
    compSdrInit  := mHdr.supported && GetExtraMonSetting(mIdx, "CompAutoSdr")
    sdrDeskInit  := GetExtraMonSetting(mIdx, "SdrDesk")
    sdrNormInit  := GetExtraMonSetting(mIdx, "SdrNorm")
    sdrCompInit  := GetExtraMonSetting(mIdx, "SdrComp")
    sdrPauseInit := GetExtraMonSetting(mIdx, "SdrPause")
    hdrDeskInit  := GetExtraMonSetting(mIdx, "HdrDesk")
    hdrNormInit  := GetExtraMonSetting(mIdx, "HdrNorm")
    hdrCompInit  := GetExtraMonSetting(mIdx, "HdrComp")
    hdrPauseInit := GetExtraMonSetting(mIdx, "HdrPause")
    dimPctInit   := GetExtraMonSetting(mIdx, "DimPercent")
    hdrDimInit   := GetExtraMonSetting(mIdx, "HdrDimPercent")
    fadeMsInit   := GetExtraMonSetting(mIdx, "FadeMs")

         chkAuto := g.AddCheckbox("x" lay.bx " y46 w" (lay.bw - 8 - 296) " Checked" autoInit, "Auto dim " monLabel " when idle   (off = manual only)")
    StyleControlTheme(chkAuto, darkMode)
    chkAuto.SetFont("s9.5 bold " (darkMode ? "cFFFFFF" : "c000000"), "Segoe UI")
    RegisterTip(chkAuto, "Master toggle for automatic idle dimming on " monLabel ". When OFF, only manual dim / blackout (hotkey or tray) works and the Dim Level below still applies to it.")
    ddlWake := AddWakeDropdown(g, lay, darkMode, mIdx, monLabel)
    chkWakeAll := AddWakeAllCheckbox(g, lay, darkMode)

    boxHdrMode := AddSectionBox(g, lay.bx, 72, lay.bw, 84, "HDR && Display Mode", darkMode)
    chkHdrSdr := g.AddCheckbox("x" lay.ix " y94 w" lay.colW " Checked" hdrSdrInit, "Separate HDR/SDR profiles")
    StyleControlTheme(chkHdrSdr, darkMode)
    RegisterTip(chkHdrSdr, mHdr.supported ? ("Uses separate idle delays and dim levels on " monLabel " depending on whether HDR is ON or OFF.") : (monLabel " does not support HDR."))

    chkCompSdr := g.AddCheckbox("x" lay.c2x " y94 w" lay.colW " Checked" compSdrInit, "Auto-SDR in competitive games")
    StyleControlTheme(chkCompSdr, darkMode)
    RegisterTip(chkCompSdr, mHdr.supported ? ("Automatically switches " monLabel " from HDR to SDR when a competitive game launches.") : (monLabel " does not support HDR."))

    swMon := CreateSdrHdrSwitch(g, lay.ix, 122, 98, 24, mIdx, mHdr.supported, mHdr.enabled, true)
    EnsureHdrSwitchEntry(swMon).masterChk := chkAuto
    RegisterTip(swMon, mHdr.supported ? ("Click to toggle between SDR and HDR for " monLabel ".") : (monLabel " does not support HDR."))

    statusStr := mHdr.supported ? (monLabel " output is " (mHdr.enabled ? "HDR" : "SDR")) : (monLabel " does not support HDR")
    txtMonHdr := g.AddText("x" (lay.ix + 106) " y126 w" (lay.iw - 106) " +0x100", statusStr)
    StyleControlTheme(txtMonHdr, darkMode, true)
    RegisterTip(txtMonHdr, GetMonitorHoverInfo(mIdx))
    BindSdrHdrStatusCtrl(swMon, txtMonHdr)

    if mHdr.supported {
        swMon.OnEvent("Click", MakeExtraMonitorHdrClickCallback(mIdx, swMon, txtMonHdr))
    } else {
        chkHdrSdr.Enabled := false
        chkCompSdr.Enabled := false
        txtMonHdr.Enabled := false
    }

    boxTimers := AddSectionBox(g, lay.bx, 164, lay.bw, 92, hdrSdrInit ? "SDR Idle Delay  (0 = Disabled)" : "Idle Delay  (0 = Disabled)", darkMode)
    t1 := g.AddText("x" lay.ix " y188 w" lay.lblW " +0x100", "Desktop (s)")
    edtSdrDesk := g.AddEdit("x" lay.e1 " y185 w" lay.edW " Number")
    udSdrDesk := g.AddUpDown("+0x80 Range0-3600", sdrDeskInit)
    RegisterTip(t1, tipDesktopSec " Set to 0 to disable.")
    RegisterTip(edtSdrDesk, tipDesktopSec " Set to 0 to disable.")

    t2 := g.AddText("x" lay.c2x " y188 w" lay.lblW " +0x100", "Standard Game (s)")
    edtSdrNorm := g.AddEdit("x" lay.e2 " y185 w" lay.edW " Number")
    udSdrNorm := g.AddUpDown("+0x80 Range0-3600", sdrNormInit)
    RegisterTip(t2, tipNormGameSec " Set to 0 to disable.")
    RegisterTip(edtSdrNorm, tipNormGameSec " Set to 0 to disable.")

    t3 := g.AddText("x" lay.ix " y218 w" lay.lblW " +0x100", "Competitive Game (s)")
    edtSdrComp := g.AddEdit("x" lay.e1 " y215 w" lay.edW " Number")
    udSdrComp := g.AddUpDown("+0x80 Range0-3600", sdrCompInit)
    RegisterTip(t3, tipCompGameSec " Set to 0 to disable.")
    RegisterTip(edtSdrComp, tipCompGameSec " Set to 0 to disable.")

    t4 := g.AddText("x" lay.c2x " y218 w" lay.lblW " +0x100", "Paused Video (s)")
    edtSdrPause := g.AddEdit("x" lay.e2 " y215 w" lay.edW " Number")
    udSdrPause := g.AddUpDown("+0x80 Range0-3600", sdrPauseInit)
    RegisterTip(t4, tipPausedSec " Set to 0 to disable.")
    RegisterTip(edtSdrPause, tipPausedSec " Set to 0 to disable.")

    boxHdr := AddSectionBox(g, lay.bx, 264, lay.bw, 92, "HDR Idle Delay  (0 = Disabled)", darkMode)
    t5 := g.AddText("x" lay.ix " y288 w" lay.lblW " +0x100", "Desktop (s)")
    edtHdrDesk := g.AddEdit("x" lay.e1 " y285 w" lay.edW " Number")
    udHdrDesk := g.AddUpDown("+0x80 Range0-3600", hdrDeskInit)
    RegisterTip(t5, tipDesktopSec " Set to 0 to disable.")
    RegisterTip(edtHdrDesk, tipDesktopSec " Set to 0 to disable.")

    t6 := g.AddText("x" lay.c2x " y288 w" lay.lblW " +0x100", "Standard Game (s)")
    edtHdrNorm := g.AddEdit("x" lay.e2 " y285 w" lay.edW " Number")
    udHdrNorm := g.AddUpDown("+0x80 Range0-3600", hdrNormInit)
    RegisterTip(t6, tipNormGameSec " Set to 0 to disable.")
    RegisterTip(edtHdrNorm, tipNormGameSec " Set to 0 to disable.")

    t7 := g.AddText("x" lay.ix " y318 w" lay.lblW " +0x100", "Competitive Game (s)")
    edtHdrComp := g.AddEdit("x" lay.e1 " y315 w" lay.edW " Number")
    udHdrComp := g.AddUpDown("+0x80 Range0-3600", hdrCompInit)
    RegisterTip(t7, tipCompGameSec " Set to 0 to disable.")
    RegisterTip(edtHdrComp, tipCompGameSec " Set to 0 to disable.")

    t8 := g.AddText("x" lay.c2x " y318 w" lay.lblW " +0x100", "Paused Video (s)")
    edtHdrPause := g.AddEdit("x" lay.e2 " y315 w" lay.edW " Number")
    udHdrPause := g.AddUpDown("+0x80 Range0-3600", hdrPauseInit)
    RegisterTip(t8, tipPausedSec " Set to 0 to disable.")
    RegisterTip(edtHdrPause, tipPausedSec " Set to 0 to disable.")

    boxDim := AddSectionBox(g, lay.bx, 364, lay.bw, 166, "Dim Level && Fade Speed  (0% = Disabled)", darkMode)
    div1 := g.AddText("x" lay.ix " y446 w" lay.iw " h2 0x10")
    div2 := g.AddText("x" lay.ix " y480 w" lay.iw " h2 0x10")
    t9 := g.AddText("x" lay.ix " y390 w" lay.dLblW " +0x100", hdrSdrInit ? "SDR Dim Level" : "Dim Level")
    sldDark := g.AddSlider("x" lay.dSldX " y388 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", dimPctInit)
    txtDark := g.AddText("x" lay.dPctX " y390 w44 +0x100", dimPctInit "%")
    chkBlk  := g.AddCheckbox("x" lay.dChkX " y389 w" lay.dChkW " Checked" (dimPctInit = 100), "Blackout")
    RegisterTip(t9, tipDimLevel)
    RegisterTip(sldDark, tipDimLevel)
    RegisterTip(chkBlk, tipBlackoutChk)

    t10 := g.AddText("x" lay.ix " y422 w" lay.dLblW " +0x100", "HDR Dim Level")
    sldHdrDark := g.AddSlider("x" lay.dSldX " y420 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", hdrDimInit)
    txtHdrDark := g.AddText("x" lay.dPctX " y422 w44 +0x100", hdrDimInit "%")
    chkHdrBlk  := g.AddCheckbox("x" lay.dChkX " y421 w" lay.dChkW " Checked" (hdrDimInit = 100), "Blackout")
    RegisterTip(t10, tipDimLevel)
    RegisterTip(sldHdrDark, tipDimLevel)
    RegisterTip(chkHdrBlk, tipBlackoutChk)

    t11 := g.AddText("x" lay.ix " y454 w" lay.dLblW " +0x100", "Fade Speed")
    sldFade := g.AddSlider("x" lay.dSldX " y452 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-2000", fadeMsInit)
    txtFade := g.AddText("x" lay.dPctX " y454 w52 +0x100", fadeMsInit " ms")
    RegisterTip(t11, tipFadeSpeed)
    RegisterTip(sldFade, tipFadeSpeed)
    chkGentle := g.AddCheckbox("x" (lay.dChkX + 2) " y453 w" (lay.dChkW + 8) " Checked" GetGentleDim(mIdx), "Gentle dim")
    RegisterTip(chkGentle, GentleTip(monLabel))

    btnTest := g.AddButton("x" lay.ix " y490 w132 h26", "Test Dim (3s)")
    RegisterTip(btnTest, "Previews " monLabel "'s current Dim Level and Fade Speed for 3 seconds.")
    btnTest.OnEvent("Click", (*) => PreviewSingleExtraMonitor(mIdx, sldDark.Value, sldHdrDark.Value, sldFade.Value, mHdr.supported && !!chkHdrSdr.Value))

    btnReset := g.AddButton("x" (lay.ir - lay.rstW) " y490 w" lay.rstW " h26", "Reset Defaults")
    RegisterTip(btnReset, "Restores " monLabel " delays, dim levels, fade speed, and HDR options to their default values.")
    AddLiveStatusBox(g, darkMode, mIdx, false, tabIdx)

    prevSdrVal := (dimPctInit < 100) ? dimPctInit : 73
    prevHdrVal := (hdrDimInit < 100) ? hdrDimInit : 73

    sldDark.OnEvent("Change", (*) => (
        txtDark.Text := sldDark.Value "%",
        chkBlk.Value := (sldDark.Value = 100) ? 1 : 0,
        (sldDark.Value < 100) ? (prevSdrVal := sldDark.Value) : 0,
        SliderRedrawNoErase(sldDark),
        MarkSettingsDirty()
    ))
    chkBlk.OnEvent("Click", (*) => (
        newVal := chkBlk.Value ? 100 : prevSdrVal,
        sldDark.Value := newVal,
        txtDark.Text := newVal "%",
        SliderRedrawNoErase(sldDark),
        MarkSettingsDirty()
    ))

    sldHdrDark.OnEvent("Change", (*) => (
        txtHdrDark.Text := sldHdrDark.Value "%",
        chkHdrBlk.Value := (sldHdrDark.Value = 100) ? 1 : 0,
        (sldHdrDark.Value < 100) ? (prevHdrVal := sldHdrDark.Value) : 0,
        SliderRedrawNoErase(sldHdrDark),
        MarkSettingsDirty()
    ))
    chkHdrBlk.OnEvent("Click", (*) => (
        newVal := chkHdrBlk.Value ? 100 : prevHdrVal,
        sldHdrDark.Value := newVal,
        txtHdrDark.Text := newVal "%",
        SliderRedrawNoErase(sldHdrDark),
        MarkSettingsDirty()
    ))
    sldFade.OnEvent("Change", (*) => (txtFade.Text := sldFade.Value " ms", SliderRedrawNoErase(sldFade), MarkSettingsDirty()))

    hdrOnlyCtrls := [boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm, t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, t10, sldHdrDark, txtHdrDark, chkHdrBlk, div1]
    allCtrls := [
        boxHdrMode, btnReset, boxTimers,
        t1, edtSdrDesk, udSdrDesk, t2, edtSdrNorm, udSdrNorm,
        t3, edtSdrComp, udSdrComp, t4, edtSdrPause, udSdrPause,
        boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm,
        t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, boxDim,
        t9, sldDark, txtDark, chkBlk, t10, sldHdrDark, txtHdrDark, chkHdrBlk,
        t11, sldFade, txtFade, btnTest, chkGentle
    ]
    if mHdr.supported {
        allCtrls.Push(chkHdrSdr)
        allCtrls.Push(chkCompSdr)
        allCtrls.Push(swMon)
        allCtrls.Push(txtMonHdr)
    }

    autoOnlyCtrls := [
        boxTimers, t1, edtSdrDesk, udSdrDesk, t2, edtSdrNorm, udSdrNorm,
        t3, edtSdrComp, udSdrComp, t4, edtSdrPause, udSdrPause,
        boxHdr, t5, edtHdrDesk, udHdrDesk, t6, edtHdrNorm, udHdrNorm,
        t7, edtHdrComp, udHdrComp, t8, edtHdrPause, udHdrPause, chkGentle
    ]

    for c in allCtrls {
        if !HdrSwitchMap.Has(c.Hwnd) {
            StyleControlTheme(c, darkMode, (c = txtMonHdr))
        }
        if (c.Type = "Edit") {
            c.OnEvent("Change", MarkSettingsDirty)
        } else if (c.Type = "CheckBox") {
            c.OnEvent("Click", MarkSettingsDirty)
        }
    }

    applyLayout(*) {
        ox := 0, oy := 0
        try {
            boxTimers.GetPos(&bx, &by)
            ox := bx - lay.bx
            oy := by - 164
        }
        shown := DllCall("IsWindowVisible", "Ptr", g.Hwnd, "Int")    ; [fork] see ApplyProfileLayout: no WM_SETREDRAW while hidden
        if shown {
            DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 0, "Ptr", 0)
        }
        sep := mHdr.supported && !!chkHdrSdr.Value
        boxTimers.Text := sep ? "SDR Idle Delay  (0 = Disabled)" : "Idle Delay  (0 = Disabled)"
        t9.Text := sep ? "SDR Dim Level" : "Dim Level"
        ForEachSetVisible(hdrOnlyCtrls, sep)
        rstX := lay.ir - lay.rstW
        if sep {
            boxDim.Move(lay.bx + ox, 364 + oy, lay.bw, 166)
            t9.Move(lay.ix + ox, 390 + oy), sldDark.Move(lay.dSldX + ox, 388 + oy, lay.dSldW, 24), txtDark.Move(lay.dPctX + ox, 390 + oy), chkBlk.Move(lay.dChkX + ox, 389 + oy)
            t10.Move(lay.ix + ox, 422 + oy), sldHdrDark.Move(lay.dSldX + ox, 420 + oy, lay.dSldW, 24), txtHdrDark.Move(lay.dPctX + ox, 422 + oy), chkHdrBlk.Move(lay.dChkX + ox, 421 + oy)
            div1.Move(lay.ix + ox, 446 + oy), t11.Move(lay.ix + ox, 454 + oy), sldFade.Move(lay.dSldX + ox, 452 + oy, lay.dSldW, 24), txtFade.Move(lay.dPctX + ox, 454 + oy), chkGentle.Move(lay.dChkX + 2 + ox, 453 + oy)
            div2.Move(lay.ix + ox, 480 + oy), btnTest.Move(lay.ix + ox, 490 + oy), btnReset.Move(rstX + ox, 490 + oy)
        } else {
            boxDim.Move(lay.bx + ox, 264 + oy, lay.bw, 134)
            t9.Move(lay.ix + ox, 290 + oy), sldDark.Move(lay.dSldX + ox, 288 + oy, lay.dSldW, 24), txtDark.Move(lay.dPctX + ox, 290 + oy), chkBlk.Move(lay.dChkX + ox, 289 + oy)
            t11.Move(lay.ix + ox, 322 + oy), sldFade.Move(lay.dSldX + ox, 320 + oy, lay.dSldW, 24), txtFade.Move(lay.dPctX + ox, 322 + oy), chkGentle.Move(lay.dChkX + 2 + ox, 321 + oy)
            div2.Move(lay.ix + ox, 348 + oy), btnTest.Move(lay.ix + ox, 358 + oy), btnReset.Move(rstX + ox, 358 + oy)
        }
        if shown {
            DllCall("SendMessage", "Ptr", g.Hwnd, "UInt", 0x000B, "Ptr", 1, "Ptr", 0)
            DllCall("RedrawWindow", "Ptr", g.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0181)
        }
        MarkSettingsDirty()
    }

    btnReset.OnEvent("Click", (*) => (
        chkAuto.Value := 1,
        chkHdrSdr.Value := 0,
        chkCompSdr.Value := mHdr.supported ? 1 : 0,
        udSdrDesk.Value := 15, udSdrNorm.Value := 5, udSdrComp.Value := 5, udSdrPause.Value := 10,
        udHdrDesk.Value := 15, udHdrNorm.Value := 5, udHdrComp.Value := 5, udHdrPause.Value := 10,
        sldDark.Value := 73, txtDark.Text := "73%", chkBlk.Value := 0,
        sldHdrDark.Value := 73, txtHdrDark.Text := "73%", chkHdrBlk.Value := 0,
        sldFade.Value := 300, txtFade.Text := "300 ms", chkGentle.Value := 0,
        chkWakeAll.Value := 0, SyncWakeAllChecks(chkWakeAll),
        SetControlsEnabled(allCtrls, true),
       curInfo := GetMonitorHdrInfo(mIdx),
        UpdateSdrHdrSwitchVisual(swMon, curInfo.supported, curInfo.enabled, true),
        SetControlsEnabled(autoOnlyCtrls, !!chkAuto.Value),
        SyncHdrSwitchMaster(swMon),
        MarkSettingsDirty()
    ))

    chkHdrSdr.OnEvent("Click", applyLayout)
    chkAuto.OnEvent("Click", (*) => (SetControlsEnabled(autoOnlyCtrls, !!chkAuto.Value), SyncHdrSwitchMaster(swMon), MarkSettingsDirty()))

    applyLayout()
    SetControlsEnabled(autoOnlyCtrls, !!autoInit)
    SyncHdrSwitchMaster(swMon)

    return {
        chkAuto: chkAuto, ddlWake: ddlWake, chkHdrSdr: chkHdrSdr, chkCompSdr: chkCompSdr,
        edtSdrDesk: edtSdrDesk, edtSdrNorm: edtSdrNorm, edtSdrComp: edtSdrComp, edtSdrPause: edtSdrPause,
        edtHdrDesk: edtHdrDesk, edtHdrNorm: edtHdrNorm, edtHdrComp: edtHdrComp, edtHdrPause: edtHdrPause,
        sldDark: sldDark, sldHdrDark: sldHdrDark, sldFade: sldFade, chkGentle: chkGentle, chkWakeAll: chkWakeAll
    }
}

ForEachSetVisible(ctrlList, vis) {
    for c in ctrlList {
        try c.Visible := vis
    }
}

RefreshExtraHdrSwitchVisuals(swList, isMasterEnabled) {
    for swCtrl in swList {
        entry := EnsureHdrSwitchEntry(swCtrl)
        if IsObject(entry) {
            UpdateSdrHdrSwitchVisual(swCtrl, entry.supported, entry.enabled, isMasterEnabled)
        }
    }
}

MakeClearHotkeyCallback(hkCtrl) {
    return (*) => (
        hkCtrl.Value := "",
        MarkSettingsDirty()
    )
}

ResetHotkeyControlsToDefault(hkControlsMap) {
    for mIdx, hkCtrl in hkControlsMap {
        hkCtrl.Value := ""
    }
}

MakeExtraMonitorHdrClickCallback(monIdx, swCtrl, statusCtrl) {
    return (*) => ToggleMonitorHdrFromSwitch(monIdx, swCtrl, statusCtrl)
}

ToggleMonitorHdrFromSwitch(monIdx, swCtrl, statusCtrl) {
    global isTogglingHdr, SettingsGui
    if isTogglingHdr {
        return
    }
    entry := EnsureHdrSwitchEntry(swCtrl)
    if (!IsObject(entry) || !entry.supported) {
        return
    }
    isTogglingHdr := true
    try {
        priIdx := MonitorGetPrimary()
        curInfo := GetMonitorHdrInfo(monIdx)
        nowHdr := SetMonitorHdrState(monIdx, !curInfo.enabled)
        statusCtrl.Text := "Monitor " monIdx " output is " (nowHdr ? "HDR" : "SDR")
        if (monIdx = priIdx) {
            SetupTrayMenu()
        }
        SyncLiveHdrIndicators()
        if IsObject(SettingsGui) {
            BackdropCheckMonitorNow(SettingsGui.Hwnd, true)
        }
    } finally {
        isTogglingHdr := false
    }
}

PopulateTrayListView(lv, items) {
    for item in items {
        lv.Add("", item.enabled ? "Keep" : "Hidden", GetTrayItemDisplayName(item.id))
    }
    lv.ModifyCol(1, 74)
    lv.ModifyCol(2, "AutoHdr")    ; last column fills the table: no empty strip on the right
}

HitTestTrayListViewRow() {
    global trayListViewCtrl, trayDraftRef
    if !IsObject(trayListViewCtrl) || trayDraftRef.Length = 0 {
        return 0
    }
    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return 0
    }
    DllCall("ScreenToClient", "Ptr", trayListViewCtrl.Hwnd, "Ptr", pt.Ptr)
    px := NumGet(pt, 0, "Int")
    py := NumGet(pt, 4, "Int")

    hitBuf := Buffer(24, 0)
    NumPut("Int", px, hitBuf, 0)
    NumPut("Int", py, hitBuf, 4)
    row := DllCall("SendMessage", "Ptr", trayListViewCtrl.Hwnd, "UInt", 0x1012, "Ptr", 0, "Ptr", hitBuf.Ptr, "Int") + 1
    if (row < 1) {
        return 1
    }
    if (row > trayDraftRef.Length) {
        return trayDraftRef.Length
    }
    return row
}

SetTrayDropHighlight(row) {
    global dragTrayHighlightRow, trayListViewCtrl
    if !IsObject(trayListViewCtrl) {
        return
    }
    if (dragTrayHighlightRow >= 1) {
        lvItemClear := Buffer(A_PtrSize * 9 + 16, 0)
        NumPut("UInt", 0x0008, lvItemClear, 12)
        NumPut("UInt", 0x0008, lvItemClear, 16)
        DllCall("SendMessage", "Ptr", trayListViewCtrl.Hwnd, "UInt", 0x102B, "Ptr", dragTrayHighlightRow - 1, "Ptr", lvItemClear.Ptr)
    }
    dragTrayHighlightRow := row
    if (row >= 1) {
        lvItemSet := Buffer(A_PtrSize * 9 + 16, 0)
        NumPut("UInt", 0x0008, lvItemSet, 12)
        NumPut("UInt", 0x0008, lvItemSet, 16)
        DllCall("SendMessage", "Ptr", trayListViewCtrl.Hwnd, "UInt", 0x102B, "Ptr", row - 1, "Ptr", lvItemSet.Ptr)
    }
}

OnLvBeginDrag(lvCtrl, lParam) {
    global dragTraySourceRow, isDraggingTrayRow, trayListViewCtrl
    if !IsObject(trayListViewCtrl) || (lvCtrl.Hwnd != trayListViewCtrl.Hwnd) {
        return
    }
    nmhdrSize := (A_PtrSize = 8) ? 24 : 12
    row := NumGet(lParam + nmhdrSize, 0, "Int") + 1
    if (row < 1) {
        row := lvCtrl.GetNext(0, "Focused")
    }
    if (row >= 1) {
        dragTraySourceRow := row
        isDraggingTrayRow := true
        DllCall("SetCapture", "Ptr", trayListViewCtrl.Hwnd)
        SetTrayDropHighlight(row)
    }
}

OnMouseMoveMsg(wParam, lParam, msg, hwnd) {
    global isDraggingTrayRow, SettingsTabsCtrl
    try {
        if (IsObject(SettingsTabsCtrl) && hwnd = SettingsTabsCtrl.Hwnd) {
            StartTabHoverAnim()
        }
    }
    if !isDraggingTrayRow {
        return
    }
    targetRow := HitTestTrayListViewRow()
    if (targetRow >= 1) {
        SetTrayDropHighlight(targetRow)
    }
}

OnLeftButtonUp(wParam, lParam, msg, hwnd) {
    global isDraggingTrayRow, dragTraySourceRow, trayListViewCtrl, trayDraftRef, trayRefreshFn
    if !isDraggingTrayRow {
        return
    }
    DllCall("ReleaseCapture")
    targetRow := HitTestTrayListViewRow()
    SetTrayDropHighlight(0)

    isDraggingTrayRow := false
    srcRow := dragTraySourceRow
    dragTraySourceRow := 0

    if !IsObject(trayListViewCtrl) || trayDraftRef.Length = 0 {
        return
    }
    if (srcRow >= 1 && srcRow <= trayDraftRef.Length && targetRow >= 1 && targetRow <= trayDraftRef.Length && srcRow != targetRow) {
        movedItem := trayDraftRef.RemoveAt(srcRow)
        trayDraftRef.InsertAt(targetRow, movedItem)
        if IsObject(trayRefreshFn) {
            trayRefreshFn.Call(targetRow)
        }
        MarkSettingsDirty()
    }
}

SetControlsEnabled(ctrlList, enabled) {
    target := !!enabled
    for c in ctrlList {
        try {
            if (c.Enabled != target) {
                c.Enabled := target
                c.Redraw()
            }
        }
    }
}

; Dark / Light checkbox: goes back to the plain preset colors
ToggleDarkModeLive(newDarkState) {
    global UI_Dark_Mode, UI_Custom_Color
    UI_Custom_Color := ""
    UI_Dark_Mode := !!newDarkState
    ReapplyUiTheme()
}

; Applies (or clears, with "") a custom RRGGBB background color for the menu / Settings UI
ApplyCustomUiColor(hex) {
    global UI_Custom_Color
    UI_Custom_Color := hex
    ReapplyUiTheme()
    DebugLogEvent(hex = "" ? "Menu / Settings color reset to the plain Dark / Light theme" : ("Menu / Settings color set to #" hex))
}

; Rebuilds the palette and refreshes every open window, the tray menu and the saved settings
; Deferred so it never runs inside the eyedropper timer / color menu callback
ReapplyUiTheme() {
    global ThemeReapplyPending
    if ThemeReapplyPending {
        return
    }
    ThemeReapplyPending := true
    SetTimer(DoReapplyUiTheme, -120)
}

DoReapplyUiTheme() {
    global UI_Dark_Mode, SettingsGui, SettingsTabsCtrl, StatsPromptGui, RefreshPromptGui
    global ThemeRebuilding, ThemeReapplyPending, SectionBoxTitles, ColorDialogOpen
    if (ThemeRebuilding || ColorDialogOpen || IsWindowDragActive()) {    ; never tear the window down while it is being dragged or is already rebuilding
        SetTimer(DoReapplyUiTheme, -150)
        return
    }
    ThemeReapplyPending := false
    ThemeRebuilding := true
    ; [freeze-fix] Show / repaint calls pump messages, which lets OTHER timers (cursor hide, idle checks, wake polls...) start in the
    ; middle of a half-built window and get stuck there. No timer may interrupt the rebuild; they simply run right after it.
    try Thread("NoTimers")
    try {
        savedTab := 1
        if IsObject(SettingsTabsCtrl) {
            try savedTab := SettingsTabsCtrl.Value
        }
        DebugLogEvent("Theme rebuild 1/5: palette", "DEBUG")
        RefreshThemeColors()
        DebugLogEvent("Theme rebuild 2/5: menus", "DEBUG")
        ApplyMenuTheme(UI_Dark_Mode)
        ApplyTrayMenuColor()
        SetupTrayMenu()
        QueueSettingsSave()    ; the script file is rewritten shortly after, not inside the rebuild

        ; drop section-box entries whose windows no longer exist
        dead := []
        for h, _ in SectionBoxTitles {
            if !DllCall("IsWindow", "Ptr", h) {
                dead.Push(h)
            }
        }
        for h in dead {
            SectionBoxTitles.Delete(h)
        }

        if IsObject(SettingsGui) {
            DebugLogEvent("Theme rebuild 3/5: closing Settings", "DEBUG")
            CloseSettingsGui()
            DebugLogEvent("Theme rebuild 4/5: opening Settings", "DEBUG")
            OpenSettingsGui(savedTab)
            DebugLogEvent("Theme rebuild 5/5: done", "DEBUG")
        }
        if IsObject(StatsPromptGui) {
            CloseStatsPromptGui()
            ShowOledCareStatus()
        }
        if IsObject(RefreshPromptGui) {
            CloseRefreshPromptGui()
            ShowRefreshReminderPopup()
        }
    } catch as e {
        try DebugLogEvent("Theme rebuild failed: " e.Message " (line " e.Line ")", "ERROR")
    } finally {
        ThemeRebuilding := false
    }
    SetTimer(RepaintThemedWindows, -80)
    SetTimer(() => RepaintThemedWindows(), -350)
}

RepaintThemedWindows() {
    global SettingsGui
    static repainting := false
    if repainting {
        return
    }
    repainting := true
    try {
        try Thread("NoTimers")    ; [freeze-fix] same reason as in DoReapplyUiTheme
        if IsObject(SettingsGui) {
            DebugLogEvent("Theme repaint: start", "DEBUG")
            try ForceFullRepaint(SettingsGui.Hwnd, false)
            DebugLogEvent("Theme repaint: done", "DEBUG")
        }
    } finally {
        repainting := false
    }
}
CreateEyedropperCursor() {
    w := 32, h := 32
    andMask := Buffer(128, 0xFF)
    xorMask := Buffer(128, 0x00)
    setPx := (x, y, isWhite) => (
        (x >= 0 && x < 32 && y >= 0 && y < 32) ? (
            byteIdx := (y * 4) + (x // 8),
            bitMask := 1 << (7 - Mod(x, 8)),
            NumPut("UChar", NumGet(andMask, byteIdx, "UChar") & ~bitMask, andMask, byteIdx),
            isWhite ? NumPut("UChar", NumGet(xorMask, byteIdx, "UChar") | bitMask, xorMask, byteIdx) : 0
        ) : 0
    )
    ; Diagonal eyedropper: tip at (1, 30), barrel up-right, bulb at top-right
    Loop 14 {
        i := A_Index - 1
        x := 2 + i
        y := 29 - i
        setPx(x, y, true)
        setPx(x + 1, y, false)
        setPx(x, y - 1, false)
        setPx(x + 1, y - 1, true)
    }
    ; Collar
    for pt in [[15,14],[16,13],[17,12],[18,15],[19,14],[20,13]] {
        setPx(pt[1], pt[2], false)
    }
    ; Bulb
    Loop 6 {
        dy := A_Index - 1
        Loop 6 {
            dx := A_Index - 1
            if (dx + dy >= 2 && dx + dy <= 8) {
                isEdge := (dx = 0 || dy = 0 || dx = 5 || dy = 5)
                setPx(18 + dx, 6 + dy, !isEdge)
            }
        }
    }
    ; Precision tip hotspot at (1, 30)
    setPx(1, 30, false)
    return DllCall("CreateCursor", "Ptr", 0, "Int", 1, "Int", 30, "Int", w, "Int", h, "Ptr", andMask.Ptr, "Ptr", xorMask.Ptr, "Ptr")
}

SetEyedropperSystemCursor(enable) {
    global eyedropperCursorActive, areCursorsHidden
    static active := false
    if (enable = active) {
        return
    }
    active := enable
    eyedropperCursorActive := enable    ; [hide-fix-4] lets CursorHideGuard stand down while the eyedropper cursors are on screen
    if enable {
        cursorIds := [32512, 32513, 32514, 32515, 32516, 32642, 32643, 32644, 32645, 32646, 32648, 32649, 32650]
        for id in cursorIds {
            hCur := CreateEyedropperCursor()
            if hCur {
                DllCall("SetSystemCursor", "Ptr", hCur, "UInt", id)
            }
        }
    } else {
        DllCall("SystemParametersInfo", "UInt", 0x0057, "UInt", 0, "Ptr", 0, "UInt", 0)
        ; [hide-fix-4] SPI_SETCURSORS put the REAL cursors back. If they are supposed to be hidden (blackout / idle hide), blank them again now
        if areCursorsHidden {
            HideSystemCursors(true)
        }
    }
}

; Screen Eyedropper: sample any pixel anywhere on screen (left-click to pick, right-click or Esc to cancel)
StartColorEyedropper(onPickedCallback := "") {
    static active := false, waitRelease := true, lastHex := "", pickedCb := ""
    if active {
        return
    }
    active := true
    waitRelease := GetKeyState("LButton", "P")
    lastHex := ""
    pickedCb := onPickedCallback
    SetEyedropperSystemCursor(true)

    tick(*) {
        if !active {
            return
        }
        try {
            EyedropperStep(&active, &waitRelease, &lastHex, &pickedCb, tick)
        } catch as e {
            ; any error cancels the eyedropper instead of firing every 16 ms forever
            active := false
            SetTimer(tick, 0)
            try SetEyedropperSystemCursor(false)
            ToolTip()
            try DebugLogEvent("Eyedropper error: " e.Message " (line " e.Line ")", "ERROR")
        }
    }
    SetTimer(tick, 16)
}

EyedropperStep(&active, &waitRelease, &lastHex, &pickedCb, tickFn) {
    lDown := GetKeyState("LButton", "P")
    rDown := GetKeyState("RButton", "P")
    escDown := GetKeyState("Escape", "P")

    if (rDown || escDown) {
        active := false
        SetTimer(tickFn, 0)
        SetEyedropperSystemCursor(false)
        ToolTip()
        return
    }

    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return
    }
    cx := NumGet(pt, 0, "Int")
    cy := NumGet(pt, 4, "Int")

    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    bgr := DllCall("GetPixel", "Ptr", hdc, "Int", cx, "Int", cy, "UInt")
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)

    if (bgr != 0xFFFFFFFF) {
        lastHex := Format("{:06X}", RgbToBgr(bgr & 0x00FFFFFF))
    }

    ; Keep tooltip pinned directly beside the cursor
    ToolTip("Eyedropper: #" (lastHex != "" ? lastHex : "------") "`nLeft-click to pick  •  Right-click / Esc to cancel", cx + 18, cy + 16)

    if waitRelease {
        if !lDown {
            waitRelease := false
        }
        return
    }

    if lDown {
        active := false
        SetTimer(tickFn, 0)
        SetEyedropperSystemCursor(false)
        ToolTip()
        KeyWait("LButton", "T1")
                if (lastHex != "") {
            cb := IsObject(pickedCb) ? pickedCb : ApplyCustomUiColor
            pickedHex := lastHex
            SetTimer(() => cb(pickedHex), -1)    ; apply after the timer thread has finished
        }
    }
}

; Windows color picker (ChooseColor)
; Windows color picker (ChooseColor). Returns "RRGGBB" or "" if cancelled.
PickColorDialog(startRgb) {
    global SettingsGui, ColorDialogOpen
    static custColors := Buffer(64, 0)
    cc := Buffer(A_PtrSize = 8 ? 72 : 36, 0)
    rgbOff := A_PtrSize * 3
    NumPut("UInt", cc.Size, cc, 0)
    NumPut("Ptr", IsObject(SettingsGui) ? SettingsGui.Hwnd : 0, cc, A_PtrSize)
    NumPut("UInt", RgbToBgr(startRgb), cc, rgbOff)
    NumPut("Ptr", custColors.Ptr, cc, rgbOff + A_PtrSize)
    NumPut("UInt", 0x3, cc, rgbOff + A_PtrSize * 2)          ; CC_RGBINIT | CC_FULLOPEN
    try ToolTip()
    ColorDialogOpen := true
    try {
        ok := DllCall("comdlg32\ChooseColorW", "Ptr", cc, "Int")
    } finally {
        ColorDialogOpen := false
    }
    if !ok {
        return ""
    }
    return Format("{:06X}", RgbToBgr(NumGet(cc, rgbOff, "UInt")))
}

PickCustomUiColor() {
    global UI_Custom_Color, ThemeBgRgb
    hex := PickColorDialog(RegExMatch(UI_Custom_Color, "i)^[0-9a-f]{6}$") ? Integer("0x" UI_Custom_Color) : ThemeBgRgb)
    if (hex != "") {
        ApplyCustomUiColor(hex)
    }
}

PickCustomAccentColor() {
    global UI_Accent_Color, ThemeAccentRgb
    start := RegExMatch(UI_Accent_Color, "i)^[0-9a-f]{6}$") ? Integer("0x" UI_Accent_Color) : (IsInteger(ThemeAccentRgb) ? ThemeAccentRgb : 0x0078D4)
    hex := PickColorDialog(start)
    if (hex != "") {
        ApplyAccentChoice("custom", hex)
    }
}

ApplyAccentChoice(mode, hex := "") {
    global UI_Accent_Mode, UI_Accent_Color
    UI_Accent_Mode := (mode = "custom" && RegExMatch(hex, "i)^[0-9a-f]{6}$")) ? "custom" : "windows"
    if (UI_Accent_Mode = "custom") {
        UI_Accent_Color := hex
    }
    ReapplyUiTheme()
    DebugLogEvent(UI_Accent_Mode = "custom" ? ("Accent color set to #" UI_Accent_Color) : "Accent color follows Windows")
}

ShowAccentMenu(ctrl) {
    global UI_Accent_Mode
    m := Menu()
    m.Add("Use Windows accent color", (*) => ApplyAccentChoice("windows"))
    m.Add("Choose custom accent...", (*) => PickCustomAccentColor())
    m.Add("Pick accent with eyedropper", (*) => StartColorEyedropper((hex) => ApplyAccentChoice("custom", hex)))
    m.Check(UI_Accent_Mode = "custom" ? "Choose custom accent..." : "Use Windows accent color")
    ctrl.GetPos(&cx, &cy, , &ch)
    m.Show(cx, cy + ch)
}

RgbToBgr(rgb) {
    return ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF)
}

MixRgb(a, b, t) {
    r  := Round(((a >> 16) & 0xFF) * (1 - t) + ((b >> 16) & 0xFF) * t)
    gr := Round(((a >> 8) & 0xFF) * (1 - t) + ((b >> 8) & 0xFF) * t)
    bl := Round((a & 0xFF) * (1 - t) + (b & 0xFF) * t)
    return (r << 16) | (gr << 8) | bl
}

; --- contrast helpers (WCAG relative luminance / contrast ratio) ---
LinearChannel(c) {
    c := c / 255
    return (c <= 0.03928) ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
}

RelLuminance(rgb) {
    return 0.2126 * LinearChannel((rgb >> 16) & 0xFF) + 0.7152 * LinearChannel((rgb >> 8) & 0xFF) + 0.0722 * LinearChannel(rgb & 0xFF)
}

ContrastRatio(a, b) {
    la := RelLuminance(a), lb := RelLuminance(b)
    return (Max(la, lb) + 0.05) / (Min(la, lb) + 0.05)
}

; Pushes fg lighter or darker (whichever helps) until it reaches minRatio against bg
EnsureContrast(fg, bg, minRatio := 3.0) {
    if (ContrastRatio(fg, bg) >= minRatio) {
        return fg
    }
    target := (RelLuminance(bg) < 0.179) ? 0xFFFFFF : 0x000000
    Loop 24 {
        fg := MixRgb(fg, target, 0.08)
        if (ContrastRatio(fg, bg) >= minRatio) {
            break
        }
    }
    return fg
}

; Palette for every window: plain Dark / Light preset, or a palette computed from the user's custom color.
RefreshThemeColors() {
    global UI_Dark_Mode, UI_Custom_Color, UI_Accent_Mode, UI_Accent_Color, UI_Backdrop, ThemeBackdropActive
    global ThemeBgRgb, ThemeSurfaceRgb, ThemeTextRgb, ThemeMutedRgb, ThemeDisabledRgb, ThemeBorderRgb, ThemeAccentRgb
    global themeBgBrush, themeSurfaceBrush

    if !(UI_Backdrop = "mica" || UI_Backdrop = "micaalt" || UI_Backdrop = "acrylic") {
        UI_Backdrop := "none"
    }
    ThemeBackdropActive := (UI_Backdrop != "none") && BackdropSupported()
if ThemeBackdropActive {
    UI_Dark_Mode := true    ; backdrop only reads well with light text, so Light mode is off while one is on
}

    ; with a backdrop on, the window background is the material itself, so the custom background color is kept in the
    ; settings but not used (Dark / Light mode decides the palette instead)
    if (!ThemeBackdropActive && RegExMatch(UI_Custom_Color, "i)^[0-9a-f]{6}$")) {
        bg := Integer("0x" UI_Custom_Color)
        UI_Dark_Mode := (RelLuminance(bg) < 0.179)          ; below this, white text has the better contrast
        text := UI_Dark_Mode ? 0xFFFFFF : 0x000000
        surface := MixRgb(bg, 0xFFFFFF, UI_Dark_Mode ? 0.10 : 0.55)   ; inputs / lists / group fills: lighter shade
        if (ContrastRatio(surface, bg) < 1.08) {                       ; near-white background: go darker instead
            surface := MixRgb(bg, 0x000000, 0.08)
        }
        if (ContrastRatio(text, surface) < 4.5) {                      ; mid-tone background: move away from the text color
            surface := MixRgb(bg, UI_Dark_Mode ? 0x000000 : 0xFFFFFF, 0.12)
        }
        ThemeBgRgb := bg
        ThemeSurfaceRgb := surface
    } else {
        if !ThemeBackdropActive {
            UI_Custom_Color := ""
        }
        if UI_Modern_Look {
            ThemeBgRgb := UI_Dark_Mode ? 0x17181C : 0xF2F3F7
            ThemeSurfaceRgb := UI_Dark_Mode ? 0x22242A : 0xFFFFFF
        } else {
            ThemeBgRgb := UI_Dark_Mode ? 0x1E1E1E : 0xF4F5F7
            ThemeSurfaceRgb := UI_Dark_Mode ? 0x282828 : 0xFFFFFF
        }
    }

    ThemeTextRgb     := UI_Dark_Mode ? 0xFFFFFF : 0x000000
    if (UI_Modern_Look && (UI_Custom_Color = "" || ThemeBackdropActive)) {
        ThemeTextRgb := UI_Dark_Mode ? 0xE9EAF0 : 0x1A1C22    ; slightly softer than pure white / black
    }
    if (ThemeBackdropActive && ThemeTextRgb = 0x000000) {
        ThemeTextRgb := 0x0A0A0A    ; pure black would be see-through on a backdrop
    }
    ThemeBorderRgb   := UI_Soft_Look ? EnsureContrast(MixRgb(ThemeBgRgb, ThemeTextRgb, 0.16), ThemeBgRgb, 1.25)
                                     : EnsureContrast(MixRgb(ThemeBgRgb, ThemeTextRgb, 0.30), ThemeBgRgb, 1.7)
    ThemeMutedRgb    := EnsureContrast(MixRgb(ThemeTextRgb, ThemeBgRgb, 0.28), ThemeSurfaceRgb, 4.5)
    ThemeDisabledRgb := MixRgb(ThemeTextRgb, ThemeBgRgb, 0.55)

    if (UI_Accent_Mode = "custom" && RegExMatch(UI_Accent_Color, "i)^[0-9a-f]{6}$")) {
        accent := Integer("0x" UI_Accent_Color)
    } else {
        accent := RgbToBgr(GetSystemAccentColorBGR())
    }
    ThemeAccentRgb := EnsureContrast(accent, ThemeBgRgb, 3.0)

    oldBg := IsSet(themeBgBrush) ? themeBgBrush : 0
    oldSurface := IsSet(themeSurfaceBrush) ? themeSurfaceBrush : 0
    themeBgBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(PaintBgRgb()), "Ptr")
    themeSurfaceBrush := DllCall("CreateSolidBrush", "UInt", RgbToBgr(ThemeSurfaceRgb), "Ptr")
    for br in [oldBg, oldSurface] {
        if br {
            try DllCall("DeleteObject", "Ptr", br)
        }
    }
}

; Windows paints the left "gutter" (tick / icon column) of themed popup menus itself and ignores the menu background colour.
; This turns the visual theme off for the tray popup window only, so the whole menu (gutter included) uses the custom colour.
StartTrayMenuThemeHook() {
    static hook := 0, cb := 0
    if hook {
        return
    }
    cb := CallbackCreate(TrayMenuPopupStartProc, , 7)
    ; EVENT_SYSTEM_MENUPOPUPSTART (0x6), out-of-context, this process only
    hook := DllCall("SetWinEventHook", "UInt", 0x6, "UInt", 0x6, "Ptr", 0, "Ptr", cb
        , "UInt", DllCall("GetCurrentProcessId"), "UInt", 0, "UInt", 0, "Ptr")
}

TrayMenuPopupStartProc(hHook, event, hwnd, idObject, idChild, idThread, eventTime) {
    global UI_Custom_Color
    if (UI_Custom_Color = "" || !hwnd) {
        return
    }
    buf := Buffer(64, 0)
    DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", buf.Ptr, "Int", 32)
    if (StrGet(buf, "UTF-16") != "#32768") {
        return
    }
    DllCall("uxtheme\SetWindowTheme", "Ptr", hwnd, "Str", "", "Str", "")
    DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0185)
}

; ==============================================================================
; TRAY MENU: CUSTOM DRAWING  [tray-draw]
; ==============================================================================
; Windows paints the left "gutter" (tick / icon column) of its popup menus itself and ignores the menu colour there, so with a
; custom colour the gutter stayed grey. With a custom colour set, every row and divider of the tray menu and its submenus is
; drawn by the script instead (WM_MEASUREITEM / WM_DRAWITEM), so the colour covers the whole menu.
; Switch it off with Tray_Menu_Custom_Draw := false near the top. Not tested on a live Windows session when written.
TrayOdActive() {
    global Tray_Menu_Custom_Draw, UI_Custom_Color
    return (Tray_Menu_Custom_Draw && UI_Custom_Color != "")
}

; Marks every row of the tray menu (and its submenus) as script-drawn. Rows that are already marked are skipped, so it can run again.
ApplyTrayMenuOwnerDraw() {
    if !TrayOdActive() {
        return
    }
    try TrayOdProcessMenu(A_TrayMenu.Handle)
}

TrayOdProcessMenu(hMenu) {
    global TrayOdTexts
    local count := DllCall("GetMenuItemCount", "Ptr", hMenu, "Int")
    local pSub := (A_PtrSize = 8) ? 24 : 20
    local pData := (A_PtrSize = 8) ? 48 : 32
    local pBmp := (A_PtrSize = 8) ? 72 : 44
    local pos, mii, fType, hSub, isSep, txt, buf, hbm
    Loop Max(0, count) {
        pos := A_Index - 1
        mii := Buffer((A_PtrSize = 8) ? 80 : 48, 0)    ; MENUITEMINFOW
        NumPut("UInt", mii.Size, mii, 0)
        NumPut("UInt", 0x1A7, mii, 4)                   ; MIIM_STATE | MIIM_ID | MIIM_SUBMENU | MIIM_DATA | MIIM_BITMAP | MIIM_FTYPE
        if !DllCall("GetMenuItemInfoW", "Ptr", hMenu, "UInt", pos, "Int", 1, "Ptr", mii) {
            continue
        }
        fType := NumGet(mii, 8, "UInt")
        hSub := NumGet(mii, pSub, "Ptr")
        if (fType & 0x100) {                            ; MFT_OWNERDRAW: already ours
            if hSub {
                TrayOdProcessMenu(hSub)
            }
            continue
        }
        isSep := !!(fType & 0x800)                      ; MFT_SEPARATOR
        txt := ""
        if !isSep {
            buf := Buffer(512, 0)
            DllCall("GetMenuStringW", "Ptr", hMenu, "UInt", pos, "Ptr", buf, "Int", 255, "UInt", 0x400)    ; MF_BYPOSITION
            txt := StrGet(buf, "UTF-16")
        }
        hbm := NumGet(mii, pBmp, "Ptr")
        TrayOdTexts.Push({ text: txt, sep: isSep, sub: !!hSub, bmp: (hbm > 11) ? hbm : 0 })    ; 1-11 and -1 are special menu bitmap codes
        NumPut("UInt", 0x120, mii, 4)                   ; MIIM_FTYPE | MIIM_DATA
        NumPut("UInt", fType | 0x100, mii, 8)
        NumPut("Ptr", TrayOdTexts.Length, mii, pData)
        DllCall("SetMenuItemInfoW", "Ptr", hMenu, "UInt", pos, "Int", 1, "Ptr", mii)
        if hSub {
            TrayOdProcessMenu(hSub)
        }
    }
}

TrayOdFont(kind := 0) {    ; 0 = normal, 1 = bold (the default item), 2 = symbols (tick, arrow)
    static fonts := Map()
    if !fonts.Has(kind) {
        h := -Round((kind = 2 ? 13 : 12) * A_ScreenDPI / 96)
        fonts[kind] := DllCall("CreateFontW", "Int", h, "Int", 0, "Int", 0, "Int", 0, "Int", (kind = 1) ? 700 : 400
            , "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0
            , "Str", (kind = 2) ? "Segoe UI Symbol" : "Segoe UI", "Ptr")
    }
    return fonts[kind]
}

TrayOdTextWidth(text) {
    local hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    local old := DllCall("SelectObject", "Ptr", hdc, "Ptr", TrayOdFont(1), "Ptr")    ; bold = widest, so the default item never clips
    local sz := Buffer(8, 0)
    DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", text, "Int", StrLen(text), "Ptr", sz)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", old)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    return NumGet(sz, 0, "Int")
}

; WM_MEASUREITEM: how big a tray menu row is
TrayOdMeasure(wParam, lParam, msg, hwnd) {
    global TrayOdTexts
    if (NumGet(lParam, 0, "UInt") != 1) {                ; ODT_MENU only
        return
    }
    idx := NumGet(lParam, (A_PtrSize = 8) ? 24 : 20, "UPtr")
    if (idx < 1 || idx > TrayOdTexts.Length) {
        return
    }
    it := TrayOdTexts[idx]
    sc := A_ScreenDPI / 96
    if it.sep {
        w := 10
        h := Round(9 * sc)
    } else {
        w := Round(36 * sc) + TrayOdTextWidth(it.text) + Round(34 * sc)    ; left tick / icon column + text + room for the submenu arrow
        h := Round(22 * sc)
    }
    NumPut("UInt", w, lParam, 12)
    NumPut("UInt", h, lParam, 16)
    return true
}

; WM_DRAWITEM: draws one tray menu row (background over the whole row, gutter included), tick, icon, text, submenu arrow, divider
TrayOdDraw(wParam, lParam, msg, hwnd) {
    global TrayOdTexts, ThemeBgRgb, ThemeTextRgb, ThemeDisabledRgb
    if (NumGet(lParam, 0, "UInt") != 1) {                ; ODT_MENU only
        return
    }
    is64 := (A_PtrSize = 8)
    idx := NumGet(lParam, is64 ? 56 : 44, "UPtr")
    if (idx < 1 || idx > TrayOdTexts.Length) {
        return
    }
    it := TrayOdTexts[idx]
    state := NumGet(lParam, 16, "UInt")
    hdc := NumGet(lParam, is64 ? 32 : 24, "Ptr")
    rc := lParam + (is64 ? 40 : 28)
    L := NumGet(rc, 0, "Int"), T := NumGet(rc, 4, "Int"), R := NumGet(rc, 8, "Int"), B := NumGet(rc, 12, "Int")
    sc := A_ScreenDPI / 96
    gutter := Round(36 * sc)
    disabled := !!(state & 0x6)                          ; ODS_GRAYED | ODS_DISABLED
    hot := (state & 0x1) && !disabled                    ; ODS_SELECTED
    dcBrush := DllCall("GetStockObject", "Int", 18, "Ptr")    ; DC_BRUSH

    ; whole row in the menu colour (this is what covers the left gutter)
    DllCall("SetDCBrushColor", "Ptr", hdc, "UInt", RgbToBgr(ThemeBgRgb))
    DllCall("FillRect", "Ptr", hdc, "Ptr", rc, "Ptr", dcBrush)

    if it.sep {
        r2 := Buffer(16, 0)
        y := T + (B - T) // 2
        NumPut("Int", L + Round(6 * sc), "Int", y, "Int", R - Round(6 * sc), "Int", y + 1, r2)
        DllCall("SetDCBrushColor", "Ptr", hdc, "UInt", RgbToBgr(BoxColor(0.2)))
        DllCall("FillRect", "Ptr", hdc, "Ptr", r2, "Ptr", dcBrush)
        return true
    }

    if hot {
        r2 := Buffer(16, 0)
        NumPut("Int", L + Round(4 * sc), "Int", T, "Int", R - Round(4 * sc), "Int", B, r2)
        DllCall("SetDCBrushColor", "Ptr", hdc, "UInt", RgbToBgr(BoxColor(0.16)))
        DllCall("FillRect", "Ptr", hdc, "Ptr", r2, "Ptr", dcBrush)
    }

    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(disabled ? ThemeDisabledRgb : ThemeTextRgb))

    ; icon (the pixel-refresh status circle) or tick, in the left column
    if it.bmp {
        try TrayOdDrawBitmap(hdc, it.bmp, L, T, gutter, B - T)
    } else if (state & 0x8) {                            ; ODS_CHECKED
        oldF := DllCall("SelectObject", "Ptr", hdc, "Ptr", TrayOdFont(2), "Ptr")
        r2 := Buffer(16, 0)
        NumPut("Int", L, "Int", T, "Int", L + gutter, "Int", B, r2)
        DllCall("DrawTextW", "Ptr", hdc, "Str", Chr(0x2713), "Int", -1, "Ptr", r2, "UInt", 0x825)    ; centred, single line, no prefix
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)
    }

    ; text (bold for the default item, which is "Settings")
    oldF := DllCall("SelectObject", "Ptr", hdc, "Ptr", TrayOdFont((state & 0x20) ? 1 : 0), "Ptr")    ; ODS_DEFAULT
    r2 := Buffer(16, 0)
    NumPut("Int", L + gutter, "Int", T, "Int", R - Round(26 * sc), "Int", B, r2)
    DllCall("DrawTextW", "Ptr", hdc, "Str", it.text, "Int", -1, "Ptr", r2, "UInt", 0x100024)    ; single line, v-centred, no underlined accelerators
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)

    ; submenu arrow on the right
    if it.sub {
        oldF := DllCall("SelectObject", "Ptr", hdc, "Ptr", TrayOdFont(2), "Ptr")
        r2 := Buffer(16, 0)
        NumPut("Int", R - Round(30 * sc), "Int", T, "Int", R - Round(10 * sc), "Int", B, r2)
        DllCall("DrawTextW", "Ptr", hdc, "Str", Chr(0x25B8), "Int", -1, "Ptr", r2, "UInt", 0x826)    ; right-aligned, v-centred, single line, no prefix
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldF)
    }
    return true
}

TrayOdDrawBitmap(hdc, hbm, x, y, w, h) {
    bm := Buffer((A_PtrSize = 8) ? 32 : 24, 0)
    if !DllCall("GetObjectW", "Ptr", hbm, "Int", bm.Size, "Ptr", bm) {
        return
    }
    bw := NumGet(bm, 4, "Int"), bh := NumGet(bm, 8, "Int"), bpp := NumGet(bm, 18, "UShort")
    mdc := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
    old := DllCall("SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
    dx := x + (w - bw) // 2
    dy := y + (h - bh) // 2
    if (bpp = 32) {
        DllCall("msimg32\AlphaBlend", "Ptr", hdc, "Int", dx, "Int", dy, "Int", bw, "Int", bh, "Ptr", mdc, "Int", 0, "Int", 0, "Int", bw, "Int", bh, "UInt", 0x01FF0000)
    } else {
        DllCall("BitBlt", "Ptr", hdc, "Int", dx, "Int", dy, "Int", bw, "Int", bh, "Ptr", mdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
    }
    DllCall("SelectObject", "Ptr", mdc, "Ptr", old)
    DllCall("DeleteDC", "Ptr", mdc)
}

; Best effort: paints the tray menu background with the custom color
ApplyTrayMenuColor() {
    global UI_Custom_Color, ThemeBgRgb
    static trayBrush := 0
    try {
        newBrush := (UI_Custom_Color != "") ? DllCall("CreateSolidBrush", "UInt", RgbToBgr(ThemeBgRgb), "Ptr") : 0
        mi := Buffer(A_PtrSize = 8 ? 40 : 28, 0)
        NumPut("UInt", mi.Size, mi, 0)
        NumPut("UInt", 0x80000002, mi, 4)                    ; MIM_BACKGROUND | MIM_APPLYTOSUBMENUS
        NumPut("Ptr", newBrush, mi, 16)
        DllCall("SetMenuInfo", "Ptr", A_TrayMenu.Handle, "Ptr", mi)
        if trayBrush {
            DllCall("DeleteObject", "Ptr", trayBrush)
        }
        trayBrush := newBrush
        StartTrayMenuThemeHook()
    }
}

ToggleActiveHdrSdrSwitch(*) {
    global SettingsGui
    nowHdr := SetWindowsPrimaryHdrState(!QueryWindowsPrimaryHdrState())
    SaveSettingsToScript()
    SetupTrayMenu()
    SyncLiveHdrIndicators()
    if IsObject(SettingsGui) {
        BackdropCheckMonitorNow(SettingsGui.Hwnd, true)
    }
    RefreshStatsGuiFields()
    return nowHdr
}

ToggleHdrSdrMode(*) {
    global OLED_HDR_SDR_Mode_Enabled, lastHdrCheckTick
    OLED_HDR_SDR_Mode_Enabled := !OLED_HDR_SDR_Mode_Enabled
    lastHdrCheckTick := 0
    SaveSettingsToScript()
    SetupTrayMenu()
    RefreshStatsGuiFields()
}
SyncSettingsLiveRefreshTimer(*) {
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
    global SettingsGui, CareUiRefs, oledActiveMsSinceRefresh
    if (!IsObject(SettingsGui) || !CareUiRefs.Has("hoursTxt") || !IsObject(CareUiRefs["hoursTxt"])) {
        SetTimer(SyncSettingsLiveRefreshTimer, 0)
        return
    }
    try {
    }
    try {
        CareUiRefs["hoursTxt"].Text := "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh)
    }
}

CloseSettingsGui(*) {
    BrowserTabClosed()
    try NeverDim.CloseDlg()
    global SettingsGui, SettingsTabsCtrl, SettingsTabDefaultBanner, SettingsTabTipMap, GroupTitleTips, HdrSwitchMap, CareUiRefs
    global SettingsApplyBtn, SettingsHintCtrl, SettingsLastBannerText, isDraggingTrayRow, dragTraySourceRow, lastHoveredKey
    global LiveStatusRefs, lastIconEnforceTick, LiveCountdownRedMap, LiveMutedMap, DebugLogChkCtrl
    DebugLogChkCtrl := ""
    StopLiveStatusTimer()
    SetTimer(StatsTabLiveTick, 0)
    SetTimer(SyncLiveHdrIndicators, 0)
    SetTimer(SyncSettingsLiveRefreshTimer, 0)
    if isDraggingTrayRow {
        DllCall("ReleaseCapture")
    }
    SetTrayDropHighlight(0)
    isDraggingTrayRow := false
    dragTraySourceRow := 0
    lastHoveredKey := ""
    GroupTitleTips := []
    LiveStatusRefs := []
    LiveCountdownRedMap := Map()
    LiveMutedMap := Map()
    HdrSwitchMap := Map()
    CareUiRefs := Map()
    SettingsTabsCtrl := ""
    SettingsTabDefaultBanner := Map()
    SettingsTabTipMap := Map()
  ZoneDimming.DiscardDraft()
  PanelZones.DiscardDraft()
  TaskbarDimming.DiscardDraft()
    SettingsApplyBtn := ""
    SettingsHintCtrl := ""
    SettingsLastBannerText := ""
    ToolTip()
    if IsObject(SettingsGui) {
BackdropSetCachedMode(SettingsGui.Hwnd, "")
        try SettingsGui.Destroy()
    }
    SettingsGui := ""
    global HoverTipMap
    deadTips := []
    for h, _ in HoverTipMap {
        if !DllCall("IsWindow", "Ptr", h) {
            deadTips.Push(h)
        }
    }
    for h in deadTips {
        HoverTipMap.Delete(h)
    }
    ; [hide-fix-4] Closing the window hands focus back to the desktop. Re-assert the hidden cursor / desktop icons right away
    ; instead of waiting for the next timer tick.
    try {
        UpdateCursorVisibility()
        lastIconEnforceTick := 0
        EnforceDesktopIconAlpha()
    }
}

; GUI -> logic: Apply / OK handler. Storing the values: SettingsStore.ahk
CommitSettingsFromGui(
    closeAfter,
    darkMode, debugLog, debugLogPath,
    priAuto, hdrSdrMode, compAutoSdr, activeHdr, priDark, priHdrDark, priFade,
    refreshRem, refreshDays, refreshHours, refreshMins,
    popupMon, alertStyle, popupSound,
    dimSound, wakeSound, soundVolStep,
    sdrDesk, sdrNorm, sdrComp, sdrPause,
    hdrDesk, hdrNorm, hdrComp, hdrPause,
   extraMonTabCtrls,
    deskHide, cursorHide, deskIdle, iconFade,
    startWin, startMin, tbarAutoHide,
    compList, exclList, trayItemsDraft, hkControlsMap,
    mediaList?, browserList?, hideTray?
) {
    global Desktop_Hide_Enabled, Desktop_Idle_Sec, Icon_Fade_Ms, Start_With_Windows, Start_Minimized, Hide_Tray_Icon
    global Taskbar_AutoHide_Enabled
    global UI_Dark_Mode, Debug_Log_Enabled, Debug_Log_Path, DefaultDebugLogPath, SettingsTabsCtrl
    global Primary_Auto_Enabled, OLED_HDR_SDR_Mode_Enabled, Comp_Game_Auto_SDR_Enabled, Active_HDR_Mode, cachedHdrState, lastHdrCheckTick
    global Primary_Dim_Percent, Primary_HDR_Dim_Percent, Primary_Dim_Alpha, Primary_HDR_Dim_Alpha, Primary_Fade_Ms
    global OLED_Refresh_Reminder_Enabled, OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    global OLED_Refresh_Popup_Monitor, OLED_Refresh_Alert_Style, OLED_Refresh_Popup_Sound
    global Dim_Sound_Enabled, Wake_Sound_Enabled, Dim_Sound_Name, Wake_Sound_Name, Sound_Volume_Step
    global Primary_SDR_Desktop_Sec, Primary_SDR_Normal_Sec, Primary_SDR_Comp_Sec, Primary_SDR_Paused_Sec
    global Primary_HDR_Desktop_Sec, Primary_HDR_Normal_Sec, Primary_HDR_Comp_Sec, Primary_HDR_Paused_Sec
    global Extra_Auto_Enabled, Extra_HDR_SDR_Mode_Enabled, Extra_Comp_Game_Auto_SDR
    global Extra_Dim_Percent, Extra_HDR_Dim_Percent, Extra_Dim_Alpha, Extra_HDR_Dim_Alpha, Extra_Fade_Ms
    global Extra_SDR_Desktop_Sec, Extra_SDR_Normal_Sec, Extra_SDR_Comp_Sec, Extra_SDR_Paused_Sec
    global Extra_HDR_Desktop_Sec, Extra_HDR_Normal_Sec, Extra_HDR_Comp_Sec, Extra_HDR_Paused_Sec
    global Comp_Games_List, Excluded_Processes_List, TrayMenuItems, Tray_Menu_Config, lastCompCheckTick, lastExcludedCheckTick
    global Media_Players_List, Browsers_List
    global isAutoPrimaryDimmed, isManualBlackoutOn, isManualPrimaryDimOn, isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet
    global ThemeRebuilding

    savedTab := 1
    if IsObject(SettingsTabsCtrl) {
        try savedTab := SettingsTabsCtrl.Value
    }

    prevDark := UI_Dark_Mode
    UI_Dark_Mode := !!darkMode    
    Debug_Log_Enabled := !!debugLog
    cleanLogPath := Trim(debugLogPath)
    Debug_Log_Path := (cleanLogPath = "" || StrLower(cleanLogPath) = StrLower(DefaultDebugLogPath)) ? "" : cleanLogPath
    ApplyMenuTheme(UI_Dark_Mode)

    Primary_Auto_Enabled          := !!priAuto
    OLED_HDR_SDR_Mode_Enabled     := !!hdrSdrMode
    Comp_Game_Auto_SDR_Enabled    := !!compAutoSdr
    Active_HDR_Mode               := !!activeHdr
    cachedHdrState                := Active_HDR_Mode
    lastHdrCheckTick              := A_TickCount

    Primary_Dim_Percent           := Max(0, Min(100, Integer(priDark)))
    Primary_HDR_Dim_Percent       := Max(0, Min(100, Integer(priHdrDark)))
    Primary_Dim_Alpha             := Round(Primary_Dim_Percent * 2.55)
    Primary_HDR_Dim_Alpha         := Round(Primary_HDR_Dim_Percent * 2.55)
    Primary_Fade_Ms               := Max(0, Min(2000, Integer(priFade)))

    OLED_Refresh_Reminder_Enabled := !!refreshRem
    OLED_Refresh_Reminder_Days    := IsNumber(refreshDays)   ? Max(0, Min(365, Integer(refreshDays))) : 0
    OLED_Refresh_Reminder_Hours   := IsNumber(refreshHours)  ? Max(0, Min(23, Integer(refreshHours))) : 1
    OLED_Refresh_Reminder_Minutes := IsNumber(refreshMins)   ? Max(0, Min(59, Integer(refreshMins))) : 30
    OLED_Refresh_Popup_Monitor    := IsNumber(popupMon)      ? Max(1, Min(5, Integer(popupMon)))      : 1
    OLED_Refresh_Alert_Style      := (alertStyle = "Notification") ? "Notification" : "Popup"
    OLED_Refresh_Popup_Sound      := (popupSound != "") ? popupSound : "None"

    Dim_Sound_Enabled             := !!dimSound
    Wake_Sound_Enabled            := !!wakeSound
    Sound_Volume_Step             := IsNumber(soundVolStep) ? Max(0, Min(3, Integer(soundVolStep))) : 2

    Primary_SDR_Desktop_Sec       := BrowserNum(sdrDesk,  23, 0, 3600)
    Primary_SDR_Normal_Sec        := BrowserNum(sdrNorm,  35, 0, 3600)
    Primary_SDR_Comp_Sec          := BrowserNum(sdrComp,  45, 0, 3600)
    Primary_SDR_Paused_Sec        := BrowserNum(sdrPause, 10, 0, 3600)
    Primary_HDR_Desktop_Sec       := BrowserNum(hdrDesk,  15, 0, 3600)
    Primary_HDR_Normal_Sec        := BrowserNum(hdrNorm,  23, 0, 3600)
    Primary_HDR_Comp_Sec          := BrowserNum(hdrComp,  23, 0, 3600)
    Primary_HDR_Paused_Sec        := BrowserNum(hdrPause, 10, 0, 3600)

    for mIdx, mc in extraMonTabCtrls {
        SetExtraMonSetting(mIdx, "Auto",          mc.chkAuto.Value)
        SetWakeMode(mIdx, mc.ddlWake.Value)
        SetWakeAllMonitors(mc.chkWakeAll.Value)
        SetGentleDim(mIdx, mc.chkGentle.Value)
        SetExtraMonSetting(mIdx, "HdrSdrMode",    mc.chkHdrSdr.Value)
        SetExtraMonSetting(mIdx, "CompAutoSdr",   mc.chkCompSdr.Value)
        SetExtraMonSetting(mIdx, "DimPercent",    mc.sldDark.Value)
        SetExtraMonSetting(mIdx, "HdrDimPercent", mc.sldHdrDark.Value)
        SetExtraMonSetting(mIdx, "FadeMs",        mc.sldFade.Value)
        SetExtraMonSetting(mIdx, "SdrDesk",       IsNumber(mc.edtSdrDesk.Value)  ? mc.edtSdrDesk.Value  : 15)
        SetExtraMonSetting(mIdx, "SdrNorm",       IsNumber(mc.edtSdrNorm.Value)  ? mc.edtSdrNorm.Value  : 5)
        SetExtraMonSetting(mIdx, "SdrComp",       IsNumber(mc.edtSdrComp.Value)  ? mc.edtSdrComp.Value  : 5)
        SetExtraMonSetting(mIdx, "SdrPause",      IsNumber(mc.edtSdrPause.Value) ? mc.edtSdrPause.Value : 10)
        SetExtraMonSetting(mIdx, "HdrDesk",       IsNumber(mc.edtHdrDesk.Value)  ? mc.edtHdrDesk.Value  : 15)
        SetExtraMonSetting(mIdx, "HdrNorm",       IsNumber(mc.edtHdrNorm.Value)  ? mc.edtHdrNorm.Value  : 5)
        SetExtraMonSetting(mIdx, "HdrComp",       IsNumber(mc.edtHdrComp.Value)  ? mc.edtHdrComp.Value  : 5)
        SetExtraMonSetting(mIdx, "HdrPause",      IsNumber(mc.edtHdrPause.Value) ? mc.edtHdrPause.Value : 10)
    }

Desktop_Hide_Enabled          := !!deskHide
    SetCursorHideEnabled(!!cursorHide)
    Desktop_Idle_Sec              := BrowserNum(deskIdle, 5, 0, 3600)
    Icon_Fade_Ms                  := Max(0, Min(2000, Integer(iconFade)))
    Start_With_Windows            := !!startWin
    Start_Minimized               := !!startMin
    if IsSet(hideTray) {
        Hide_Tray_Icon            := !!hideTray    ; [hide-tray] applied by RegisterUtilityHotkeys (CommitUtilityHotkeys below)
    }
       wasTbarAutoHide := Taskbar_AutoHide_Enabled
    Taskbar_AutoHide_Enabled      := !!tbarAutoHide
    SyncStartupRegistry(Start_With_Windows)
    SyncWindowsTaskbarAutoHide(PresetTaskbarTarget())
    ; Unticking the box must always bring the taskbar back, even if the script did not turn auto-hide on itself
    if (wasTbarAutoHide && !Taskbar_AutoHide_Enabled && !PresetTaskbarTarget() && QueryWindowsTaskbarAutoHide()) {
        SetWindowsTaskbarAutoHide(false)
    }

    Comp_Games_List               := Trim(StrReplace(StrReplace(compList, "`r", ""), "`n", " "))
    lastCompCheckTick             := 0
    ParseCompGamesList()

    Excluded_Processes_List       := Trim(StrReplace(StrReplace(exclList, "`r", ""), "`n", " "))
    lastExcludedCheckTick         := 0
    ParseExcludedProcessesList()

    if (IsSet(mediaList) && IsSet(browserList)) {
        Media_Players_List        := CleanExeList(mediaList)
        Browsers_List             := CleanExeList(browserList)
        ParseMediaBrowserLists()
    }

    for mIdx, hkCtrl in hkControlsMap {
        SetMonitorHotkeyVar(mIdx, hkCtrl.Value)
    }
    CommitUtilityHotkeys()
    RegisterAllMonitorHotkeys()    ; after the utility values are stored: it also registers the Toggle All Monitors key

    TrayMenuItems := CloneTrayItems(trayItemsDraft)
    Tray_Menu_Config := SerializeTrayItems(TrayMenuItems)

    DebugLogEvent("Apply step 1/6: saving settings to script", "DEBUG")
    SaveSettingsToScript()
    DebugLogEvent("Apply step 2/6: saving presets", "DEBUG")
    SavePresetsToIni()
    DebugLogEvent("Apply step 3/6: applying automation changes", "DEBUG")
    try ApplyAutomationChanges()
    DebugLogEvent("Apply step 4/6: saving OLED care state", "DEBUG")
    SaveOledCareState()
    UpdateTrayRefreshVisuals()    ; [flicker-fix] not forced: the tray icon is only reset when its state really changed
    DebugLogEvent("Apply step 5/6: rebuilding tray menu", "DEBUG")
    SetupTrayMenu()
    DebugLogEvent("Apply step 6/6: resetting idle timers", "DEBUG")
    ResetAllIdleTimers()
    DebugLogEvent("Settings saved - Monitor 1 auto-dim " OnOff(Primary_Auto_Enabled) ", other monitors auto-dim " OnOff(IsAnyExtraMonAutoEnabled()) ", theme " (UI_Custom_Color != "" ? ("custom #" UI_Custom_Color) : (UI_Dark_Mode ? "dark" : "light")))

    activePrimaryAlphaCap := GetActivePrimaryDimAlpha()
    if (!isManualBlackoutOn) {
        if (isAutoPrimaryDimmed || isManualPrimaryDimOn) {
            StartPrimaryOverlayFade(activePrimaryAlphaCap)
        }
    }
        if (!Cursor_Hide_Enabled) {
        SetCursorIdleHidden(false)
    }
    if (!Desktop_Hide_Enabled) {
        SetDesktopIconsTarget(true)
    }
    activeExtraAlphaCap := GetActiveExtraDimAlpha()
    if ((!IsAnyExtraMonAutoEnabled() || activeExtraAlphaCap = 0) && isAutoExtraDimmed && manualExtraMonSet.Count = 0) {
        isAutoExtraDimmed := false
        StartExtraFade(0)
    } else if (isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0) {
        StartExtraFade(activeExtraAlphaCap)
    }
    UpdateCursorVisibility()

    if closeAfter {
        PulseApplyButton()
        SetTimer(CloseSettingsGuiFaded, -200)    ; let the "saved" pulse show, then fade out
    } else if (prevDark != UI_Dark_Mode) {
        ; [flicker-fix] same no-fade rebuild as the live theme toggle (a window faded in from alpha 0 pops its contents in late)
        ThemeRebuilding := true
        try {
            CloseSettingsGui()
            OpenSettingsGui(savedTab)
        } finally {
            ThemeRebuilding := false
        }
        SetTimer(RepaintThemedWindows, -80)
    } else {
        ; [flicker-fix] Only the Apply button changes state here; repainting the whole window caused a visible flash.
        SetSettingsClean()
        PulseApplyButton()
    }
}

RepaintSettingsGui() {
    global SettingsGui
    if !IsObject(SettingsGui) {
        return
    }
    try {
        DllCall("RedrawWindow", "Ptr", SettingsGui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0181)          ; INVALIDATE|ALLCHILDREN|UPDATENOW (no erase flicker)
    }
}

; ==============================================================================
; SETTINGS BACKUP (General tab): open the config folder, back up, restore
; ==============================================================================
GetSettingsBackupDirs() {
    global ConfigDir
    return [["config", ConfigDir]]
}

OpenSettingsFolder() {
    global IniPath
    SplitPath(IniPath, , &iniDir)
    if !DirExist(iniDir) {
        try DirCreate(iniDir)
    }
    try Run('explorer.exe "' iniDir '"')
}

; Copies the script (it stores most settings inside itself) and every .ini into backups\Backup <date time>.
; Returns the new backup folder, or "" if it failed.
BackupSettingsNow(quiet := false, tag := "") {
    root := A_ScriptDir "\backups"
    dest := root "\Backup " FormatTime(, "yyyy-MM-dd HHmmss") tag
    count := 0
    try {
        DirCreate(dest)
        if (!A_IsCompiled && SETTINGS_IN_SCRIPT && FileExist(A_ScriptFullPath)) {
            FileCopy(A_ScriptFullPath, dest "\" A_ScriptName, 1)
            count += 1
        }
        for spec in GetSettingsBackupDirs() {
            if !DirExist(spec[2]) {
                continue
            }
            DirCreate(dest "\" spec[1])
            Loop Files, spec[2] "\*.ini" {
                FileCopy(A_LoopFilePath, dest "\" spec[1] "\" A_LoopFileName, 1)
                count += 1
            }
        }
    } catch as err {
        MsgBox("Backup failed:`n" err.Message, "Settings Backup", "Icon!")
        return ""
    }
    if !quiet {
        MsgBox("Backed up " count " file(s) to:`n" dest, "Settings Backup", "Iconi")
    }
    return dest
}

RestoreSettingsBackup() {
    global ConfigDir
    root := A_ScriptDir "\backups"
    try DirCreate(root)
    picked := DirSelect("*" root, 0, "Pick a backup folder to restore")
    if (picked = "") {
        return
    }
    picked := RTrim(picked, "\")
    scriptSrc := picked "\" A_ScriptName
    hasScript := (!A_IsCompiled && SETTINGS_IN_SCRIPT && FileExist(scriptSrc))
    hasIni := false
    specs := GetSettingsBackupDirs()
    specs.Push(["data-config", ConfigDir])   ; backups made by older versions used this folder name
    for spec in specs {
        if DirExist(picked "\" spec[1]) {
            hasIni := true
        }
    }
    if (!hasScript && !hasIni) {
        MsgBox("That folder doesn't look like an OLED Engine backup.", "Restore Backup", "Icon!")
        return
    }
    ask := "Restore settings from:`n" picked "`n`nThis replaces your current settings files"
        . (hasScript ? " and the script file" : "") ", then reloads OLED Engine."
        . "`nA safety copy of your current settings is made first."
    if (MsgBox(ask, "Restore Backup", "YesNo Icon?") != "Yes") {
        return
    }
    if (BackupSettingsNow(true, " (before restore)") = "") {
        return
    }
    try {
        for spec in specs {
            srcDir := picked "\" spec[1]
            if !DirExist(srcDir) {
                continue
            }
            DirCreate(spec[2])
            Loop Files, srcDir "\*.ini" {
                FileCopy(A_LoopFilePath, spec[2] "\" A_LoopFileName, 1)
            }
        }
        if hasScript {
            FileCopy(scriptSrc, A_ScriptFullPath, 1)
        }
    } catch as err {
        MsgBox("Restore failed part-way:`n" err.Message "`n`nYour previous settings were saved in the 'backups' folder (marked 'before restore').", "Restore Backup", "Icon!")
        return
    }
    Reload()
}

GetTrayItemMenuLabel(id) {
    global OLED_HDR_SDR_Mode_Enabled, Active_HDR_Mode, Mon1_Hotkey, Mon2_Hotkey
    switch id {
        case "hdr_toggle":
            return Active_HDR_Mode ? "Switch to SDR Mode" : "Switch to HDR Mode"
        case "hdr_sdr":
            return OLED_HDR_SDR_Mode_Enabled ? "Use Unified Profile" : "Use Separate HDR / SDR Profiles"
        case "refresh":
            return "Mark Pixel Refreshed"
        case "pause":
            return "Pause Dimming"
        case "auto_dim":
            return "Auto Dim (manual dim only when off)"
        case "blackout":
            hkDisp := FormatHotkeyForDisplay(Mon1_Hotkey)
            return (hkDisp != "") ? ("Dim / Blackout Monitor 1 (" hkDisp ")") : "Dim / Blackout Monitor 1"
        case "sec_dim":
            extras := GetExtraMonitorIndices()
            return GetExtraMonTrayLabel(extras.Length ? extras[1] : 2)
        case "desk_hide":
            return "Hide Cursor && Desktop Icons"
        case "presets":
            return "Presets"
        case "edit":
            return "Edit Script"
        case "reload":
            return "Reload Script"
        default:
            return id
    }
}

GetTrayItemDisplayName(id) {
    global Active_HDR_Mode
    name := StrReplace(GetTrayItemMenuLabel(id), "&&", "&")
    ; the real tray menu shows the current HDR / SDR state after this item, so the table does too
    if (id = "hdr_toggle") {
        name .= "  -  " (Active_HDR_Mode ? "HDR on" : "SDR on")
    }
    ; one tray row per extra monitor, so the table names the whole range instead of "2+"
    if (id = "sec_dim") {
        extras := GetExtraMonitorIndices()
        if (extras.Length > 1) {
            name := "Dim / Blackout Monitors " extras[1] "-" extras[extras.Length]
        } else {
            name := "Dim / Blackout Monitor " (extras.Length ? extras[1] : 2)
        }
    }
    return name
}

GetSafePopupMonitorWorkArea(targetMonIdx) {
    monCount := GetDetectedMonitorCount()
    priIdx := MonitorGetPrimary()

    ; Primary: requested monitor (1-5)
    if (targetMonIdx >= 1 && targetMonIdx <= monCount) {
        try {
            MonitorGetWorkArea(targetMonIdx, &wL, &wT, &wR, &wB)
            if (wR > wL && wB > wT) {
                return { ok: true, monIdx: targetMonIdx, fallback: false, l: wL, t: wT, r: wR, b: wB }
            }
        }
    }

    ; Backup 1: revert to main/primary monitor if selected monitor disconnected
    try {
        MonitorGetWorkArea(priIdx, &wL, &wT, &wR, &wB)
        if (wR > wL && wB > wT) {
            return { ok: true, monIdx: priIdx, fallback: true, l: wL, t: wT, r: wR, b: wB }
        }
    }

    ; Backup 2: virtual screen bounds fallback
    return { ok: false, monIdx: priIdx, fallback: true, l: 0, t: 0, r: A_ScreenWidth, b: A_ScreenHeight }
}

CloseRefreshPromptGui(*) {
    global RefreshPromptGui, lastHoveredKey
    lastHoveredKey := ""
    ToolTip()
    if IsObject(RefreshPromptGui) {
        try RefreshPromptGui.Destroy()
    }
    RefreshPromptGui := ""
}

; GUI -> logic: pixel-refresh popup window. Timing / when it fires: OledCare.ahk
ShowRefreshReminderPopup() {
    global RefreshPromptGui, UI_Dark_Mode, oledActiveMsSinceRefresh, OLED_Refresh_Popup_Sound, OLED_Refresh_Popup_Monitor

    if IsObject(RefreshPromptGui) {
        try {
            area := GetSafePopupMonitorWorkArea(OLED_Refresh_Popup_Monitor)
            WinGetPos(, , &gw, &gh, RefreshPromptGui.Hwnd)
            if (area.ok && gw > 0 && gh > 0) {
                px := Max(area.l, Min(area.r - gw, area.l + ((area.r - area.l - gw) // 2)))
                py := Max(area.t, Min(area.b - gh, area.t + ((area.b - area.t - gh) // 2)))
                RefreshPromptGui.Show("x" px " y" py " NoActivate")
            } else {
                RefreshPromptGui.Show("AutoSize Center NoActivate")
            }
            PlaySoundByName(OLED_Refresh_Popup_Sound)
            return
        }
    }

    area := GetSafePopupMonitorWorkArea(OLED_Refresh_Popup_Monitor)
    g := Gui("+AlwaysOnTop +ToolWindow -MinimizeBox -DPIScale", "! Pixel Refresh Reminder")
    ApplyGuiTheme(g, UI_Dark_Mode)
    g.MarginX := 16
    g.MarginY := 14

    AddSectionBox(g, 16, 14, 360, 84, "!  Manual OSD Pixel Refresh Due", UI_Dark_Mode)
    fbNote := area.fallback ? "`n(Monitor " OLED_Refresh_Popup_Monitor " disconnected — shown on Monitor " area.monIdx ")" : ""
    txtMsg := g.AddText("x28 y36 w336", "Active time: " FormatDuration(oledActiveMsSinceRefresh) " (target: " FormatRefreshIntervalLabel() ").`nRun a manual pixel refresh in your monitor OSD." fbNote)
    StyleControlTheme(txtMsg, UI_Dark_Mode)

    btnReset := g.AddButton("x16 y110 w164 h28", "Mark Pixel Refreshed")
    btnLater := g.AddButton("x+10 yp w96 h28 Default", "Dismiss")
    StyleControlTheme(btnReset, UI_Dark_Mode)
    StyleControlTheme(btnLater, UI_Dark_Mode)

    RegisterTip(btnReset, "Click this AFTER you have run the pixel refresh from your monitor's own menu. It sets the active-time counter back to zero and clears the reminder.")
    RegisterTip(btnLater, "Hides this reminder for now. If a refresh is still due you will be reminded again in about 15 minutes.")
    btnReset.OnEvent("Click", (*) => (MarkPixelRefreshed(), CloseRefreshPromptGui()))
    btnLater.OnEvent("Click", CloseRefreshPromptGui)
    g.OnEvent("Close", CloseRefreshPromptGui)
    g.OnEvent("Escape", CloseRefreshPromptGui)

    RefreshPromptGui := g
    SetTimer(PollHoverTooltip, 80)
    g.Show("AutoSize Hide")
    WinGetPos(, , &gw, &gh, g.Hwnd)
    if (area.ok && gw > 0 && gh > 0) {
        px := Max(area.l, Min(area.r - gw, area.l + ((area.r - area.l - gw) // 2)))
        py := Max(area.t, Min(area.b - gh, area.t + ((area.b - area.t - gh) // 2)))
        ShowWithFade(g, "x" px " y" py " NoActivate")
    } else {
        ShowWithFade(g, "AutoSize Center NoActivate")
    }
    PlaySoundByName(OLED_Refresh_Popup_Sound)
}

; ==============================================================================
; 6. WINDOWS HDR STATE / TOGGLE (STRICT CAPABILITY CHECK) & CONTEXT DETECTION
; ==============================================================================
;   -> this section now lives in: scripts\HdrControl.ahk, scripts\WindowContext.ahk, scripts\DimLevels.ahk
; ==============================================================================
; 7. OLED CARE STATE & STATS PERSISTENCE / POPUP
; ==============================================================================
UpdateOledCareAlertUi() {
    global CareUiRefs, CareTabIdx, SettingsGui, SettingsTabsCtrl, UI_Dark_Mode, oledActiveMsSinceRefresh
    st := GetOledRefreshStatus()
    isAlert := (st.state >= 1)

    ; Tab caption: "! OLED Care" when due / overdue
    try {
        if (IsObject(SettingsGui) && IsObject(SettingsTabsCtrl) && CareTabIdx > 0) {
            SetTabItemText(SettingsTabsCtrl.Hwnd, CareTabIdx - 1, isAlert ? "! OLED Care" : "OLED Care")
            NavRail.SetAlert(CareTabIdx, isAlert)    ; [fork] red dot in the menu
        }
    }

    ; Section header
    try {
        if (CareUiRefs.Has("box") && IsObject(CareUiRefs["box"])) {
            ; group-box title is intentionally static: rewriting it wipes the controls drawn inside it
        }
    }
    try {
        if (CareUiRefs.Has("secBang") && IsObject(CareUiRefs["secBang"])) {
            CareUiRefs["secBang"].Text := isAlert ? "!" : ""
        }
    }

    ; Mark Pixel Refreshed button + side note
    try {
        if (CareUiRefs.Has("btn") && IsObject(CareUiRefs["btn"])) {
            newBtnTxt := isAlert ? "[!] Mark Pixel Refreshed" : "Mark Pixel Refreshed"
            if (CareUiRefs["btn"].Text != newBtnTxt) {
                CareUiRefs["btn"].Text := newBtnTxt
            }
            if isAlert {
                CareUiRefs["btn"].SetFont("s9.5 bold cFF3B30", "Segoe UI")
            } else {
                CareUiRefs["btn"].SetFont("s9.5 norm " (UI_Dark_Mode ? "cFFFFFF" : "c000000"), "Segoe UI")
            }
        }
    }
    try {
        if (CareUiRefs.Has("btnBang") && IsObject(CareUiRefs["btnBang"])) {
            CareUiRefs["btnBang"].Text := isAlert ? "! Pixel refresh is due" : ""
        }
    }
   try {
        if (CareUiRefs.Has("hoursTxt") && IsObject(CareUiRefs["hoursTxt"])) {
            CareUiRefs["hoursTxt"].Text := "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh)
        }
    }
}

SetTabItemText(hTab, idx0, text) {
    static lastText := Map()
    key := hTab "_" idx0
    if (lastText.Has(key) && lastText[key] = text) {
        return
    }
    lastText[key] := text
    ; TCM_SETITEMW with TCIF_TEXT
    tci := Buffer(A_PtrSize = 8 ? 40 : 28, 0)
    NumPut("UInt", 0x0001, tci, 0)
    NumPut("Ptr", StrPtr(text), tci, A_PtrSize = 8 ? 16 : 12)
    DllCall("SendMessageW", "Ptr", hTab, "UInt", 0x133D, "Ptr", idx0, "Ptr", tci.Ptr, "Ptr")
    DllCall("InvalidateRect", "Ptr", hTab, "Ptr", 0, "Int", 0)
}

; GUI -> logic: Stats window. Numbers come from OledCare.ahk
ShowOledCareStatus(*) {
    global StatsPromptGui, StatsTimerActive, UI_Dark_Mode, oledActiveMsSinceRefresh, scriptStartTick
    global primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers

    if IsObject(StatsPromptGui) {
        try {
            RefreshStatsGuiFields()
            StatsPromptGui.gui.Show()
            return
        }
    }

    monCount := GetDetectedMonitorCount()
    priIdx := MonitorGetPrimary()
    priInfo := GetMonitorHoverInfo(priIdx)

    g := Gui("+AlwaysOnTop +ToolWindow -MinimizeBox -DPIScale", "Stats")
    ApplyGuiTheme(g, UI_Dark_Mode)
    g.MarginX := 16
    g.MarginY := 14

    boxPri := AddSectionBox(g, 16, 14, 412, 134, "Monitor 1 Stats", UI_Dark_Mode)
    RegisterGroupTitleTip(boxPri, 150, priInfo)
    txtPriLine1 := g.AddText("x28 y36 w388 +0x100", "Dimmed / Blackout: " FormatDuration(primaryDimmedMs) "  |  Active: " FormatDuration(primaryUndimmedMs))
    txtPriLine2 := g.AddText("x28 y58 w388 +0x100", "Dim / Blackout Triggers: " primaryDimBlackoutTriggers "  |  Wakes: " primaryWakeCount)
    txtPriLine3 := g.AddText("x28 y80 w388 +0x100", "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh))
    txtPriLine4 := g.AddText("x28 y102 w260 +0x100", "Session uptime: " FormatDuration(A_TickCount - scriptStartTick))
    btnResetPri := g.AddButton("x304 y114 w112 h24", "Reset Monitor 1")

    extraTitle := (monCount <= 1) ? "Additional Monitors Stats" : ((monCount = 2) ? "Monitor 2 Stats" : "Monitors 2–" monCount " Stats")
    extraReset := (monCount <= 2) ? "Reset Monitor 2" : "Reset Monitors 2–" monCount
    extraInfos := []
    Loop monCount {
        if (A_Index != priIdx) {
            extraInfos.Push(GetMonitorHoverInfo(A_Index))
        }
    }
    extraTip := (extraInfos.Length > 0) ? JoinArray(extraInfos, "  |  ") : "No additional monitors connected"

    boxSec := AddSectionBox(g, 16, 156, 412, 108, extraTitle, UI_Dark_Mode)
    RegisterGroupTitleTip(boxSec, 195, extraTip)
    txtSecLine1 := g.AddText("x28 y178 w388 +0x100", (monCount <= 1) ? "No additional monitors connected" : ("Dimmed / Blackout: " FormatDuration(secondaryDimmedMs) "  |  Active: " FormatDuration(secondaryUndimmedMs)))
    txtSecLine2 := g.AddText("x28 y200 w388 +0x100", "Dim / Blackout Triggers: " secondaryDimBlackoutTriggers "  |  Wakes: " secondaryWakeCount)
    btnResetSec := g.AddButton("x304 y230 w112 h24", extraReset)

    btnSettings := g.AddButton("x16 y276 w118 h28", "Open Settings")
    btnResetAll := g.AddButton("x+8 yp w124 h28", "Reset All Stats")
    btnClose    := g.AddButton("x+8 yp w84 h28 Default", "Close")

    for ctrl in [txtPriLine1, txtPriLine2, btnResetPri, txtSecLine1, btnResetSec, btnSettings, btnResetAll, btnClose] {
        StyleControlTheme(ctrl, UI_Dark_Mode)
    }
    StyleControlTheme(txtPriLine3, UI_Dark_Mode, true)
    StyleControlTheme(txtPriLine4, UI_Dark_Mode, true)
    StyleControlTheme(txtSecLine2, UI_Dark_Mode, true)

    btnResetPri.OnEvent("Click", (*) => ResetMonitor1Stats())
    btnResetSec.OnEvent("Click", (*) => ResetMonitor2PlusStats())
    btnSettings.OnEvent("Click", (*) => (CloseStatsPromptGui(), OpenSettingsGui(1)))
    btnResetAll.OnEvent("Click", (*) => ResetAllCareAndStats())
    btnClose.OnEvent("Click", CloseStatsPromptGui)
    g.OnEvent("Close", CloseStatsPromptGui)
    g.OnEvent("Escape", CloseStatsPromptGui)

    StatsPromptGui := {
        gui: g,
        pri1: txtPriLine1,
        pri2: txtPriLine2,
        pri3: txtPriLine3,
        pri4: txtPriLine4,
        sec1: txtSecLine1,
        sec2: txtSecLine2
    }
    StatsTimerActive := true
    SetTimer(RefreshStatsGuiFields, 1000)
    SetTimer(PollHoverTooltip, 80)
    ShowWithFade(g, "AutoSize Center")
}

; Settings > Stats tab: the numbers tick once a second, but only while Settings is open, on screen (not minimized / hidden) and
; showing the Stats tab. Anywhere else the timer does nothing. Text is only written when it changed.
RegisterStatsTabLive(tabIdx, pri1, pri2, pri3, pri4, secRows) {
    global StatsTabRefs
    StatsTabRefs := {tab: tabIdx, pri1: pri1, pri2: pri2, pri3: pri3, pri4: pri4, rows: secRows}
}

; Stats tab "Reset" for the extra monitors: choice 1 = all of them, choice 2.. = one monitor from the list (no drop-down = all).
StatsResetExtraChoice(ddl, idxList) {
    sel := IsObject(ddl) ? ddl.Value : 1
    if (sel <= 1 || sel - 1 > idxList.Length) {
        ResetMonitor2PlusStats()
    } else {
        ResetExtraMonitorStats(idxList[sel - 1])
    }
}

StatsExtraRowText(idx) {
    if (STATS_TEST_FAKE_MONITORS > 1) {    ; layout test: worst-case long sample text
        return "Monitor " idx "   Dimmed 99d 23h 59m 59s  |  Active 99d 23h 59m 59s  |  Triggers 99999  |  Wakes 99999"
    }
    m := ExtraMonStatsMap()    ; defined in scripts\OledCare.ahk
    dim := 0, und := 0, trig := 0, wake := 0
    if m.Has(idx) {
        st := m[idx]
        dim := st.dim, und := st.undim, trig := st.trig, wake := st.wake
    }
    return "Monitor " idx "   Dimmed " FormatDuration(dim) "  |  Active " FormatDuration(und) "  |  Triggers " trig "  |  Wakes " wake
}

StatsSetText(ctrl, txt) {
    try {
        if (ctrl.Text != txt) {
            ctrl.Text := txt
        }
    }
}

StatsTabLiveTick(*) {
    try {
        StatsTabLiveTickBody()
    } catch as err {
        try DebugLogEvent(Format("Stats tab live update error: {} ({}:{})", err.Message, err.File, err.Line), "ERROR")
    }
}

StatsTabLiveTickBody() {
    global SettingsGui, SettingsTabsCtrl, StatsTabRefs, oledActiveMsSinceRefresh, scriptStartTick
    global primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers
    if (!IsObject(SettingsGui) || !IsObject(StatsTabRefs)) {
        SetTimer(StatsTabLiveTick, 0)
        return
    }
    try {
        if (WinGetMinMax("ahk_id " SettingsGui.Hwnd) = -1 || !DllCall("IsWindowVisible", "Ptr", SettingsGui.Hwnd, "Int")) {
            return
        }
    } catch {
        return
    }
    curTab := 0
    try curTab := SettingsTabsCtrl.Value
    if (curTab != StatsTabRefs.tab) {
        return
    }
    StatsTabFillLabels()
}

StatsTabFillLabels() {
    global StatsTabRefs, oledActiveMsSinceRefresh, scriptStartTick
    global primaryDimmedMs, primaryUndimmedMs, primaryWakeCount, primaryDimBlackoutTriggers
    if !IsObject(StatsTabRefs) {
        return
    }
    r := StatsTabRefs
    StatsSetText(r.pri1, "Dimmed / Blackout: " FormatDuration(primaryDimmedMs) "  |  Active: " FormatDuration(primaryUndimmedMs))
    StatsSetText(r.pri2, "Dim / Blackout Triggers: " primaryDimBlackoutTriggers "  |  Wakes: " primaryWakeCount)
    StatsSetText(r.pri3, "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh))
    StatsSetText(r.pri4, "Session uptime: " FormatDuration(A_TickCount - scriptStartTick))
    for row in r.rows {
        if (row.idx > 0) {
            StatsSetText(row.ctrl, StatsExtraRowText(row.idx))
        }
    }
}

RefreshStatsGuiFields(*) {
    global StatsPromptGui, StatsTimerActive, oledActiveMsSinceRefresh, scriptStartTick
    global primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers

    if !IsObject(StatsPromptGui) {
        if StatsTimerActive {
            StatsTimerActive := false
            SetTimer(RefreshStatsGuiFields, 0)
        }
        return
    }
    monCount := GetDetectedMonitorCount()
    try {
        StatsPromptGui.pri1.Text := "Dimmed / Blackout: " FormatDuration(primaryDimmedMs) "  |  Active: " FormatDuration(primaryUndimmedMs)
        StatsPromptGui.pri2.Text := "Dim / Blackout Triggers: " primaryDimBlackoutTriggers "  |  Wakes: " primaryWakeCount
        StatsPromptGui.pri3.Text := "Active time since refresh: " FormatDuration(oledActiveMsSinceRefresh)
        StatsPromptGui.pri4.Text := "Session uptime: " FormatDuration(A_TickCount - scriptStartTick)
        StatsPromptGui.sec1.Text := (monCount <= 1) ? "No additional monitors connected" : ("Dimmed / Blackout: " FormatDuration(secondaryDimmedMs) "  |  Active: " FormatDuration(secondaryUndimmedMs))
        StatsPromptGui.sec2.Text := "Dim / Blackout Triggers: " secondaryDimBlackoutTriggers "  |  Wakes: " secondaryWakeCount
    }
}

CloseStatsPromptGui(*) {
    global StatsPromptGui, StatsTimerActive, lastHoveredKey
    if StatsTimerActive {
        StatsTimerActive := false
        SetTimer(RefreshStatsGuiFields, 0)
    }
    lastHoveredKey := ""
    ToolTip()
    if IsObject(StatsPromptGui) {
        try StatsPromptGui.gui.Destroy()
    }
    StatsPromptGui := ""
}

; ==============================================================================
; 8. TRAY MENU & LIVE PREVIEWS
; ==============================================================================
SetupTrayMenu() {
    global TrayMenuItems, isAutomationPaused, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, Desktop_Hide_Enabled, isCursorIdleHidden, areDesktopIconsHidden
    global hMenuAlertIcon, Primary_Auto_Enabled, Extra_Auto_Enabled, TrayOdTexts

    TrayOdTexts := []
    tray := A_TrayMenu
    tray.Delete()

    refreshSt := GetOledRefreshStatus()
    hasRefreshItem := false

    tray.Add("Settings", (*) => OpenSettingsGui())
    tray.Add("Stats", (*) => ShowOledCareStatus())
    tray.Add("Check for Updates", (*) => CheckForUpdates(false))
    if (UI_Backdrop != "none") {
               tray.Add("Reset Window Style (Backdrop Off)", (*) => ResetWindowStyleFromTray())
    }
    tray.Add()

    lastGrp := 0
    for item in TrayMenuItems {
        if (!item.enabled && !(item.id = "refresh" && refreshSt.state >= 1)) {
            continue
        }
        ; a divider between groups of items (switches / actions / pixel refresh / script tools), following the order set in Settings
        grp := TrayItemGroup(item.id)
        if (lastGrp != 0 && grp != lastGrp) {
            tray.Add()
        }
        lastGrp := grp
        label := GetTrayItemMenuLabel(item.id)
        switch item.id {
            case "hdr_toggle":
                tray.Add(label "  -  " (Active_HDR_Mode ? "HDR on" : "SDR on"), ToggleActiveHdrSdrSwitch)
            case "hdr_sdr":
                tray.Add(label, ToggleHdrSdrMode)
            case "refresh":
                hasRefreshItem := true
                if (refreshSt.state >= 1) {
                    tagText := (refreshSt.state = 2) ? ("OVERDUE by " FormatDuration(refreshSt.overdueMs, false)) : ("DUE in " FormatDuration(refreshSt.remainingMs, false))
                    label := "[!] Mark Pixel Refreshed (" tagText ")"
                }
                tray.Add(label, MarkPixelRefreshed)
                if (refreshSt.state >= 1) {
                    try {
                        if hMenuAlertIcon {
                            try DllCall("DestroyIcon", "Ptr", hMenuAlertIcon)
                        }
                        hMenuAlertIcon := CreateStatusCircleIcon(refreshSt.state)
                        if hMenuAlertIcon {
                            tray.SetIcon(label, "HICON:" hMenuAlertIcon)
                        }
                    }
                }
            case "pause":
                RefreshTrayPauseMenu()
                tray.Add(label, TrayPauseMenu)
                if isAutomationPaused {
                    tray.Check(label)
                }
            case "auto_dim":
                tray.Add(label, ToggleAutoDimMaster)
                if (Primary_Auto_Enabled || IsAnyExtraMonAutoEnabled()) {
                    tray.Check(label)
                }
            case "blackout":
                tray.Add(label, TogglePrimaryDimOrBlackout)
                if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
                    tray.Check(label)
                }
            case "sec_dim":
                ; one row per extra monitor (Monitor 2, 3, 4...), each with its own hotkey
                extraMons := GetExtraMonitorIndices()
                if (extraMons.Length = 0) {
                    noMonLbl := GetExtraMonTrayLabel(2)
                    tray.Add(noMonLbl, (*) => 0)
                    tray.Disable(noMonLbl)
                } else {
                    for extraM in extraMons {
                        mLbl := GetExtraMonTrayLabel(extraM)
                        tray.Add(mLbl, TrayToggleExtraMonitor.Bind(extraM))
                        if (GetEffectiveExtraMonAlpha(extraM) <= 0) {
                            tray.Disable(mLbl)
                        } else if (isManualExtraDimOn || manualExtraMonSet.Has(extraM) || (isAutoExtraDimmed && extraMonDimmedSet.Has(extraM))) {
                            tray.Check(mLbl)
                        }
                    }
                }
                        case "desk_hide":
                RefreshTrayHideMenu()
                tray.Add(label, TrayHideMenu)
                if (Desktop_Hide_Enabled || Cursor_Hide_Enabled) {
                    tray.Check(label)
                } else {
                    tray.Uncheck(label)
                }
            case "presets":
                RefreshTrayPresetsMenu()
                tray.Add(label, TrayPresetsMenu)
            case "edit":
                tray.Add(label, (*) => EditScript())
            case "reload":
                tray.Add(label, (*) => Reload())
        }
    }

    if (!hasRefreshItem && refreshSt.state >= 1) {
        tagText := (refreshSt.state = 2) ? ("OVERDUE by " FormatDuration(refreshSt.overdueMs, false)) : ("DUE in " FormatDuration(refreshSt.remainingMs, false))
        alertLbl := "[!] Mark Pixel Refreshed (" tagText ")"
        tray.Add()
        tray.Add(alertLbl, MarkPixelRefreshed)
        try {
            if hMenuAlertIcon {
                try DllCall("DestroyIcon", "Ptr", hMenuAlertIcon)
            }
            hMenuAlertIcon := CreateStatusCircleIcon(refreshSt.state)
            if hMenuAlertIcon {
                tray.SetIcon(alertLbl, "HICON:" hMenuAlertIcon)
            }
        }
    }

   tray.Add()
    tray.Add("Exit", (*) => ExitApp())
    tray.Default := "Settings"
    ApplyTrayMenuOwnerDraw()
}

; Monitor numbers of every connected monitor except the primary one (2, 3, 4... on a normal setup)
GetExtraMonitorIndices() {
    out := []
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx) {
            out.Push(A_Index)
        }
    }
    return out
}

; "Dim / Blackout Monitor 3 (PgDn)": the tray row for one extra monitor, with that monitor's hotkey when it has one
GetExtraMonTrayLabel(monIdx) {
    hkDisp := ""
    try hkDisp := FormatHotkeyForDisplay(GetMonitorHotkeyVar(monIdx))
    return (hkDisp != "") ? ("Dim / Blackout Monitor " monIdx " (" hkDisp ")") : ("Dim / Blackout Monitor " monIdx)
}

; Menu callbacks get (ItemName, ItemPos, Menu) appended, so this wrapper swallows them
TrayToggleExtraMonitor(monIdx, *) {
    ToggleSpecificExtraMonitor(monIdx)
}

; Which divider group a tray item belongs to: 1 = presets / pause / auto dim, 2 = do-it-now actions, 3 = pixel refresh, 4 = script tools
TrayItemGroup(id) {
    switch id {
        case "presets", "pause", "auto_dim":
            return 1
        case "refresh":
            return 3
        case "edit", "reload":
            return 4
        default:
            return 2
    }
}

; "Pause Dimming" submenu: pick how long. While paused it also offers "Resume dimming now".
RefreshTrayPauseMenu() {
    global TrayPauseMenu, isAutomationPaused, pauseResumeAtTick
    TrayPauseMenu.Delete()
    if isAutomationPaused {
        resumeLbl := "Resume dimming now"
        if (pauseResumeAtTick > 0) {
            resumeLbl .= "  (resumes in " Max(1, Ceil((pauseResumeAtTick - A_TickCount) / 60000)) " min)"
        }
        TrayPauseMenu.Add(resumeLbl, (*) => ResumeDimmingNow())
        TrayPauseMenu.Add()
    }
    TrayPauseMenu.Add("5 minutes", TrayPauseFor.Bind(5))
    TrayPauseMenu.Add("15 minutes", TrayPauseFor.Bind(15))
    TrayPauseMenu.Add("30 minutes", TrayPauseFor.Bind(30))
    TrayPauseMenu.Add("1 hour", TrayPauseFor.Bind(60))
}

; Pauses dimming now and resumes it by itself after the chosen minutes (picking another length while paused restarts the clock)
TrayPauseFor(mins, *) {
    global isAutomationPaused, pauseResumeAtTick
    if !isAutomationPaused {
        ToggleAutomationPause()
    }
    pauseResumeAtTick := A_TickCount + mins * 60000
    SetTimer(TimedPauseExpired, -mins * 60000)
    DebugLogEvent("Dimming paused from the tray for " mins " min")
    UpdateTrayRefreshVisuals()
}

TimedPauseExpired() {
    global isAutomationPaused
    if isAutomationPaused {
        DebugLogEvent("Timed pause ended - dimming resumed")
        ToggleAutomationPause()
    }
}

ResumeDimmingNow(*) {
    global isAutomationPaused
    if isAutomationPaused {
        ToggleAutomationPause()
    }
}

; ==============================================================================
; TRAY "PRESETS" SUBMENU - hover to see every saved preset, click one to switch to it (the active one is ticked)
; ==============================================================================
OnTrayIconMsg(wParam, lParam, msg, hwnd) {
    if (lParam = 0x200) {    ; [tray-state] pointer over the icon: tooltip with the live countdown
        TrayHoverTip()
        return
    }
    ; Right click (0x205) / context menu (0x7B): refresh the ticks and names just before the menu opens. Return nothing so the normal menu still shows.
    if (lParam = 0x205 || lParam = 0x7B) {
        try RefreshTrayPresetsMenu()
        try RefreshTrayHideMenu()
        try RefreshTrayPauseMenu()
        try ApplyTrayMenuOwnerDraw()    ; the submenus above were rebuilt, so their rows need drawing again
    }
}

RefreshTrayHideMenu() {
    global TrayHideMenu, Desktop_Hide_Enabled, Cursor_Hide_Enabled
    TrayHideMenu.Delete()
    TrayHideMenu.Add("Hide Cursor on Idle", ToggleCursorHideNow)
    TrayHideMenu.Add("Hide Desktop Icons on Idle", ToggleDesktopIconsAndCursorNow)
    if Cursor_Hide_Enabled {
        TrayHideMenu.Check("Hide Cursor on Idle")
    }
    if Desktop_Hide_Enabled {
        TrayHideMenu.Check("Hide Desktop Icons on Idle")
    }
}

ToggleCursorHideNow(*) {
    global Cursor_Hide_Enabled, SettingsGui, SettingsActiveTab
    SetCursorHideEnabled(!Cursor_Hide_Enabled)   ; also puts the cursor back when switched off
    if Cursor_Hide_Enabled {
        ResetAllIdleTimers()
    }
    SaveSettingsToScript()
    SetupTrayMenu()
    if IsObject(SettingsGui) {
        savedTab := SettingsActiveTab
        CloseSettingsGui()
        OpenSettingsGui(savedTab)
    }
}

RefreshTrayPresetsMenu() {
    global TrayPresetsMenu, Presets, presetPinned
    TrayPresetsMenu.Delete()

    if (!IsObject(Presets) || Presets.Length = 0) {
        TrayPresetsMenu.Add("No presets yet (create them in Settings)", (*) => OpenSettingsGui())
        TrayPresetsMenu.Disable("No presets yet (create them in Settings)")
        return
    }

    activeIdx := 0
    try activeIdx := GetActivePresetIdx(true)

    autoLbl := "Automatic (follow running apps)"
    TrayPresetsMenu.Add(autoLbl, TrayPresetAutomatic)
    if !IsObject(presetPinned) {
        TrayPresetsMenu.Check(autoLbl)
    }
    TrayPresetsMenu.Add()

    for i, p in Presets {
        lbl := StrReplace(p.name, "&", "&&")
        if (lbl = "") {
            lbl := "Preset " i
        }
        TrayPresetsMenu.Add(lbl, TrayPresetPick.Bind(p))
        if (i = activeIdx) {
            TrayPresetsMenu.Check(lbl)
        }
        if !p.enabled {
            TrayPresetsMenu.Disable(lbl)
        }
    }
}

TrayPresetPick(p, *) {
    global presetPinned
    if (!IsObject(p) || !p.enabled) {
        return
    }
    ; Same as the Pin button in Settings: picking a preset switches to it, picking the active manual one releases it
    presetPinned := PresetIsPinned(p) ? "" : p
    InvalidatePresetCache()
    GetActivePresetIdx(true)
    DebugLogEvent("Preset " (IsObject(presetPinned) ? "switched on from the tray: " p.name : "released from the tray: " p.name))
    ResetAllIdleTimers()
    SetupTrayMenu()
}

TrayPresetAutomatic(*) {
    global presetPinned
    presetPinned := ""
    InvalidatePresetCache()
    GetActivePresetIdx(true)
    DebugLogEvent("Presets set back to automatic from the tray")
    SetupTrayMenu()
}

ToggleAutomationPause(*) {
    global isAutomationPaused, isAutoPrimaryDimmed, isManualBlackoutOn, isManualPrimaryDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonPreDimSet, pauseResumeAtTick
    isAutomationPaused := !isAutomationPaused
    try StaticGuardCtl.Pause(isAutomationPaused)    ; [fork] paused = no static-element layers either
    pauseResumeAtTick := 0    ; any timed pause is over (TrayPauseFor sets a new end time right after this)
    SetTimer(TimedPauseExpired, 0)

    if isAutomationPaused {
        isAutoPrimaryDimmed := false
        if (!isManualBlackoutOn && !isManualPrimaryDimOn) {
            StartPrimaryOverlayFade(0)
        }
        if (isAutoExtraDimmed || extraMonPreDimSet.Count > 0) {
            isAutoExtraDimmed := false
            extraMonPreDimSet := Map()
            if (manualExtraMonSet.Count = 0) {
                StartExtraFade(0)
            }
        }
        SetCursorIdleHidden(false)
        SetDesktopIconsTarget(true)
        UpdateCursorVisibility()
    } else {
        ResetAllIdleTimers()
    }
    SetupTrayMenu()
    UpdateTrayRefreshVisuals()
}

ToggleAutoDimMaster(*) {
    global Primary_Auto_Enabled, SettingsGui, SettingsActiveTab
    turnOn := !(Primary_Auto_Enabled || IsAnyExtraMonAutoEnabled())
    Primary_Auto_Enabled := turnOn
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx) {
            SetExtraMonSetting(A_Index, "Auto", turnOn)
        }
    }
    ResetAllIdleTimers()
    SaveSettingsToScript()
    SetupTrayMenu()
    if IsObject(SettingsGui) {
        savedTab := SettingsActiveTab
        CloseSettingsGui()
        OpenSettingsGui(savedTab)
    }
}

TogglePrimaryDimOrBlackout(*) {
    global isManualPrimaryDimOn, isManualBlackoutOn, isAutoPrimaryDimmed
    if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
        if isManualBlackoutOn {
            SetManualBlackout(false)
        }
        isManualPrimaryDimOn := false
        isAutoPrimaryDimmed  := false
        StartPrimaryOverlayFade(0)
        UpdateCursorVisibility()
        NotifyWakeEvent()
        LogPrimaryWake("switched off manually (hotkey / tray)")
        ResetPrimaryIdleTimers()
        SetupTrayMenu()
        return
    }

    targetAlpha := GetActivePrimaryDimAlpha()
    if (targetAlpha >= 255) {
        SetManualBlackout(true)
    } else if (targetAlpha > 0) {
        isManualPrimaryDimOn := true
        ArmManualPrimaryWake()
        StartPrimaryOverlayFade(targetAlpha)
        UpdateCursorVisibility()
        NotifyDimEvent()
        LogPrimaryDim("manual dim (hotkey / tray)")
        SetupTrayMenu()
    }
}

ToggleSpecificExtraMonitor(monIdx) {
    global manualExtraMonSet, isManualExtraDimOn, isAutoExtraDimmed, extraMonDimmedSet, manualExtraStartTick
    if (GetDetectedMonitorCount() <= 1 || monIdx = MonitorGetPrimary()) {
        return
    }
    if (GetEffectiveExtraMonAlpha(monIdx) <= 0) {
        return
    }

    ; This monitor is manually dimmed -> wake only this monitor
    if (isManualExtraDimOn || manualExtraMonSet.Has(monIdx)) {
        WakeManualExtraMon(monIdx)
        return
    }

    ; Auto-dimmed extras -> wake them all and restart their idle timers (Monitor 1 untouched)
    if isAutoExtraDimmed {
        isAutoExtraDimmed := false
        extraMonDimmedSet := Map()
        StartExtraFade(0)
        NotifyWakeEvent()
        DebugLogEvent("Other monitors woke up - toggled with hotkey")
        ResetExtraIdleTimers()
        SetupTrayMenu()
        return
    }

    manualExtraMonSet[monIdx] := true
    DebugLogEvent("Monitor " monIdx " dimmed manually (hotkey)")
    manualExtraStartTick := A_TickCount
    ArmManualExtraMonWake(monIdx)
    StartExtraFade(GetActiveExtraDimAlpha())
    NotifyDimEvent()
    SetupTrayMenu()
}

ToggleExtraDimNow(*) {
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet, manualExtraStartTick
    if (GetDetectedMonitorCount() <= 1) {
        return
    }

    if (isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Count > 0) {
        isManualExtraDimOn := false
        isAutoExtraDimmed  := false
        manualExtraMonSet  := Map()
        extraMonDimmedSet  := Map()
        StartExtraFade(0)
        NotifyWakeEvent()
        ResetExtraIdleTimers()
    } else {
        targetAlpha := GetActiveExtraDimAlpha()
        if (targetAlpha > 0) {
            isManualExtraDimOn := true
            DebugLogEvent("Other monitors dimmed manually (tray)")
            manualExtraStartTick := A_TickCount
            priIdx := MonitorGetPrimary()
            Loop GetDetectedMonitorCount() {
                m := A_Index
                if (m != priIdx) {
                    ArmManualExtraMonWake(m)
                }
            }
            StartExtraFade(targetAlpha)
            NotifyDimEvent()
        }
    }
    SetupTrayMenu()
}

ToggleDesktopIconsAndCursorNow(*) {
    global Desktop_Hide_Enabled, SettingsGui, SettingsActiveTab
    Desktop_Hide_Enabled := !Desktop_Hide_Enabled
        if !Desktop_Hide_Enabled {
        SetDesktopIconsTarget(true)
    } else {
        ResetAllIdleTimers()
    }
    SaveSettingsToScript()
    SetupTrayMenu()
    if IsObject(SettingsGui) {
        savedTab := SettingsActiveTab
        CloseSettingsGui()
        OpenSettingsGui(savedTab)
    }
}

PreviewPrimaryDim(sdrPercent, hdrPercent, fadeMs, isHdrNow, sepHdrSdr := "") {
    global isTestingPrimaryDim, OLED_HDR_SDR_Mode_Enabled
    static endFn := ""
    useSep := (sepHdrSdr = "") ? OLED_HDR_SDR_Mode_Enabled : !!sepHdrSdr
    pct := (!useSep || !isHdrNow) ? sdrPercent : hdrPercent
    alpha := Round(Max(0, Min(100, pct)) * 2.55)
    isTestingPrimaryDim := true
    StartPrimaryOverlayFade(alpha, fadeMs)
    UpdateCursorVisibility()
    if IsObject(endFn) {
        SetTimer(endFn, 0)
    }
    endFn := EndPrimaryPreview.Bind(fadeMs)
    SetTimer(endFn, -3000)
}

EndPrimaryPreview(fadeMs) {
    global isTestingPrimaryDim, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    isTestingPrimaryDim := false
    if isManualBlackoutOn {
        StartPrimaryOverlayFade(255, fadeMs)
    } else if (isManualPrimaryDimOn || isAutoPrimaryDimmed) {
        StartPrimaryOverlayFade(GetActivePrimaryDimAlpha(), fadeMs)
    } else {
        StartPrimaryOverlayFade(0, fadeMs)
    }
    UpdateCursorVisibility()
    ResetAllIdleTimers()
}

PreviewSingleExtraMonitor(monIdx, sdrPercent, hdrPercent, fadeMs, sepHdrSdr) {
    global isTestingExtraDim
    static endFn := ""
    if (monIdx > GetDetectedMonitorCount() || monIdx = MonitorGetPrimary()) {
        return
    }
    pct := (!sepHdrSdr || !GetMonitorHdrInfo(monIdx).enabled) ? sdrPercent : hdrPercent
    alpha := Round(Max(0, Min(100, pct)) * 2.55)
    isTestingExtraDim := true
    StartExtraFade(alpha, fadeMs, monIdx)
    if IsObject(endFn) {
        SetTimer(endFn, 0)
    }
    endFn := EndExtraPreview.Bind(fadeMs)
    SetTimer(endFn, -3000)
}

EndExtraPreview(fadeMs) {
    global isTestingExtraDim, isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet
    isTestingExtraDim := false
    if (isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Count > 0) {
        StartExtraFade(GetActiveExtraDimAlpha(), fadeMs)
    } else {
        StartExtraFade(0, fadeMs)
    }
    ResetAllIdleTimers()
}

EditScript(*) {
    try {
        Run('notepad.exe "' A_ScriptFullPath '"')
    } catch {
        Edit()
    }
}

; ==============================================================================
; 9. MAIN IDLE ENGINE (PER-MONITOR 3–5 OVERRIDES & EXCLUSION LIST SUPPORT)
; ==============================================================================
;   -> this section now lives in: scripts\Monitors.ahk, scripts\Wake.ahk, scripts\IdleEngine.ahk, scripts\DesktopIcons.ahk, scripts\Cursor.ahk

; ==============================================================================
; 10. MONITOR 1 DIM / BLACKOUT OVERLAY
; ==============================================================================
;   -> this section now lives in: scripts\MonitorOverlays.ahk
; ==============================================================================
; 11. DESKTOP ICONS SMOOTH FADE (SYS-LISTVIEW32 LAYERED ALPHA)
; ==============================================================================
;   -> this section now lives in: scripts\DesktopIcons.ahk
; ==============================================================================
; 12. MONITORS 2 TO 5 SMOOTH DIM / BLACKOUT OVERLAYS (PER-MONITOR ALPHA SUPPORT)
; ==============================================================================
;   -> this section now lives in: scripts\MonitorOverlays.ahk
; ==============================================================================
; 13. SYSTEM CURSOR & DISPLAY / GAMEPAD / CLEANUP HELPERS
; ==============================================================================
;   -> this section now lives in: scripts\AppLifecycle.ahk, scripts\Monitors.ahk, scripts\Wake.ahk, scripts\Cursor.ahk
; ==============================================================================
; 14. TASKBAR AUTO-HIDE, LONG-IDLE DISPLAY OFF, PRESETS
; ==============================================================================
; GUI -> logic: long-idle display-off rows on the OLED Care tab. Logic: LongIdle.ahk (presets ini via Presets.ahk)
; Builds the two "turn displays off after long idle" rows on the OLED Care tab (checkbox + number with a min / hr unit, then the monitor picker).
; The setting is still stored in MINUTES (LongIdle_Off_Min), so LongIdle.ahk and the presets file are unchanged; hr is only a display unit.
; Changes are saved at once to the presets file, exactly like the Presets tab's old Extras box did.
BuildLongIdleCareRows(g, dark, y1, y2) {
    global LongIdle_Off_Enabled, LongIdle_Off_Min, SettingsLayout
    lay := SettingsLayout
    monCount := GetDetectedMonitorCount()
    ui := Map("busy", false)
    pickedSet := Map()
    for m in LongIdleSelectedMonitors() {
        pickedSet[m] := true
    }

    ; Show whole hours when the stored minutes divide evenly by 60 (60, 120, ...), otherwise show minutes
    useHours := (LongIdle_Off_Min >= 60 && Mod(LongIdle_Off_Min, 60) = 0)
    chkLong := g.AddCheckbox("x42 y" y1 " w262 Checked" LongIdle_Off_Enabled, "Turn displays off after long idle")
    lblLong := g.AddText("x310 y" (y1 + 4) " w36 +0x100", "after")
    edtLong := g.AddEdit("x350 y" y1 " w56 Number Limit4", useHours ? (LongIdle_Off_Min // 60) : LongIdle_Off_Min)
    ddlUnit := g.AddDropDownList("x410 y" y1 " w64 Choose" (useHours ? 2 : 1), ["min", "hr"])

    lblMons := g.AddText("x42 y" (y2 + 4) " w66 +0x100", "Monitors")
    cellW := Max(40, Min(64, Floor((lay.ir - 112 - 84 - 8) / (monCount + 1))))
    chkAll := g.AddCheckbox("x112 y" y2 " w" cellW, "All")
    monChks := []
    priIdx := MonitorGetPrimary()
    Loop monCount {
        mi := A_Index
        c := g.AddCheckbox("x" (112 + mi * cellW) " y" y2 " w" cellW, mi)
        c.Value := pickedSet.Has(mi) ? 1 : 0
        monChks.Push(c)
        RegisterTip(c, "Monitor " mi (mi = priIdx ? " [Main]" : "") " (" GetFriendlyMonitorName(mi) ").`nTick it to include this screen when the displays turn off after a long idle.")
    }
    chkAll.Value := (pickedSet.Count >= monCount) ? 1 : 0
    btnTest := g.AddButton("x" (lay.ir - 76) " y" (y2 - 2) " w76 h26", "Test")

    for c in [chkLong, lblLong, edtLong, ddlUnit, lblMons, chkAll, btnTest] {
        StyleControlTheme(c, dark, (c.Type = "Text"))
    }
    for c in monChks {
        StyleControlTheme(c, dark)
    }

    RegisterTip(chkLong, "Turns your screens completely off when you have not touched the mouse or keyboard for the time set here, so an OLED panel can rest and run its own care cycle.`nAny key press or mouse move wakes them again.`nIt is skipped while a video plays, a competitive game runs, or a never-dim app is open.")
    RegisterTip(lblLong, "How long without mouse or keyboard input before the screens turn off. Choose min or hr on the right.")
    RegisterTip(edtLong, "How long without mouse or keyboard input before the screens turn off (1 or more, whole numbers). Choose min or hr on the right.`nFor something like 90 minutes, pick min and type 90.")
    RegisterTip(ddlUnit, "Unit for the number on the left: min = minutes, hr = hours.")
    RegisterTip(lblMons, "Choose which screens turn off. Tick All for every screen, one number for a single screen, or several numbers for just those screens.")
    RegisterTip(chkAll, "Every screen turns off, using Windows' own display-off. Untick screens below to keep some of them on.")
    RegisterTip(btnTest, "Turns the chosen screens off right now so you can check it works. Press a key or move the mouse to wake them.`nScreens picked one by one need DDC/CI switched on in the monitor's own menu.")

    ReadPicks() {
        local out := []
        local i
        local c2
        for i, c2 in monChks {
            if c2.Value {
                out.Push(i)
            }
        }
        return out
    }

    SetStates() {
        local on := !!chkLong.Value
        SetControlsEnabled([lblLong, edtLong, ddlUnit, lblMons, chkAll], on)
        SetControlsEnabled(monChks, on)
    }

    Save() {
        global LongIdle_Off_Enabled, LongIdle_Off_Min, LongIdle_Off_Monitors
        local v := PresetInt(edtLong.Value, 1440)
        LongIdle_Off_Enabled := !!chkLong.Value
        ; A blank or 0 box (mid-typing) keeps the previous value, so it can never turn the screens off after 1 minute by accident
        ; The box holds minutes or hours (see the unit list); the stored value is always minutes
        if (v >= 1) {
            LongIdle_Off_Min := v * (ddlUnit.Value = 2 ? 60 : 1)
        }
        LongIdle_Off_Monitors := LongIdleSpecFromList(ReadPicks(), monCount)
        SetStates()
        MarkSettingsDirty()
        SetTimer(SavePresetsToIni, -500)
    }

    ; Put the stored value back into the box, in the unit that is currently selected
    ShowStoredIdle(*) {
        edtLong.Value := (ddlUnit.Value = 2) ? Max(1, LongIdle_Off_Min // 60) : LongIdle_Off_Min
    }

    OnPick(*) {
        local c3
        if ui["busy"] {
            return
        }
        ; At least one screen must stay ticked: if the last one was unticked, tick them all again
        if (ReadPicks().Length = 0) {
            ui["busy"] := true
            for c3 in monChks {
                c3.Value := 1
            }
            ui["busy"] := false
        }
        chkAll.Value := (ReadPicks().Length >= monCount) ? 1 : 0
        Save()
    }

    OnAll(*) {
        local c4
        if ui["busy"] {
            return
        }
        ui["busy"] := true
        for c4 in monChks {
            c4.Value := 1
        }
        chkAll.Value := 1
        ui["busy"] := false
        Save()
    }

    OnTest(*) {
        local picked := ReadPicks()
        if (picked.Length > 0) {
            LongIdleTurnOff(picked)
        }
    }

    chkLong.OnEvent("Click", (*) => Save())
    edtLong.OnEvent("Change", (*) => Save())
    ddlUnit.OnEvent("Change", (*) => Save())
    edtLong.OnEvent("LoseFocus", ShowStoredIdle)
    chkAll.OnEvent("Click", OnAll)
    for c in monChks {
        c.OnEvent("Click", OnPick)
    }
    btnTest.OnEvent("Click", OnTest)
    SetStates()
}

; ------------------------------------------------------------------------------
; PRESETS - "pick from running programs" window (returns an array of .exe names, empty if cancelled)
; ------------------------------------------------------------------------------
PresetPickRunningApps(owner, dark, p) {
    result := []
    seen := Map()
    ownPid := ProcessExist()
    for hwnd in WinGetList() {
        exe := ""
        title := ""
        try {
            if (DllCall("IsWindowVisible", "Ptr", hwnd, "Int") && !(WinGetExStyle("ahk_id " hwnd) & 0x80)) {
                title := WinGetTitle("ahk_id " hwnd)
                if (WinGetPID("ahk_id " hwnd) != ownPid) {
                    exe := WinGetProcessName("ahk_id " hwnd)
                }
            }
        }
        if (exe = "" || title = "" || title = "Program Manager" || seen.Has(StrLower(exe)) || PresetHasExe(p, exe)) {
            continue
        }
        seen[StrLower(exe)] := Map("exe", exe, "title", title)
    }
    if (seen.Count = 0) {
        owner.Opt("+OwnDialogs")
        MsgBox("No other open programs were found (or they are already in this preset).`n`nOpen the program first, or use 'Type an .exe name'.", "Add a running program", "Iconi")
        return result
    }
    lst := ""
    for k in seen {
        lst .= k "`n"
    }
    order := StrSplit(Sort(RTrim(lst, "`n")), "`n")

    pg := Gui("+Owner" owner.Hwnd " +ToolWindow", "Add a running program")
    ApplyGuiTheme(pg, dark)
    pg.MarginX := 14
    pg.MarginY := 12
    pg.AddText("w500", "Pick one or more programs (hold Ctrl or Shift to select several).")
    lv := pg.AddListView("w500 r14", ["Program", "Window title"])
    for key in order {
        it := seen[key]
        lv.Add(, it["exe"], it["title"])
    }
    lv.ModifyCol(1, 190)
    lv.ModifyCol(2, 290)
    StyleControlTheme(lv, dark)
    btnOk := pg.AddButton("xm y+12 w150 h28 Default", "Add Selected")
    btnCancel := pg.AddButton("x+8 yp w100 h28", "Cancel")
    StyleControlTheme(btnOk, dark)
    StyleControlTheme(btnCancel, dark)

    DoOk(*) {
        local rowNo := 0
        local chosen := []
        while (rowNo := lv.GetNext(rowNo)) {
            chosen.Push(lv.GetText(rowNo, 1))
        }
        if (chosen.Length = 0) {
            return
        }
        for nm in chosen {
            result.Push(nm)
        }
        pg.Destroy()
    }
    DoCancel(*) {
        pg.Destroy()
    }
    btnOk.OnEvent("Click", DoOk)
    btnCancel.OnEvent("Click", DoCancel)
    lv.OnEvent("DoubleClick", DoOk)
    pg.OnEvent("Close", DoCancel)
    pg.OnEvent("Escape", DoCancel)

    try {
        owner.Opt("+Disabled")
        pg.Show()
        WinWaitClose("ahk_id " pg.Hwnd)
    } finally {
        owner.Opt("-Disabled")
        try WinActivate("ahk_id " owner.Hwnd)
    }
    return result
}

; GUI -> logic: Presets tab. Logic: Presets.ahk
; ------------------------------------------------------------------------------
; PRESETS TAB
; ------------------------------------------------------------------------------
BuildPresetsTab(g, dark, tabIdx := 0) {
    global Presets, SettingsLayout, SettingsTabsCtrl
    lay := SettingsLayout
    state := Map("busy", false, "sel", 0)
    gHwnd := g.Hwnd
    arrow := Chr(0x25BE)

    ; ---- top row: preset picker + list actions ----
    tbW := 76
    moreX := lay.ir - tbW
    delX := moreX - 6 - tbW
    dupX := delX - 6 - tbW
    newX := dupX - 6 - tbW
    lblPreset := g.AddText("x28 y49 w60 +0x100", "Preset")
    ddl := g.AddDropDownList("x92 y45 w" (newX - 8 - 92))
    btnNew := g.AddButton("x" newX " y44 w" tbW " h26", "New " arrow)
    btnDup := g.AddButton("x" dupX " y44 w" tbW " h26", "Duplicate")
    btnDel := g.AddButton("x" delX " y44 w" tbW " h26", "Delete")
    btnMore := g.AddButton("x" moreX " y44 w" tbW " h26", "More " arrow)
    txtActive := g.AddText("x28 y76 w" (lay.bw - 6) " h20 +0x100", "")

    ; ---- selected preset ----
    AddSectionBox(g, lay.bx, 100, lay.bw, 410, "Selected Preset", dark)
    lblName := g.AddText("x42 y128 w50 +0x100", "Name")
    edtName := g.AddEdit("x96 y124 w" (lay.ir - 110 - 10 - 96) " -Multi Limit48")
    chkOn := g.AddCheckbox("x" (lay.ir - 110) " y126 w110", "Enabled")
    lblApps := g.AddText("x42 y156 w" lay.iw " +0x100", "Apps that activate this preset  (the first matching preset in the list wins)")
    lbApps := g.AddListBox("x42 y178 w" (lay.ir - 120 - 10 - 42) " r4")
    btnAdd := g.AddButton("x" (lay.ir - 120) " y178 w120 h26", "Add App " arrow)
    btnRem := g.AddButton("x" (lay.ir - 120) " y208 w120 h26", "Remove")
    chkFg := g.AddCheckbox("x42 y262 w" lay.iw, "Only while one of these apps is the focused window (not just open)")
    chkNever := g.AddCheckbox("x42 y288 w" lay.iw, "Never dim, black out or hide anything while this preset is active")
    lblCaption := g.AddText("x42 y320 w" lay.iw " +0x100", "Overrides while active  (0 = keep the normal setting)")
    lblM1S := g.AddText("x42 y346 w" lay.lblW " +0x100", "Monitor 1 delay (s)")
    edtM1S := g.AddEdit("x" lay.e1 " y342 w56 Number Limit4")
    lblM1D := g.AddText("x" lay.c2x " y346 w" lay.lblW " +0x100", "Monitor 1 dim %")
    edtM1D := g.AddEdit("x" lay.e2 " y342 w56 Number Limit3")
    lblM2S := g.AddText("x42 y376 w" lay.lblW " +0x100", "Monitors 2+ delay (s)")
    edtM2S := g.AddEdit("x" lay.e1 " y372 w56 Number Limit4")
    lblM2D := g.AddText("x" lay.c2x " y376 w" lay.lblW " +0x100", "Monitors 2+ dim %")
    edtM2D := g.AddEdit("x" lay.e2 " y372 w56 Number Limit3")
    lblDesk := g.AddText("x42 y406 w" lay.lblW " +0x100", "Desktop icons idle (s)")
    edtDesk := g.AddEdit("x" lay.e1 " y402 w56 Number Limit4")
    chkTbHide := g.AddCheckbox("x" lay.c2x " y404 w" lay.colW, "Hide the taskbar while active")
    txtSum := g.AddText("x42 y438 w" lay.iw " h36", "")
    btnW4 := Floor((lay.iw - 18) / 4)
    btnUp := g.AddButton("x42 y476 w" btnW4 " h26", "Move Up")
    btnDn := g.AddButton("x" (42 + btnW4 + 6) " y476 w" btnW4 " h26", "Move Down")
    btnPin := g.AddButton("x" (42 + 2 * (btnW4 + 6)) " y476 w" btnW4 " h26", "Activate Now")
    btnReset := g.AddButton("x" (42 + 3 * (btnW4 + 6)) " y476 w" btnW4 " h26", "Reset Overrides")

    ruleCtrls := [lblApps, lbApps, btnAdd, btnRem, chkFg, chkNever]
    overrideCtrls := [lblM1S, edtM1S, lblM1D, edtM1D, lblM2S, edtM2S, lblM2D, edtM2D, lblDesk, edtDesk, chkTbHide, btnReset]
    allCtrls := [lblPreset, ddl, btnNew, btnDup, btnDel, btnMore, lblName, edtName, chkOn, lblApps, lbApps, btnAdd, btnRem, chkFg, chkNever
        , lblM1S, edtM1S, lblM1D, edtM1D, lblM2S, edtM2S, lblM2D, edtM2D, lblDesk, edtDesk, chkTbHide, btnUp, btnDn, btnPin, btnReset
]
    for ctlItem in allCtrls {
        StyleControlTheme(ctlItem, dark)
    }
    for ctlItem in [txtActive, txtSum, lblCaption] {
        StyleControlTheme(ctlItem, dark, true)
    }

    RegisterTip(ddl, "Presets are checked from the top of this list down; the first enabled one that matches is used. Reorder them with Move Up / Move Down.")
    RegisterTip(btnNew, "Start from a ready-made preset (creative apps, meetings, streaming, presentations, reading) or a blank one.")
    RegisterTip(btnMore, "Export your presets to a file, import presets from one, or open the presets file.")
    RegisterTip(lbApps, "The preset is active while any of these programs is running (or focused, if that box is ticked). Matching is by .exe file name.")
    RegisterTip(btnAdd, "Browse for a program, pick one that is open right now, or type its .exe name.")
    RegisterTip(chkFg, "On: the preset only applies while one of these programs is the window you are working in. Off: it applies whenever one of them is running, even in the background.")
    RegisterTip(chkNever, "While this preset is active nothing dims or blacks out, and the cursor, icons and taskbar are left alone.")
    RegisterTip(edtM1S, "Idle delay for Monitor 1 in every situation except a paused video. 0 = use the normal delays.")
    RegisterTip(edtM1D, "Dim level for Monitor 1 while this preset is active (100 = full blackout). 0 = use the normal level.")
    RegisterTip(edtM2S, "Idle delay for Monitors 2 and up. 0 = use the normal delays.")
    RegisterTip(edtM2D, "Dim level for Monitors 2 and up (100 = full blackout). 0 = use the normal level.")
    RegisterTip(edtDesk, "Seconds of idle time before the cursor is hidden and desktop icons fade. 0 = use the normal delay.")
    RegisterTip(chkTbHide, "Turns on Windows' taskbar auto-hide while this preset is active, then puts it back as it was. Ignored by 'Never dim' presets.")
    RegisterTip(btnPin, "Switches this preset on right now, whatever is running. It stays on until you release it, disable the preset or restart OLED Engine.")
    RegisterTip(btnReset, "Sets every override above back to 0 (use the normal settings).")

    ; ---- helpers (nested functions: every variable they assign is declared local on purpose) ----
    SelPreset() {
        local ix := state["sel"]
        return (ix >= 1 && ix <= Presets.Length) ? Presets[ix] : ""
    }

    SyncPresetGreyStates() {
        local sp := SelPreset()
        local hasSel := IsObject(sp)
        local presetOn := hasSel && !!chkOn.Value
        local neverOn := presetOn && !!chkNever.Value
        SetControlsEnabled([btnDup, btnDel, lblName, edtName, chkOn], hasSel)
        SetControlsEnabled(ruleCtrls, presetOn)
        SetControlsEnabled(overrideCtrls, presetOn && !neverOn)
        SetControlsEnabled([btnUp], hasSel && state["sel"] > 1)
        SetControlsEnabled([btnDn], hasSel && state["sel"] < Presets.Length)
        SetControlsEnabled([btnPin], presetOn)
    }

    RefreshActiveText() {
        local ai := GetActivePresetIdx(true)
        local msg := "Active right now: none (normal settings)"
        local sp := SelPreset()
        if (ai >= 1 && ai <= Presets.Length) {
            msg := "Active right now: " Presets[ai].name (PresetIsPinned(Presets[ai]) ? "  (activated by hand)" : "")
        } else if IsObject(sp) {
            ; Explain why the selected preset is not active, so the line never looks stuck
            if !sp.enabled {
                msg .= "  -  '" sp.name "' is switched off"
            } else if (sp.paths.Length = 0) {
                msg .= "  -  '" sp.name "' has no apps yet (add one or use Activate Now)"
            } else {
                msg .= "  -  waiting for one of its apps " (sp.fgOnly ? "to be focused" : "to start")
            }
        }
        if (txtActive.Text != msg) {
            txtActive.Text := msg
        }
        local pinTxt := PresetIsPinned(sp) ? "Stop Activating" : "Activate Now"
        if (btnPin.Text != pinTxt) {
            btnPin.Text := pinTxt
        }
    }

    RefreshSummary() {
        local sp := SelPreset()
        txtSum.Text := IsObject(sp) ? PresetSummaryText(sp) : "No presets yet. Click New to start from a ready-made preset, or add a blank one."
    }

    FillAppList() {
        local sp := SelPreset()
        local names := []
        local nm := ""
        lbApps.Delete()
        if (IsObject(sp) && sp.paths.Length > 0) {
            for nm in sp.paths {
                names.Push(PresetExeName(nm))
            }
            lbApps.Add(names)
        }
    }

    LoadSel() {
        local sp
        state["busy"] := true
        try {
            state["sel"] := (Presets.Length > 0) ? ddl.Value : 0
            sp := SelPreset()
            if IsObject(sp) {
                edtName.Value := sp.name
                chkOn.Value := sp.enabled ? 1 : 0
                chkFg.Value := sp.fgOnly ? 1 : 0
                chkNever.Value := sp.neverDim ? 1 : 0
                chkTbHide.Value := sp.tbHide ? 1 : 0
                edtM1S.Value := sp.m1Sec
                edtM1D.Value := sp.m1Dim
                edtM2S.Value := sp.m2Sec
                edtM2D.Value := sp.m2Dim
                edtDesk.Value := sp.deskSec
            } else {
                edtName.Value := ""
                chkOn.Value := 0
                chkFg.Value := 0
                chkNever.Value := 0
                chkTbHide.Value := 0
                edtM1S.Value := ""
                edtM1D.Value := ""
                edtM2S.Value := ""
                edtM2D.Value := ""
                edtDesk.Value := ""
            }
            FillAppList()
        } finally {
            state["busy"] := false
        }
        SyncPresetGreyStates()
        RefreshActiveText()
        RefreshSummary()
    }

    RebuildDdl(pick) {
        local names := []
        local pn
        ddl.Delete()
        for pn in Presets {
            names.Push(pn.name != "" ? pn.name : "(unnamed)")
        }
        if (names.Length > 0) {
            ddl.Add(names)
            ddl.Choose(Max(1, Min(names.Length, pick)))
        }
    }

    FillDdl(pick) {
        RebuildDdl(pick)
        LoadSel()
    }

    SaveSoon() {
        InvalidatePresetCache()
        SetTimer(SavePresetsToIni, -500)
    }

    ReadEditors(*) {
        local pe
        if (state["busy"]) {
            return
        }
        pe := SelPreset()
        if !IsObject(pe) {
            return
        }
        pe.name := Trim(edtName.Value)
        pe.enabled := !!chkOn.Value
        pe.fgOnly := !!chkFg.Value
        pe.neverDim := !!chkNever.Value
        pe.tbHide := !!chkTbHide.Value
        pe.m1Sec := PresetInt(edtM1S.Value)
        pe.m1Dim := PresetInt(edtM1D.Value, 100)
        pe.m2Sec := PresetInt(edtM2S.Value)
        pe.m2Dim := PresetInt(edtM2D.Value, 100)
        pe.deskSec := PresetInt(edtDesk.Value)
        SyncPresetGreyStates()
        SaveSoon()
        RefreshActiveText()
        RefreshSummary()
    }

    ; When a box loses focus, show what was really stored (blank -> 0, 5000 -> 3600, name made unique)
    NormalizeNumbers(*) {
        local sp := SelPreset()
        if !IsObject(sp) {
            return
        }
        state["busy"] := true
        edtM1S.Value := sp.m1Sec
        edtM1D.Value := sp.m1Dim
        edtM2S.Value := sp.m2Sec
        edtM2D.Value := sp.m2Dim
        edtDesk.Value := sp.deskSec
        state["busy"] := false
    }

    FinalizeName(*) {
        local sp := SelPreset()
        local nm
        if !IsObject(sp) {
            return
        }
        nm := Trim(edtName.Value)
        if (nm = "") {
            nm := "Preset " state["sel"]
        }
        nm := PresetUniqueName(nm, sp)
        if (nm != sp.name || nm != edtName.Value) {
            sp.name := nm
            state["busy"] := true
            edtName.Value := nm
            state["busy"] := false
            SetTimer(SavePresetsToIni, -500)
        }
        RebuildDdl(state["sel"])
        RefreshSummary()
    }

    AddNewPreset(tplObj) {
        local np
        if (Presets.Length >= PresetMax()) {
            g.Opt("+OwnDialogs")
            MsgBox("You can have up to " PresetMax() " presets. Delete one you no longer need first.", "Presets", "Icon!")
            return
        }
        np := ClonePresetObj(tplObj)
        PresetSanitize(np, Presets.Length + 1)
        np.name := PresetUniqueName(np.name = "" ? ("Preset " (Presets.Length + 1)) : np.name)
        Presets.Push(np)
        SaveSoon()
        FillDdl(Presets.Length)
        try edtName.Focus()
    }

    MakeTemplateAdder(tplObj) {
        return (*) => AddNewPreset(tplObj)
    }

    OnNew(*) {
        local m := Menu()
        local tpl
        m.Add("Blank preset", (*) => AddNewPreset(NewPresetObj("Preset " (Presets.Length + 1))))
        m.Add()
        for tpl in PresetTemplates() {
            m.Add(tpl.label, MakeTemplateAdder(tpl))
        }
        m.Show()
    }

    OnDuplicate(*) {
        local sp := SelPreset()
        local cp
        if !IsObject(sp) {
            return
        }
        if (Presets.Length >= PresetMax()) {
            g.Opt("+OwnDialogs")
            MsgBox("You can have up to " PresetMax() " presets. Delete one you no longer need first.", "Presets", "Icon!")
            return
        }
        cp := ClonePresetObj(sp)
        cp.name := PresetUniqueName(sp.name " (copy)")
        Presets.InsertAt(state["sel"] + 1, cp)
        SaveSoon()
        FillDdl(state["sel"] + 1)
    }

    OnDelete(*) {
        global presetPinned
        local ix := state["sel"]
        local sp := SelPreset()
        local ans
        if !IsObject(sp) {
            return
        }
        g.Opt("+OwnDialogs")
        ans := MsgBox("Delete the preset '" sp.name "'?`n`nThis cannot be undone.", "Delete preset", "YesNo Icon! Default2")
        if (ans != "Yes") {
            return
        }
        if PresetIsPinned(sp) {
            presetPinned := ""
            InvalidatePresetCache()
        }
        Presets.RemoveAt(ix)
        SaveSoon()
        FillDdl(Min(ix, Presets.Length))
    }

    MovePreset(dir) {
        local ix := state["sel"]
        local sp := SelPreset()
        local target := ix + dir
        if (!IsObject(sp) || target < 1 || target > Presets.Length) {
            return
        }
        Presets.RemoveAt(ix)
        Presets.InsertAt(target, sp)
        SaveSoon()
        FillDdl(target)
    }

    OnPin(*) {
        global presetPinned
        local sp := SelPreset()
        if (!IsObject(sp) || !sp.enabled) {
            return
        }
        presetPinned := PresetIsPinned(sp) ? "" : sp
        InvalidatePresetCache()
        RefreshActiveText()
    }

    OnResetOverrides(*) {
        local sp := SelPreset()
        if !IsObject(sp) {
            return
        }
        sp.m1Sec := 0
        sp.m1Dim := 0
        sp.m2Sec := 0
        sp.m2Dim := 0
        sp.deskSec := 0
        sp.tbHide := false
        state["busy"] := true
        chkTbHide.Value := 0
        state["busy"] := false
        NormalizeNumbers()
        SaveSoon()
        RefreshActiveText()
        RefreshSummary()
    }

    ; ---- apps ----
    AddExeNames(names) {
        local sp := SelPreset()
        local nm, ex
        local added := 0
        local dups := 0
        local bad := []
        if !IsObject(sp) {
            return
        }
        for nm in names {
            ex := PresetNormalizeExe(nm)
            if (ex = "") {
                if (Trim(nm) != "") {
                    bad.Push(Trim(nm))
                }
                continue
            }
            if PresetHasExe(sp, ex) {
                dups += 1
                continue
            }
            if (sp.paths.Length >= 40) {
                break
            }
            sp.paths.Push(ex)
            added += 1
        }
        FillAppList()
        SaveSoon()
        RefreshSummary()
        RefreshActiveText()
        if (bad.Length > 0) {
            g.Opt("+OwnDialogs")
            MsgBox("These don't look like program names and were skipped:`n`n" JoinArray(bad, "`n"), "Add App", "Icon!")
        }
    }

    OnAddBrowse(*) {
        local picked
        if !IsObject(SelPreset()) {
            return
        }
        g.Opt("+OwnDialogs")
        picked := FileSelect(3, , "Pick the app's .exe", "Programs (*.exe)")
        if (picked != "") {
            AddExeNames([PresetExeName(picked)])
        }
    }

    OnAddRunning(*) {
        local sp := SelPreset()
        local picked
        if !IsObject(sp) {
            return
        }
        picked := PresetPickRunningApps(g, dark, sp)
        if (picked.Length > 0) {
            AddExeNames(picked)
        }
    }

    OnAddByName(*) {
        local ib
        if !IsObject(SelPreset()) {
            return
        }
        g.Opt("+OwnDialogs")
        ib := InputBox("Type the program's .exe file name, for example  Code.exe  or  vlc.exe`nSeparate several names with commas.", "Add by .exe name", "w400 h150")
        if (ib.Result != "OK") {
            return
        }
        AddExeNames(StrSplit(ib.Value, [",", ";", "|", "`n"], " `t`r"))
    }

    OnAddMenu(*) {
        local m := Menu()
        m.Add("Browse for a program (.exe)...", (*) => OnAddBrowse())
        m.Add("Pick from running programs...", (*) => OnAddRunning())
        m.Add("Type an .exe name...", (*) => OnAddByName())
        m.Show()
    }

    OnRemoveApp(*) {
        local sp := SelPreset()
        local row := lbApps.Value
        if (!IsObject(sp) || row < 1 || row > sp.paths.Length) {
            return
        }
        sp.paths.RemoveAt(row)
        FillAppList()
        if (sp.paths.Length > 0) {
            lbApps.Choose(Min(row, sp.paths.Length))
        }
        SaveSoon()
        RefreshSummary()
        RefreshActiveText()
    }

    ; ---- export / import ----
    OnExport(*) {
        local dest, f
        if (Presets.Length = 0) {
            g.Opt("+OwnDialogs")
            MsgBox("There are no presets to export yet.", "Export presets", "Iconi")
            return
        }
        g.Opt("+OwnDialogs")
        dest := FileSelect("S16", A_Desktop "\OLED Engine presets.ini", "Export presets", "Preset files (*.ini)")
        if (dest = "") {
            return
        }
        if !RegExMatch(dest, "i)\.ini$") {
            dest .= ".ini"
        }
        try {
            f := FileOpen(dest, "w", "UTF-8")
            f.Write(PresetsToIniText(Presets, false))
            f.Close()
            MsgBox("Exported " Presets.Length " preset(s) to:`n" dest, "Export presets", "Iconi")
        } catch as err {
            MsgBox("That file could not be written:`n" err.Message, "Export presets", "Icon!")
        }
    }

    OnImport(*) {
        local picked, text, list, ip, added
        g.Opt("+OwnDialogs")
        picked := FileSelect(1, A_Desktop, "Import presets", "Preset files (*.ini)")
        if (picked = "") {
            return
        }
        text := ""
        try {
            text := FileRead(picked, "UTF-8")
        } catch as err {
            MsgBox("That file could not be read:`n" err.Message, "Import presets", "Icon!")
            return
        }
        list := ParsePresetsText(text)
        if (list.Length = 0) {
            MsgBox("No presets were found in that file.", "Import presets", "Icon!")
            return
        }
        added := 0
        for ip in list {
            if (Presets.Length >= PresetMax()) {
                break
            }
            PresetSanitize(ip, Presets.Length + 1)
            ip.name := PresetUniqueName(ip.name)
            Presets.Push(ip)
            added += 1
        }
        SaveSoon()
        FillDdl(Max(1, Presets.Length - added + 1))
        MsgBox("Imported " added " preset(s)." (added < list.Length ? "`n`nThe limit of " PresetMax() " presets was reached, so the rest were skipped." : ""), "Import presets", "Iconi")
    }

    OnShowFile(*) {
        global PresetsIniPath
        try {
            if FileExist(PresetsIniPath) {
                Run('explorer.exe /select,"' PresetsIniPath '"')
            } else {
                Run('explorer.exe "' A_ScriptDir '"')
            }
        }
    }

    OnMore(*) {
        local m := Menu()
        m.Add("Export presets to a file...", (*) => OnExport())
        m.Add("Import presets from a file...", (*) => OnImport())
        m.Add()
        m.Add("Show the presets file", (*) => OnShowFile())
        m.Show()
    }

    ; Keeps the "Active right now" line live while this tab is on screen.
    ; A hiccup in one tick is ignored; the timer only stops when the Settings window is really gone.
    LiveTick() {
        local live := false
        try {
            if !DllCall("IsWindow", "Ptr", gHwnd, "Int") {
                SetTimer(LiveTick, 0)
                return
            }
            if (tabIdx > 0 && IsObject(SettingsTabsCtrl)) {
                live := (SettingsTabsCtrl.Value = tabIdx)
            } else {
                live := DllCall("IsWindowVisible", "Ptr", txtActive.Hwnd, "Int")
            }
            if (live && !state["busy"] && DllCall("IsWindowVisible", "Ptr", gHwnd, "Int")) {
                RefreshActiveText()
            }
        }
    }

    ddl.OnEvent("Change", (*) => LoadSel())
    btnNew.OnEvent("Click", OnNew)
    btnDup.OnEvent("Click", OnDuplicate)
    btnDel.OnEvent("Click", OnDelete)
    btnMore.OnEvent("Click", OnMore)
    btnAdd.OnEvent("Click", OnAddMenu)
    btnRem.OnEvent("Click", OnRemoveApp)
    btnUp.OnEvent("Click", (*) => MovePreset(-1))
    btnDn.OnEvent("Click", (*) => MovePreset(1))
    btnPin.OnEvent("Click", OnPin)
    btnReset.OnEvent("Click", OnResetOverrides)
    for ctlItem in [edtName, edtM1S, edtM1D, edtM2S, edtM2D, edtDesk] {
        ctlItem.OnEvent("Change", ReadEditors)
    }
    for ctlItem in [chkOn, chkFg, chkNever, chkTbHide] {
        ctlItem.OnEvent("Click", ReadEditors)
    }
    for ctlItem in [edtM1S, edtM1D, edtM2S, edtM2D, edtDesk] {
        ctlItem.OnEvent("LoseFocus", NormalizeNumbers)
    }
    edtName.OnEvent("LoseFocus", FinalizeName)

    FillDdl(1)
    SetTimer(LiveTick, 1000)
}

; ==============================================================================
; 15/16. UTILITY HOTKEYS (Restore Cursor / Diagnostic Report / Reload Script)
;   Defaults use LEFT Ctrl + LEFT Alt so Right Alt / AltGr (Polish ć, ą, ę...) still types normally.
;   Custom shortcuts are set in Settings > Hotkeys. Empty = default.
; ==============================================================================
;   -> this section now lives in: scripts\Logging.ahk, scripts\Hotkeys.ahk
; ==============================================================================
; 17. BROWSER TABS & TOOLBAR DIMMER
; One click-through black overlay per browser window, kept directly above that window in the Z-order (so anything
; covering the browser also covers the overlay). No window ownership and no hooks: one timer does everything.
; Only the strip above the web page is covered.
; ==============================================================================
; ---- Browser tab (changes take effect with Apply / Save & Close) --------------
BrowserNum(txt, fallback, lo, hi) {
    clean := Trim(StrReplace(txt, ",", ""))
    return IsInteger(clean) ? Max(lo, Min(hi, Integer(clean))) : fallback
}

FormatBrowserFade(ms) {
    return ms " ms"
}
; GUI -> logic: Browser tab. Logic: BrowserDimmer.ahk, scripts\Zone Dimming.ahk
BuildBrowserTab(g, dark, tabIdx := 4, tabs := "") {
    global Browser_Dim_Enabled, Browser_Dim_Percent, Browser_Dim_Delay_Sec, Browser_Dim_VideoOnly, Browser_Dim_Fade_Ms
    global BrowserUi, SettingsLayout, SettingsTabsCtrl
    if !IsObject(tabs) {
        tabs := SettingsTabsCtrl
    }
    if !IsSet(Browser_Dim_Fade_Ms) {
        Browser_Dim_Fade_Ms := 350
    }
    lay := SettingsLayout
    st := Map("prev", (Browser_Dim_Percent < 100) ? Browser_Dim_Percent : 75)

    chkOn := g.AddCheckbox("x" lay.bx " y46 w" (lay.bw - 8) " Checked" Browser_Dim_Enabled, "Dim browser tabs && toolbar when idle")
    StyleControlTheme(chkOn, dark)
    chkOn.SetFont("s9.5 bold " (dark ? "cFFFFFF" : "c000000"), "Segoe UI")

    AddSectionBox(g, lay.bx, 72, lay.bw, 96, "Idle Delay && Size", dark)
    tDelay := g.AddText("x" lay.ix " y99 w" lay.lblW " +0x100", "Dim after (s)")
    edtDelay := g.AddEdit("x" lay.e1 " y96 w" lay.edW " Number Limit4")
    udDelay := g.AddUpDown("+0x80 Range1-3600", Browser_Dim_Delay_Sec)
    chkVid := g.AddCheckbox("x" lay.ix " y132 w" (lay.c2x + 12 - lay.ix) " Checked" Browser_Dim_VideoOnly, "Only while a video is playing on the browser's monitor")

    AddSectionBox(g, lay.bx, 176, lay.bw, 166, "Dim Level && Fade  (0% = Disabled)", dark)
    tLvl := g.AddText("x" lay.ix " y202 w" lay.dLblW " +0x100", "Dim Level")
    sld := g.AddSlider("x" lay.dSldX " y200 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-100", Browser_Dim_Percent)
    txtPct := g.AddText("x" lay.dPctX " y202 w44 +0x100", Browser_Dim_Percent "%")
    chkBlk := g.AddCheckbox("x" lay.dChkX " y201 w" lay.dChkW " Checked" (Browser_Dim_Percent = 100), "Blackout")

    tFade := g.AddText("x" lay.ix " y234 w" lay.dLblW " +0x100", "Fade Speed")
    sldFade := g.AddSlider("x" lay.dSldX " y232 w" lay.dSldW " NoTicks ToolTip +AltSubmit Range0-2000", Browser_Dim_Fade_Ms)
    txtFade := g.AddText("x" lay.dPctX " y234 w" (lay.ir - lay.dPctX) " +0x100", FormatBrowserFade(Browser_Dim_Fade_Ms))

    div := g.AddText("x" lay.ix " y266 w" lay.iw " h2 0x10")
    btnTest := g.AddButton("x" lay.ix " y276 w132 h26", "Test Dim (3s)")
    btnReset := g.AddButton("x" (lay.ir - lay.rstW) " y276 w" lay.rstW " h26", "Reset Defaults")
    txtStat := g.AddText("x" lay.ix " y312 w" lay.iw " h20 +0x100", "")

    for c in [tDelay, edtDelay, udDelay, chkVid, tLvl, sld, txtPct, chkBlk, tFade, sldFade, txtFade, div, btnTest, btnReset] {
        StyleControlTheme(c, dark)
    }
    StyleControlTheme(txtStat, dark, true)

boxHelp := AddSectionBox(g, lay.bx, 346, lay.bw, 62, "How It Works", dark)
    helpY := 366
    for line in ["• Covers only tabs, address bar, and bookmarks; wakes on hover, menus, or address-bar shortcuts."
        , "• Hidden in fullscreen. Fallback height applies to Firefox; add missing .exe names on General."] {
        t := g.AddText("x" lay.ix " y" helpY " w" lay.iw " +0x100", line)
        StyleControlTheme(t, dark, true)
        t.GetPos(, , , &lineH)
        helpY += lineH + 3
    }
    boxHelp.Move(, , , helpY - 346 + 4)
    ; the Fallback height box and the "Force fallback height" switch (logic lives in Zone Dimming) are drawn in the top box
    ZoneDimming.BuildBrowserTabUI(g, tabs, tabIdx, lay.bx, helpY + 10, lay.bw
        , { lx: lay.c2x, ly: 99, lw: lay.lblW, ex: lay.e2, ey: 96, ew: lay.edW
        , mx: lay.c2x + 14, my: 132, mw: lay.ir - (lay.c2x + 14) })

    RegisterTip(chkOn, "Master switch for the browser toolbar dimmer. Click Apply or Save & Close to use your changes.")
    RegisterTip(edtDelay, "Seconds the toolbar must be unused before it dims.")
    RegisterTip(chkVid, "On: the toolbar only dims while a video plays on the same monitor.")
    RegisterTip(sld, "How dark the strip gets. 100% is pure black (#000000).")
    RegisterTip(chkBlk, "Sets the Dim Level to 100% pure black.")
    RegisterTip(sldFade, "Fade-in and fade-out duration in milliseconds (0 = instant).")
    RegisterTip(btnTest, "Dims the toolbar of every visible browser window for 3 seconds using the values shown here, even before you click Apply.")
    RegisterTip(btnReset, "Restores the default delay, dim level and fade speed. Click Apply to keep them.")

    autoCtrls := [tDelay, edtDelay, udDelay, chkVid]

    OnBrToggle(*) {
        SetControlsEnabled(autoCtrls, !!chkOn.Value)
        MarkSettingsDirty()
    }
    ; Redraw without erasing the background (Redraw() erases with the default light brush = the faint box while dragging)
    BrRedraw(c) => DllCall("RedrawWindow", "Ptr", c.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0101)
    OnBrSlider(*) {
        txtPct.Text := sld.Value "%"
        chkBlk.Value := (sld.Value = 100) ? 1 : 0
        if (sld.Value < 100) {
            st["prev"] := sld.Value
        }
        BrRedraw(sld)
        MarkSettingsDirty()
    }
    OnBrFade(*) {
        txtFade.Text := FormatBrowserFade(sldFade.Value)
        BrRedraw(sldFade)
        MarkSettingsDirty()
    }
    OnBrBlack(*) {
        sld.Value := chkBlk.Value ? 100 : st["prev"]
        txtPct.Text := sld.Value "%"
        BrRedraw(sld)
        MarkSettingsDirty()
    }
    OnBrReset(*) {
        udDelay.Value := 4
        chkVid.Value := 0
        sld.Value := 100
        txtPct.Text := "100%"
        chkBlk.Value := 1
        sldFade.Value := 350
        txtFade.Text := FormatBrowserFade(350)
        BrRedraw(sld)
        BrRedraw(sldFade)
        MarkSettingsDirty()
    }
    ReportTest() {
        global BrowserOverlays
        local count := 0
        local winId, entry
        for winId, entry in BrowserOverlays {
            if entry.shown {
                count += 1
            }
        }
        try txtStat.Text := count ? ("Previewing on " count " browser window(s). Move Settings aside if it covers them.")
            : "Nothing to dim: open a browser (not minimized or fullscreen) and check the level is above 0%."
    }
    OnBrTest(*) {
        global BrowserPreviewUntil, BrowserPreviewPct, BrowserPreviewFadeMs
        BrowserPreviewPct := sld.Value
        BrowserPreviewFadeMs := sldFade.Value
        BrowserPreviewUntil := A_TickCount + 3000
        BrowserChromeApplySettings()
        SetTimer(ReportTest, -700)
    }

    chkOn.OnEvent("Click", OnBrToggle)
    chkVid.OnEvent("Click", MarkSettingsDirty)
    edtDelay.OnEvent("Change", MarkSettingsDirty)
    sld.OnEvent("Change", OnBrSlider)
    sldFade.OnEvent("Change", OnBrFade)
    chkBlk.OnEvent("Click", OnBrBlack)
    btnTest.OnEvent("Click", OnBrTest)
    btnReset.OnEvent("Click", OnBrReset)
    SetControlsEnabled(autoCtrls, !!Browser_Dim_Enabled)

    BrowserUi := { chkOn: chkOn, sld: sld, sldFade: sldFade, edtDelay: edtDelay, chkVid: chkVid, toggle: OnBrToggle }
}

; Called by Apply / Save & Close (the presets file is saved right after by CommitSettingsFromGui)
CommitBrowserTab() {
    global BrowserUi
    global Browser_Dim_Enabled, Browser_Dim_Percent, Browser_Dim_Delay_Sec, Browser_Dim_VideoOnly, Browser_Dim_Fade_Ms
    if !IsObject(BrowserUi) {
        return
    }
    Browser_Dim_Enabled := !!BrowserUi.chkOn.Value
    Browser_Dim_Percent := BrowserUi.sld.Value
    Browser_Dim_Fade_Ms := BrowserUi.sldFade.Value
    Browser_Dim_VideoOnly := !!BrowserUi.chkVid.Value
    Browser_Dim_Delay_Sec := BrowserNum(BrowserUi.edtDelay.Value, Browser_Dim_Delay_Sec, 1, 3600)
    ; Show what was really stored (blank or out-of-range input gets corrected)
    if (BrowserUi.edtDelay.Value != String(Browser_Dim_Delay_Sec)) {
        BrowserUi.edtDelay.Value := Browser_Dim_Delay_Sec
    }
    BrowserChromeApplySettings()
}

; Zone Dimming edits (heights, feather, sidebars, fallback height...) show up live: refresh a 3 s preview on every change
BrowserLivePreview() {
    global BrowserUi, BrowserPreviewUntil, BrowserPreviewPct, BrowserPreviewFadeMs
    MarkSettingsDirty()
    if IsObject(BrowserUi) {
        try BrowserPreviewPct := BrowserUi.sld.Value
        try BrowserPreviewFadeMs := BrowserUi.sldFade.Value
    }
    BrowserPreviewUntil := A_TickCount + 3000
    BrowserChromeApplySettings()
}

BrowserTabClosed() {
    global BrowserUi, BrowserPreviewUntil, BrowserPreviewFadeMs
    BrowserUi := ""
    BrowserPreviewUntil := 0
    BrowserPreviewFadeMs := 350
}