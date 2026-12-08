// =====================================================================================================================
// StaticGuard.cs  -  automatic static-element dimming for OLED Engine (solyomblaze fork)
// ---------------------------------------------------------------------------------------------------------------------
// Finds the parts of every window that stay the same while the rest of that window keeps changing (side bars, title
// bars, status bars, tab strips, activity bars...) and lays a soft, click-through black layer on them.
// No setup: open VS Code, Claude, Discord... and after a minute or two of normal use their fixed frame dims by itself,
// while the content you work on stays untouched.
//
//  1. Every window is followed on its own grid, anchored to its corners: one averaged colour per 8x8 px cell (GDI
//     HALFTONE); the left / top half is counted from the left / top edge, the right / bottom half from the right /
//     bottom edge. Moving, resizing or maximizing a window keeps what was learned: a side bar stays at its edge.
//     Parts covered by another window are frozen until they show again. Our layers are excluded from every capture,
//     so the real content is always measured (and screenshots / screen sharing never show them either).
//  2. A cell is learned once it stayed the same for LearnSec while its own window changed a lot at least MinBig times
//     (reading a page nobody scrolls never counts). A cell may have two looks (focused / unfocused title bar, a
//     highlighted icon): switching between them is not a change, and a learned cell that takes on a new look for good
//     (another view in a side bar) stays learned. Every cell also keeps an activity level: how often it turns into a
//     look it does not know. Text that keeps changing is busy, however much empty space it has around it.
//  3. The window is peeled like an onion: from the top, bottom, left and right, the lines whose cells are learned,
//     quiet and not busy form a band (title bar, status bar, activity bar + side bar, tab strip...); each band makes
//     room for the next one inside. A band has to end at a clear edge that runs all along it (a panel's border or
//     background), and is never thicker than chrome ever is (35% of the height, 45% of the width): what is left in the
//     middle is content and is never dimmed. Parts of a band that change (a clock) stay clear.
//  4. Inner edges are fitted to the pixel: a full-resolution strip across the edge finds the line where the app's own
//     panel ends, and the layer stops exactly there. Where there is no such line the dim fades out over one cell.
//     Bands that meet join without a seam.
//  5. Each rectangle gets a layer (per-pixel alpha) owned by its window: menus and other windows stay above it. It
//     fades in, clears while the mouse is near, hides while its window moves and comes back when it stops.
//  6. Kalibrálás (0x8055): 40 s of quick learning with the result shown in blue. A click on a blue area removes it for
//     good: config\staticguard-skip.txt, one line per area, kept relative to the window's edges. 0x8056 forgets them.
//
// Nothing is stored or sent anywhere except those removed areas: each capture is a small grid in memory that the next
// one overwrites.
// Built from this source by OLED Engine with the C# compiler that ships with Windows (.NET Framework 4):
//   csc /target:winexe /optimize+ /out:bin\StaticGuard.exe scripts\StaticGuard.cs
// Started as: StaticGuard.exe <main pid> <settings.ini> [/dry <dump file>] [/visible]
// Messages (to the hidden window "OLEDEngine.StaticGuard"): 0x8051 reload settings, 0x8052 pause (wParam 1/0),
//   0x8053 show what is dimmed, 0x8054 write logs\staticguard.txt, 0x8055 calibrate (wParam seconds),
//   0x8056 forget the removed areas
// =====================================================================================================================
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace OledEngine
{
    static class Program
    {
        public static bool VisibleLayers;      // /visible: layers show up in screenshots (tests only)
        public static int AlsoPid;             // /also <pid>: one more process whose windows are never dimmed (tests only)

        [STAThread]
        static void Main(string[] args)
        {
            try { Native.SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }    // physical pixels everywhere
            if (args.Length < 2) return;
            int mainPid;
            int.TryParse(args[0], out mainPid);
            string ini = args[1];
            string dry = null;
            for (int i = 2; i < args.Length; i++)
            {
                if (args[i] == "/dry" && i + 1 < args.Length) dry = args[++i];
                else if (args[i] == "/visible") VisibleLayers = true;
                else if (args[i] == "/also" && i + 1 < args.Length) int.TryParse(args[++i], out AlsoPid);
            }
            bool created;
            using (var mtx = new Mutex(true, "OLEDEngine.StaticGuard." + mainPid, out created))
            {
                if (!created) return;     // one helper per engine
                Application.EnableVisualStyles();
                Application.Run(new Host(mainPid, ini, dry));
            }
        }
    }

    // ---- settings -----------------------------------------------------------------------------------------------------
    class Settings
    {
        public bool Enabled = true;
        public int Percent = 40;
        public int LearnSec = 90;
        public bool HoverClear = true;
        public HashSet<string> Exclude = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        public static Settings Load(string ini)
        {
            var s = new Settings();
            s.Enabled = Read(ini, "Enabled", "1") == "1";
            s.Percent = Clamp(ToInt(Read(ini, "Percent", "40"), 40), 5, 95);
            s.LearnSec = Clamp(ToInt(Read(ini, "LearnSec", "90"), 90), 15, 1800);
            s.HoverClear = Read(ini, "HoverClear", "1") == "1";
            foreach (var e in Read(ini, "Exclude", "").Split(','))
            {
                var t = e.Trim();
                if (t.Length > 0) s.Exclude.Add(t.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? t.Substring(0, t.Length - 4) : t);
            }
            return s;
        }

        static string Read(string ini, string key, string def)
        {
            var sb = new StringBuilder(1024);
            Native.GetPrivateProfileString("StaticGuard", key, def, sb, sb.Capacity, ini);
            return sb.ToString().Trim();
        }
        static int ToInt(string s, int def) { int v; return int.TryParse(s, out v) ? v : def; }
        public static int Clamp(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }
    }

    // ---- an area the user removed during calibration ------------------------------------------------------------------
    // Each side is kept relative to the nearer window edge (L / R for x, T / B for y) in 96-DPI pixels, so it stays in
    // place when the window is moved, resized or maximized. File line: exe|L0|L48|T0|B0
    class SkipRect
    {
        public string Exe;
        public char AX0, AX1, AY0, AY1;
        public int X0, X1, Y0, Y1;

        public Rectangle Resolve(int w, int h, double s)
        {
            int x0 = At(AX0, X0, w, s), x1 = At(AX1, X1, w, s), y0 = At(AY0, Y0, h, s), y1 = At(AY1, Y1, h, s);
            return Rectangle.FromLTRB(x0, y0, Math.Max(x0, x1), Math.Max(y0, y1));
        }

        static int At(char a, int v, int size, double s)
        {
            int px = (int)Math.Round(v * s);
            return (a == 'R' || a == 'B') ? size - px : px;
        }

        public static SkipRect From(string exe, Rectangle r, int w, int h, double s)
        {
            var k = new SkipRect { Exe = exe };
            k.AX0 = r.Left <= w / 2 ? 'L' : 'R'; k.X0 = (int)Math.Round((k.AX0 == 'L' ? r.Left : w - r.Left) / s);
            k.AX1 = r.Right < w / 2 ? 'L' : 'R'; k.X1 = (int)Math.Round((k.AX1 == 'L' ? r.Right : w - r.Right) / s);
            k.AY0 = r.Top <= h / 2 ? 'T' : 'B'; k.Y0 = (int)Math.Round((k.AY0 == 'T' ? r.Top : h - r.Top) / s);
            k.AY1 = r.Bottom < h / 2 ? 'T' : 'B'; k.Y1 = (int)Math.Round((k.AY1 == 'T' ? r.Bottom : h - r.Bottom) / s);
            return k;
        }

        public override string ToString()
        {
            return Exe + "|" + AX0 + X0 + "|" + AX1 + X1 + "|" + AY0 + Y0 + "|" + AY1 + Y1;
        }

        public static SkipRect Parse(string line)
        {
            var p = line.Split('|');
            if (p.Length != 5 || p[0].Trim().Length == 0) return null;
            var k = new SkipRect { Exe = p[0].Trim() };
            if (!Part(p[1], "LR", out k.AX0, out k.X0) || !Part(p[2], "LR", out k.AX1, out k.X1)
                || !Part(p[3], "TB", out k.AY0, out k.Y0) || !Part(p[4], "TB", out k.AY1, out k.Y1)) return null;
            return k;
        }

        static bool Part(string s, string anchors, out char a, out int v)
        {
            s = s.Trim();
            a = s.Length > 0 ? char.ToUpperInvariant(s[0]) : ' ';
            v = 0;
            return s.Length > 1 && anchors.IndexOf(a) >= 0 && int.TryParse(s.Substring(1), out v) && v >= 0;
        }

        public static Dictionary<string, List<SkipRect>> Load(string path)
        {
            var d = new Dictionary<string, List<SkipRect>>(StringComparer.OrdinalIgnoreCase);
            try
            {
                if (!File.Exists(path)) return d;
                foreach (var line in File.ReadAllLines(path, Encoding.UTF8))
                {
                    if (line.TrimStart().StartsWith(";")) continue;
                    var k = Parse(line);
                    if (k == null) continue;
                    List<SkipRect> list;
                    if (!d.TryGetValue(k.Exe, out list)) d[k.Exe] = list = new List<SkipRect>();
                    list.Add(k);
                }
            }
            catch { }
            return d;
        }

        public static void Save(string path, Dictionary<string, List<SkipRect>> d)
        {
            var sb = new StringBuilder();
            sb.AppendLine("; OLED Engine - static-element dimming: areas removed during calibration (exe|x0|x1|y0|y1, L/R/T/B = measured from that window edge)");
            foreach (var kv in d) foreach (var k in kv.Value) sb.AppendLine(k.ToString());
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            File.WriteAllText(path, sb.ToString(), new UTF8Encoding(false));
        }

        public static int Count(Dictionary<string, List<SkipRect>> d)
        {
            int n = 0;
            foreach (var kv in d) n += kv.Value.Count;
            return n;
        }
    }

    // ---- one top-level window as seen this tick -----------------------------------------------------------------------
    class Win
    {
        public IntPtr Hwnd;
        public int L, T, R, B;    // visible frame (DWM extended frame bounds)
        public int Kind;          // 0 normal, 1 desktop, 2 never dim (taskbar, the engine, excluded apps)
        public int Pid;
        public bool Zoomed;
        public string Rect;       // GetWindowRect as text: the UI thread compares it to see a move
    }

    // ---- a dimmed area, in window pixels ------------------------------------------------------------------------------
    class Piece
    {
        public const byte Soft = 0, Frame = 1, Crisp = 2, Shared = 3;
        public int L, T, R, B;
        public byte SL, ST, SR, SB;      // how each side ends: fades out, window frame, fitted to a line, meets a neighbour
        public Rectangle Cells;
        public List<Rectangle> Holes = new List<Rectangle>();   // parts that change (window pixels): left clear

        public Rectangle Rect { get { return Rectangle.FromLTRB(L, T, R, B); } }

        public Rectangle Box(int c, int w, int h)
        {
            int l = SL == Soft ? L - c : L, t = ST == Soft ? T - c : T, r = SR == Soft ? R + c : R, b = SB == Soft ? B + c : B;
            return Rectangle.FromLTRB(Math.Max(0, l), Math.Max(0, t), Math.Min(w, r), Math.Min(h, b));
        }

        public string Sig()
        {
            var sb = new StringBuilder();
            sb.Append(L).Append(',').Append(T).Append(',').Append(R).Append(',').Append(B).Append(':').Append(SL).Append(ST).Append(SR).Append(SB);
            foreach (var h in Holes) sb.Append('/').Append(h.X).Append(',').Append(h.Y).Append(',').Append(h.Width).Append(',').Append(h.Height);
            return sb.ToString();
        }
    }

    // ---- what the analysis hands to the UI thread: one layer ----------------------------------------------------------
    class Found
    {
        public IntPtr Owner;
        public string OwnerRect;
        public string Exe;
        public int X, Y, W, H, Cell;            // the window's frame on screen; the piece is relative to it
        public Piece P;
        public List<Rectangle> Others;          // the other pieces of the same window (never dimmed twice)
        public Rectangle Box;                   // window pixels the layer covers
        public string Sig;
    }

    // ---- per window history -------------------------------------------------------------------------------------------
    class Model
    {
        public IntPtr Hwnd;
        public string Exe = "";
        public int L, T, W, H, Cell, QL, QR, QT, QB, GW, GH, N;
        public int[] Cur, Prev, Ref, Alt, Since, BigAt, Dist;
        public float[] Act;                      // how often the cell looks different lately (0 never .. 1 every tick)
        public float[] Churn;                    // how many new looks it took in the last ten minutes or so (a chat that scrolls)
        public bool[] Vis, Ok;
        public int Big, SeenAt;
        public List<Rectangle> Above = new List<Rectangle>();
        public readonly Dictionary<string, int> Snaps = new Dictionary<string, int>();
        IntPtr dc, bmp, oldBmp, bits;

        public int ColPx(int x) { return x < QL ? x * Cell : W - (GW - x) * Cell; }
        public int RowPx(int y) { return y < QT ? y * Cell : H - (GH - y) * Cell; }

        // follows the window; true when it moved or changed size since the last look
        public bool Fit(Win w, int cell, int now)
        {
            int nw = w.R - w.L, nh = w.B - w.T;
            bool moved = Ref != null && (nw != W || nh != H || w.L != L || w.T != T);
            L = w.L; T = w.T;
            if (Ref == null || cell != Cell) { Cell = cell; Resize(nw, nh, false, now); }
            else if (nw != W || nh != H) Resize(nw, nh, true, now);
            return moved;
        }

        void Resize(int nw, int nh, bool keep, int now)
        {
            int c = Cell;
            int ql = (nw / 2 + c - 1) / c, qr = (nw - nw / 2 + c - 1) / c;
            int qt = (nh / 2 + c - 1) / c, qb = (nh - nh / 2 + c - 1) / c;
            int gw = ql + qr, gh = qt + qb, n = gw * gh;
            var cur = new int[n]; var prev = new int[n]; var rf = new int[n]; var alt = new int[n];
            var since = new int[n]; var bigAt = new int[n]; var dist = new int[n];
            var act = new float[n]; var churn = new float[n]; var vis = new bool[n]; var ok = new bool[n];
            int[] mx = keep ? Axis(QL, GW, ql, gw) : null, my = keep ? Axis(QT, GH, qt, gh) : null;
            for (int y = 0; y < gh; y++)
                for (int x = 0; x < gw; x++)
                {
                    int i = y * gw + x;
                    int ox = keep ? mx[x] : -1, oy = keep ? my[y] : -1;
                    if (ox >= 0 && oy >= 0)
                    {
                        int o = oy * GW + ox;
                        prev[i] = Prev[o]; rf[i] = Ref[o]; alt[i] = Alt[o]; since[i] = Since[o];
                        bigAt[i] = BigAt[o]; dist[i] = Dist[o]; ok[i] = Ok[o]; act[i] = Act[o]; churn[i] = Churn[o];
                    }
                    else { rf[i] = -1; alt[i] = -1; since[i] = now; bigAt[i] = Big; }
                }
            W = nw; H = nh; QL = ql; QR = qr; QT = qt; QB = qb; GW = gw; GH = gh; N = n;
            Cur = cur; Prev = prev; Ref = rf; Alt = alt; Since = since; BigAt = bigAt; Dist = dist; Act = act; Churn = churn; Vis = vis; Ok = ok;
            Snaps.Clear();
            FreeDib();
            var screen = Native.GetDC(IntPtr.Zero);
            var bi = new Native.BITMAPINFOHEADER();
            bi.biSize = 40; bi.biWidth = GW; bi.biHeight = -GH; bi.biPlanes = 1; bi.biBitCount = 32;
            bmp = Native.CreateDIBSection(screen, ref bi, 0, out bits, IntPtr.Zero, 0);
            dc = Native.CreateCompatibleDC(screen);
            Native.ReleaseDC(IntPtr.Zero, screen);
            oldBmp = Native.SelectObject(dc, bmp);
            Native.SetStretchBltMode(dc, 4);           // HALFTONE: every cell is the average of its pixels
            Native.SetBrushOrgEx(dc, 0, 0, IntPtr.Zero);
        }

        // old index for every new column (or row): the first half counts from the start, the second from the end
        static int[] Axis(int oq, int og, int nq, int ng)
        {
            var map = new int[ng];
            int oq2 = og - oq;
            for (int i = 0; i < ng; i++)
            {
                if (i < nq) map[i] = i < oq ? i : -1;
                else { int d = ng - i; map[i] = d <= oq2 ? og - d : -1; }
            }
            return map;
        }

        // which cells can be seen: on a screen and not under a window above this one. Returns how many.
        public int Visibility(List<Win> wins, int self, List<Rectangle> screens)
        {
            Above.Clear();
            for (int k = 0; k < self; k++)
            {
                var o = wins[k];
                if (o.R > L && o.L < L + W && o.B > T && o.T < T + H) Above.Add(Rectangle.FromLTRB(o.L, o.T, o.R, o.B));
            }
            int half = Cell / 2, count = 0;
            var cx = new int[GW];
            for (int x = 0; x < GW; x++) cx[x] = L + ColPx(x) + half;
            for (int y = 0; y < GH; y++)
            {
                int sy = T + RowPx(y) + half, row = y * GW;
                for (int x = 0; x < GW; x++)
                {
                    int sx = cx[x];
                    bool v = false;
                    foreach (var s in screens) if (s.Contains(sx, sy)) { v = true; break; }
                    if (v) foreach (var a in Above) if (a.Contains(sx, sy)) { v = false; break; }
                    Vis[row + x] = v;
                    if (v) count++;
                }
            }
            return count;
        }

        // true when a window-pixel rectangle is fully on screen and under no other window
        public bool Clear(Rectangle r, List<Rectangle> screens)
        {
            var s = new Rectangle(L + r.X, T + r.Y, r.Width, r.Height);
            bool on = false;
            foreach (var sc in screens) if (sc.Contains(s)) { on = true; break; }
            if (!on) return false;
            foreach (var a in Above) if (a.IntersectsWith(s)) return false;
            return true;
        }

        // four corner-anchored quarters, each averaged into cells that line up with its own corner
        public bool Capture(IntPtr screen)
        {
            if (dc == IntPtr.Zero) return false;
            int c = Cell, rx = L + W - QR * c, by = T + H - QB * c;
            bool ok = Native.StretchBlt(dc, 0, 0, QL, QT, screen, L, T, QL * c, QT * c, 0x00CC0020);
            ok &= Native.StretchBlt(dc, QL, 0, QR, QT, screen, rx, T, QR * c, QT * c, 0x00CC0020);
            ok &= Native.StretchBlt(dc, 0, QT, QL, QB, screen, L, by, QL * c, QB * c, 0x00CC0020);
            ok &= Native.StretchBlt(dc, QL, QT, QR, QB, screen, rx, by, QR * c, QB * c, 0x00CC0020);
            if (!ok) return false;
            Native.GdiFlush();
            Marshal.Copy(bits, Cur, 0, N);
            return true;
        }

        void FreeDib()
        {
            if (dc != IntPtr.Zero) { Native.SelectObject(dc, oldBmp); Native.DeleteDC(dc); dc = IntPtr.Zero; }
            if (bmp != IntPtr.Zero) { Native.DeleteObject(bmp); bmp = IntPtr.Zero; }
        }

        public void Free() { FreeDib(); }
    }

    // =====================================================================================================================
    // Analysis (background thread)
    // =====================================================================================================================
    class Analyzer
    {
        public const int SettleDs = 80;          // a changed cell that does not come back within 8 s starts over
        public const int MinBig = 5;             // big changes of its own window a cell has to live through
        public const int CalLearnDs = 80;        // while calibrating: 8 s ...
        public const int CalMinBig = 2;          // ... and 2 big changes are enough
        public const int IdleMs = 20000;         // no capture after 20 s without input (the engine's idle dim takes over)
        public const int Near = 3;               // |dR|+|dG|+|dB| still counted as "unchanged" (a screen redrawn the same is exact)
        public const int DarkSum = 100;          // brightest static cell (R+G+B) of a band below this: nothing worth protecting
        public const float ActKeep = 0.9f;       // activity: +0.1 for every tick the cell turns into a look it does not know, -10% a tick
        public const float ActMax = 0.15f;       // this active or more: content (one change of look, a hover, stays below)
        public const float ChurnKeep = 0.998f;   // long memory: +1 for every new look it settles in, halves in ~11 minutes
        public const float ChurnMax = 2.5f;      // three new looks lately: content that only rests now (the pinned last
                                                 // prompt of a chat, a page read between answers), not frame

        public volatile Settings S;
        public volatile bool Paused;
        public volatile Dictionary<string, List<SkipRect>> Skips = new Dictionary<string, List<SkipRect>>(StringComparer.OrdinalIgnoreCase);
        public readonly HashSet<int> SkipPids = new HashSet<int>();
        readonly int ownPid = Process.GetCurrentProcess().Id;
        readonly Dictionary<int, string> pidExe = new Dictionary<int, string>();
        readonly Dictionary<IntPtr, Model> models = new Dictionary<IntPtr, Model>();
        readonly Stopwatch clock = Stopwatch.StartNew();
        long calibEnd;
        public int FakeNow;                      // tests: the clock (deciseconds) instead of the real one
        public bool IgnoreIdle;                  // tests: no idle pause
        public Func<List<Win>> WindowSource;     // tests: a made-up window list
        public Func<List<Rectangle>> ScreenSource;
        public IntPtr SourceDc;                  // tests: a memory DC instead of the screen
        public Func<IntPtr, bool> AliveCheck;    // tests: which made-up windows still exist
        public int Ticks, LastMs, MaxMs, CapMs, Modeled;
        public string Trace = "";                // tests: how the last window was peeled
        public bool Calm;                        // last tick: hardly anything changed anywhere (the next one may wait longer)
        public string LastError = "";

        int Now { get { return FakeNow > 0 ? FakeNow : (int)(clock.ElapsedMilliseconds / 100) + 100; } }   // deciseconds, never 0

        public void Calibrate(int sec) { Interlocked.Exchange(ref calibEnd, clock.ElapsedMilliseconds + sec * 1000L); }
        public void EndCalibration() { Interlocked.Exchange(ref calibEnd, 0); }
        public bool Calibrating { get { return Interlocked.Read(ref calibEnd) > clock.ElapsedMilliseconds; } }
        public int ModelCount { get { lock (models) return models.Count; } }

        // one line per followed window (diagnostics)
        public string Stats()
        {
            var sb = new StringBuilder();
            lock (models)
                foreach (var m in models.Values)
                {
                    int vis = 0, primed = 0, ok = 0, bright = 0;
                    for (int i = 0; i < m.N; i++)
                    {
                        if (m.Vis[i]) vis++;
                        if (m.Ref[i] >= 0) primed++;
                        if (m.Ok[i]) ok++;
                        int v = m.Ref[i];
                        if (v > 0 && (v & 0xFF) + ((v >> 8) & 0xFF) + ((v >> 16) & 0xFF) >= DarkSum) bright++;
                    }
                    sb.AppendLine("model " + m.Exe + " " + m.L + "," + m.T + " " + m.W + "x" + m.H + " grid=" + m.GW + "x" + m.GH + " cell=" + m.Cell
                        + " big=" + m.Big + " vis=" + vis + " primed=" + primed + " ok=" + ok + " bright=" + bright);
                }
            return sb.ToString();
        }

        public List<Found> Tick()
        {
            var sw = Stopwatch.StartNew();
            if (!S.Enabled || Paused) return null;
            bool cal = Calibrating;
            if (!cal && !IgnoreIdle && IdleMilliseconds() > IdleMs) return null;   // nothing moves while you are away; keep what is shown
            int now = Now;
            List<Rectangle> screens;
            if (ScreenSource != null) screens = ScreenSource();
            else { screens = new List<Rectangle>(); foreach (var sc in Screen.AllScreens) screens.Add(sc.Bounds); }
            var wins = WindowSource != null ? WindowSource() : Windows();
            var result = new List<Found>();
            int changedAll = 0, visAll = 0, cap = 0, modeled = 0;
            var dc = SourceDc != IntPtr.Zero ? SourceDc : Native.GetDC(IntPtr.Zero);
            try
            {
                lock (models)
                {
                    for (int wi = 0; wi < wins.Count; wi++)
                    {
                        var w = wins[wi];
                        if (w.Kind != 0 || w.R - w.L < 64 || w.B - w.T < 48) continue;
                        if (Fullscreen(w, screens)) continue;          // a video or a game: its own business
                        Model m;
                        if (!models.TryGetValue(w.Hwnd, out m)) { m = new Model { Hwnd = w.Hwnd, Exe = ExeOf(w.Pid) }; models[w.Hwnd] = m; }
                        m.SeenAt = now;
                        bool moved = m.Fit(w, CellFor(w), now);
                        int vis = m.Visibility(wins, wi, screens);
                        if (vis == 0) continue;                        // covered: keep what it learned until it shows again
                        var cw = Stopwatch.StartNew();
                        if (!m.Capture(dc)) continue;
                        cap += (int)cw.ElapsedMilliseconds;
                        modeled++;
                        changedAll += Scan(m, now, moved, vis);
                        visAll += vis;
                        var f = Regions(m, now, w, cal, dc, screens);
                        if (f != null) result.AddRange(f);
                    }
                    Prune(now);
                }
            }
            finally { if (SourceDc == IntPtr.Zero) Native.ReleaseDC(IntPtr.Zero, dc); }
            CapMs = cap;
            Modeled = modeled;
            Calm = visAll > 0 && changedAll < visAll / 300;
            Ticks++;
            LastMs = (int)sw.ElapsedMilliseconds;
            if (LastMs > MaxMs) MaxMs = LastMs;
            return result;
        }

        static uint IdleMilliseconds()
        {
            var li = new Native.LASTINPUTINFO { cbSize = 8 };
            if (!Native.GetLastInputInfo(ref li)) return 0;
            return unchecked((uint)Environment.TickCount - li.dwTime);
        }

        static int CellFor(Win w)
        {
            int cell = 8;
            try
            {
                var hm = Native.MonitorFromPoint(new Native.POINT { x = (w.L + w.R) / 2, y = (w.T + w.B) / 2 }, 2);
                uint dx, dy;
                if (Native.GetDpiForMonitor(hm, 0, out dx, out dy) == 0 && dx > 0) cell = Math.Max(8, (int)Math.Round(8.0 * dx / 96.0));
            }
            catch { }
            return cell;
        }

        // covers its whole monitor without being maximized: a full-screen video, game or presentation
        static bool Fullscreen(Win w, List<Rectangle> screens)
        {
            if (w.Zoomed) return false;
            int cx = (w.L + w.R) / 2, cy = (w.T + w.B) / 2;
            foreach (var s in screens)
                if (s.Contains(cx, cy)) return w.L <= s.Left && w.T <= s.Top && w.R >= s.Right && w.B >= s.Bottom;
            return false;
        }

        // Visible top-level windows, top first
        List<Win> Windows()
        {
            var list = new List<Win>();
            bool stop = false;
            Native.EnumWindows(delegate (IntPtr h, IntPtr lp)
            {
                if (stop) return false;
                if (!Native.IsWindowVisible(h) || Native.IsIconic(h)) return true;
                if (Native.Cloaked(h)) return true;
                uint pid;
                Native.GetWindowThreadProcessId(h, out pid);
                if ((int)pid == ownPid) return true;            // our layers and notes are never measured or in the way
                long ex = Native.GetWindowLongPtr(h, -20).ToInt64();
                bool engineCover = false;
                if ((ex & 0x20) != 0)
                {
                    // click-through layers own nothing. The engine's own ones (idle dim, zones, browser bar) cover what is
                    // under them: that part is frozen, never learned as black.
                    if (!SkipPids.Contains((int)pid) || !Shown(h)) return true;
                    engineCover = true;
                }
                long st = Native.GetWindowLongPtr(h, -16).ToInt64();
                // see-through overlays (NVIDIA / Steam / Game Bar...) and tool popups: layered, tool window or never-activated,
                // no title bar. They draw almost nothing, so the window under them is the real owner of what is on screen.
                if (!engineCover && (ex & 0x80000) != 0 && (ex & (0x80 | 0x08000000)) != 0 && (st & 0xC00000) != 0xC00000) return true;
                var cls = new StringBuilder(64);
                Native.GetClassName(h, cls, 64);
                string c = cls.ToString();
                int kind = 0;
                if (c == "Progman" || c == "WorkerW") kind = 1;
                else if (c == "Shell_TrayWnd" || c == "Shell_SecondaryTrayWnd") kind = 2;
                else if (SkipPids.Contains((int)pid)) kind = 2;
                else if (S.Exclude.Count > 0 && S.Exclude.Contains(ExeOf((int)pid))) kind = 2;
                Native.RECT r;
                if (Native.DwmGetWindowAttribute(h, 9, out r, 16) != 0) Native.GetWindowRect(h, out r);
                if (r.right - r.left < 8 || r.bottom - r.top < 8) return true;
                list.Add(new Win { Hwnd = h, L = r.left, T = r.top, R = r.right, B = r.bottom, Kind = kind, Pid = (int)pid,
                                   Zoomed = Native.IsZoomed(h), Rect = Host.RectOf(h) });
                if (kind == 1) stop = true;                     // the desktop is at the bottom; nothing under it matters
                return !stop;
            }, IntPtr.Zero);
            return list;
        }

        // a layered window that is not fully transparent
        static bool Shown(IntPtr h)
        {
            uint key, flags;
            byte a;
            if (Native.GetLayeredWindowAttributes(h, out key, out a, out flags) && (flags & 2) != 0) return a >= 8;
            return true;
        }

        string ExeOf(int pid)
        {
            string exe;
            if (pidExe.TryGetValue(pid, out exe)) return exe;
            exe = "";
            try { exe = Process.GetProcessById(pid).ProcessName; } catch { }
            if (pidExe.Count > 500) pidExe.Clear();
            pidExe[pid] = exe;
            return exe;
        }

        static bool Near2(int a, int b)
        {
            if (a == b) return true;
            int d = Math.Abs((a & 0xFF) - (b & 0xFF)) + Math.Abs(((a >> 8) & 0xFF) - ((b >> 8) & 0xFF)) + Math.Abs((a >> 16) - (b >> 16));
            return d <= Near;
        }

        // returns how many visible cells changed since the last capture
        int Scan(Model m, int now, bool moved, int vis)
        {
            int changed = 0;
            for (int i = 0; i < m.N; i++)
            {
                if (!m.Vis[i]) continue;                         // covered: frozen
                int v = m.Cur[i] & 0xFFFFFF;
                if (m.Ref[i] < 0)
                {
                    m.Ref[i] = v; m.Alt[i] = -1; m.Prev[i] = v; m.Since[i] = now; m.Dist[i] = 0; m.BigAt[i] = m.Big; m.Ok[i] = false; m.Act[i] = 0; m.Churn[i] = 0;
                    continue;
                }
                bool known = Near2(v, m.Ref[i]) || (m.Alt[i] >= 0 && Near2(v, m.Alt[i]));
                bool flick = !known && !Near2(v, m.Prev[i]);     // switching between its two known looks is not activity
                if (v != m.Prev[i]) changed++;
                m.Prev[i] = v;
                m.Act[i] = m.Act[i] * ActKeep + (flick ? 1 - ActKeep : 0);
                m.Churn[i] *= ChurnKeep;
                if (known) { m.Dist[i] = 0; continue; }
                if (m.Dist[i] == 0) { m.Dist[i] = now; continue; }
                if (now - m.Dist[i] >= SettleDs)
                {
                    // it really changed and stayed so: a new look. Remember the old one as the second look. A learned
                    // part of the frame stays learned (a side bar showing another view, a title bar of another file).
                    m.Alt[i] = m.Ref[i]; m.Ref[i] = v; m.Since[i] = now; m.BigAt[i] = m.Big; m.Dist[i] = 0;
                    m.Churn[i] += 1;                             // (a hover goes back to the known look: never counted)
                }
            }
            // the window's content changed a lot this tick: everything of it that did NOT change earns a point
            double scale = (16.0 / m.Cell) * (16.0 / m.Cell);
            if (!moved && changed >= Math.Max(8 * scale, vis * 0.01)) m.Big++;
            return changed;
        }

        // ---- static cells -> pieces ----
        List<Found> Regions(Model m, int now, Win w, bool cal, IntPtr screen, List<Rectangle> screens)
        {
            int learn = cal ? CalLearnDs : S.LearnSec * 10;
            int minBig = cal ? CalMinBig : MinBig;
            int gw = m.GW, gh = m.GH, c = m.Cell;
            bool[] skip = SkipCells(m);
            var lt = new bool[m.N];       // part of the frame: learned and quiet lately
            var mb = new bool[m.N];       // still learning but quiet so far (new after a resize): may complete a band
            var q = new bool[m.N];        // dimmed if inside a band: frame (or maybe) and looking the same right now
            bool any = false;
            for (int i = 0; i < m.N; i++)
            {
                if (m.Ref[i] < 0) continue;
                if (skip != null && skip[i]) continue;
                if (!m.Ok[i] && m.Dist[i] == 0 && now - m.Since[i] >= learn && m.Big - m.BigAt[i] >= minBig) m.Ok[i] = true;
                if (m.Act[i] >= ActMax || m.Churn[i] >= ChurnMax) continue;     // changes every now and then: content
                if (m.Ok[i]) { lt[i] = true; any = true; }
                else if (m.Dist[i] == 0) mb[i] = true;
                if (m.Dist[i] == 0) q[i] = true;
            }
            if (!any) return null;
            lt = Close(lt, gw, gh, 2);
            q = Close(q, gw, gh, 2);
            if (skip != null) for (int i = 0; i < m.N; i++) if (skip[i]) { q[i] = false; lt[i] = false; }

            // Peel the window like an onion: from each side, the lines that are (almost) all static form a band
            // (title bar, status bar, activity bar + side bar, tab strip...). A peeled band makes room for the next one
            // inside it. What is left in the middle is content and is never dimmed.
            var bands = Peel(m, lt, mb);
            if (TraceOn) Trace = "peel=" + PeelTrace;
            if (bands.Count == 0) return null;

            // cells -> window pixels; a band side on the grid's edge is the window frame
            var pieces = new List<Piece>();
            foreach (var r in bands)
            {
                if (MaxSum(m, r, q) < DarkSum) continue;          // nearly black already: nothing to protect
                var p = new Piece { Cells = r, L = m.ColPx(r.Left), T = m.RowPx(r.Top), R = m.ColPx(r.Right - 1) + c, B = m.RowPx(r.Bottom - 1) + c };
                p.L = Math.Max(0, p.L); p.T = Math.Max(0, p.T); p.R = Math.Min(m.W, p.R); p.B = Math.Min(m.H, p.B);
                if (r.Left == 0) { p.L = 0; p.SL = Piece.Frame; }
                if (r.Top == 0) { p.T = 0; p.ST = Piece.Frame; }
                if (r.Right == gw) { p.R = m.W; p.SR = Piece.Frame; }
                if (r.Bottom == gh) { p.B = m.H; p.SB = Piece.Frame; }
                p.Holes = Holes(m, q, r);
                if (p.R - p.L >= 8 && p.B - p.T >= 8) pieces.Add(p);
            }
            Share(pieces, c);
            // the remaining inner sides: fit them to the app's own panel border when there is one
            foreach (var p in pieces)
            {
                int v;
                if (p.SL == Piece.Soft && (v = SnapEdge(m, p, 'L', screen, screens)) >= 0 && v < p.R - 4) { p.L = v; p.SL = Piece.Crisp; }
                if (p.SR == Piece.Soft && (v = SnapEdge(m, p, 'R', screen, screens)) >= 0 && v > p.L + 4) { p.R = v; p.SR = Piece.Crisp; }
                if (p.ST == Piece.Soft && (v = SnapEdge(m, p, 'T', screen, screens)) >= 0 && v < p.B - 4) { p.T = v; p.ST = Piece.Crisp; }
                if (p.SB == Piece.Soft && (v = SnapEdge(m, p, 'B', screen, screens)) >= 0 && v > p.T + 4) { p.B = v; p.SB = Piece.Crisp; }
            }
            if (m.Snaps.Count > 400) m.Snaps.Clear();
            Meet(pieces, c);

            var found = new List<Found>();
            foreach (var p in pieces)
            {
                var others = new List<Rectangle>();
                foreach (var o in pieces) if (o != p) others.Add(o.Rect);
                var box = p.Box(c, m.W, m.H);
                if (box.Width <= 0 || box.Height <= 0) continue;
                var sig = new StringBuilder(p.Sig());
                foreach (var o in others) if (o.IntersectsWith(box)) sig.Append('|').Append(o.Left).Append(',').Append(o.Top).Append(',').Append(o.Right).Append(',').Append(o.Bottom);
                found.Add(new Found { Owner = w.Hwnd, OwnerRect = w.Rect, Exe = m.Exe, X = m.L, Y = m.T, W = m.W, H = m.H, Cell = c,
                                      P = p, Others = others, Box = box, Sig = sig.ToString() });
            }
            return found;
        }

        bool[] SkipCells(Model m)
        {
            List<SkipRect> list;
            var d = Skips;
            if (d.Count == 0 || !d.TryGetValue(m.Exe, out list) || list.Count == 0) return null;
            double s = m.Cell / 8.0;
            var rs = new List<Rectangle>();
            foreach (var k in list) rs.Add(k.Resolve(m.W, m.H, s));
            var skip = new bool[m.N];
            int half = m.Cell / 2;
            for (int y = 0; y < m.GH; y++)
            {
                int py = m.RowPx(y) + half;
                for (int x = 0; x < m.GW; x++)
                {
                    int px = m.ColPx(x) + half;
                    foreach (var r in rs) if (r.Contains(px, py)) { skip[y * m.GW + x] = true; break; }
                }
            }
            return skip;
        }

        // Sides of neighbouring pieces that meet: both solid, no gap and no overlap (no seam, never dimmed twice)
        static void Share(List<Piece> ps, int c)
        {
            foreach (var a in ps)
                foreach (var b in ps)
                {
                    if (a == b) continue;
                    if (a.SR == Piece.Soft && Math.Abs(b.L - a.R) <= c && Overlap(a.T, a.B, b.T, b.B) * 2 >= a.B - a.T) { a.R = b.L; a.SR = Piece.Shared; }
                    if (a.SL == Piece.Soft && Math.Abs(a.L - b.R) <= c && Overlap(a.T, a.B, b.T, b.B) * 2 >= a.B - a.T) { a.L = b.R; a.SL = Piece.Shared; }
                    if (a.SB == Piece.Soft && Math.Abs(b.T - a.B) <= c && Overlap(a.L, a.R, b.L, b.R) * 2 >= a.R - a.L) { a.B = b.T; a.SB = Piece.Shared; }
                    if (a.ST == Piece.Soft && Math.Abs(a.T - b.B) <= c && Overlap(a.L, a.R, b.L, b.R) * 2 >= a.R - a.L) { a.T = b.B; a.ST = Piece.Shared; }
                }
        }

        // after the edges were fitted: a side that meets a neighbour follows wherever the neighbour's edge went
        static void Meet(List<Piece> ps, int c)
        {
            int tol = 3 * c;
            foreach (var a in ps)
                foreach (var b in ps)
                {
                    if (a == b) continue;
                    if (a.SR == Piece.Shared && Math.Abs(b.L - a.R) <= tol && Overlap(a.T, a.B, b.T, b.B) * 2 >= a.B - a.T) a.R = b.L;
                    if (a.SL == Piece.Shared && Math.Abs(a.L - b.R) <= tol && Overlap(a.T, a.B, b.T, b.B) * 2 >= a.B - a.T) a.L = b.R;
                    if (a.SB == Piece.Shared && Math.Abs(b.T - a.B) <= tol && Overlap(a.L, a.R, b.L, b.R) * 2 >= a.R - a.L) a.B = b.T;
                    if (a.ST == Piece.Shared && Math.Abs(a.T - b.B) <= tol && Overlap(a.L, a.R, b.L, b.R) * 2 >= a.R - a.L) a.T = b.B;
                }
        }

        static int Overlap(int a0, int a1, int b0, int b1) { return Math.Max(0, Math.Min(a1, b1) - Math.Max(a0, b0)); }

        // Looks at the real pixels across an inner side of a piece, two cells to each side. A boundary between two pixel
        // columns (rows) that differ along at least 70% of the side is the panel's edge. Returns its coordinate, or -1.
        int SnapEdge(Model m, Piece p, char side, IntPtr screen, List<Rectangle> screens)
        {
            int c = m.Cell;
            bool vertical = side == 'L' || side == 'R';
            int at = side == 'L' ? p.L : side == 'R' ? p.R : side == 'T' ? p.T : p.B;
            int from = (vertical ? p.T : p.L) + c / 2, to = (vertical ? p.B : p.R) - c / 2;   // away from the corners
            if (to - from < 2 * c) return -1;
            string key = side.ToString() + at + ":" + from + ":" + to;
            int cached;
            if (m.Snaps.TryGetValue(key, out cached)) return cached;
            int dir = (side == 'R' || side == 'B') ? 1 : -1;
            int lim = vertical ? m.W : m.H;
            int a0 = Math.Max(0, at - 2 * c), a1 = Math.Min(lim, at + 2 * c);
            if (a1 - a0 < 3) return -1;
            var strip = vertical ? Rectangle.FromLTRB(a0, from, a1, to) : Rectangle.FromLTRB(from, a0, to, a1);
            if (!m.Clear(strip, screens)) return -1;            // not cached: try again when it can be seen
            var px = Grab(screen, m.L + strip.X, m.T + strip.Y, strip.Width, strip.Height);
            int res = -1;
            if (px != null)
            {
                int across = a1 - a0, along = to - from, sw = strip.Width;
                var score = new double[across];
                double max = 0;
                for (int k = 1; k < across; k++)
                {
                    int hits = 0;
                    for (int j = 0; j < along; j++)
                    {
                        int i0 = vertical ? j * sw + k - 1 : (k - 1) * sw + j;
                        int i1 = vertical ? j * sw + k : k * sw + j;
                        if (Diff(px[i0], px[i1]) >= 12) hits++;     // dark themes: side bar and editor differ by ~20
                    }
                    score[k] = hits / (double)along;
                    if (score[k] > max) max = score[k];
                }
                if (max >= 0.7)
                    for (int k = 1; k < across; k++)
                        if (score[k] >= max - 0.05 && (res < 0 || Math.Abs(a0 + k - at) < Math.Abs(res - at))) res = a0 + k;
            }
            m.Snaps[key] = res;
            return res;
        }

        static int Diff(int a, int b)
        {
            return Math.Abs((a & 0xFF) - (b & 0xFF)) + Math.Abs(((a >> 8) & 0xFF) - ((b >> 8) & 0xFF)) + Math.Abs(((a >> 16) & 0xFF) - ((b >> 16) & 0xFF));
        }

        // a full-resolution copy of a small part of the screen
        static int[] Grab(IntPtr screen, int x, int y, int w, int h)
        {
            if (w <= 0 || h <= 0) return null;
            var bi = new Native.BITMAPINFOHEADER();
            bi.biSize = 40; bi.biWidth = w; bi.biHeight = -h; bi.biPlanes = 1; bi.biBitCount = 32;
            IntPtr bits;
            var bmp = Native.CreateDIBSection(screen, ref bi, 0, out bits, IntPtr.Zero, 0);
            if (bmp == IntPtr.Zero) return null;
            var mem = Native.CreateCompatibleDC(screen);
            var old = Native.SelectObject(mem, bmp);
            int[] px = null;
            if (Native.BitBlt(mem, 0, 0, w, h, screen, x, y, 0x00CC0020))
            {
                Native.GdiFlush();
                px = new int[w * h];
                Marshal.Copy(bits, px, 0, px.Length);
            }
            Native.SelectObject(mem, old);
            Native.DeleteDC(mem);
            Native.DeleteObject(bmp);
            return px;
        }

        // morphological closing: fills gaps up to 2*r cells wide (inside the window only)
        static bool[] Close(bool[] a, int w, int h, int r)
        {
            return Erode(Dilate(a, w, h, r), w, h, r);
        }

        static bool[] Dilate(bool[] a, int w, int h, int r)
        {
            var tmp = new bool[a.Length];
            for (int y = 0; y < h; y++)
            {
                int run = -1;
                for (int x = 0; x < w; x++) { if (a[y * w + x]) run = x; tmp[y * w + x] = run >= 0 && x - run <= r; }
                run = -1;
                for (int x = w - 1; x >= 0; x--) { if (a[y * w + x]) run = x; if (run >= 0 && run - x <= r) tmp[y * w + x] = true; }
            }
            var o = new bool[a.Length];
            for (int x = 0; x < w; x++)
            {
                int run = -1;
                for (int y = 0; y < h; y++) { if (tmp[y * w + x]) run = y; o[y * w + x] = run >= 0 && y - run <= r; }
                run = -1;
                for (int y = h - 1; y >= 0; y--) { if (tmp[y * w + x]) run = y; if (run >= 0 && run - y <= r) o[y * w + x] = true; }
            }
            return o;
        }

        static bool[] Erode(bool[] a, int w, int h, int r)
        {
            // erosion = NOT dilate(NOT a); the window border counts as "inside" so edges are not eaten
            var inv = new bool[a.Length];
            for (int i = 0; i < a.Length; i++) inv[i] = !a[i];
            var d = Dilate(inv, w, h, r);
            var o = new bool[a.Length];
            for (int i = 0; i < a.Length; i++) o[i] = !d[i];
            return o;
        }

        // Bands from the sides inwards: top, bottom, left, right, again and again until nothing more comes off.
        // A side's band is its run of lines that are at least 80% static. Chrome is never thicker than 35% of the
        // height (top / bottom) or 45% of the width (left / right): a longer run is cut at the clearest colour edge
        // inside that limit (a panel next to a page that happens to be still), or left alone when there is none.
        public static bool TraceOn;                      // tests
        public static readonly StringBuilder PeelTrace = new StringBuilder();

        static List<Rectangle> Peel(Model m, bool[] q, bool[] mb)
        {
            if (TraceOn) PeelTrace.Length = 0;
            int gw = m.GW, gh = m.GH;
            var bands = new List<Rectangle>();
            var r = new Rectangle(0, 0, gw, gh);
            int maxTB = Math.Max(2, (int)(gh * 0.35)), maxLR = Math.Max(2, (int)(gw * 0.45));
            var used = new int[4];
            var closed = new bool[4];
            for (int pass = 0; pass < 12; pass++)
            {
                bool peeled = false;
                for (int s = 0; s < 4; s++)
                {
                    if (r.Width < 4 || r.Height < 4) return bands;
                    if (closed[s]) continue;
                    int k = Thick(m, q, mb, r, s);
                    if (k == 0) continue;
                    int room = (s < 2 ? maxTB : maxLR) - used[s];
                    k = k > room ? Cut(m, r, s, 2, room) : Refine(m, r, s, k);
                    // a band ends where the look changes (a panel's border or background). Still lines that just run into
                    // the content without any edge are the content's own empty margin: that side is done.
                    if (k <= 0 || (k < (s < 2 ? r.Height : r.Width) && Edge(m, r, s, k) < EdgeMin)) { closed[s] = true; continue; }
                    // what Trim cuts off is looked at again in the next round, once the bands across it are off (a
                    // tab strip under the title bar, next to a side bar)
                    int full = k;
                    k = Trim(m, r, s, k);
                    if (TraceOn && k < full) PeelTrace.Append("TBLR"[s]).Append(full).Append('>');
                    if (k < 0) continue;
                    if (k == 0) { closed[s] = true; continue; }
                    Rectangle b;
                    switch (s)
                    {
                        case 0: b = new Rectangle(r.Left, r.Top, r.Width, k); r = Rectangle.FromLTRB(r.Left, r.Top + k, r.Right, r.Bottom); break;
                        case 1: b = new Rectangle(r.Left, r.Bottom - k, r.Width, k); r = Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom - k); break;
                        case 2: b = new Rectangle(r.Left, r.Top, k, r.Height); r = Rectangle.FromLTRB(r.Left + k, r.Top, r.Right, r.Bottom); break;
                        default: b = new Rectangle(r.Right - k, r.Top, k, r.Height); r = Rectangle.FromLTRB(r.Left, r.Top, r.Right - k, r.Bottom); break;
                    }
                    used[s] += k;
                    bands.Add(b);
                    if (TraceOn) PeelTrace.Append("TBLR"[s]).Append(k).Append(' ');
                    peeled = true;
                }
                if (!peeled) break;
            }
            return bands;
        }

        // cell of line k (counted from side s) at position j along it
        static int At(Rectangle r, int s, int k, int j, int gw)
        {
            int x, y;
            if (s < 2) { y = s == 0 ? r.Top + k : r.Bottom - 1 - k; x = r.Left + j; }
            else { x = s == 2 ? r.Left + k : r.Right - 1 - k; y = r.Top + j; }
            return y * gw + x;
        }

        // How many lines from side s (0 top, 1 bottom, 2 left, 3 right) of r belong to the frame: at least 80% of the
        // cells it knows are static, it knows at least half of them (the rest are still being learned, e.g. after a
        // resize) and hardly any of them is busy (a line of text that keeps changing is content, however short).
        static int Thick(Model m, bool[] q, bool[] mb, Rectangle r, int s)
        {
            int n = s < 2 ? r.Height : r.Width, len = s < 2 ? r.Width : r.Height;
            int k = 0;
            for (; k < n; k++)
            {
                int stat = 0, maybe = 0, busy = 0;
                for (int j = 0; j < len; j++)
                {
                    int i = At(r, s, k, j, m.GW);
                    if (mb[i]) maybe++;
                    else if (q[i]) stat++;
                    if (m.Act[i] >= ActMax) busy++;
                }
                int known = len - maybe;
                if (known * 2 < len || stat < known * 0.8 || busy > len * 0.06) break;
            }
            return k;
        }

        // the clearest edge between two lines within the first `room` lines of side s: where the look changes most
        // (a panel's background or border ends). 0 when there is no real edge.
        // a run of static lines often goes on a few lines into the content (its still margin): end the band at the
        // clearest edge among its last five lines, the panel's real border
        static int Refine(Model m, Rectangle r, int s, int k)
        {
            int e = Cut(m, r, s, Math.Max(1, k - 5), k);
            return e > 0 ? e : k;
        }

        // the clearest edge between line k-1 and k for k in from..room, or 0 when none is clear enough
        static int Cut(Model m, Rectangle r, int s, int from, int room)
        {
            int n = s < 2 ? r.Height : r.Width;
            room = Math.Min(room, n - 1);
            int best = 0;
            double bestE = EdgeMin - 0.0001;
            for (int k = Math.Max(1, from); k <= room; k++)
            {
                double e = Edge(m, r, s, k);
                if (e >= bestE) { bestE = e; best = k; }        // equally clear: the outer one keeps the whole bar
            }
            return best;
        }

        // How much line k-1 and line k (from side s) look like the two sides of a panel border: the share of their
        // cells that differ (learned colours). A border or a change of background differs all along; the edge of a
        // block of text only here and there.
        const double EdgeMin = 0.75;
        static double Edge(Model m, Rectangle r, int s, int k)
        {
            int len = s < 2 ? r.Width : r.Height, hit = 0, seen = 0;
            for (int j = 0; j < len; j++)
            {
                int a = m.Ref[At(r, s, k - 1, j, m.GW)], b = m.Ref[At(r, s, k, j, m.GW)];
                if (a < 0 || b < 0) continue;
                seen++;
                if (Diff(a, b) >= 6) hit++;
            }
            return seen > 0 ? hit / (double)seen : 0;
        }

        // From the first line of a band that has the content's own background on, the band belongs to the content: a
        // chat's pinned last prompt, an input box, a breadcrumb line, a still margin. Chrome (a title bar, a tab strip, a
        // status bar) has a background of its own. The band ends at the last full edge before that line. 0: the band is
        // the content's own from its first line on; -1: no full edge before it (yet: a side bar may still cross it).
        static int Trim(Model m, Rectangle r, int s, int k)
        {
            int n = s < 2 ? r.Height : r.Width;
            if (k >= n) return k;
            int bg = Background(m, r, s, k, Math.Min(n, k + 3));
            if (bg < 0) return k;
            int j = 0;
            while (j < k && Share(m, r, s, j, bg) < 0.6) j++;
            if (j >= k) return k;
            if (j == 0) return 0;
            for (int e = j; e >= 1; e--) if (Edge(m, r, s, e) >= EdgeMin) return e;
            return -1;
        }

        // the most common learned look of lines from..to-1 (side s), or -1
        static int Background(Model m, Rectangle r, int s, int from, int to)
        {
            int len = s < 2 ? r.Width : r.Height;
            var count = new Dictionary<int, int>();
            var sample = new Dictionary<int, int>();
            int best = -1, bestN = 0;
            for (int k = from; k < to; k++)
                for (int j = 0; j < len; j++)
                {
                    int v = m.Ref[At(r, s, k, j, m.GW)];
                    if (v < 0) continue;
                    int key = ((v >> 3) & 0x1F) | (((v >> 11) & 0x1F) << 5) | (((v >> 19) & 0x1F) << 10);
                    int c;
                    count.TryGetValue(key, out c);
                    count[key] = ++c;
                    if (c == 1) sample[key] = v;
                    if (c > bestN) { bestN = c; best = sample[key]; }
                }
            return bestN * 3 >= len ? best : -1;                 // no clear background: say nothing
        }

        // the share of line k's learned cells that look like colour bg
        static double Share(Model m, Rectangle r, int s, int k, int bg)
        {
            int len = s < 2 ? r.Width : r.Height, hit = 0, seen = 0;
            for (int j = 0; j < len; j++)
            {
                int v = m.Ref[At(r, s, k, j, m.GW)];
                if (v < 0) continue;
                seen++;
                if (Diff(v, bg) < 6) hit++;
            }
            return seen > 0 ? hit / (double)seen : 0;
        }

        // the parts of a band that are not static (a clock, a progress bar...), in window pixels: left undimmed
        static List<Rectangle> Holes(Model m, bool[] q, Rectangle r)
        {
            var cells = new List<Rectangle>();
            var open = new Dictionary<long, Rectangle>();
            for (int y = r.Top; y < r.Bottom; y++)
            {
                var next = new Dictionary<long, Rectangle>();
                int x = r.Left;
                while (x < r.Right)
                {
                    if (q[y * m.GW + x]) { x++; continue; }
                    int x0 = x;
                    while (x < r.Right && !q[y * m.GW + x]) x++;
                    long key = ((long)x0 << 20) | (long)x;
                    Rectangle prev;
                    if (open.TryGetValue(key, out prev)) { next[key] = new Rectangle(prev.X, prev.Y, prev.Width, prev.Height + 1); open.Remove(key); }
                    else next[key] = new Rectangle(x0, y, x - x0, 1);
                }
                foreach (var kv in open) cells.Add(kv.Value);
                open = next;
            }
            foreach (var kv in open) cells.Add(kv.Value);
            var px = new List<Rectangle>();
            int c = m.Cell;
            foreach (var h in cells) px.Add(Rectangle.FromLTRB(m.ColPx(h.Left), m.RowPx(h.Top), m.ColPx(h.Right - 1) + c, m.RowPx(h.Bottom - 1) + c));
            return px;
        }

        // the brightest static cell (R+G+B) of a band
        static int MaxSum(Model m, Rectangle r, bool[] q)
        {
            int mx = 0;
            for (int y = r.Top; y < r.Bottom; y++)
                for (int x = r.Left; x < r.Right; x++)
                {
                    int i = y * m.GW + x;
                    int v = m.Ref[i];
                    if (v < 0 || !q[i]) continue;
                    int s = (v & 0xFF) + ((v >> 8) & 0xFF) + ((v >> 16) & 0xFF);
                    if (s > mx) mx = s;
                }
            return mx;
        }

        // windows that are gone, or not seen for 10 minutes, are forgotten; one that waits on another virtual desktop or
        // minimized keeps what it learned for 4 hours (several desktops, each with its own VS Code: switching back finds
        // its bands at once)
        void Prune(int now)
        {
            List<IntPtr> dead = null;
            foreach (var kv in models)
            {
                bool alive = AliveCheck != null ? AliveCheck(kv.Key) : Native.IsWindow(kv.Key);
                int keep = alive && (Native.Cloaked(kv.Key) || Native.IsIconic(kv.Key)) ? 144000 : 6000;
                if (!alive || now - kv.Value.SeenAt > keep) (dead ?? (dead = new List<IntPtr>())).Add(kv.Key);
            }
            if (dead == null) return;
            foreach (var h in dead) { models[h].Free(); models.Remove(h); }
        }
    }

    // =====================================================================================================================
    // How a piece looks: per-pixel alpha, solid inside, soft sides fading out over one cell
    // =====================================================================================================================
    static class Shade
    {
        public static byte[] Mask(Piece p, Rectangle box, int c, List<Rectangle> others)
        {
            int w = box.Width, h = box.Height;
            var m = new byte[w * h];
            var ax = new float[w];
            var ay = new float[h];
            for (int i = 0; i < w; i++) { float x = box.X + i + 0.5f; ax[i] = Math.Min(Edge(x - p.L, p.SL, c), Edge(p.R - x, p.SR, c)); }
            for (int j = 0; j < h; j++) { float y = box.Y + j + 0.5f; ay[j] = Math.Min(Edge(y - p.T, p.ST, c), Edge(p.B - y, p.SB, c)); }
            for (int j = 0; j < h; j++)
            {
                if (ay[j] <= 0) continue;
                int row = j * w;
                for (int i = 0; i < w; i++)
                {
                    float v = ax[i] * ay[j];
                    if (v > 0) m[row + i] = (byte)(v * 255f + 0.5f);
                }
            }
            // the parts of the band that change stay clear, fading in over half a cell around them
            if (p.Holes != null && p.Holes.Count > 0)
            {
                int f = Math.Max(2, c / 2);
                foreach (var hr in p.Holes)
                {
                    var r = Rectangle.Intersect(Rectangle.FromLTRB(hr.Left - f, hr.Top - f, hr.Right + f, hr.Bottom + f), box);
                    if (r.Width <= 0 || r.Height <= 0) continue;
                    for (int y = r.Top; y < r.Bottom; y++)
                    {
                        int dy = y < hr.Top ? hr.Top - y : (y >= hr.Bottom ? y - hr.Bottom + 1 : 0);
                        int row = (y - box.Y) * w - box.X;
                        for (int x = r.Left; x < r.Right; x++)
                        {
                            int dx = x < hr.Left ? hr.Left - x : (x >= hr.Right ? x - hr.Right + 1 : 0);
                            int d = Math.Max(dx, dy);
                            if (d >= f) continue;
                            float keep = d / (float)f;
                            m[row + x] = (byte)(m[row + x] * keep);
                        }
                    }
                }
            }
            // what another piece covers is dimmed by that piece only
            if (others != null)
                foreach (var o in others)
                {
                    var r = Rectangle.Intersect(o, box);
                    if (r.Width <= 0 || r.Height <= 0) continue;
                    for (int y = r.Top; y < r.Bottom; y++)
                    {
                        int row = (y - box.Y) * w - box.X;
                        for (int x = r.Left; x < r.Right; x++) m[row + x] = 0;
                    }
                }
            return m;
        }

        // d: distance inside the side (negative outside)
        static float Edge(float d, byte kind, int c)
        {
            if (kind != Piece.Soft) return d >= 0 ? 1f : 0f;
            float t = (d + c) / c;
            if (t <= 0) return 0f;
            if (t >= 1) return 1f;
            return t * t * (3 - 2 * t);
        }
    }

    // =====================================================================================================================
    // A dim layer: click-through (except while calibrating), never activated, invisible to every capture, owned by the
    // window under it
    // =====================================================================================================================
    class Layer : Form
    {
        public IntPtr OwnerHwnd;
        public string OwnerRect = "", Exe = "", Sig = "";
        public int WinX, WinY, WinW, WinH, Cell;
        public Piece P;
        public List<Rectangle> Others;
        public Rectangle Box;          // window pixels
        public Rectangle R { get; set; }   // screen pixels
        public int Alpha, Target, Speed = 3;
        public long HoverUntil;
        public bool Dying;
        public event Action<Layer> Clicked;
        Color color = Color.Black;
        byte[] mask;

        public Layer()
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            AutoScaleMode = AutoScaleMode.None;
            Cursor = Cursors.Hand;
            CreateHandle();
            int one = 1;
            Native.DwmSetWindowAttribute(Handle, 3, ref one, 4);                 // no show / hide animation
            if (!Program.VisibleLayers) Native.SetWindowDisplayAffinity(Handle, 0x11);   // never in any capture
        }

        protected override CreateParams CreateParams
        {
            get
            {
                var cp = base.CreateParams;
                cp.Style = unchecked((int)0x80000000);                         // WS_POPUP
                cp.ExStyle |= 0x80000 | 0x20 | 0x80 | 0x08000000;              // LAYERED | TRANSPARENT | TOOLWINDOW | NOACTIVATE
                return cp;
            }
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x21) { m.Result = new IntPtr(3); return; }   // WM_MOUSEACTIVATE -> MA_NOACTIVATE
            if (m.Msg == 0x201) { var h = Clicked; if (h != null) h(this); m.Result = IntPtr.Zero; return; }   // WM_LBUTTONDOWN
            base.WndProc(ref m);
        }

        public void Set(Found f, Color c)
        {
            OwnerHwnd = f.Owner; OwnerRect = f.OwnerRect; Exe = f.Exe; Sig = f.Sig;
            WinX = f.X; WinY = f.Y; WinW = f.W; WinH = f.H; Cell = f.Cell;
            P = f.P; Others = f.Others; Box = f.Box;
            R = new Rectangle(f.X + Box.X, f.Y + Box.Y, Box.Width, Box.Height);
            color = c;
            mask = Shade.Mask(P, Box, Cell, Others);
            Push(true);
        }

        public void Recolor(Color c)
        {
            if (c == color) return;
            color = c;
            Push(true);
        }

        public void SetAlpha(int a)
        {
            Alpha = Math.Max(0, Math.Min(255, a));
            Push(false);
        }

        public void SetClickable(bool on)
        {
            long ex = Native.GetWindowLongPtr(Handle, -20).ToInt64();
            long want = on ? (ex & ~0x20L) : (ex | 0x20L);
            if (want != ex) Native.SetWindowLongPtr(Handle, -20, new IntPtr(want));
        }

        void Push(bool content)
        {
            var bf = new Native.BLENDFUNCTION { BlendOp = 0, BlendFlags = 0, SourceConstantAlpha = (byte)Alpha, AlphaFormat = 1 };
            if (!content)
            {
                Native.UpdateLayeredWindowBlend(Handle, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 0, ref bf, 2);
                return;
            }
            int w = Box.Width, h = Box.Height;
            if (w <= 0 || h <= 0 || mask == null) return;
            var screen = Native.GetDC(IntPtr.Zero);
            var mem = Native.CreateCompatibleDC(screen);
            var bi = new Native.BITMAPINFOHEADER();
            bi.biSize = 40; bi.biWidth = w; bi.biHeight = -h; bi.biPlanes = 1; bi.biBitCount = 32;
            IntPtr bits;
            var bmp = Native.CreateDIBSection(screen, ref bi, 0, out bits, IntPtr.Zero, 0);
            var old = Native.SelectObject(mem, bmp);
            var px = new int[w * h];
            int cr = color.R, cg = color.G, cb = color.B;
            for (int i = 0; i < px.Length; i++)
            {
                int a = mask[i];
                if (a == 0) continue;
                px[i] = (a << 24) | ((cr * a / 255) << 16) | ((cg * a / 255) << 8) | (cb * a / 255);   // premultiplied
            }
            Marshal.Copy(px, 0, bits, px.Length);
            var dst = new Native.POINT { x = R.X, y = R.Y };
            var size = new Native.SIZE { cx = w, cy = h };
            var src = new Native.POINT();
            Native.UpdateLayeredWindow(Handle, screen, ref dst, ref size, mem, ref src, 0, ref bf, 2);
            Native.SelectObject(mem, old);
            Native.DeleteObject(bmp);
            Native.DeleteDC(mem);
            Native.ReleaseDC(IntPtr.Zero, screen);
        }

        // right above its owner, under everything else
        public void Place()
        {
            if (Native.GetWindowLongPtr(Handle, -8) != OwnerHwnd) Native.SetWindowLongPtr(Handle, -8, OwnerHwnd);
            IntPtr after = IntPtr.Zero;
            uint flags = 0x0053;                                                // NOSIZE | NOMOVE | NOACTIVATE | SHOWWINDOW
            var above = Native.GetWindow(OwnerHwnd, 3);
            if (above == Handle) flags |= 0x0004;
            else if (above != IntPtr.Zero) after = above;
            else if ((Native.GetWindowLongPtr(OwnerHwnd, -20).ToInt64() & 0x8) != 0) after = new IntPtr(-1);
            Native.SetWindowPos(Handle, after, 0, 0, 0, 0, flags);
        }

        // the piece's own rectangle in window pixels (what a calibration click removes)
        public Rectangle PieceRect { get { return P.Rect; } }

        public bool Near(int x, int y, int pad)
        {
            int l = WinX + P.L - pad, t = WinY + P.T - pad, r = WinX + P.R + pad, b = WinY + P.B + pad;
            return x >= l && x < r && y >= t && y < b;
        }
    }

    // =====================================================================================================================
    // Host: hidden window (messages from the engine), analysis thread, layers, hover, fades, calibration
    // =====================================================================================================================
    class Host : Form
    {
        readonly int mainPid;
        readonly string ini;
        readonly string dryFile;
        readonly string skipFile;
        readonly Analyzer an = new Analyzer();
        readonly List<Layer> layers = new List<Layer>();
        readonly System.Windows.Forms.Timer hover = new System.Windows.Forms.Timer();
        readonly System.Windows.Forms.Timer fade = new System.Windows.Forms.Timer();
        readonly System.Windows.Forms.Timer calTimer = new System.Windows.Forms.Timer();
        readonly Stopwatch clock = Stopwatch.StartNew();
        readonly Dictionary<IntPtr, long> lastShown = new Dictionary<IntPtr, long>();
        Thread worker;
        volatile bool quit;
        readonly AutoResetEvent wake = new AutoResetEvent(false);
        long previewUntil, calibUntil, noteUntil, pendingAt;
        IntPtr pendingOwner;
        string pendingRect = "";
        int calRemoved;
        NoteForm note;
        static readonly Color PreviewColor = Color.FromArgb(0, 168, 255);
        const int TickMs = 2000;

        long Ms { get { return clock.ElapsedMilliseconds; } }
        bool Calibrating { get { return calibUntil > 0 && Ms < calibUntil; } }

        public Host(int mainPid, string ini, string dryFile)
        {
            this.mainPid = mainPid;
            this.ini = ini;
            this.dryFile = dryFile;
            skipFile = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(ini)), "staticguard-skip.txt");
            Text = "OLEDEngine.StaticGuard";
            ShowInTaskbar = false;
            FormBorderStyle = FormBorderStyle.None;
            an.S = Settings.Load(ini);
            an.Skips = SkipRect.Load(skipFile);
            if (mainPid > 0) an.SkipPids.Add(mainPid);
            if (Program.AlsoPid > 0) an.SkipPids.Add(Program.AlsoPid);
            CreateHandle();
            hover.Interval = 80;
            hover.Tick += delegate { HoverTick(); };
            hover.Start();
            fade.Interval = 16;
            fade.Tick += delegate { FadeTick(); };
            calTimer.Interval = 1000;
            calTimer.Tick += delegate { CalTick(); };
            worker = new Thread(Work) { IsBackground = true, Priority = ThreadPriority.BelowNormal, Name = "StaticGuard" };
            worker.Start();
        }

        protected override void SetVisibleCore(bool value) { base.SetVisibleCore(false); }

        protected override void WndProc(ref Message m)
        {
            switch (m.Msg)
            {
                case 0x8051: Reload(); m.Result = IntPtr.Zero; return;
                case 0x8052: SetPaused(m.WParam != IntPtr.Zero); m.Result = IntPtr.Zero; return;
                case 0x8053: Preview(); m.Result = IntPtr.Zero; return;
                case 0x8054: Dump(Path.Combine(Path.GetDirectoryName(Path.GetDirectoryName(Path.GetFullPath(ini))), "logs\\staticguard.txt")); m.Result = IntPtr.Zero; return;
                case 0x8055: Calibrate(m.WParam.ToInt32()); m.Result = IntPtr.Zero; return;
                case 0x8056: ClearSkips(); m.Result = IntPtr.Zero; return;
            }
            base.WndProc(ref m);
        }

        // ---- analysis thread ----
        void Work()
        {
            while (!quit)
            {
                try
                {
                    if (mainPid > 0 && !Alive(mainPid)) { BeginInvoke((MethodInvoker)delegate { Application.Exit(); }); return; }
                    var found = an.Tick();
                    if (!quit && IsHandleCreated) BeginInvoke((MethodInvoker)delegate { Apply(found); });
                }
                catch (Exception e) { an.LastError = e.Message; }
                wake.WaitOne(an.Calibrating ? 1000 : (an.Calm ? TickMs * 2 : TickMs));     // nothing moving: look half as often
            }
        }

        static bool Alive(int pid)
        {
            try { var p = Process.GetProcessById(pid); return !p.HasExited; } catch { return false; }
        }

        public static string RectOf(IntPtr h)
        {
            Native.RECT r;
            Native.GetWindowRect(h, out r);
            return r.left + "," + r.top + "," + r.right + "," + r.bottom;
        }

        // ---- UI thread ----
        void Reload()
        {
            an.S = Settings.Load(ini);
            an.Skips = SkipRect.Load(skipFile);
            if (!an.S.Enabled) { DropAll(true); BeginInvoke((MethodInvoker)delegate { Application.Exit(); }); return; }
            int a = AlphaNow();
            foreach (var l in layers) if (!l.Dying) l.Target = Ms < l.HoverUntil ? 0 : a;
            fade.Start();
        }

        void SetPaused(bool on)
        {
            an.Paused = on;
            if (on) DropAll(false);
        }

        int AlphaNow()
        {
            if (Calibrating || Ms < previewUntil) return 150;
            return (int)Math.Round(an.S.Percent * 2.55);
        }

        Color ColorNow() { return (Calibrating || Ms < previewUntil) ? PreviewColor : Color.Black; }

        void Apply(List<Found> found)
        {
            if (found == null)
            {
                if (an.Paused || !an.S.Enabled) DropAll(false);
                if (dryFile != null) Dump(dryFile);
                return;      // idle: keep what is shown
            }
            if (dryFile != null) { DumpFound(found); return; }
            bool cal = Calibrating;
            int a = AlphaNow();
            var col = ColorNow();
            var used = new HashSet<Layer>();
            foreach (var f in found)
            {
                if (RectOf(f.Owner) != f.OwnerRect) continue;       // its window is moving: wait until it stops
                var box = new Rectangle(f.X + f.Box.X, f.Y + f.Box.Y, f.Box.Width, f.Box.Height);
                Layer best = null; double bestIou = 0;
                foreach (var l in layers)
                {
                    if (l.Dying || l.OwnerHwnd != f.Owner || used.Contains(l)) continue;
                    double iou = Iou(l.R, box);
                    if (iou > bestIou) { bestIou = iou; best = l; }
                }
                if (best != null && bestIou >= 0.5)
                {
                    used.Add(best);
                    if (best.Sig != f.Sig || best.R != box) best.Set(f, col);
                    continue;
                }
                var nl = new Layer();
                nl.Clicked += OnLayerClick;
                nl.Set(f, col);
                nl.SetClickable(cal);
                long seen;
                nl.Speed = lastShown.TryGetValue(f.Owner, out seen) && Ms - seen < 30000 ? 20 : 3;   // coming back after a move: quick
                nl.Target = a;
                nl.Place();
                layers.Add(nl);
                used.Add(nl);
            }
            foreach (var l in layers)
                if (!used.Contains(l) && !l.Dying) { l.Dying = true; l.Target = 0; }
            fade.Start();
        }

        static double Iou(Rectangle a, Rectangle b)
        {
            var i = Rectangle.Intersect(a, b);
            double inter = i.Width * (double)i.Height;
            double uni = a.Width * (double)a.Height + b.Width * (double)b.Height - inter;
            return uni > 0 ? inter / uni : 0;
        }

        void DropAll(bool now)
        {
            foreach (var l in layers)
            {
                if (now) { l.Dispose(); continue; }
                l.Dying = true; l.Target = 0;
            }
            if (now) layers.Clear(); else fade.Start();
        }

        void Hide(Layer l)
        {
            l.Dying = true; l.Target = 0; l.SetAlpha(0);
            Native.ShowWindow(l.Handle, 0);
        }

        // every 80 ms: mouse near a layer clears it; a moved / closed / minimized owner hides its layers at once and they
        // come back (from what was learned) as soon as it has been still for a moment
        void HoverTick()
        {
            long t = Ms;
            if (note != null && t > noteUntil) { note.Dispose(); note = null; }
            if (pendingOwner != IntPtr.Zero && t >= pendingAt)
            {
                string r = Native.IsWindow(pendingOwner) ? RectOf(pendingOwner) : "";
                if (r != pendingRect) { pendingRect = r; pendingAt = t + 350; }
                else { pendingOwner = IntPtr.Zero; wake.Set(); }
            }
            if (layers.Count == 0) return;
            Native.POINT p;
            Native.GetCursorPos(out p);
            bool cal = Calibrating;
            int a = AlphaNow();
            bool any = false;
            foreach (var l in layers)
            {
                if (l.Dying) continue;
                if (!Native.IsWindow(l.OwnerHwnd) || Native.IsIconic(l.OwnerHwnd) || !Native.IsWindowVisible(l.OwnerHwnd)
                    || Native.Cloaked(l.OwnerHwnd)) { Hide(l); any = true; continue; }       // (cloaked: on another virtual desktop)
                string r = RectOf(l.OwnerHwnd);
                if (r != l.OwnerRect)
                {
                    Hide(l); any = true;
                    pendingOwner = l.OwnerHwnd; pendingRect = r; pendingAt = t + 350;
                    continue;
                }
                if (l.Alpha > 0) lastShown[l.OwnerHwnd] = t;
                if (!cal && an.S.HoverClear && l.Near(p.x, p.y, 12)) l.HoverUntil = t + 1200;
                int want = (!cal && t < l.HoverUntil) ? 0 : a;
                if (l.Target != want) { l.Target = want; any = true; }
            }
            if (lastShown.Count > 300) lastShown.Clear();
            if (any) fade.Start();
        }

        // fade in gently (~0.5 s; quick when coming back after a move), clear fast (~0.15 s)
        void FadeTick()
        {
            bool busy = false;
            for (int i = layers.Count - 1; i >= 0; i--)
            {
                var l = layers[i];
                if (l.Alpha != l.Target)
                {
                    l.SetAlpha(l.Alpha < l.Target ? Math.Min(l.Target, l.Alpha + l.Speed) : Math.Max(l.Target, l.Alpha - 28));
                    busy = true;
                }
                if (l.Dying && l.Alpha == 0) { l.Dispose(); layers.RemoveAt(i); }
            }
            if (!busy) fade.Stop();
        }

        int LiveCount()
        {
            int n = 0;
            foreach (var l in layers) if (!l.Dying) n++;
            return n;
        }

        // ---- "Megmutatom" ----
        void Preview()
        {
            if (Calibrating) return;
            if (LiveCount() == 0)
            {
                Note("Statikus elemek: még nincs mit sötétíteni.\nHasználd a gépet pár percig (görgess, válts fület),\nvagy indítsd el a Kalibrálást.", 5000);
                return;
            }
            previewUntil = Ms + 4000;
            foreach (var l in layers) if (!l.Dying) { l.Recolor(PreviewColor); l.Target = 150; }
            fade.Start();
            Note("Statikus elemek: " + LiveCount() + " terület sötétítve (most kékkel jelölve).", 5000);
            var t = new System.Windows.Forms.Timer { Interval = 4000 };
            t.Tick += delegate
            {
                t.Stop(); t.Dispose();
                previewUntil = 0;
                if (Calibrating) return;
                int a = AlphaNow();
                foreach (var l in layers) { l.Recolor(Color.Black); if (!l.Dying) l.Target = Ms < l.HoverUntil ? 0 : a; }
                fade.Start();
            };
            t.Start();
        }

        // ---- "Kalibrálás" ----
        void Calibrate(int sec)
        {
            if (sec <= 0 || sec > 600) sec = 40;
            if (an.Paused || !an.S.Enabled) return;
            calibUntil = Ms + sec * 1000L;
            calRemoved = 0;
            previewUntil = 0;
            an.Calibrate(sec);
            foreach (var l in layers) if (!l.Dying) { l.Recolor(PreviewColor); l.SetClickable(true); l.HoverUntil = 0; l.Target = 150; }
            fade.Start();
            calTimer.Start();
            CalTick();
            wake.Set();
        }

        void CalTick()
        {
            long left = calibUntil - Ms;
            if (left <= 0) { EndCalibration(); return; }
            int n = LiveCount();
            Note("Kalibrálás – még " + ((left + 999) / 1000) + " mp\n"
                + "Használd a gépet szokás szerint: görgess, válts fület, nyisd meg az appjaidat.\n"
                + "Kék = ezt sötétíti (" + n + " terület). Amire rákattintasz, azt soha többé nem."
                + (calRemoved > 0 ? "\nKivéve eddig: " + calRemoved : ""), 1500);
        }

        void EndCalibration()
        {
            calTimer.Stop();
            calibUntil = 0;
            an.EndCalibration();
            int a = AlphaNow();
            foreach (var l in layers) { l.Recolor(Color.Black); l.SetClickable(false); if (!l.Dying) l.Target = a; }
            fade.Start();
            int skips = SkipRect.Count(an.Skips);
            Note("Kalibrálás kész: " + LiveCount() + " terület sötétítve" + (skips > 0 ? ", " + skips + " kivétel" : "") + ".", 5000);
        }

        void OnLayerClick(Layer l)
        {
            if (!Calibrating || l.Dying) return;
            var r = l.PieceRect;
            var k = SkipRect.From(l.Exe, r, l.WinW, l.WinH, l.Cell / 8.0);
            var d = new Dictionary<string, List<SkipRect>>(StringComparer.OrdinalIgnoreCase);
            foreach (var kv in an.Skips) d[kv.Key] = new List<SkipRect>(kv.Value);
            List<SkipRect> list;
            if (!d.TryGetValue(l.Exe, out list)) d[l.Exe] = list = new List<SkipRect>();
            list.Add(k);
            try { SkipRect.Save(skipFile, d); } catch (Exception e) { an.LastError = "skip file: " + e.Message; }
            an.Skips = d;
            calRemoved++;
            Hide(l);
            fade.Start();
            CalTick();
            wake.Set();
        }

        void ClearSkips()
        {
            int n = SkipRect.Count(an.Skips);
            an.Skips = new Dictionary<string, List<SkipRect>>(StringComparer.OrdinalIgnoreCase);
            try { if (File.Exists(skipFile)) File.Delete(skipFile); } catch { }
            Note(n > 0 ? "Kivételek törölve (" + n + "). A következő percekben újra megtanulja ezeket a részeket is." : "Nincs törölhető kivétel.", 5000);
            wake.Set();
        }

        void Note(string text, int ms)
        {
            if (dryFile != null) return;            // test runs show nothing
            if (note == null || note.IsDisposed) note = new NoteForm(text);
            else note.SetText(text);
            var sc = Screen.FromPoint(Cursor.Position).WorkingArea;
            int x = sc.Left + (sc.Width - note.Width) / 2, y = sc.Bottom - note.Height - 40;
            Native.SetWindowPos(note.Handle, new IntPtr(-1), x, y, note.Width, note.Height, 0x0050);
            noteUntil = Ms + ms;
        }

        // ---- diagnostics ----
        void Dump(string path)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("StaticGuard  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
                sb.AppendLine("enabled=" + an.S.Enabled + " paused=" + an.Paused + " pct=" + an.S.Percent + " learn=" + an.S.LearnSec + "s ticks=" + an.Ticks
                    + " lastMs=" + an.LastMs + " maxMs=" + an.MaxMs + " capMs=" + an.CapMs + " windows=" + an.Modeled + "/" + an.ModelCount
                    + " calibrating=" + Calibrating + " skips=" + SkipRect.Count(an.Skips)
                    + " cpu=" + Process.GetCurrentProcess().TotalProcessorTime.TotalSeconds.ToString("0.0") + "s"
                    + (an.LastError.Length > 0 ? " error=" + an.LastError : ""));
                sb.Append(an.Stats());
                foreach (var l in layers)
                    sb.AppendLine("layer " + l.R.X + "," + l.R.Y + " " + l.R.Width + "x" + l.R.Height + " piece=" + l.P.Sig() + " owner=" + l.Exe + " alpha=" + l.Alpha + (l.Dying ? " dying" : ""));
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                File.WriteAllText(path, sb.ToString(), Encoding.UTF8);
            }
            catch { }
        }

        void DumpFound(List<Found> found)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("StaticGuard (test)  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  ticks=" + an.Ticks + " lastMs=" + an.LastMs + " capMs=" + an.CapMs
                    + " windows=" + an.Modeled + "/" + an.ModelCount + " calm=" + an.Calm + " maxMs=" + an.MaxMs
                    + " cpu=" + Process.GetCurrentProcess().TotalProcessorTime.TotalSeconds.ToString("0.0") + "s" + (an.LastError.Length > 0 ? " error=" + an.LastError : ""));
                sb.Append(an.Stats());
                foreach (var f in found)
                    sb.AppendLine("found " + (f.X + f.P.L) + "," + (f.Y + f.P.T) + "," + (f.X + f.P.R) + "," + (f.Y + f.P.B) + " sides=" + f.P.SL + f.P.ST + f.P.SR + f.P.SB + " owner=" + f.Exe);
                File.WriteAllText(dryFile, sb.ToString(), Encoding.UTF8);
            }
            catch { }
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            quit = true;
            wake.Set();
            DropAll(true);
            base.OnFormClosed(e);
        }
    }

    // small "toast" for messages (preview, calibration)
    class NoteForm : Form
    {
        readonly Label lbl;

        public NoteForm(string text)
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            BackColor = Color.FromArgb(32, 34, 40);
            AutoScaleMode = AutoScaleMode.None;
            lbl = new Label
            {
                ForeColor = Color.FromArgb(236, 238, 244),
                Font = new Font("Segoe UI", 11f),
                AutoSize = true,
                Location = new Point(22, 16),
                BackColor = Color.Transparent
            };
            Controls.Add(lbl);
            SetText(text);
            CreateHandle();
            Native.SetWindowDisplayAffinity(Handle, 0x11);
            int pref = 2;   // DWMWCP_ROUND
            Native.DwmSetWindowAttribute(Handle, 33, ref pref, 4);
        }

        public void SetText(string text)
        {
            if (lbl.Text == text) return;
            lbl.Text = text;
            var sz = lbl.GetPreferredSize(Size.Empty);
            Size = new Size(sz.Width + 44, sz.Height + 32);
        }

        protected override CreateParams CreateParams
        {
            get
            {
                var cp = base.CreateParams;
                cp.ExStyle |= 0x80 | 0x08000000 | 0x20 | 0x80000;   // TOOLWINDOW | NOACTIVATE | TRANSPARENT | LAYERED
                return cp;
            }
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            Native.SetLayeredWindowAttributes(Handle, 0, 235, 2);
        }

        protected override bool ShowWithoutActivation { get { return true; } }
    }

    // =====================================================================================================================
    static class Native
    {
        [StructLayout(LayoutKind.Sequential)] public struct RECT { public int left, top, right, bottom; }
        [StructLayout(LayoutKind.Sequential)] public struct POINT { public int x, y; }
        [StructLayout(LayoutKind.Sequential)] public struct SIZE { public int cx, cy; }
        [StructLayout(LayoutKind.Sequential)] public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
        [StructLayout(LayoutKind.Sequential, Pack = 1)] public struct BLENDFUNCTION { public byte BlendOp, BlendFlags, SourceConstantAlpha, AlphaFormat; }
        [StructLayout(LayoutKind.Sequential)]
        public struct BITMAPINFOHEADER
        {
            public int biSize, biWidth, biHeight; public short biPlanes, biBitCount;
            public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant;
        }
        public delegate bool EnumProc(IntPtr h, IntPtr lp);

        [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
        [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr lp);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
        [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
        [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr h, int i);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] public static extern IntPtr SetWindowLongPtr(IntPtr h, int i, IntPtr v);
        [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint cmd);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint f);
        [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
        [DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(IntPtr h, uint key, byte a, uint f);
        [DllImport("user32.dll")] public static extern bool GetLayeredWindowAttributes(IntPtr h, out uint key, out byte a, out uint f);
        [DllImport("user32.dll")] public static extern bool UpdateLayeredWindow(IntPtr h, IntPtr dcDst, ref POINT dst, ref SIZE size, IntPtr dcSrc, ref POINT src, uint key, ref BLENDFUNCTION bf, uint flags);
        [DllImport("user32.dll", EntryPoint = "UpdateLayeredWindow")] public static extern bool UpdateLayeredWindowBlend(IntPtr h, IntPtr dcDst, IntPtr dst, IntPtr size, IntPtr dcSrc, IntPtr src, uint key, ref BLENDFUNCTION bf, uint flags);
        [DllImport("user32.dll")] public static extern bool SetWindowDisplayAffinity(IntPtr h, uint a);
        [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
        [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO li);
        [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT p, uint flags);
        [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
        [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h, IntPtr dc);
        [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr m, int type, out uint x, out uint y);
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int size);
        public static bool Cloaked(IntPtr h) { int c; return DwmGetWindowAttribute(h, 14, out c, 4) == 0 && c != 0; }   // DWMWA_CLOAKED
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT v, int size);
        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int size);
        [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr dc);
        [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
        [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr o);
        [DllImport("gdi32.dll")] public static extern IntPtr CreateDIBSection(IntPtr dc, ref BITMAPINFOHEADER bi, uint usage, out IntPtr bits, IntPtr sec, uint off);
        [DllImport("gdi32.dll")] public static extern int SetStretchBltMode(IntPtr dc, int mode);
        [DllImport("gdi32.dll")] public static extern bool SetBrushOrgEx(IntPtr dc, int x, int y, IntPtr prev);
        [DllImport("gdi32.dll")] public static extern bool StretchBlt(IntPtr d, int dx, int dy, int dw, int dh, IntPtr s, int sx, int sy, int sw, int sh, uint rop);
        [DllImport("gdi32.dll")] public static extern bool BitBlt(IntPtr d, int dx, int dy, int dw, int dh, IntPtr s, int sx, int sy, uint rop);
        [DllImport("gdi32.dll")] public static extern bool GdiFlush();
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern int GetPrivateProfileString(string sec, string key, string def, StringBuilder ret, int size, string file);
    }
}
