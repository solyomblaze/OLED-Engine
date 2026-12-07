#Requires AutoHotkey v2.0
; ==============================================================================
; QuickSetup.ahk  -  "Gyors" tab: the main OLED protections on one page (solyomblaze fork)
;
; The page saves nothing by itself. Every switch drives the matching control on the detailed tabs
; (Monitor 1, OLED Care, Browser, General) and calls that control's own handler, so Apply,
; Save & Close and Cancel work exactly as before. Opening the tab reads those controls back,
; so a change made on a detailed tab shows up here as well.
;
; Hooked into OLED Engine with: #Include, OpenSettingsGui (builds the tab last, passes the refs).
; ==============================================================================

class QuickSetup {
    static DimDelays  := [30, 60, 90, 120, 300, 600]
    static HideDelays := [5, 10, 30, 60]
    static TbLevels   := [30, 60, 85, 100]
    static _Last      := ""
    static _Vals      := Map()    ; drop-down hwnd -> the value behind each of its rows

    ; One-click profiles. dim / hide in seconds, tb in percent (0 = taskbar dimming off).
    static Profiles := Map(
        "Ajánlott",  {auto: 1, dim: 90,  icons: 1, cursor: 1, hide: 10, browser: 1, tb: 60},
        "Kíméletes", {auto: 1, dim: 300, icons: 1, cursor: 0, hide: 30, browser: 0, tb: 30},
        "Minden ki", {auto: 0, dim: 0,   icons: 0, cursor: 0, hide: 0,  browser: 0, tb: 0}
    )

    ; refs: auto, autoSync, sdrDesk, hdrDesk, deskHide, cursorHide, deskIdle, deskSync, startWin,
    ;       tb (TaskbarDimming.Ui), br (BrowserUi), openTab (fn idx), zonesTab
    ; Returns a function that re-reads the detailed controls into this page.
    static Build(g, lay, dark, refs) {
        q := {refs: refs, filling: false}
        ddlW := 150
        ddlX := lay.ir - ddlW
        rowW := ddlX - lay.ix - 12
        descX := lay.ix + 46
        descW := lay.ir - descX

        ttl := g.AddText("x" lay.bx " y42 w" lay.bw " h28 +0x100", "Gyors beállítás")
        StyleControlTheme(ttl, dark)
        ttl.SetFont("s13 bold", "Segoe UI")
        sub := g.AddText("x" lay.bx " y72 w" lay.bw " +0x100", "A legfontosabb OLED-védelmek egy helyen. A részletek a többi fülön vannak; a mentés itt is az Apply vagy a Save && Close gombbal megy.")
        StyleControlTheme(sub, dark, true)

        lblPre := g.AddText("x" lay.bx " y110 w92 +0x100", "Előbeállítás:")
        StyleControlTheme(lblPre, dark)
        bx := lay.bx + 96
        for name in ["Ajánlott", "Kíméletes", "Minden ki"] {
            b := g.AddButton("x" bx " y104 w104 h28", name)
            StyleControlTheme(b, dark)
            b.OnEvent("Click", QuickSetup._ProfileHandler(q, name))
            bx += 112
        }
        RegisterTip(lblPre, "Ajánlott: 90 mp után fekete, ikonok és kurzor 10 mp, böngészősáv, tálca 60%.`nKíméletes: 5 perc után fekete, ikonok 30 mp, tálca 30%.`nMinden ki: minden védelem kikapcsol.")

        ; ---- Tétlenségkor -------------------------------------------------------------
        AddSectionBox(g, lay.bx, 146, lay.bw, 248, "Tétlenségkor", dark)
        q.auto := QuickSetup._Row(g, dark, lay.ix, 170, rowW, descX, descW, "Tétlen elsötétítés"
            , "Ha nem nyúlsz a géphez, a kép teljesen fekete lesz (#000000). Egérmozdulatra visszajön.")
        q.dimDdl := g.AddDDL("x" ddlX " y168 w" ddlW " r8", [])
        StyleControlTheme(q.dimDdl, dark)

        q.icons := QuickSetup._Row(g, dark, lay.ix, 224, rowW, descX, descW, "Asztali ikonok elrejtése"
            , "Az asztal ikonjai eltűnnek, amíg nem használod a gépet.")
        q.hideDdl := g.AddDDL("x" ddlX " y222 w" ddlW " r6", [])
        StyleControlTheme(q.hideDdl, dark)

        q.cursor := QuickSetup._Row(g, dark, lay.ix, 278, rowW, descX, descW, "Kurzor elrejtése"
            , "Az ikonokkal együtt tűnik el. Bal Ctrl + Bal Alt + C mindig visszahozza.")

        q.browser := QuickSetup._Row(g, dark, lay.ix, 332, rowW, descX, descW, "Böngésző fül- és címsor"
            , "Pár mp tétlenség után fekete lesz a böngésző teteje; a weboldal tartalma látszik.")

        ; ---- Folyamatosan --------------------------------------------------------------
        AddSectionBox(g, lay.bx, 406, lay.bw, 140, "Folyamatosan", dark)
        q.tb := QuickSetup._Row(g, dark, lay.ix, 430, rowW, descX, descW, "Tálca sötétítése"
            , "A tálca mindig sötétebb; ha fölé viszed az egeret, kivilágosodik.")
        q.tbDdl := g.AddDDL("x" ddlX " y428 w" ddlW " r6", [])
        StyleControlTheme(q.tbDdl, dark)

        zl := g.AddText("x" descX " y486 w" (ddlX - descX - 12) " +0x100", "App-zónák")
        StyleControlTheme(zl, dark)
        zl.SetFont("bold")
        zd := g.AddText("x" descX " y510 w" (ddlX - descX - 12) " +0x100", "Discord-oldalsáv, IDE-panel, HUD: rajzolj rájuk sötét területet.")
        StyleControlTheme(zd, dark, true)
        btnZones := g.AddButton("x" ddlX " y484 w" ddlW " h28", "Zónák szerkesztése...")
        StyleControlTheme(btnZones, dark)
        btnZones.OnEvent("Click", (*) => refs.openTab.Call(refs.zonesTab))

        ; ---- Indítás -------------------------------------------------------------------
        AddSectionBox(g, lay.bx, 558, lay.bw, 86, "Indítás", dark)
        q.start := QuickSetup._Row(g, dark, lay.ix, 582, rowW, descX, descW, "Indítás a Windows-zal"
            , "Bejelentkezéskor magától elindul, és a tálcán fut.")
        btnGuide := g.AddButton("x" ddlX " y580 w" ddlW " h28", "Kézikönyv")
        StyleControlTheme(btnGuide, dark)
        btnGuide.OnEvent("Click", (*) => QuickSetup._OpenGuide())
        RegisterTip(btnGuide, "Megnyitja a kézikönyvet (docs\kezikonyv.html) a böngészőben.")

        ; ---- events ----------------------------------------------------------------------
        q.auto.OnEvent("Click", (*) => QuickSetup._SetAuto(q, q.auto.Value))
        q.dimDdl.OnEvent("Change", (*) => QuickSetup._SetDim(q, QuickSetup._DdlSeconds(q.dimDdl)))
        q.icons.OnEvent("Click", (*) => QuickSetup._SetIcons(q, q.icons.Value))
        q.cursor.OnEvent("Click", (*) => QuickSetup._SetCursor(q, q.cursor.Value))
        q.hideDdl.OnEvent("Change", (*) => QuickSetup._SetHide(q, QuickSetup._DdlSeconds(q.hideDdl)))
        q.browser.OnEvent("Click", (*) => QuickSetup._SetBrowser(q, q.browser.Value))
        q.tb.OnEvent("Click", (*) => QuickSetup._SetTaskbar(q, q.tb.Value))
        q.tbDdl.OnEvent("Change", (*) => QuickSetup._SetTbLevel(q, QuickSetup._DdlSeconds(q.tbDdl)))
        q.start.OnEvent("Click", (*) => (refs.startWin.Value := q.start.Value, MarkSettingsDirty()))

        QuickSetup._Last := q    ; last built page (handy for tests)
        refresh := () => QuickSetup._Refresh(q)
        refresh()
        return refresh
    }

