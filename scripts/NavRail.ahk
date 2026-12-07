#Requires AutoHotkey v2.0
; ==============================================================================
; NavRail.ahk  -  the Settings window's menu on the left (solyomblaze fork)
; ------------------------------------------------------------------------------
; Replaces the strip of twelve tabs with a grouped list of icons and labels, Windows 11 Settings style.
; The tab control is still there, only hidden: every page keeps living on its own tab and the rail only
; picks which one shows (OpenSettingsGui moves the tab next to the rail and hands Build a callback).
; One owner-drawn static paints the whole rail off-screen, so nothing flickers. The hover tint fades and
; the selection pill glides; one 15 ms timer runs only while something moves.
; ==============================================================================
class NavRail {
    static Hwnd    := 0
    static Items   := []         ; top to bottom: {group: "TEXT"} headings and {text, glyph, tab} entries
    static Sel     := 0          ; selected tab
    static Hover   := 0          ; Items index under the mouse (0 = none)
    static Prog    := Map()      ; Items index -> hover tint 0..1
    static Alerts  := Map()      ; tab -> true: small red dot (OLED Care due)
    static OnPick  := ""         ; called with the tab the user picked
    static Brand   := ""
    static Sub     := ""
    static WUnits  := 208        ; width in GUI units (the window scales them by its DPI)
    static PillY   := -1.0       ; selection pill top, GUI units (-1 = not placed yet)
    static PillFrom := 0, PillTo := 0, PillT0 := 0, Gliding := false
    static TimerOn := false, Last := 0, TickFn := ""
    static Fonts   := Map()
    static Hooked  := false
    static LastError := ""       ; last painting error (painting never throws into the window)

    static HEAD_H  := 66         ; brand block
    static GROUP_H := 30
    static ITEM_H  := 38

    ; items: see Items. onPick(tab) must switch the page and then call Select(tab).
    static Build(g, w, h, items, brand, sub, onPick) {
        this.Items := items
        this.Brand := brand
        this.Sub := sub
        this.OnPick := onPick
        this.WUnits := w
        this.Sel := 0
        this.Hover := 0
        this.Prog := Map()
        this.Alerts := Map()
        this.PillY := -1.0
        this.Gliding := false
        y := this.HEAD_H
        for it in items {
            it.y := y
            it.h := it.HasOwnProp("group") ? this.GROUP_H : this.ITEM_H
            y += it.h
        }
        ctl := g.AddText("x0 y0 w" w " h" h " +0xD +0x100")    ; SS_OWNERDRAW | SS_NOTIFY
        ctl.OnEvent("Click", (*) => this.Clicked())
        ctl.OnEvent("DoubleClick", (*) => this.Clicked())     ; a quick second click arrives as a double click
        this.Hwnd := ctl.Hwnd
        if !this.Hooked {
            this.Hooked := true
            this.TickFn := ObjBindMethod(this, "Tick")
            OnMessage(0x2B, ObjBindMethod(this, "OnDrawItem"), -1)    ; WM_DRAWITEM, ahead of the window's own handler
            OnMessage(0x200, ObjBindMethod(this, "OnMouseMove"))      ; WM_MOUSEMOVE
        }
        return ctl
    }

    static Go(tab) {
        if IsObject(this.OnPick) {
            this.OnPick.Call(tab)
        }
    }

    static TitleOf(tab) {
        it := this.ItemOfTab(tab)
        return IsObject(it) ? it.text : ""
    }

    static ItemOfTab(tab) {
        for it in this.Items {
            if (!it.HasOwnProp("group") && it.tab = tab) {
                return it
            }
        }
        return ""
    }

    ; Marks the tab as picked; the pill glides there (animate = false: it jumps)
    static Select(tab, animate := true) {
        this.Sel := tab
        it := this.ItemOfTab(tab)
        if !IsObject(it) || !this.Alive() {
            return
        }
        if (!animate || this.PillY < 0) {
            this.PillY := it.y
            this.Gliding := false
            this.Invalidate()
            return
        }
        this.PillFrom := this.PillY
        this.PillTo := it.y
        this.PillT0 := A_TickCount
        this.Gliding := true
        this.StartTimer()
    }

