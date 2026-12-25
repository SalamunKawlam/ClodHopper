// The first picture of the window. The real one takes a moment to load, so the exe
// shows this at once: the same size, place, colours and drawing, with grey bars
// where the accounts will be. When the real window is ready behind it, it fades out.
// Its shapes, words and colours are taken from Claude-Accounts.ps1 by Build-Exe.ps1,
// so the two can't drift apart.
using System; using System.Collections.Generic; using System.Diagnostics; using System.Drawing;
using System.Drawing.Drawing2D; using System.Drawing.Imaging; using System.Globalization; using System.IO;
using System.Reflection; using System.Runtime.InteropServices; using System.Security.Cryptography;
using System.Text; using System.Text.RegularExpressions; using System.Threading; using System.Windows.Forms;
namespace ClaudeAccounts {
public static class Splash {
    static Sheet sheet; static EventWaitHandle open, again; static RegisteredWaitHandle wait; static bool missed;
    static readonly object gate = new object();
    public static Point? At;                        // tests only: where to put it, without taking the focus
    public static volatile bool Closed;             // the user closed it while it was loading
    public static bool Showing { get { var s = sheet; return s != null && !s.Gone; } }
    public static double Risen { get { var s = sheet; return s == null ? 0 : s.Seconds; } }   // how far the drawing's start has played

    // False: the app is already open, and was asked to come forward.
    public static bool Start() {
        try {
            string id;
            using (var sha = SHA1.Create())
                id = BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes((Environment.GetEnvironmentVariable("APPDATA") + "|" + Environment.GetEnvironmentVariable("LOCALAPPDATA")).ToLowerInvariant()))).Replace("-", "").Substring(0, 16);
            bool first;
            var mine = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\ClodHopper-open-" + id, out first);
            if (!first) { Dpi.AllowSetForegroundWindow(-1); mine.Set(); mine.Close(); return false; }
            open = mine;
            wait = ThreadPool.RegisterWaitForSingleObject(open, delegate { lock (gate) { if (again != null) again.Set(); else missed = true; } }, null, -1, false);
            try { Dpi.SetProcessDpiAwarenessContext((IntPtr)(-4)); } catch (EntryPointNotFoundException) { }
            var shown = new ManualResetEvent(false);
            var t = new Thread(delegate() {
                try {
                    sheet = new Sheet(At);
                    var h = sheet.Handle;
                    shown.Set();
                    Application.Run(sheet);
                } catch { sheet = null; } finally { shown.Set(); }
            });
            t.SetApartmentState(ApartmentState.STA); t.IsBackground = true; t.Name = "Splash"; t.Start();
            if (At != null) shown.WaitOne();
        } catch { }                                  // the app opens fine without it
        return true;
    }
    // What to set when the app is opened a second time.
    public static EventWaitHandle Again { set { lock (gate) { again = value; if (missed && value != null) { missed = false; value.Set(); } } } }
    // Puts the real window exactly under this one, before it is shown. Says whether it should take the focus.
    public static bool HandOver(IntPtr window) { var s = sheet; if (s == null || s.Gone) return true; try { bool front = (bool)s.Invoke(new Func<bool>(delegate { return s.Under(window); })); s.Place(window); return front; } catch { return true; } }
    // The real window has been drawn: fade out.
    public static void Leave() { var s = sheet; if (s != null) try { s.BeginInvoke(new Action(s.Leave)); } catch { } }
    // Away at once, and a second start of the app counts as the first again.
    public static void Close() {
        lock (gate) { again = null; if (wait != null) { wait.Unregister(null); wait = null; } if (open != null) { open.Close(); open = null; } }
        var s = sheet; if (s != null) try { s.Invoke(new Action(s.Finish)); } catch { }
    }
}