    ; A switch with a bold label and a muted one-line description under it.
    static _Row(g, dark, x, y, w, descX, descW, label, desc) {
        chk := g.AddCheckbox("x" x " y" y " w" w, label)
        StyleControlTheme(chk, dark)
        chk.SetFont("bold")
        d := g.AddText("x" descX " y" (y + 24) " w" descW " +0x100", desc)
        StyleControlTheme(d, dark, true)
        return chk
    }

    static _ProfileHandler(q, name) {
        return (*) => QuickSetup._ApplyProfile(q, name)
    }

    static _ApplyProfile(q, name) {
        p := QuickSetup.Profiles[name]
        if p.auto {
            QuickSetup._SetDim(q, p.dim)
        }
        QuickSetup._SetAuto(q, p.auto)
        if p.hide {
            QuickSetup._SetHide(q, p.hide)
        }
        QuickSetup._SetIcons(q, p.icons)
        QuickSetup._SetCursor(q, p.cursor)
        QuickSetup._SetBrowser(q, p.browser)
        if p.tb {
            QuickSetup._SetTbLevel(q, p.tb)
            try q.refs.tb.sty.Choose(2)    ; Darken: works with any wallpaper
        }
        QuickSetup._SetTaskbar(q, p.tb ? 1 : 0)
        QuickSetup._Refresh(q)
    }

    ; ---- writers: put the value into the detailed control and run its own handler ----
    static _SetAuto(q, on) {
        q.refs.auto.Value := on ? 1 : 0
        q.refs.autoSync.Call()
        try q.dimDdl.Enabled := !!on
    }