    static SetAlert(tab, on) {
        if (!!on = this.Alerts.Has(tab)) {
            return
        }
        if on {
            this.Alerts[tab] := true
        } else {
            this.Alerts.Delete(tab)
        }
        this.Invalidate()
    }

    static Alive() {
        return this.Hwnd && DllCall("IsWindow", "Ptr", this.Hwnd, "Int")
    }

    static Invalidate() {
        if this.Alive() {
            DllCall("InvalidateRect", "Ptr", this.Hwnd, "Ptr", 0, "Int", 0)
        }
    }

    static Scale() {
        rc := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", this.Hwnd, "Ptr", rc)
        return Max(0.5, NumGet(rc, 8, "Int") / this.WUnits)
    }

    static HitTest(yPx) {
        yu := yPx / this.Scale()
        for i, it in this.Items {
            if (!it.HasOwnProp("group") && yu >= it.y && yu < it.y + it.h) {
                return i
            }
        }
        return 0
    }

    static Clicked() {
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        DllCall("ScreenToClient", "Ptr", this.Hwnd, "Ptr", pt)
        i := this.HitTest(NumGet(pt, 4, "Int"))
        if (i && this.Items[i].tab != this.Sel) {
            this.Go(this.Items[i].tab)
        }
    }

    static OnMouseMove(wParam, lParam, msg, hwnd) {
        if (!this.Hwnd || hwnd != this.Hwnd) {
            return
        }
        i := this.HitTest((lParam >> 16) & 0xFFFF)
        if (i != this.Hover) {
            this.Hover := i
            this.StartTimer()
        }
    }

    static StartTimer() {
        if !this.TimerOn {
            this.TimerOn := true
            this.Last := A_TickCount
            SetTimer(this.TickFn, 15)
        }
    }

    static Tick() {
        if !this.Alive() {
            SetTimer(this.TickFn, 0)
            this.TimerOn := false
            this.Prog := Map()
            this.Gliding := false
            return
        }
        if this.Hover {    ; the mouse left the rail: no hover
            pt := Buffer(8, 0)
            DllCall("GetCursorPos", "Ptr", pt)
            if (DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr") != this.Hwnd) {
                this.Hover := 0
            }
        }
        now := A_TickCount
        dt := Min(60, now - this.Last)
        this.Last := now
        changed := false
        if (this.Hover && !this.Prog.Has(this.Hover)) {
            this.Prog[this.Hover] := 0
        }
        done := []
        for i, p in this.Prog {
            tgt := (i = this.Hover) ? 1 : 0
            np := (p < tgt) ? Min(1, p + dt / 90) : Max(0, p - dt / 180)
            if (np != p) {
                this.Prog[i] := np
                changed := true
            }
            if (np = 0 && tgt = 0) {
                done.Push(i)
            }
        }
        for i in done {
            this.Prog.Delete(i)
        }
        if this.Gliding {
            p := Min(1, (now - this.PillT0) / 240)
            e := p * p * p * (p * (p * 6 - 15) + 10)    ; smootherstep
            this.PillY := this.PillFrom + (this.PillTo - this.PillFrom) * e
            if (p >= 1) {
                this.Gliding := false
            }
            changed := true
        }
        if changed {
            DllCall("InvalidateRect", "Ptr", this.Hwnd, "Ptr", 0, "Int", 0)
            DllCall("UpdateWindow", "Ptr", this.Hwnd)
        }
        if (!this.Hover && this.Prog.Count = 0 && !this.Gliding) {
            SetTimer(this.TickFn, 0)
            this.TimerOn := false
        }
    }

    static OnDrawItem(wParam, lParam, msg, hwnd) {
        if !this.Hwnd {
            return
        }
        o := (A_PtrSize = 8) ? 24 : 20
        if (NumGet(lParam, o, "Ptr") != this.Hwnd) {
            return
        }
        hdc := NumGet(lParam, o + A_PtrSize, "Ptr")
        rc := lParam + o + 2 * A_PtrSize
        try {
            this.Paint(hdc, NumGet(rc, 0, "Int"), NumGet(rc, 4, "Int"), NumGet(rc, 8, "Int"), NumGet(rc, 12, "Int"))
        } catch as e {
            this.LastError := e.Message " (line " e.Line ")"
        }
        return 1
    }

