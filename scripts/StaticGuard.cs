// =====================================================================================================================
// StaticGuard.cs  -  automatic static-element dimming for OLED Engine (solyomblaze fork)
// ---------------------------------------------------------------------------------------------------------------------
// Finds the parts of the screen that stay exactly the same while the rest of their own window keeps changing
// (side bars, title bars, status bars, tab strips, activity bars...) and lays a soft, click-through black layer on them.
// No setup: open VS Code, Claude, Discord... and after a minute or two of normal use their fixed frame dims by itself,
// while the content you work on stays untouched.
//
//  1. Every TickMs each monitor is captured at 1/8 size (one averaged colour per 8x8 px cell, GDI HALFTONE).
//     Our own layers are excluded from every capture (WDA_EXCLUDEFROMCAPTURE), so the real content is always measured,
//     and screenshots / screen sharing never show them either.
//  2. A cell is "static" when it has not changed for LearnSec AND its own window changed a lot at least MinBig times
//     meanwhile. Reading a page nobody scrolls never counts; a video in another window never counts. A cell that
//     changes but comes back within 8 s (hover highlight, blinking dot) keeps its history.
//  3. Static cells of one window are closed (small gaps filled), grouped, and cut into solid rectangles. A rectangle must
//     touch the frame of its window, or another kept rectangle: the chrome of an app sits at its edges.
//  4. Each rectangle gets a layer owned by its window (menus and other windows stay above it). It fades in, clears while
//     the mouse is over it, and goes away as soon as the content under it changes or the window moves.
//
// Nothing is stored or sent anywhere: each capture is a small grid in memory that the next one overwrites.
// Built from this source by OLED Engine with the C# compiler that ships with Windows (.NET Framework 4):
//   csc /target:winexe /optimize+ /out:bin\StaticGuard.exe scripts\StaticGuard.cs
// Started as: StaticGuard.exe <main pid> <settings.ini> [/dry <dump file>]
// Messages (to the hidden window "OLEDEngine.StaticGuard"): 0x8051 reload settings, 0x8052 pause (wParam 1/0),
//   0x8053 show what is dimmed, 0x8054 write logs\staticguard.txt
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
        [STAThread]
        static void Main(string[] args)
        {
            try { Native.SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }    // physical pixels everywhere
            if (args.Length < 2) return;
            int mainPid;
            int.TryParse(args[0], out mainPid);
            string ini = args[1];
            string dry = null;
            if (args.Length >= 4 && args[2] == "/dry") dry = args[3];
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

    // ---- one window as seen by the analysis ---------------------------------------------------------------------------
    class Win
    {
        public IntPtr Hwnd;
        public int L, T, R, B;
        public int Kind;          // 0 normal, 1 desktop, 2 never dim (taskbar, ours, excluded)
    }

    // ---- what the analysis hands to the UI thread ---------------------------------------------------------------------
    class Found
    {
        public int Mon;
        public IntPtr Owner;
        public Rectangle R;
    }

    // ---- per monitor history --------------------------------------------------------------------------------------------
    class Mon
    {
        public int Idx, X, Y, W, H, Cell, GW, GH, N;
        public int[] Cur, Prev, Ref, Since, BigAt, Dist, Owner;
        public IntPtr[] Wid;
        public List<Win> Wins = new List<Win>();     // owner index i -> Wins[i-1]
        public int[] WinCells = new int[0];
        public string LayoutKey = "";
        public bool Primed, Skip;
        public IntPtr Dc, Bmp, OldBmp, Bits;

        public Mon(int idx, Rectangle r)
        {
            Idx = idx; X = r.X; Y = r.Y; W = r.Width; H = r.Height;
            Cell = 8;
            uint dx, dy;
            try
            {
                var hm = Native.MonitorFromPoint(new Native.POINT { x = X + W / 2, y = Y + H / 2 }, 2);
                if (Native.GetDpiForMonitor(hm, 0, out dx, out dy) == 0 && dx > 0) Cell = Math.Max(8, (int)Math.Round(8.0 * dx / 96.0));
            }
            catch { }
            GW = (W + Cell - 1) / Cell; GH = (H + Cell - 1) / Cell; N = GW * GH;
            Cur = new int[N]; Prev = new int[N]; Ref = new int[N]; Since = new int[N]; BigAt = new int[N]; Dist = new int[N];
            Owner = new int[N]; Wid = new IntPtr[N];
            var screen = Native.GetDC(IntPtr.Zero);
            var bi = new Native.BITMAPINFOHEADER();
            bi.biSize = 40; bi.biWidth = GW; bi.biHeight = -GH; bi.biPlanes = 1; bi.biBitCount = 32;
            Bmp = Native.CreateDIBSection(screen, ref bi, 0, out Bits, IntPtr.Zero, 0);
            Dc = Native.CreateCompatibleDC(screen);
            Native.ReleaseDC(IntPtr.Zero, screen);
            OldBmp = Native.SelectObject(Dc, Bmp);
            Native.SetStretchBltMode(Dc, 4);           // HALFTONE: every cell is the average of its pixels
            Native.SetBrushOrgEx(Dc, 0, 0, IntPtr.Zero);
        }

        public bool Capture()
        {
            var screen = Native.GetDC(IntPtr.Zero);
            bool ok = Native.StretchBlt(Dc, 0, 0, GW, GH, screen, X, Y, GW * Cell, GH * Cell, 0x00CC0020);
            Native.ReleaseDC(IntPtr.Zero, screen);
            if (ok) Marshal.Copy(Bits, Cur, 0, N);
            return ok;
        }

        public void Free()
        {
            if (Dc != IntPtr.Zero) { Native.SelectObject(Dc, OldBmp); Native.DeleteDC(Dc); Dc = IntPtr.Zero; }
            if (Bmp != IntPtr.Zero) { Native.DeleteObject(Bmp); Bmp = IntPtr.Zero; }
        }
    }

    // =====================================================================================================================
    // Analysis (background thread)
    // =====================================================================================================================
    class Analyzer
    {
        public const int SettleDs = 80;          // a changed cell that does not come back within 8 s starts over
        public const int MinBig = 5;             // big changes of its own window a cell has to live through
        public const int IdleMs = 20000;         // no capture after 20 s without input (the engine's idle dim takes over)
        public const int Near = 6;               // |dR|+|dG|+|dB| still counted as "unchanged"
        public const int DarkSum = 45;           // brightest cell (R+G+B) below this: nothing worth protecting

        public volatile Settings S;
        public volatile bool Paused;
        public readonly HashSet<int> SkipPids = new HashSet<int>();
        readonly Dictionary<int, string> pidExe = new Dictionary<int, string>();
        readonly Dictionary<IntPtr, int> winBig = new Dictionary<IntPtr, int>();
        readonly Stopwatch clock = Stopwatch.StartNew();
        List<Mon> mons = new List<Mon>();
        string monKey = "";
        public int Ticks, LastMs, MaxMs, CapMs;
        public bool Calm;                        // last tick: hardly anything changed anywhere (the next one may wait longer)
        public string LastError = "";

        int Now { get { return (int)(clock.ElapsedMilliseconds / 100) + 100; } }   // deciseconds, never 0

        public List<Found> Tick(out List<int> skippedMons)
        {
            skippedMons = new List<int>();
            var sw = Stopwatch.StartNew();
            var result = new List<Found>();
            if (!S.Enabled || Paused) return null;
            if (IdleMilliseconds() > IdleMs) return null;      // nothing moves while you are away; keep what is shown
            SyncMonitors();
            string key;
            var wins = Windows(out key);
            var fg = Native.GetForegroundWindow();
            int now = Now;
            int changedAll = 0, cellsAll = 0, cap = 0;
            foreach (var m in mons)
            {
                if (FullscreenOn(m, fg)) { m.Skip = true; skippedMons.Add(m.Idx); continue; }
                m.Skip = false;
                if (m.LayoutKey != key) { BuildOwner(m, wins); m.LayoutKey = key; changedAll += m.N; }
                var cw = Stopwatch.StartNew();
                if (!m.Capture()) { skippedMons.Add(m.Idx); continue; }
                cap += (int)cw.ElapsedMilliseconds;
                changedAll += Scan(m, now);
                cellsAll += m.N;
                result.AddRange(FindRegions(m, now));
            }
            CapMs = cap;
            Calm = cellsAll > 0 && changedAll < cellsAll / 300;
            if (winBig.Count > 600) Prune(wins);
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

        void SyncMonitors()
        {
            var sb = new StringBuilder();
            var screens = Screen.AllScreens;
            foreach (var sc in screens) sb.Append(sc.Bounds.ToString()).Append(';');
            if (sb.ToString() == monKey) return;
            foreach (var m in mons) m.Free();
            mons = new List<Mon>();
            monKey = sb.ToString();
            int i = 0;
            foreach (var sc in screens)
            {
                i++;
                if (sc.Bounds.Width >= 64 && sc.Bounds.Height >= 64) mons.Add(new Mon(i, sc.Bounds));
            }
        }

        public IEnumerable<Mon> Monitors { get { return mons; } }

        // Visible top-level windows, top first
        List<Win> Windows(out string key)
        {
            var list = new List<Win>();
            var sb = new StringBuilder();
            bool stop = false;
            Native.EnumWindows(delegate (IntPtr h, IntPtr lp)
            {
                if (stop) return false;
                if (!Native.IsWindowVisible(h) || Native.IsIconic(h)) return true;
                int cloaked = 0;
                Native.DwmGetWindowAttribute(h, 14, out cloaked, 4);
                if (cloaked != 0) return true;
                long ex = Native.GetWindowLongPtr(h, -20).ToInt64();
                if ((ex & 0x20) != 0) return true;              // click-through layers (ours and other apps' overlays) own nothing
                long st = Native.GetWindowLongPtr(h, -16).ToInt64();
                // see-through overlays (NVIDIA / Steam / Game Bar...) and tool popups: layered, tool window or never-activated,
                // no title bar. They draw almost nothing, so the window under them is the real owner of what is on screen.
                if ((ex & 0x80000) != 0 && (ex & (0x80 | 0x08000000)) != 0 && (st & 0xC00000) != 0xC00000) return true;
                var cls = new StringBuilder(64);
                Native.GetClassName(h, cls, 64);
                string c = cls.ToString();
                int kind = 0;
                if (c == "Progman" || c == "WorkerW") kind = 1;
                else if (c == "Shell_TrayWnd" || c == "Shell_SecondaryTrayWnd") kind = 2;
                else
                {
                    uint pid;
                    Native.GetWindowThreadProcessId(h, out pid);
                    if (SkipPids.Contains((int)pid)) kind = 2;
                    else if (S.Exclude.Count > 0 && S.Exclude.Contains(ExeOf((int)pid))) kind = 2;
                }
                Native.RECT r;
                if (Native.DwmGetWindowAttribute(h, 9, out r, 16) != 0) Native.GetWindowRect(h, out r);
                if (r.right - r.left < 8 || r.bottom - r.top < 8) return true;
                list.Add(new Win { Hwnd = h, L = r.left, T = r.top, R = r.right, B = r.bottom, Kind = kind });
                sb.Append(h.ToInt64()).Append(':').Append(r.left).Append(',').Append(r.top).Append(',').Append(r.right).Append(',').Append(r.bottom).Append(',').Append(kind).Append(';');
                if (kind == 1) stop = true;                     // the desktop is at the bottom; nothing under it matters
                return !stop;
            }, IntPtr.Zero);
            key = sb.ToString();
            return list;
        }

        string ExeOf(int pid)
        {
            string exe;
            if (pidExe.TryGetValue(pid, out exe)) return exe;
            exe = "";
            try { exe = Process.GetProcessById(pid).ProcessName; } catch { }
            pidExe[pid] = exe;
            return exe;
        }

        static void BuildOwner(Mon m, List<Win> wins)
        {
            Array.Clear(m.Owner, 0, m.N);
            m.Wins = new List<Win>();
            int cell = m.Cell, half = cell / 2;
            for (int i = wins.Count - 1; i >= 0; i--)
            {
                var w = wins[i];
                int l = Math.Max(w.L, m.X), t = Math.Max(w.T, m.Y), r = Math.Min(w.R, m.X + m.W), b = Math.Min(w.B, m.Y + m.H);
                if (r - l < cell || b - t < cell) continue;
                int id;
                if (w.Kind == 1) id = 0;
                else if (w.Kind == 2) id = -1;
                else { m.Wins.Add(w); id = m.Wins.Count; }
                int cx0 = (l - m.X + half) / cell, cx1 = Math.Min(m.GW, (r - m.X + half) / cell);
                int cy0 = (t - m.Y + half) / cell, cy1 = Math.Min(m.GH, (b - m.Y + half) / cell);
                for (int y = cy0; y < cy1; y++)
                {
                    int row = y * m.GW;
                    for (int x = cx0; x < cx1; x++) m.Owner[row + x] = id;
                }
            }
            m.WinCells = new int[m.Wins.Count + 1];
            for (int i = 0; i < m.N; i++) if (m.Owner[i] > 0) m.WinCells[m.Owner[i]]++;
        }

        static bool FullscreenOn(Mon m, IntPtr fg)
        {
            if (fg == IntPtr.Zero) return false;
            var cls = new StringBuilder(64);
            Native.GetClassName(fg, cls, 64);
            string c = cls.ToString();
            if (c == "Progman" || c == "WorkerW" || c == "Shell_TrayWnd") return false;
            Native.RECT r;
            if (!Native.GetWindowRect(fg, out r)) return false;
            return r.left <= m.X && r.top <= m.Y && r.right >= m.X + m.W && r.bottom >= m.Y + m.H;
        }

        int Big(IntPtr h) { int v; return winBig.TryGetValue(h, out v) ? v : 0; }

        // returns how many cells changed since the last capture
        int Scan(Mon m, int now)
        {
            int n = m.N;
            int total = 0;
            if (!m.Primed)
            {
                for (int i = 0; i < n; i++)
                {
                    int v = m.Cur[i] & 0xFFFFFF;
                    m.Ref[i] = v; m.Prev[i] = v; m.Since[i] = now; m.Dist[i] = 0;
                    int id = m.Owner[i];
                    m.Wid[i] = id > 0 ? m.Wins[id - 1].Hwnd : IntPtr.Zero;
                    m.BigAt[i] = id > 0 ? Big(m.Wid[i]) : 0;
                }
                m.Primed = true;
                return n;
            }
            var changed = new int[m.Wins.Count + 1];
            for (int i = 0; i < n; i++)
            {
                int v = m.Cur[i] & 0xFFFFFF;
                if (v != m.Prev[i]) { total++; int id0 = m.Owner[i]; if (id0 > 0) changed[id0]++; }
                m.Prev[i] = v;
                int rv = m.Ref[i];
                bool same = v == rv;
                if (!same)
                {
                    int d = Math.Abs((v & 0xFF) - (rv & 0xFF)) + Math.Abs(((v >> 8) & 0xFF) - ((rv >> 8) & 0xFF)) + Math.Abs((v >> 16) - (rv >> 16));
                    same = d <= Near;
                }
                if (same) { m.Dist[i] = 0; continue; }
                if (m.Dist[i] == 0) { m.Dist[i] = now; continue; }
                if (now - m.Dist[i] >= SettleDs)
                {
                    // it really changed: start over from the new content
                    int id = m.Owner[i];
                    m.Ref[i] = v; m.Since[i] = now; m.Dist[i] = 0;
                    m.Wid[i] = id > 0 ? m.Wins[id - 1].Hwnd : IntPtr.Zero;
                    m.BigAt[i] = id > 0 ? Big(m.Wid[i]) : 0;
                }
            }
            // a window whose content changed a lot this tick: everything of it that did NOT change earns a point
            double scale = (16.0 / m.Cell) * (16.0 / m.Cell);
            for (int id = 1; id < changed.Length; id++)
            {
                if (changed[id] >= Math.Max(8 * scale, m.WinCells[id] * 0.02))
                {
                    var h = m.Wins[id - 1].Hwnd;
                    winBig[h] = Big(h) + 1;
                }
            }
            return total;
        }

        // ---- static cells -> rectangles ----
        List<Found> FindRegions(Mon m, int now)
        {
            var found = new List<Found>();
            int learn = S.LearnSec * 10;
            int wc = m.Wins.Count;
            if (wc == 0) return found;
            var cnt = new int[wc + 1];
            for (int id = 1; id <= wc; id++) cnt[id] = Big(m.Wins[id - 1].Hwnd);
            int gw = m.GW, gh = m.GH;
            var q = new int[m.N];          // owner id of every qualified cell, 0 = not static
            var any = new bool[wc + 1];
            for (int i = 0; i < m.N; i++)
            {
                if (m.Dist[i] != 0 || now - m.Since[i] < learn) continue;
                int id = m.Owner[i];
                if (id <= 0 || m.Wid[i] != m.Wins[id - 1].Hwnd || cnt[id] - m.BigAt[i] < MinBig) continue;
                q[i] = id;
                any[id] = true;
            }
            for (int id = 1; id <= wc; id++)
            {
                if (!any[id]) continue;
                var w = m.Wins[id - 1];
                // the window's own cell box
                int wx0 = Math.Max(0, (w.L - m.X) / m.Cell), wy0 = Math.Max(0, (w.T - m.Y) / m.Cell);
                int wx1 = Math.Min(gw, (w.R - m.X + m.Cell - 1) / m.Cell), wy1 = Math.Min(gh, (w.B - m.Y + m.Cell - 1) / m.Cell);
                int bw = wx1 - wx0, bh = wy1 - wy0;
                if (bw <= 0 || bh <= 0) continue;
                var mask = new bool[bw * bh];
                for (int y = 0; y < bh; y++)
                    for (int x = 0; x < bw; x++)
                        mask[y * bw + x] = q[(y + wy0) * gw + x + wx0] == id;
                mask = Close(mask, bw, bh, 2);
                var rects = new List<Rectangle>();
                foreach (var comp in Components(mask, bw, bh))
                    Decompose(mask, bw, comp, rects, 0);
                // keep: big enough, bright enough, and touching the frame of the window or another kept rectangle
                var cand = new List<Rectangle>();
                int minCells = Math.Max(4, (int)(1600.0 / (m.Cell * m.Cell)));
                foreach (var r in rects)
                {
                    if (r.Width * r.Height < minCells || r.Width < 2 || r.Height < 2) continue;
                    // chrome is a side panel (narrow) or a top / bottom bar (low); a big block in the middle is content
                    // you are looking at (a picture, a page you read), never dimmed
                    if (r.Width > bw * 0.45 && r.Height > bh * 0.22) continue;
                    if (MaxSum(m, r, wx0, wy0) < DarkSum) continue;
                    cand.Add(r);
                }
                var keep = new List<Rectangle>();
                var ok = new bool[cand.Count];
                bool grew = true;
                while (grew)
                {
                    grew = false;
                    for (int i = 0; i < cand.Count; i++)
                    {
                        if (ok[i]) continue;
                        var r = cand[i];
                        bool edge = r.Left <= 2 || r.Top <= 2 || r.Right >= bw - 2 || r.Bottom >= bh - 2;
                        if (!edge)
                            foreach (var k in keep)
                                if (r.Left <= k.Right + 1 && r.Right >= k.Left - 1 && r.Top <= k.Bottom + 1 && r.Bottom >= k.Top - 1) { edge = true; break; }
                        if (edge) { ok[i] = true; keep.Add(r); grew = true; }
                    }
                }
                // cells -> screen pixels, snapped to the window frame where they touch it
                foreach (var r in keep)
                {
                    int l = m.X + (r.Left + wx0) * m.Cell, t = m.Y + (r.Top + wy0) * m.Cell;
                    int rr = m.X + (r.Right + wx0) * m.Cell, bb = m.Y + (r.Bottom + wy0) * m.Cell;
                    int snap = m.Cell * 2;
                    if (Math.Abs(l - w.L) <= snap) l = Math.Max(w.L, m.X);
                    if (Math.Abs(t - w.T) <= snap) t = Math.Max(w.T, m.Y);
                    if (Math.Abs(rr - w.R) <= snap) rr = Math.Min(w.R, m.X + m.W);
                    if (Math.Abs(bb - w.B) <= snap) bb = Math.Min(w.B, m.Y + m.H);
                    if (rr - l >= 8 && bb - t >= 8)
                        found.Add(new Found { Mon = m.Idx, Owner = w.Hwnd, R = new Rectangle(l, t, rr - l, bb - t) });
                }
            }
            return found;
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

        static List<Rectangle> Components(bool[] mask, int w, int h)
        {
            var res = new List<Rectangle>();
            var seen = new bool[mask.Length];
            var stack = new Stack<int>();
            for (int i = 0; i < mask.Length; i++)
            {
                if (!mask[i] || seen[i]) continue;
                int x0 = w, y0 = h, x1 = 0, y1 = 0;
                stack.Push(i); seen[i] = true;
                while (stack.Count > 0)
                {
                    int p = stack.Pop();
                    int x = p % w, y = p / w;
                    if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
                    if (x > 0 && mask[p - 1] && !seen[p - 1]) { seen[p - 1] = true; stack.Push(p - 1); }
                    if (x < w - 1 && mask[p + 1] && !seen[p + 1]) { seen[p + 1] = true; stack.Push(p + 1); }
                    if (y > 0 && mask[p - w] && !seen[p - w]) { seen[p - w] = true; stack.Push(p - w); }
                    if (y < h - 1 && mask[p + w] && !seen[p + w]) { seen[p + w] = true; stack.Push(p + w); }
                }
                res.Add(Rectangle.FromLTRB(x0, y0, x1 + 1, y1 + 1));
            }
            return res;
        }

        // Cuts a box into solid rectangles: keep it when it is (almost) full, otherwise split at the emptiest row / column
        static void Decompose(bool[] mask, int w, Rectangle box, List<Rectangle> outList, int depth)
        {
            box = Trim(mask, w, box);
            if (box.Width <= 0 || box.Height <= 0) return;
            int filled = 0;
            for (int y = box.Top; y < box.Bottom; y++) for (int x = box.Left; x < box.Right; x++) if (mask[y * w + x]) filled++;
            double fill = (double)filled / (box.Width * box.Height);
            if (fill >= 0.9) { outList.Add(box); return; }
            if (depth > 14 || box.Width * box.Height < 6) { if (fill >= 0.75) outList.Add(box); return; }
            // emptiest column and row (inner ones only)
            double bestC = 2, bestR = 2; int cx = -1, cy = -1;
            for (int x = box.Left + 1; x < box.Right - 1; x++)
            {
                int c = 0; for (int y = box.Top; y < box.Bottom; y++) if (mask[y * w + x]) c++;
                double f = (double)c / box.Height; if (f < bestC) { bestC = f; cx = x; }
            }
            for (int y = box.Top + 1; y < box.Bottom - 1; y++)
            {
                int c = 0; for (int x = box.Left; x < box.Right; x++) if (mask[y * w + x]) c++;
                double f = (double)c / box.Width; if (f < bestR) { bestR = f; cy = y; }
            }
            if (cx < 0 && cy < 0) { if (fill >= 0.75) outList.Add(box); return; }
            // a cut through a mostly full line would chop a real bar in two: prefer the other direction
            bool vertical = cy < 0 || (cx >= 0 && bestC <= bestR);
            if (vertical)
            {
                Decompose(mask, w, Rectangle.FromLTRB(box.Left, box.Top, cx, box.Bottom), outList, depth + 1);
                Decompose(mask, w, Rectangle.FromLTRB(bestC < 0.5 ? cx + 1 : cx, box.Top, box.Right, box.Bottom), outList, depth + 1);
            }
            else
            {
                Decompose(mask, w, Rectangle.FromLTRB(box.Left, box.Top, box.Right, cy), outList, depth + 1);
                Decompose(mask, w, Rectangle.FromLTRB(box.Left, bestR < 0.5 ? cy + 1 : cy, box.Right, box.Bottom), outList, depth + 1);
            }
        }

        static Rectangle Trim(bool[] mask, int w, Rectangle b)
        {
            int x0 = b.Right, y0 = b.Bottom, x1 = b.Left - 1, y1 = b.Top - 1;
            for (int y = b.Top; y < b.Bottom; y++)
                for (int x = b.Left; x < b.Right; x++)
                    if (mask[y * w + x]) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
            if (x1 < x0) return Rectangle.Empty;
            return Rectangle.FromLTRB(x0, y0, x1 + 1, y1 + 1);
        }

        static int MaxSum(Mon m, Rectangle r, int ox, int oy)
        {
            int mx = 0;
            for (int y = r.Top; y < r.Bottom; y++)
                for (int x = r.Left; x < r.Right; x++)
                {
                    int v = m.Ref[(y + oy) * m.GW + x + ox];
                    int s = (v & 0xFF) + ((v >> 8) & 0xFF) + ((v >> 16) & 0xFF);
                    if (s > mx) mx = s;
                }
            return mx;
        }

        void Prune(List<Win> wins)
        {
            var alive = new Dictionary<IntPtr, int>();
            foreach (var w in wins) { int v; if (winBig.TryGetValue(w.Hwnd, out v)) alive[w.Hwnd] = v; }
            winBig.Clear();
            foreach (var kv in alive) winBig[kv.Key] = kv.Value;
        }
    }

    // =====================================================================================================================
    // A dim layer: click-through, never activated, invisible to every capture, owned by the window under it
    // =====================================================================================================================
    class Layer : Form
    {
        public int Mon;
        public IntPtr OwnerHwnd;
        public Rectangle R { get; set; }
        public int Alpha, Target;
        public long HoverUntil;
        public bool Dying;
        public string OwnerRect;

        public Layer()
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            BackColor = Color.Black;
            AutoScaleMode = AutoScaleMode.None;
            CreateHandle();
            Native.SetLayeredWindowAttributes(Handle, 0, 0, 2);
            int one = 1;
            Native.DwmSetWindowAttribute(Handle, 3, ref one, 4);                 // no show / hide animation
            Native.SetWindowDisplayAffinity(Handle, 0x11);                      // never in any capture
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
            base.WndProc(ref m);
        }

        public void SetAlpha(int a)
        {
            Alpha = Math.Max(0, Math.Min(255, a));
            Native.SetLayeredWindowAttributes(Handle, 0, (byte)Alpha, 2);
        }

        // right above its owner, under everything else
        public void Place()
        {
            if (Native.GetWindowLongPtr(Handle, -8) != OwnerHwnd) Native.SetWindowLongPtr(Handle, -8, OwnerHwnd);
            IntPtr after = IntPtr.Zero;
            uint flags = 0x0050;                                                // NOACTIVATE | SHOWWINDOW
            var above = Native.GetWindow(OwnerHwnd, 3);
            if (above == Handle) flags |= 0x0004;
            else if (above != IntPtr.Zero) after = above;
            else if ((Native.GetWindowLongPtr(OwnerHwnd, -20).ToInt64() & 0x8) != 0) after = new IntPtr(-1);
            Native.SetWindowPos(Handle, after, R.X, R.Y, R.Width, R.Height, flags);
        }
    }

    // =====================================================================================================================
    // Host: hidden window (messages from the engine), analysis thread, layers, hover and fades
    // =====================================================================================================================
    class Host : Form
    {
        readonly int mainPid;
        readonly string ini;
        readonly string dryFile;
        readonly Analyzer an = new Analyzer();
        readonly List<Layer> layers = new List<Layer>();
        readonly System.Windows.Forms.Timer hover = new System.Windows.Forms.Timer();
        readonly System.Windows.Forms.Timer fade = new System.Windows.Forms.Timer();
        Thread worker;
        volatile bool quit;
        readonly AutoResetEvent wake = new AutoResetEvent(false);
        long previewUntil;
        Form note;
        static readonly Color PreviewColor = Color.FromArgb(0, 168, 255);
        const int TickMs = 2000;

        public Host(int mainPid, string ini, string dryFile)
        {
            this.mainPid = mainPid;
            this.ini = ini;
            this.dryFile = dryFile;
            Text = "OLEDEngine.StaticGuard";
            ShowInTaskbar = false;
            FormBorderStyle = FormBorderStyle.None;
            an.S = Settings.Load(ini);
            an.SkipPids.Add(Process.GetCurrentProcess().Id);
            if (mainPid > 0) an.SkipPids.Add(mainPid);
            CreateHandle();
            hover.Interval = 80;
            hover.Tick += delegate { HoverTick(); };
            hover.Start();
            fade.Interval = 16;
            fade.Tick += delegate { FadeTick(); };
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
                    List<int> skipped;
                    var found = an.Tick(out skipped);
                    if (!quit && IsHandleCreated) BeginInvoke((MethodInvoker)delegate { Apply(found, skipped); });
                }
                catch (Exception e) { an.LastError = e.Message; }
                wake.WaitOne(an.Calm ? TickMs * 2 : TickMs);      // nothing moving: look half as often
            }
        }

        static bool Alive(int pid)
        {
            try { var p = Process.GetProcessById(pid); return !p.HasExited; } catch { return false; }
        }

        // ---- UI thread ----
        void Reload()
        {
            an.S = Settings.Load(ini);
            if (!an.S.Enabled) { DropAll(true); BeginInvoke((MethodInvoker)delegate { Application.Exit(); }); return; }
            int a = AlphaNow();
            foreach (var l in layers) if (!l.Dying) l.Target = Environment.TickCount < l.HoverUntil ? 0 : a;
            fade.Start();
        }

        void SetPaused(bool on)
        {
            an.Paused = on;
            if (on) DropAll(false);
        }

        int AlphaNow()
        {
            if (Environment.TickCount < previewUntil) return 150;
            return (int)Math.Round(an.S.Percent * 2.55);
        }

        void Apply(List<Found> found, List<int> skipped)
        {
            if (found == null)
            {
                if (an.Paused || !an.S.Enabled) DropAll(false);
                if (dryFile != null) Dump(dryFile);
                return;      // idle: keep what is shown
            }
            if (dryFile != null) { DumpFound(found); return; }
            foreach (var mi in skipped) foreach (var l in layers) if (l.Mon == mi && !l.Dying) { l.Dying = true; l.Target = 0; }
            var used = new HashSet<Layer>();
            foreach (var f in found)
            {
                Layer best = null; double bestIou = 0;
                foreach (var l in layers)
                {
                    if (l.Dying || l.Mon != f.Mon || l.OwnerHwnd != f.Owner || used.Contains(l)) continue;
                    double iou = Iou(l.R, f.R);
                    if (iou > bestIou) { bestIou = iou; best = l; }
                }
                if (best != null && bestIou >= 0.5)
                {
                    used.Add(best);
                    if (best.R != f.R) { best.R = f.R; best.Place(); }
                }
                else
                {
                    var l = new Layer { Mon = f.Mon, OwnerHwnd = f.Owner, R = f.R, Target = AlphaNow(), OwnerRect = RectOf(f.Owner) };
                    if (Environment.TickCount < previewUntil) l.BackColor = PreviewColor;
                    l.Place();
                    layers.Add(l);
                    used.Add(l);
                }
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

        static string RectOf(IntPtr h)
        {
            Native.RECT r;
            Native.GetWindowRect(h, out r);
            return r.left + "," + r.top + "," + r.right + "," + r.bottom;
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

        // every 80 ms: mouse over a layer clears it; a moved / closed / minimized owner drops its layers at once
        void HoverTick()
        {
            if (layers.Count == 0) return;
            Native.POINT p;
            Native.GetCursorPos(out p);
            long t = Environment.TickCount;
            int a = AlphaNow();
            bool any = false;
            foreach (var l in layers)
            {
                if (l.Dying) continue;
                if (!Native.IsWindow(l.OwnerHwnd) || Native.IsIconic(l.OwnerHwnd) || !Native.IsWindowVisible(l.OwnerHwnd) || RectOf(l.OwnerHwnd) != l.OwnerRect)
                {
                    l.Dying = true; l.Target = 0; l.SetAlpha(0);
                    Native.ShowWindow(l.Handle, 0);
                    any = true;
                    continue;
                }
                if (an.S.HoverClear && p.x >= l.R.Left - 12 && p.x < l.R.Right + 12 && p.y >= l.R.Top - 12 && p.y < l.R.Bottom + 12)
                    l.HoverUntil = t + 1200;
                int want = t < l.HoverUntil ? 0 : a;
                if (l.Target != want) { l.Target = want; any = true; }
            }
            if (any) fade.Start();
        }

        // fade in gently (~0.9 s), clear fast (~0.15 s)
        void FadeTick()
        {
            bool busy = false;
            for (int i = layers.Count - 1; i >= 0; i--)
            {
                var l = layers[i];
                if (l.Alpha != l.Target)
                {
                    l.SetAlpha(l.Alpha < l.Target ? Math.Min(l.Target, l.Alpha + 5) : Math.Max(l.Target, l.Alpha - 28));
                    busy = true;
                }
                if (l.Dying && l.Alpha == 0) { l.Dispose(); layers.RemoveAt(i); }
            }
            if (!busy) fade.Stop();
        }

        // ---- "Megmutatom" ----
        void Preview()
        {
            int n = 0;
            foreach (var l in layers) if (!l.Dying) n++;
            if (n == 0)
            {
                Note("Statikus elemek: még nincs mit sötétíteni.\nHasználd a gépet pár percig (görgess, válts fület),\nés a program megtanulja, mi marad mozdulatlan.");
                return;
            }
            previewUntil = Environment.TickCount + 4000;
            foreach (var l in layers) if (!l.Dying) { l.BackColor = PreviewColor; l.Target = 150; }
            fade.Start();
            Note("Statikus elemek: " + n + " terület sötétítve (most kékkel jelölve).");
            var t = new System.Windows.Forms.Timer { Interval = 4000 };
            t.Tick += delegate
            {
                t.Stop(); t.Dispose();
                previewUntil = 0;
                int a = AlphaNow();
                foreach (var l in layers) { l.BackColor = Color.Black; if (!l.Dying) l.Target = Environment.TickCount < l.HoverUntil ? 0 : a; }
                fade.Start();
            };
            t.Start();
        }

        void Note(string text)
        {
            if (note != null) { note.Dispose(); note = null; }
            var f = new NoteForm(text);
            note = f;
            var sc = Screen.FromPoint(Cursor.Position).WorkingArea;
            f.Location = new Point(sc.Left + (sc.Width - f.Width) / 2, sc.Bottom - f.Height - 40);
            Native.SetWindowPos(f.Handle, new IntPtr(-1), f.Left, f.Top, f.Width, f.Height, 0x0050);
            var t = new System.Windows.Forms.Timer { Interval = 5000 };
            t.Tick += delegate { t.Stop(); t.Dispose(); if (note == f) { f.Dispose(); note = null; } };
            t.Start();
        }

        // ---- diagnostics ----
        void Dump(string path)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("StaticGuard  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
                sb.AppendLine("enabled=" + an.S.Enabled + " paused=" + an.Paused + " pct=" + an.S.Percent + " learn=" + an.S.LearnSec + "s ticks=" + an.Ticks
                    + " lastMs=" + an.LastMs + " maxMs=" + an.MaxMs + " cpu=" + Process.GetCurrentProcess().TotalProcessorTime.TotalSeconds.ToString("0.0") + "s"
                    + (an.LastError.Length > 0 ? " error=" + an.LastError : ""));
                foreach (var m in an.Monitors)
                    sb.AppendLine("monitor " + m.Idx + ": " + m.X + "," + m.Y + " " + m.W + "x" + m.H + " cell=" + m.Cell + " grid=" + m.GW + "x" + m.GH + " windows=" + m.Wins.Count + (m.Skip ? " (fullscreen: skipped)" : ""));
                foreach (var l in layers)
                    sb.AppendLine("layer mon" + l.Mon + " " + l.R.X + "," + l.R.Y + " " + l.R.Width + "x" + l.R.Height + " owner=" + ExeOfWindow(l.OwnerHwnd) + " alpha=" + l.Alpha + (l.Dying ? " dying" : ""));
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
                sb.AppendLine("StaticGuard (test)  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  ticks=" + an.Ticks + " lastMs=" + an.LastMs + " capMs=" + an.CapMs + " calm=" + an.Calm + " maxMs=" + an.MaxMs
                    + " cpu=" + Process.GetCurrentProcess().TotalProcessorTime.TotalSeconds.ToString("0.0") + "s" + (an.LastError.Length > 0 ? " error=" + an.LastError : ""));
                foreach (var f in found)
                    sb.AppendLine("found " + f.R.X + "," + f.R.Y + " " + f.R.Width + "x" + f.R.Height + " owner=" + ExeOfWindow(f.Owner));
                File.WriteAllText(dryFile, sb.ToString(), Encoding.UTF8);
            }
            catch { }
        }

        static string ExeOfWindow(IntPtr h)
        {
            try { uint pid; Native.GetWindowThreadProcessId(h, out pid); return Process.GetProcessById((int)pid).ProcessName; } catch { return "?"; }
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            quit = true;
            wake.Set();
            DropAll(true);
            base.OnFormClosed(e);
        }
    }

    // small "toast" for the preview message
    class NoteForm : Form
    {
        public NoteForm(string text)
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            BackColor = Color.FromArgb(32, 34, 40);
            AutoScaleMode = AutoScaleMode.None;
            var lbl = new Label
            {
                Text = text,
                ForeColor = Color.FromArgb(236, 238, 244),
                Font = new Font("Segoe UI", 11f),
                AutoSize = true,
                Location = new Point(22, 16),
                BackColor = Color.Transparent
            };
            Controls.Add(lbl);
            var sz = lbl.GetPreferredSize(Size.Empty);
            Size = new Size(sz.Width + 44, sz.Height + 32);
            CreateHandle();
            Native.SetWindowDisplayAffinity(Handle, 0x11);
            int pref = 2;   // DWMWCP_ROUND
            Native.DwmSetWindowAttribute(Handle, 33, ref pref, 4);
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
        [StructLayout(LayoutKind.Sequential)] public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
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
        [DllImport("user32.dll")] public static extern bool SetWindowDisplayAffinity(IntPtr h, uint a);
        [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
        [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO li);
        [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT p, uint flags);
        [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
        [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h, IntPtr dc);
        [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr m, int type, out uint x, out uint y);
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int size);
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
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern int GetPrivateProfileString(string sec, string key, string def, StringBuilder ret, int size, string file);
    }
}