    static _SetDim(q, sec) {
        if (sec <= 0) {
            return
        }
        q.refs.sdrDesk.Value := sec
        q.refs.hdrDesk.Value := sec
        MarkSettingsDirty()
    }

    static _SetIcons(q, on) {
        q.refs.deskHide.Value := on ? 1 : 0
        q.refs.deskSync.Call(true)
        QuickSetup._SyncHideDdl(q)
    }

    static _SetCursor(q, on) {
        q.refs.cursorHide.Value := on ? 1 : 0
        q.refs.deskSync.Call(true)
        QuickSetup._SyncHideDdl(q)
    }

    static _SetHide(q, sec) {
        if (sec <= 0) {
            return
        }
        q.refs.deskIdle.Value := sec
        MarkSettingsDirty()
    }

    static _SetBrowser(q, on) {
        br := q.refs.br
        if !IsObject(br) {
            return
        }
        br.chkOn.Value := on ? 1 : 0
        br.toggle.Call()
    }

    static _SetTaskbar(q, on) {
        tb := q.refs.tb
        if !IsObject(tb) {
            return
        }
        if (on && !tb.chk.Value && tb.sty.Value = 1) {
            try tb.sty.Choose(2)    ; turning it on from here: Darken, so it dims whatever the wallpaper is
        }
        tb.chk.Value := on ? 1 : 0
        SetControlsEnabled([tb.sty, tb.lbl, tb.sld, tb.pct, tb.lblM, tb.ddl, tb.hover], !!on)
        MarkSettingsDirty()
        try TaskbarDimming.Preview()
        try q.tbDdl.Enabled := !!on
    }

    static _SetTbLevel(q, pct) {
        tb := q.refs.tb
        if (!IsObject(tb) || pct <= 0) {
            return
        }
        tb.sld.Value := pct
        tb.pct.Text := pct "%"
        MarkSettingsDirty()
        try TaskbarDimming.Preview()
    }

    static _SyncHideDdl(q) {
        try q.hideDdl.Enabled := !!(q.refs.deskHide.Value || q.refs.cursorHide.Value)
    }

    ; ---- reader: detailed controls -> this page ----
    static _Refresh(q) {
        r := q.refs
        q.auto.Value := r.auto.Value
        QuickSetup._FillDdl(q.dimDdl, QuickSetup.DimDelays, QuickSetup._Num(r.sdrDesk.Value), "time")
        q.dimDdl.Enabled := !!r.auto.Value
        q.icons.Value := r.deskHide.Value
        q.cursor.Value := r.cursorHide.Value
        QuickSetup._FillDdl(q.hideDdl, QuickSetup.HideDelays, QuickSetup._Num(r.deskIdle.Value), "time")
        QuickSetup._SyncHideDdl(q)
        q.browser.Value := IsObject(r.br) ? r.br.chkOn.Value : 0
        q.browser.Enabled := IsObject(r.br)
        if IsObject(r.tb) {
            q.tb.Value := r.tb.chk.Value
            QuickSetup._FillDdl(q.tbDdl, QuickSetup.TbLevels, QuickSetup._Num(r.tb.sld.Value), "pct")
            q.tbDdl.Enabled := !!r.tb.chk.Value
        }
        q.start.Value := r.startWin.Value
    }

    ; Fills a drop-down with the preset values; a value that is not among them is added as "Egyéni".
    static _FillDdl(ddl, values, cur, kind) {
        items := []
        vals := []
        sel := 0
        for v in values {
            items.Push(QuickSetup._Label(v, kind))
            vals.Push(v)
            if (v = cur) {
                sel := A_Index
            }
        }
        if (!sel && cur > 0) {
            items.Push("Egyéni: " QuickSetup._Label(cur, kind))
            vals.Push(cur)
            sel := vals.Length
        }
        ddl.Delete()
        ddl.Add(items)
        if sel {
            ddl.Choose(sel)
        }
        QuickSetup._Vals[ddl.Hwnd] := vals
    }

    static _DdlSeconds(ddl) {
        i := ddl.Value
        vals := QuickSetup._Vals.Has(ddl.Hwnd) ? QuickSetup._Vals[ddl.Hwnd] : []
        return (i >= 1 && i <= vals.Length) ? vals[i] : 0
    }

    static _Label(v, kind) {
        if (kind = "pct") {
            return (v = 30) ? "Enyhe (30%)" : (v = 60) ? "Közepes (60%)" : (v = 85) ? "Erős (85%)" : (v = 100) ? "Fekete (100%)" : v "%"
        }
        return (v >= 60 && Mod(v, 60) = 0) ? (v // 60 " perc után") : (v " mp után")
    }

    static _Num(v) {
        v := Trim(String(v))
        return IsNumber(v) ? Integer(v) : 0
    }

    static _OpenGuide() {
        path := A_ScriptDir "\docs\kezikonyv.html"
        if FileExist(path) {
            try Run('"' path '"')
        } else {
            MsgBox("A kézikönyv nem található:`n" path, "OLED Engine", "Icon!")
        }
    }
}