class Sheet : Form {
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool SetLayeredWindowAttributes(IntPtr h, uint key, byte alpha, uint flags);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int t, uint flags);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetLong64(IntPtr h, int what, IntPtr value);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] static extern IntPtr SetLong32(IntPtr h, int what, IntPtr value);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(Point p, uint flags);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor, int kind, out uint x, out uint y);
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint what, uint a, ref int value, uint c);
    [ComImport, Guid("56FDF342-FD6D-11d0-958A-006097C9A090"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ITaskbarList { void HrInit(); void AddTab(IntPtr h); void DeleteTab(IntPtr h); }

    const double RiseEnds = 2.2, FadeIn = .12, FadeOut = .35; const int BarHeight = 32, ButtonWidth = 46;
    readonly Dictionary<string, GraphicsPath> shapes = new Dictionary<string, GraphicsPath>();
    readonly Dictionary<string, Color> colors = new Dictionary<string, Color>();
    readonly Stopwatch clock = new Stopwatch(); readonly System.Windows.Forms.Timer tick = new System.Windows.Forms.Timer();
    readonly bool motion = true, quiet, dark, undo; int accounts = 1; readonly List<RectangleF> bars = new List<RectangleF>();
    float scale = 1, edge; Bitmap page; IntPtr real; double leaving = -1; int alpha = -1, ticks; bool settled, tabGone, overClose;
    public volatile bool Gone;
    public double Seconds { get { return motion ? clock.Elapsed.TotalSeconds : RiseEnds; } }

    public Sheet(Point? at) {
        quiet = at != null;
        string kept = Settings(); dark = IsDark(kept);
        try {   // "Undo last sync" shows then
            var homes = new List<string> { Path.Combine(Environment.GetEnvironmentVariable("APPDATA"), "Claude") };
            string newer = Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA"), "Claude-Data");
            if (Directory.Exists(newer)) { homes.Clear(); homes.Add(newer); homes.AddRange(Directory.GetDirectories(newer)); }
            undo = homes.Exists(d => File.Exists(Path.Combine(d, "claude-code-sessions_last-sync.txt")));
        } catch { }
        accounts = Math.Max(1, Regex.Matches(Regex.Match(kept, "\"Known\"\\s*:\\s*\\[([^\\]]*)\\]").Groups[1].Value, "\"[0-9a-fA-F-]{36}\"").Count);   // as many as last time
        int on = 1; if (SystemParametersInfo(0x1042, 0, ref on, 0)) motion = on != 0;
        Load(dark);
        Text = "ClodHopper"; FormBorderStyle = FormBorderStyle.None; AutoScaleMode = AutoScaleMode.None; StartPosition = FormStartPosition.Manual;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.Opaque, true);
        using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("ClaudeAccounts.ico")) if (s != null) Icon = new Icon(s);
        Point p = at ?? Cursor.Position; Rectangle work = Screen.FromPoint(p).WorkingArea;
        uint x = 96, y; try { GetDpiForMonitor(MonitorFromPoint(p, 2), 0, out x, out y); } catch { }
        scale = x / 96f;
        int w = (int)Math.Round(680 * scale), h = (int)Math.Round(Math.Min(900, Math.Max(560, work.Height / scale - 24)) * scale);
        Bounds = at != null ? new Rectangle(p.X, p.Y, w, h) : new Rectangle(work.X + (work.Width - w) / 2, work.Y + Math.Max(0, (work.Height - h) / 2), w, h);
        ShowInTaskbar = !quiet;
        tick.Interval = 15; tick.Tick += delegate { Step(); };
    }
    protected override bool ShowWithoutActivation { get { return quiet; } }
    protected override CreateParams CreateParams { get { var c = base.CreateParams; c.ExStyle |= 0x80000; return c; } }   // can fade
    protected override void OnHandleCreated(EventArgs e) {
        base.OnHandleCreated(e);
        Fade(motion ? 0 : 255);
        int round = 2, d = dark ? 1 : 0, still = 1;
        try { Dpi.DwmSetWindowAttribute(Handle, 33, ref round, 4); Dpi.DwmSetWindowAttribute(Handle, 20, ref d, 4); Dpi.DwmSetWindowAttribute(Handle, 3, ref still, 4); } catch { }   // it fades by itself
        Draw();
    }
    protected override void OnShown(EventArgs e) { base.OnShown(e); Refresh(); clock.Start(); tick.Start(); }

    static string Settings() { try { return File.ReadAllText(Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA"), "ClaudeAccountSwitcher", "settings.json")); } catch { return ""; } }
    static bool IsDark(string kept) {
        string t = Regex.Match(kept, "\"Theme\"\\s*:\\s*\"(\\w+)\"").Groups[1].Value; if (t == "dark" || t == "light") return t == "dark";
        try { return (Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) as int?) == 0; } catch { return false; }
    }
    // Each line: a colour (name, light, dark) or a shape (name, then its outlines).
    void Load(bool dark) {
        using (var r = new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream("splash.txt")))
            for (string line; (line = r.ReadLine()) != null;) {
                var p = line.Split('|');
                if (p[0] == "color") { colors[p[1]] = ColorTranslator.FromHtml(p[dark ? 3 : 2]); continue; }
                var g = new GraphicsPath(p[1] == "1" ? FillMode.Winding : FillMode.Alternate);
                for (int i = 2; i < p.Length; i++) {
                    var n = p[i].Split(' '); var pts = new PointF[n.Length / 2];
                    for (int k = 0; k < pts.Length; k++) pts[k] = new PointF(float.Parse(n[2 * k], CultureInfo.InvariantCulture), float.Parse(n[2 * k + 1], CultureInfo.InvariantCulture));
                    if (pts.Length > 2) g.AddPolygon(pts);
                }
                shapes[p[0]] = g;
            }
    }

    float Snap(double v) { return (float)(Math.Round(v * scale) / scale); }   // to whole pixels
    RectangleF Box(double x, double y, double w, double h) { float l = Snap(x), t = Snap(y); return new RectangleF(l, t, Snap(x + w) - l, Snap(y + h) - t); }
    static GraphicsPath Round(RectangleF r, float c) {
        var g = new GraphicsPath(); float d = Math.Min(2 * c, Math.Min(r.Width, r.Height));
        g.AddArc(r.X, r.Y, d, d, 180, 90); g.AddArc(r.Right - d, r.Y, d, d, 270, 90); g.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); g.AddArc(r.X, r.Bottom - d, d, d, 90, 90); g.CloseFigure(); return g;
    }
    void Fill(Graphics g, Color c, RectangleF r, float corner) { using (var b = new SolidBrush(c)) using (var p = Round(r, corner)) g.FillPath(b, p); }
    void Fill(Graphics g, Color c, string shape, double x, double y) {
        var keep = g.Transform; g.TranslateTransform((float)x, (float)y);
        using (var b = new SolidBrush(c)) g.FillPath(b, shapes[shape]);
        g.Transform = keep; keep.Dispose();
    }
    // A shape stretched over a box, as WPF's Stretch does.
    void Stretch(Graphics g, Color c, string shape, float x, float y, float w, float h) {
        var keep = g.Transform; var b = shapes[shape].GetBounds();
        g.TranslateTransform(x, y); g.ScaleTransform(w / b.Width, h / b.Height); g.TranslateTransform(-b.X, -b.Y);
        using (var f = new SolidBrush(c)) g.FillPath(f, shapes[shape]);
        g.Transform = keep; keep.Dispose();
    }
    // Everything starts below Windows' own thin border ("edge"), as in the real window.
    void Ready(Graphics g) { g.SmoothingMode = SmoothingMode.AntiAlias; g.PixelOffsetMode = PixelOffsetMode.HighQuality; g.ScaleTransform(scale, scale); g.TranslateTransform(0, edge); }
    static Color Mix(Color a, Color b, double t) { return Color.FromArgb((int)(a.R + (b.R - a.R) * t), (int)(a.G + (b.G - a.G) * t), (int)(a.B + (b.B - a.B) * t)); }
    static readonly Color Orange = Color.FromArgb(0xD9, 0x62, 0x3B);

    // Everything that stands still, once.
    void Draw() {
        if (page != null) page.Dispose();
        page = new Bitmap(Width, Height, PixelFormat.Format32bppPArgb); bars.Clear();
        edge = Dpi.Edge(Handle) / scale;
        float w = page.Width / scale, h = page.Height / scale - edge, foot = h - 45;
        using (var g = Graphics.FromImage(page)) {
            Ready(g); g.Clear(colors["Bg"]);
            using (var b = new SolidBrush(colors["Sky"])) g.FillRectangle(b, Box(0, -edge, w, 208 + edge));
            var l = shapes["logo"].GetBounds(); float k = 36 / Math.Max(l.Width, l.Height);
            Stretch(g, Orange, "logo", Snap(36) + (36 - l.Width * k) / 2, 48 + (36 - l.Height * k) / 2, l.Width * k, l.Height * k);
            Fill(g, colors["Logo"], "name", 80, Snap(51.2)); Fill(g, colors["SkyText"], "head1", 36, 100); Fill(g, colors["SkyText"], "head2", 36, 124);
            Fill(g, colors["Text"], "accounts", 36, 224);
            double y = 250.25; int[] name = { 96, 72, 118, 84 };
            for (int i = 0; i < accounts; i++, y += 68) Card(g, foot, y, 64, name[i % 4], 72, i == 0 ? 32 : 126, 32);
            Card(g, foot, y, 64, 134, 330, 111, 20, 6); y += 68;                      // add another account
            Bar(foot, 36, y + 9, 480, 8); y += 8 + 15.6 + 28;
            Bar(foot, 36, y + 5, 98, 10); y += 26.25;
            Card(g, foot, y, 64, 130, 248, 0); y += 68; Card(g, foot, y, 64, 190, 240, 0); y += 68;
            if (undo) { Card(g, foot, y, 64, 92, 330, 96); y += 68; }
            y += 28; Bar(foot, 36, y + 5, 76, 10); y += 26.25;
            Card(g, foot, y, 64, 150, 226, 132); y += 68; Card(g, foot, y, 64, 44, 210, 159);
            using (var b = new SolidBrush(colors["Bg"])) g.FillRectangle(b, 0, Snap(foot), w, h);
            using (var b = new SolidBrush(colors["Line"])) g.FillRectangle(b, 0, Snap(foot), w, 1 / scale * Math.Max(1, (float)Math.Floor(scale)));
            bars.Add(Box(36, foot + 19, 8, 8)); bars.Add(Box(52, foot + 18, 92, 10));
        }
    }
    void Bar(float foot, double x, double y, double w, double h) { if (y + h < foot) bars.Add(Box(x, y, w, h)); }
    void Card(Graphics g, float foot, double y, int tall, int name, int sub, int button, int icon = 20, int shift = 0) {
        if (y > foot) return;
        float line = Math.Max(1, (float)Math.Floor(scale)) / scale;
        var r = Box(36, y, 608, tall); Fill(g, colors["Line"], r, 6); r.Inflate(-line, -line); Fill(g, colors["CardBg"], r, 5);
        Bar(foot, 53 + shift, y + tall / 2 - icon / 2, icon, icon); Bar(foot, 93, y + 17, name, 10); Bar(foot, 93, y + 38, sub, 8);
        if (button > 0) Bar(foot, 627 - button, y + 16, button, 32);
    }
    static double Ease(double t, double from, double to) { t = Math.Max(0, Math.Min(1, (t - from) / (to - from))); return (1 - Math.Cos(Math.PI * t)) / 2; }

    protected override void OnPaint(PaintEventArgs e) {
        var g = e.Graphics; if (page == null) return;
        g.CompositingMode = CompositingMode.SourceCopy; g.DrawImage(page, e.ClipRectangle, e.ClipRectangle, GraphicsUnit.Pixel); g.CompositingMode = CompositingMode.SourceOver;
        Ready(g); double t = Seconds;
        if (e.ClipRectangle.Top < (208 + edge) * scale) {
            var keep = g.Save(); g.IntersectClip(Box(0, BarHeight, Width / scale, 208 - BarHeight));
            float w = Width / scale, x = w - 312;
            Fill(g, Orange, "sun", x + 142, 173 + 100 * (1 - Ease(t, 0, 1.8)));
            Stretch(g, colors["Hill"], "hill", 0, 147, w, 62);
            Person(g, x + 4, 128 + 90 * (1 - Ease(t, .5, 1.4))); Person(g, x + 226, 116 + 90 * (1 - Ease(t, .7, 1.6)));
            Stretch(g, colors["Bg"], "front", 0, 175, w, 34);
            int a = (int)(255 * Ease(t, 1.4, 2.2));
            if (a > 0) {
                Fill(g, Color.FromArgb(a, colors["Paper"]), "bubble", x + 142, 70); var ink = Color.FromArgb(a, 0xF2, 0xB0, 0x8F);
                Fill(g, ink, new RectangleF(x + 131, 64.5f, 22, 3.6f), 1.8f); Fill(g, ink, new RectangleF(x + 131, 71, 14, 3.6f), 1.8f);
            }
            g.Restore(keep); Buttons(g, w);
        }
        // Grey bars that gently pulse, as the app's own do.
        double beat = motion ? Math.Abs((t / .8 + 1) % 2 - 1) : 1; var c = Mix(colors["CardBg"], colors["Groove"], .45 + .55 * beat);
        foreach (var r in bars) Fill(g, c, r, r.Height > 24 && r.X > 100 ? 4 : r.Height / 2);
    }
    void Person(Graphics g, double x, double y) {
        Fill(g, colors["Paper"], new RectangleF((float)x, (float)y, 54, 110), 9); Fill(g, Orange, "person", x + 27, y + 20);
        Fill(g, colors["Ink"], new RectangleF((float)x + 10, (float)y + 42, 34, 5), 2.5f); Fill(g, colors["Ink"], new RectangleF((float)x + 10, (float)y + 52, 24, 5), 2.5f);
    }
    // The menu, minimize and maximize wait for the real window; closing works already.
    void Buttons(Graphics g, float w) {
        w -= edge;
        if (overClose) using (var b = new SolidBrush(Color.FromArgb(0xC4, 0x2B, 0x1C))) g.FillRectangle(b, w - ButtonWidth, -edge, ButtonWidth + edge, BarHeight + edge);
        using (var p = new Pen(Color.FromArgb(128, colors["Text"]), 1)) using (var q = new Pen(overClose ? Color.White : p.Color, 1)) {
            for (float y = 10.5f; y < 22; y += 5) g.DrawLine(p, 16 + edge, y, 30 + edge, y);
            g.DrawLine(p, w - 120, 16, w - 110, 16);
            using (var r = Round(new RectangleF(w - 73.5f, 11.5f, 9, 9), 1.5f)) g.DrawPath(p, r);
            g.DrawLine(q, w - 28, 11, w - 18, 21); g.DrawLine(q, w - 18, 11, w - 28, 21);
        }
    }

    void Fade(int a) { if (a != alpha) { alpha = a; SetLayeredWindowAttributes(Handle, 0, (byte)a, 2); } }
    void Step() {
        double now = clock.Elapsed.TotalSeconds;
        if (leaving >= 0) {
            double left = motion ? 1 - (now - leaving - .04) / FadeOut : 0;       // the real window needs a moment to reach the screen
            if (left <= 0 && now - leaving > .04) { Finish(); return; }
            if (left < 1) Fade((int)(254 * Ease(left, 0, 1)));
        } else if (motion) Fade((int)((tabGone ? 254 : 255) * Math.Min(1, now / FadeIn)));   // 254: Windows keeps drawing what is behind it
        if (!motion) { if (!tabGone) DropTab(); return; }
        if (!settled) { settled = now > RiseEnds; Invalidate(new Rectangle(0, 0, Width, (int)Math.Ceiling((208 + edge) * scale))); }
        if (++ticks % 2 == 0) foreach (var r in bars) { var b = Rectangle.Ceiling(new RectangleF(r.X * scale, (r.Y + edge) * scale, r.Width * scale, r.Height * scale)); b.Inflate(1, 1); Invalidate(b); }
        DropTab();
    }
    // Two windows, one taskbar button: this one's goes when the real one's comes.
    void DropTab() {
        if (tabGone || real == IntPtr.Zero || !IsWindowVisible(real)) return;
        tabGone = true;
        try { var t = (ITaskbarList)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("56FDF344-FD6D-11d0-958A-006097C9A090"))); t.HrInit(); t.DeleteTab(Handle); Marshal.ReleaseComObject(t); } catch { }
    }
    static void Set(IntPtr h, int what, IntPtr value) { if (IntPtr.Size == 8) SetLong64(h, what, value); else SetLong32(h, what, value); }
    public void Place(IntPtr window) { var b = Bounds; for (int i = 0; i < 2; i++) SetWindowPos(window, IntPtr.Zero, b.X, b.Y, b.Width, b.Height, 0x14); }   // twice: moving to another screen can change its size
    public bool Under(IntPtr window) {
        bool front = GetForegroundWindow() == Handle; int yes = 1;
        try { Dpi.DwmSetWindowAttribute(window, 3, ref yes, 4); } catch { }          // no opening animation behind this one
        real = window; Set(Handle, -8, window);                                      // stays in front of the real one, whichever is active
        return front;
    }
    public void Leave() { if (!Gone && leaving < 0) leaving = clock.Elapsed.TotalSeconds; }
    public void Finish() {
        if (Gone) return; Gone = true; tick.Stop();
        if (real != IntPtr.Zero) { int no = 0; try { Dpi.DwmSetWindowAttribute(real, 3, ref no, 4); } catch { } }
        if (leaving >= 0) Fade(0);
        Hide(); Set(Handle, -8, IntPtr.Zero); Dispose(); Application.ExitThread();
    }
    void CloseApp() { Splash.Closed = true; if (real != IntPtr.Zero) PostMessage(real, 0x10, IntPtr.Zero, IntPtr.Zero); Finish(); }

    protected override void OnFormClosing(FormClosingEventArgs e) { if (!Gone && e.CloseReason != CloseReason.WindowsShutDown) { e.Cancel = true; BeginInvoke(new Action(CloseApp)); } base.OnFormClosing(e); }
    bool AtClose(Point p) { return p.X >= Width - (ButtonWidth + edge) * scale && p.Y >= 0 && p.Y < (BarHeight + edge) * scale; }
    void Over(bool on) { if (on != overClose) { overClose = on; int w = (int)((ButtonWidth + edge) * scale) + 1; Invalidate(new Rectangle(Width - w, 0, w, (int)((BarHeight + edge) * scale) + 1)); } }
    protected override void OnMouseMove(MouseEventArgs e) { Over(AtClose(e.Location)); base.OnMouseMove(e); }
    protected override void OnMouseLeave(EventArgs e) { Over(false); base.OnMouseLeave(e); }
    protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); if (e.Button == MouseButtons.Left && AtClose(e.Location)) CloseApp(); }
    protected override void OnMove(EventArgs e) { base.OnMove(e); if (real != IntPtr.Zero && !Gone) SetWindowPos(real, IntPtr.Zero, Left, Top, 0, 0, 0x4015); }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x84) {                                                          // the top bar drags the window
            var p = PointToClient(new Point(unchecked((int)(long)m.LParam)));
            m.Result = (IntPtr)(p.Y < (BarHeight + edge) * scale && p.X < Width - (3 * ButtonWidth + edge) * scale ? 2 : 1); return;
        }
        if (m.Msg == 0x2E0) {                                                         // moved to a screen with another scale
            scale = ((long)m.WParam & 0xFFFF) / 96f; var r = (Rect)Marshal.PtrToStructure(m.LParam, typeof(Rect));
            Bounds = new Rectangle(r.L, r.T, r.R - r.L, r.B - r.T); Draw(); Invalidate(); m.Result = IntPtr.Zero; return;
        }
        base.WndProc(ref m);
    }
    protected override void Dispose(bool disposing) { if (disposing) { Gone = true; tick.Dispose(); if (page != null) { page.Dispose(); page = null; } } base.Dispose(disposing); }
}
}
