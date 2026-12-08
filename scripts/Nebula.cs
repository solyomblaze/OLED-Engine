// =====================================================================================================================
// Nebula.cs  -  "Porfelhő": a slow, colour-shifting dust cloud instead of plain black while the screen sleeps
// (solyomblaze fork of OLED Engine)
// ---------------------------------------------------------------------------------------------------------------------
// What it does
//   When the engine blacks a monitor out (its overlay there is fully opaque for a second), this helper puts a window
//   right above that overlay and slowly fades in a dim cloud of colour that drifts, folds and changes hue, with specks
//   of dust floating through it. Nothing on it stands still, so nothing can burn in; and it stays dark (its brightest
//   spot is Level % of full white, most of it far less), so it costs the panel little. The moment the engine starts to
//   wake the monitor (the overlay is no longer fully opaque) the window is gone.
//
// How
//   * The cloud is computed at 1/10 of the monitor's resolution, 15 times a second: a fractal noise pattern warped by
//     two other slowly moving noise patterns (domain warping), coloured from a palette of blues, violets, pinks and
//     teals that wanders round. WPF stretches it over the whole monitor on the graphics card, smoothly.
//   * The dust: up to a hundred small soft dots drawn at full resolution, each living 8-20 s, drifting and twinkling.
//   * The window is click-through and never takes focus: clicks and keys still reach the engine's overlay under it,
//     so waking works exactly as before (click-only wake included).
//
// Built on this machine by the engine (scripts\Nebula.ahk) with the C# compiler that ships with Windows, like
// StaticGuard. Arguments: <engine pid> <settings.ini> [/show <seconds> <level>]
//                         /frame <png> <width> <height> <seconds> <level>     (one still picture, for tests)
// Messages to its window "OLEDEngine.Nebula": 0x8061 reload settings, 0x8062 preview (wParam seconds, lParam level).
// =====================================================================================================================
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace OledEngine.Nebula
{
    static class Program
    {
        [STAThread]
        static int Main(string[] args)
        {
            try { Native.SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }    // physical pixels everywhere
            if (args.Length >= 6 && args[0] == "/frame")
                return Cloud.SavePng(args[1], ToInt(args[2]), ToInt(args[3]), ToDouble(args[4]), ToInt(args[5]));
            if (args.Length < 2) return 1;
            int mainPid = ToInt(args[0]);
            string ini = args[1];
            int showSec = 0, showLevel = 0;
            for (int i = 2; i < args.Length; i++)
                if (args[i] == "/show" && i + 2 < args.Length) { showSec = ToInt(args[++i]); showLevel = ToInt(args[++i]); }
            bool created;
            using (var mtx = new Mutex(true, "OLEDEngine.Nebula." + mainPid, out created))
            {
                if (!created) return 0;     // one helper per engine
                var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                var host = new Host(mainPid, ini);
                if (showSec > 0) app.Dispatcher.BeginInvoke(new Action(() => host.Preview(showSec, showLevel)));
                app.Run();
            }
            return 0;
        }

        public static int ToInt(string s) { int v; return int.TryParse(s, out v) ? v : 0; }
        static double ToDouble(string s) { double v; return double.TryParse(s, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out v) ? v : 0; }
    }

    // ---- settings ([Nebula] in config\settings.ini) ---------------------------------------------------------------------
    class Settings
    {
        public bool Enabled = true;
        public int Level = 20;          // the brightest spot, % of full white

        public static Settings Load(string ini)
        {
            var s = new Settings();
            s.Enabled = Read(ini, "Enabled", "1") == "1";
            int v = Program.ToInt(Read(ini, "Level", "20"));
            s.Level = v <= 0 ? 20 : Math.Max(4, Math.Min(60, v));
            return s;
        }

        static string Read(string ini, string key, string def)
        {
            var sb = new StringBuilder(256);
            Native.GetPrivateProfileString("Nebula", key, def, sb, sb.Capacity, ini);
            return sb.ToString().Trim();
        }
    }

    // ---- the engine's side: which monitors are blacked out ------------------------------------------------------------
    class Host
    {
        readonly int mainPid;
        readonly string ini;
        Settings s;
        readonly HwndSource msg;
        readonly DispatcherTimer watch;
        readonly Stopwatch sw = Stopwatch.StartNew();
        readonly Dictionary<IntPtr, Cloud> clouds = new Dictionary<IntPtr, Cloud>();     // engine overlay -> its cloud
        readonly Dictionary<IntPtr, long> blackSince = new Dictionary<IntPtr, long>();
        Cloud preview;
        long previewFrom, previewUntil, lastAlive, lastRaise;
        uint previewInput;

        public Host(int mainPid, string ini)
        {
            this.mainPid = mainPid;
            this.ini = ini;
            s = Settings.Load(ini);
            var p = new HwndSourceParameters("OLEDEngine.Nebula") { Width = 0, Height = 0, WindowStyle = unchecked((int)0x80000000) };
            msg = new HwndSource(p);
            msg.AddHook(WndProc);
            watch = new DispatcherTimer(DispatcherPriority.Normal) { Interval = TimeSpan.FromMilliseconds(50) };
            watch.Tick += delegate { Tick(); };
            watch.Start();
        }

        IntPtr WndProc(IntPtr h, int m, IntPtr w, IntPtr l, ref bool handled)
        {
            if (m == 0x8061) { s = Settings.Load(ini); handled = true; }
            else if (m == 0x8062) { Preview((int)w, (int)l); handled = true; }
            return IntPtr.Zero;
        }

        // shows the cloud on the monitor under the mouse for a few seconds; any input after the first moment ends it
        public void Preview(int sec, int level)
        {
            EndPreview();
            Native.POINT pt;
            Native.GetCursorPos(out pt);
            var mi = new Native.MONITORINFO { cbSize = 40 };
            if (!Native.GetMonitorInfo(Native.MonitorFromPoint(pt, 2), ref mi)) return;
            preview = new Cloud(mi.rcMonitor, level > 0 ? level : s.Level, 1.5);
            preview.Show();
            previewFrom = sw.ElapsedMilliseconds;
            previewUntil = previewFrom + Math.Max(2, Math.Min(60, sec)) * 1000L;
            previewInput = 0;
        }

        void EndPreview()
        {
            if (preview == null) return;
            preview.Stop();
            preview = null;
        }

        void Tick()
        {
            long now = sw.ElapsedMilliseconds;
            if (now - lastAlive > 2000)
            {
                lastAlive = now;
                if (mainPid > 0 && !Alive(mainPid)) { foreach (var c in clouds.Values) c.Stop(); EndPreview(); Application.Current.Shutdown(); return; }
            }
            if (preview != null)
            {
                if (now > previewUntil) EndPreview();
                else if (now - previewFrom > 900)
                {
                    uint li = Native.LastInput();
                    if (previewInput == 0) previewInput = li;
                    else if (li != previewInput) EndPreview();
                }
            }

            var black = (s.Enabled && mainPid > 0) ? Overlays() : new Dictionary<IntPtr, Native.RECT>();
            foreach (var kv in black)
            {
                long since;
                if (!blackSince.TryGetValue(kv.Key, out since)) blackSince[kv.Key] = since = now;
                if (now - since >= 1000 && !clouds.ContainsKey(kv.Key))
                {
                    EndPreview();
                    var c = new Cloud(kv.Value, s.Level, 6.0);
                    clouds[kv.Key] = c;
                    c.Show();
                }
            }
            List<IntPtr> gone = null;
            foreach (var h in blackSince.Keys) if (!black.ContainsKey(h)) (gone ?? (gone = new List<IntPtr>())).Add(h);
            if (gone != null)
                foreach (var h in gone)
                {
                    blackSince.Remove(h);
                    Cloud c;
                    if (clouds.TryGetValue(h, out c)) { c.Stop(); clouds.Remove(h); }
                }
            // the engine lifts its overlay to the top now and then: stay above it
            if (now - lastRaise > 400)
            {
                lastRaise = now;
                foreach (var c in clouds.Values) c.Raise();
                if (preview != null) preview.Raise();
            }
        }

        // the engine's overlays that are fully black and cover a whole monitor
        Dictionary<IntPtr, Native.RECT> Overlays()
        {
            var found = new Dictionary<IntPtr, Native.RECT>();
            Native.EnumWindows((h, l) =>
            {
                uint pid;
                Native.GetWindowThreadProcessId(h, out pid);
                if (pid != (uint)mainPid || !Native.IsWindowVisible(h)) return true;
                if ((Native.GetWindowLong(h, -20) & 0x80000) == 0) return true;                 // WS_EX_LAYERED
                uint key, flags; byte alpha;
                if (!Native.GetLayeredWindowAttributes(h, out key, out alpha, out flags) || (flags & 2) == 0 || alpha < 255) return true;
                Native.RECT r;
                if (!Native.GetWindowRect(h, out r)) return true;
                var mi = new Native.MONITORINFO { cbSize = 40 };
                if (!Native.GetMonitorInfo(Native.MonitorFromRect(ref r, 0), ref mi)) return true;
                var m = mi.rcMonitor;
                if (r.Left > m.Left + 2 || r.Top > m.Top + 2 || r.Right < m.Right - 2 || r.Bottom < m.Bottom - 2) return true;
                found[h] = m;
                return true;
            }, IntPtr.Zero);
            return found;
        }

        static bool Alive(int pid)
        {
            try { using (var p = Process.GetProcessById(pid)) return !p.HasExited; } catch { return false; }
        }
    }

    // ---- one monitor's cloud --------------------------------------------------------------------------------------------
    class Cloud : Window
    {
        readonly Native.RECT rc;
        readonly Field field;
        readonly WriteableBitmap bmp;
        readonly DustLayer dust;
        readonly DispatcherTimer timer;
        readonly Stopwatch clock = Stopwatch.StartNew();
        readonly double level, fadeIn, t0;
        readonly Random rnd = new Random();
        IntPtr hwnd;
        double lastT;
        bool stopped;

        public Cloud(Native.RECT r, double level, double fadeIn)
        {
            rc = r;
            this.level = level;
            this.fadeIn = fadeIn;
            t0 = rnd.Next(0, 5000);            // every time somewhere else in the pattern
            Title = "Porfelhő";                // (not "OLEDEngine.Nebula...": the engine finds the helper by that title)
            WindowStyle = WindowStyle.None;
            ResizeMode = ResizeMode.NoResize;
            ShowInTaskbar = false;
            ShowActivated = false;
            Topmost = true;
            Background = Brushes.Black;
            Left = -32000; Top = -32000; Width = 16; Height = 16;      // placed in physical pixels once it has a handle
            int w = Math.Max(64, r.Right - r.Left), h = Math.Max(64, r.Bottom - r.Top);
            field = new Field(Math.Max(32, w / 10), Math.Max(24, h / 10));
            bmp = new WriteableBitmap(field.W, field.H, 96, 96, PixelFormats.Bgr32, null);
            var img = new Image { Source = bmp, Stretch = Stretch.Fill };
            RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.Linear);
            dust = new DustLayer(level, t0);
            var grid = new Grid();
            grid.Children.Add(img);
            grid.Children.Add(dust);
            Content = grid;
            SourceInitialized += delegate { Place(); };
            // 15 frames a second: everything moves a pixel or less per frame, so it still looks fluid
            timer = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(66) };
            timer.Tick += delegate { Step(); };
            Paint(0);
            timer.Start();
        }

        void Place()
        {
            hwnd = new WindowInteropHelper(this).Handle;
            // click-through, never focused, not in Alt+Tab
            int ex = Native.GetWindowLong(hwnd, -20) | 0x80000 | 0x20 | 0x80 | 0x08000000;
            Native.SetWindowLong(hwnd, -20, ex);
            Native.SetLayeredWindowAttributes(hwnd, 0, 255, 2);
            Native.SetWindowPos(hwnd, new IntPtr(-1), rc.Left, rc.Top, rc.Right - rc.Left, rc.Bottom - rc.Top, 0x0010 | 0x0040);
        }

        public void Raise()
        {
            if (hwnd != IntPtr.Zero && !stopped) Native.SetWindowPos(hwnd, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);
        }

        public void Stop()
        {
            if (stopped) return;
            stopped = true;
            timer.Stop();
            Close();
        }

        double Fade(double t)
        {
            double f = Math.Min(1, t / fadeIn);
            return f * f * (3 - 2 * f);
        }

        void Step()
        {
            if (stopped) return;
            double t = clock.Elapsed.TotalSeconds;
            Paint(t);
            dust.Advance(t, t - lastT, Fade(t));
            lastT = t;
        }

        void Paint(double t)
        {
            field.Render(t0 + t, level, Fade(t));
            bmp.WritePixels(new Int32Rect(0, 0, field.W, field.H), field.Px, field.W * 4, 0);
        }

        // a still picture of what the cloud looks like at time t (tests): the same field and the same scaling, plus dust
        public static int SavePng(string file, int w, int h, double t, int level)
        {
            var field = new Field(Math.Max(32, w / 10), Math.Max(24, h / 10));
            field.Render(t, level, 1);
            var bmp = new WriteableBitmap(field.W, field.H, 96, 96, PixelFormats.Bgr32, null);
            bmp.WritePixels(new Int32Rect(0, 0, field.W, field.H), field.Px, field.W * 4, 0);
            var img = new Image { Source = bmp, Stretch = Stretch.Fill, Width = w, Height = h };
            RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.Linear);
            var root = new Grid { Width = w, Height = h, Background = Brushes.Black };
            root.Children.Add(img);
            var dc = new Canvas();
            var rnd = new Random(7);
            for (int i = 0; i < w * h / 36000; i++)
            {
                var c = Field.Tint(t / 240.0 + rnd.NextDouble() * 0.5, 0.35);
                double size = 2 + rnd.NextDouble() * rnd.NextDouble() * 6;
                var e = new Ellipse { Width = size, Height = size, Opacity = Math.Min(0.9, 0.3 + level / 35.0) * rnd.NextDouble(),
                    Fill = new RadialGradientBrush(Color.FromArgb(255, c.R, c.G, c.B), Color.FromArgb(0, c.R, c.G, c.B)) };
                Canvas.SetLeft(e, rnd.NextDouble() * w);
                Canvas.SetTop(e, rnd.NextDouble() * h);
                dc.Children.Add(e);
            }
            root.Children.Add(dc);
            root.Measure(new Size(w, h));
            root.Arrange(new Rect(0, 0, w, h));
            var rtb = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
            rtb.Render(root);
            var enc = new PngBitmapEncoder();
            enc.Frames.Add(BitmapFrame.Create(rtb));
            using (var f = File.Create(file)) enc.Save(f);
            var sw = Stopwatch.StartNew();
            for (int i = 0; i < 30; i++) field.Render(t + i / 15.0, level, 1);
            Console.WriteLine("field " + field.W + "x" + field.H + "  " + (sw.Elapsed.TotalMilliseconds / 30).ToString("0.00") + " ms/frame");
            return 0;
        }
    }

    // ---- the dust: small soft dots, each living 8-20 s, drawn in one go ------------------------------------------------
    class DustLayer : FrameworkElement
    {
        class Speck { public Brush B; public double X, Y, VX, VY, Size, Phase, Rate, Life, Age, Peak, Now; }
        readonly List<Speck> specks = new List<Speck>();
        readonly Random rnd = new Random();
        readonly double level, t0;

        public DustLayer(double level, double t0)
        {
            this.level = level;
            this.t0 = t0;
            IsHitTestVisible = false;
        }

        public void Advance(double t, double dt, double fade)
        {
            double W = ActualWidth, H = ActualHeight;
            if (W < 10 || H < 10) return;
            int want = (int)Math.Max(30, Math.Min(110, W * H / 45000));
            while (specks.Count < want) specks.Add(Spawn(W, H, t, true));
            for (int i = 0; i < specks.Count; i++)
            {
                var p = specks[i];
                p.Age += dt;
                if (p.Age >= p.Life) specks[i] = p = Spawn(W, H, t, false);
                // drift with a slow swirl, so they do not all go the same way
                double ang = Math.Sin(p.Y / 300 + t * 0.05) + Math.Cos(p.X / 420 - t * 0.04);
                p.X += (p.VX + Math.Cos(ang) * 4) * dt;
                p.Y += (p.VY + Math.Sin(ang) * 4) * dt;
                if (p.X < -10) p.X += W + 20; else if (p.X > W + 10) p.X -= W + 20;
                if (p.Y < -10) p.Y += H + 20; else if (p.Y > H + 10) p.Y -= H + 20;
                double env = Math.Sin(Math.PI * p.Age / p.Life);
                p.Now = p.Peak * env * env * (0.55 + 0.45 * Math.Sin(p.Phase + t * p.Rate)) * fade;
            }
            InvalidateVisual();
        }

        protected override void OnRender(DrawingContext dc)
        {
            foreach (var p in specks)
            {
                if (p.Now < 0.01) continue;
                dc.PushOpacity(p.Now);
                dc.DrawEllipse(p.B, null, new Point(p.X, p.Y), p.Size / 2, p.Size / 2);
                dc.Pop();
            }
        }

        Speck Spawn(double W, double H, double t, bool anyAge)
        {
            var c = Field.Tint((t0 + t) / 240.0 + rnd.NextDouble() * 0.5, 0.35);          // pale, a touch of the cloud's hue
            var b = new RadialGradientBrush(Color.FromArgb(255, c.R, c.G, c.B), Color.FromArgb(0, c.R, c.G, c.B));
            b.Freeze();
            double life = 8 + rnd.NextDouble() * 12;
            double a = rnd.NextDouble() * Math.PI * 2, v = 3 + rnd.NextDouble() * 9;
            return new Speck
            {
                B = b, X = rnd.NextDouble() * W, Y = rnd.NextDouble() * H, VX = Math.Cos(a) * v, VY = Math.Sin(a) * v - 2,
                Size = 2 + rnd.NextDouble() * rnd.NextDouble() * 6,
                Phase = rnd.NextDouble() * 6.3, Rate = 0.8 + rnd.NextDouble() * 2.2, Life = life,
                Age = anyAge ? rnd.NextDouble() * life : 0,
                Peak = Math.Min(0.9, 0.3 + level / 35.0) * (0.5 + 0.5 * rnd.NextDouble())
            };
        }
    }

    // ---- the cloud itself: a low-resolution colour field ---------------------------------------------------------------
    class Field
    {
        const int N = 256, M = N - 1;
        static float[] tex;            // tileable fractal noise, evenly spread over 0..1
        static int[] pal;              // 1024 colours round the palette (0xRRGGBB at full strength)
        public readonly int W, H;
        public readonly int[] Px;
        readonly float k;              // noise texels per field pixel

        public Field(int w, int h)
        {
            W = w; H = h;
            Px = new int[w * h];
            k = 150f / h;              // the monitor's height spans 150 texels: a few big clouds at a time
            Init();
        }

        static readonly int[][] Stops =
        {
            new[] { 60, 110, 255 },    // blue
            new[] { 150, 80, 255 },    // violet
            new[] { 255, 70, 190 },    // pink
            new[] { 120, 90, 255 },    // violet
            new[] { 40, 200, 230 },    // teal
        };

        static void Init()
        {
            if (tex != null) return;
            var rnd = new Random(20261208);
            var t = new float[N * N];
            float amp = 1f;
            for (int cells = 4; cells <= 32; cells *= 2, amp *= 0.55f)
            {
                var g = new float[cells * cells];
                for (int i = 0; i < g.Length; i++) g[i] = (float)rnd.NextDouble();
                int step = N / cells;
                for (int y = 0; y < N; y++)
                {
                    int cy = y / step, cy1 = (cy + 1) % cells;
                    float fy = Smooth((y % step) / (float)step);
                    for (int x = 0; x < N; x++)
                    {
                        int cx = x / step, cx1 = (cx + 1) % cells;
                        float fx = Smooth((x % step) / (float)step);
                        float a = g[cy * cells + cx], b = g[cy * cells + cx1], c = g[cy1 * cells + cx], d = g[cy1 * cells + cx1];
                        t[y * N + x] += amp * (a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy);
                    }
                }
            }
            // even it out: every value 0..1 equally common, so the thresholds below mean the same on any seed
            var idx = new int[t.Length];
            for (int i = 0; i < idx.Length; i++) idx[i] = i;
            var keys = (float[])t.Clone();
            Array.Sort(keys, idx);
            var e = new float[t.Length];
            for (int r = 0; r < idx.Length; r++) e[idx[r]] = r / (float)(idx.Length - 1);
            tex = e;
            pal = new int[1024];
            for (int i = 0; i < 1024; i++)
            {
                double p = i / 1024.0 * Stops.Length;
                int a = (int)p, b = (a + 1) % Stops.Length;
                double f = p - a;
                f = f * f * (3 - 2 * f);
                int r = (int)(Stops[a][0] + (Stops[b][0] - Stops[a][0]) * f);
                int g = (int)(Stops[a][1] + (Stops[b][1] - Stops[a][1]) * f);
                int bl = (int)(Stops[a][2] + (Stops[b][2] - Stops[a][2]) * f);
                pal[i] = (r << 16) | (g << 8) | bl;
            }
        }

        static float Smooth(float f) { return f * f * (3 - 2 * f); }

        // the palette colour at position p (turns: 1 = once round), mixed toward white by `pale`
        public static Color Tint(double p, double pale)
        {
            Init();
            int c = pal[(int)((p - Math.Floor(p)) * 1023)];
            double r = (c >> 16) & 255, g = (c >> 8) & 255, b = c & 255;
            return Color.FromRgb((byte)(r + (255 - r) * pale), (byte)(g + (255 - g) * pale), (byte)(b + (255 - b) * pale));
        }

        static float S(float x, float y)
        {
            int xi = (int)(x + 65536f) - 65536, yi = (int)(y + 65536f) - 65536;
            float fx = x - xi, fy = y - yi;
            int x0 = xi & M, y0 = yi & M, x1 = (x0 + 1) & M, y1 = (y0 + 1) & M;
            float a = tex[(y0 << 8) | x0], b = tex[(y0 << 8) | x1], c = tex[(y1 << 8) | x0], d = tex[(y1 << 8) | x1];
            return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy;
        }

        static float Wrap(double v) { return (float)(v - Math.Floor(v / N) * N); }

        // t: seconds; level: brightest spot in % of white; fade: 0..1
        public void Render(double t, double level, double fade)
        {
            // every layer drifts its own way, a few texels a second (a texel is ~10 screen pixels)
            float a1x = Wrap(t * 0.7), a1y = Wrap(-t * 0.4 + 31), a2x = Wrap(-t * 0.5 + 97), a2y = Wrap(t * 0.6 + 41);
            float bx = Wrap(t * 1.6 + 13), by = Wrap(t * 0.45 + 77), cx = Wrap(-t * 2.2 + 5), cy = Wrap(t * 1.2 + 150);
            float gx = Wrap(-t * 0.35 + 200), gy = Wrap(t * 0.25 + 60);
            float hueBase = (float)((t / 240.0) % 1.0);                       // once round the palette in 4 minutes
            float gain = (float)(level / 100.0 * fade * (0.88 + 0.12 * Math.Sin(t / 9.0)));   // a slow breath
            for (int y = 0; y < H; y++)
            {
                float py = y * k;
                int row = y * W;
                for (int x = 0; x < W; x++)
                {
                    float px = x * k;
                    // big, slow folds bend the cloud (domain warping)
                    float w1 = S(px * 0.35f + a1x, py * 0.35f + a1y);
                    float w2 = S(px * 0.35f + a2x, py * 0.35f + a2y);
                    float qx = px + (w1 - 0.5f) * 60f, qy = py + (w2 - 0.5f) * 60f;
                    // a faint glow everywhere it is not quite black, the clouds on it
                    float gl = S(px * 0.22f + gx, py * 0.22f + gy);
                    gl = gl * gl * 0.3f;
                    float d = (S(qx * 0.8f + bx, qy * 0.8f + by) - 0.24f) * 1.45f;
                    float v = 0;
                    if (d > 0)
                    {
                        if (d > 1) d = 1;
                        v = d * d * (3 - 2 * d);
                        float e = S(qx * 1.5f + cx, qy * 1.5f + cy);           // finer wisps of dust inside
                        v *= 0.55f + 0.75f * e;
                        v *= (float)Math.Sqrt(v);
                    }
                    v += gl;
                    if (v <= 0.004f) { Px[row + x] = 0; continue; }
                    if (v > 1) v = 1;
                    float h = hueBase + (w1 - 0.5f) * 0.55f + (gl - 0.05f) * 0.6f;
                    int c = pal[((int)((h + 8f) * 1024f)) & 1023];
                    float g = v * gain;
                    Px[row + x] = ((int)(((c >> 16) & 255) * g) << 16) | ((int)(((c >> 8) & 255) * g) << 8) | (int)((c & 255) * g);
                }
            }
        }
    }

    static class Native
    {
        [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] public struct POINT { public int x, y; }
        [StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cbSize; public RECT rcMonitor, rcWork; public int dwFlags; }
        [StructLayout(LayoutKind.Sequential)] struct LASTINPUTINFO { public int cbSize; public uint dwTime; }
        public delegate bool EnumProc(IntPtr h, IntPtr l);

        [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern int GetPrivateProfileString(string s, string k, string d, StringBuilder r, int n, string f);
        [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
        [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
        [DllImport("user32.dll")] public static extern bool GetLayeredWindowAttributes(IntPtr h, out uint key, out byte alpha, out uint flags);
        [DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(IntPtr h, uint key, byte alpha, uint flags);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
        [DllImport("user32.dll")] public static extern IntPtr MonitorFromRect(ref RECT r, uint flags);
        [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT p, uint flags);
        [DllImport("user32.dll")] public static extern bool GetMonitorInfo(IntPtr m, ref MONITORINFO mi);
        [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
        [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);
        [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO i);

        public static uint LastInput()
        {
            var i = new LASTINPUTINFO { cbSize = 8 };
            return GetLastInputInfo(ref i) ? i.dwTime : 0;
        }
    }
}