    static Paint(screenDc, l, t, r, b) {
        global ThemeSurfaceRgb, ThemeTextRgb, ThemeMutedRgb, ThemeAccentRgb, ThemeBorderRgb, ThemeBackdropActive, UI_Dark_Mode
        bp := ""
        hdc := BufferedPaintBegin(screenDc, l, t, r, b, &bp)
        X0 := bp.mem ? 0 : l
        Y0 := bp.mem ? 0 : t
        W := r - l
        s := W / this.WUnits

        base := PaintBgRgb()
        railBg := ThemeBackdropActive ? base : MixRgb(base, ThemeSurfaceRgb, 0.45)
        text := ThemeTextRgb
        dimText := MixRgb(ThemeTextRgb, railBg, 0.22)
        acc := EnsureContrast(ThemeAccentRgb, railBg, 3.0)

        br := DllCall("CreateSolidBrush", "UInt", RgbToBgr(railBg), "Ptr")
        this.Fill(hdc, br, X0, Y0, W, b - t)
        DllCall("DeleteObject", "Ptr", br)
        br := DllCall("CreateSolidBrush", "UInt", RgbToBgr(MixRgb(railBg, ThemeBorderRgb, 0.65)), "Ptr")
        this.Fill(hdc, br, X0 + W - Max(1, Round(s)), Y0, Max(1, Round(s)), b - t)    ; hairline towards the page
        DllCall("DeleteObject", "Ptr", br)

        ; shapes (anti-aliased)
        padX := 8 * s
        ix := X0 + padX
        iw := W - 2 * padX - s
        rad := 6 * s
        GdipStart()
        gfx := 0
        DllCall("gdiplus\GdipCreateFromHDC", "Ptr", hdc, "Ptr*", &gfx)
        if gfx {
            DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gfx, "Int", 4)       ; anti-alias
            DllCall("gdiplus\GdipSetPixelOffsetMode", "Ptr", gfx, "Int", 4)     ; half
            for i, p in this.Prog {
                it := this.Items[i]
                e := p * p * (3 - 2 * p)
                this.FillRound(gfx, ix, Y0 + (it.y + 2) * s, iw, (it.h - 4) * s, rad, MixRgb(railBg, text, 0.06 * e))
            }
            if (this.PillY >= 0) {
                py := Y0 + (this.PillY + 2) * s
                ph := (this.ITEM_H - 4) * s
                this.FillRound(gfx, ix, py, iw, ph, rad, MixRgb(railBg, text, UI_Dark_Mode ? 0.105 : 0.075))
                this.FillRound(gfx, ix, py + (ph - 16 * s) / 2, 3 * s, 16 * s, 1.5 * s, acc)    ; accent marker
            }
            for tab in this.Alerts {
                it := this.ItemOfTab(tab)
                if IsObject(it) {
                    d := 7 * s
                    brush := 0
                    DllCall("gdiplus\GdipCreateSolidFill", "UInt", 0xFFE5484D, "Ptr*", &brush)
                    DllCall("gdiplus\GdipFillEllipse", "Ptr", gfx, "Ptr", brush, "Float", X0 + W - 26 * s, "Float", Y0 + (it.y + it.h / 2) * s - d / 2, "Float", d, "Float", d)
                    DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
                }
            }
            DllCall("gdiplus\GdipDeleteGraphics", "Ptr", gfx)
        }

        ; text and icons
        saved := DllCall("SaveDC", "Ptr", hdc)
        DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
        iconFace := this.IconFace()
        this.Text(hdc, Chr(0xE7F4), X0 + 18 * s, Y0 + 18 * s, 22 * s, 22 * s, this.Font(iconFace, Round(18 * s), 400), acc, 0x8825)
        this.Text(hdc, this.Brand, X0 + 48 * s, Y0 + 14 * s, W - 56 * s, 20 * s, this.Font("Segoe UI Semibold", Round(16 * s), 600), text)
        this.Text(hdc, this.Sub, X0 + 48 * s, Y0 + 34 * s, W - 56 * s, 16 * s, this.Font("Segoe UI", Round(11.5 * s), 400), ThemeMutedRgb)
        fGroup := this.Font("Segoe UI Semibold", Round(10.5 * s), 600)
        fItem := this.Font("Segoe UI", Round(13.5 * s), 400)
        fIcon := this.Font(iconFace, Round(16 * s), 400)
        for i, it in this.Items {
            if it.HasOwnProp("group") {
                this.Text(hdc, it.group, X0 + 20 * s, Y0 + (it.y + 10) * s, W - 28 * s, (it.h - 10) * s, fGroup, ThemeMutedRgb)
                continue
            }
            isSel := (it.tab = this.Sel)
            p := this.Prog.Get(i, 0)
            col := isSel ? text : MixRgb(dimText, text, p)
            this.Text(hdc, it.glyph, X0 + 20 * s, Y0 + it.y * s, 20 * s, it.h * s, fIcon, isSel ? acc : col, 0x8825)
            this.Text(hdc, it.text, X0 + 50 * s, Y0 + it.y * s, W - 84 * s, it.h * s, fItem, col)
        }
        DllCall("RestoreDC", "Ptr", hdc, "Int", saved)
        BufferedPaintEnd(bp)
    }

    static Fill(hdc, brush, x, y, w, h) {
        rc := Buffer(16, 0)
        NumPut("Int", Round(x), "Int", Round(y), "Int", Round(x + w), "Int", Round(y + h), rc)
        DllCall("FillRect", "Ptr", hdc, "Ptr", rc, "Ptr", brush)
    }

    static FillRound(gfx, x, y, w, h, r, rgb) {
        path := 0
        brush := 0
        d := r * 2
        DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y, "Float", d, "Float", d, "Float", 180, "Float", 90)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y, "Float", d, "Float", d, "Float", 270, "Float", 90)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y + h - d, "Float", d, "Float", d, "Float", 0, "Float", 90)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y + h - d, "Float", d, "Float", d, "Float", 90, "Float", 90)
        DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", 0xFF000000 | (rgb & 0xFFFFFF), "Ptr*", &brush)
        DllCall("gdiplus\GdipFillPath", "Ptr", gfx, "Ptr", brush, "Ptr", path)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
        DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    }

    ; DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX | DT_END_ELLIPSIS (| DT_CENTER for icons)
    static Text(hdc, str, x, y, w, h, font, rgb, flags := 0x8824) {
        DllCall("SelectObject", "Ptr", hdc, "Ptr", font)
        DllCall("SetTextColor", "Ptr", hdc, "UInt", RgbToBgr(rgb))
        rc := Buffer(16, 0)
        NumPut("Int", Round(x), "Int", Round(y), "Int", Round(x + w), "Int", Round(y + h), rc)
        DllCall("DrawTextW", "Ptr", hdc, "Str", str, "Int", -1, "Ptr", rc, "UInt", flags)
    }

    static Font(face, px, weight) {
        key := face "|" px "|" weight
        if this.Fonts.Has(key) {
            return this.Fonts[key]
        }
        f := DllCall("CreateFontW", "Int", -px, "Int", 0, "Int", 0, "Int", 0, "Int", weight, "UInt", 0, "UInt", 0, "UInt", 0
            , "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0, "Str", face, "Ptr")    ; DEFAULT_CHARSET, CLEARTYPE_QUALITY
        this.Fonts[key] := f
        return f
    }

    ; Windows 11 ships Segoe Fluent Icons; Windows 10 has the same code points in Segoe MDL2 Assets
    static IconFace() {
        static face := FileExist(A_WinDir "\Fonts\SegoeIcons.ttf") ? "Segoe Fluent Icons" : "Segoe MDL2 Assets"
        return face
    }
}
