// What the window needs from Windows itself. Built into the exe, so opening the
// app doesn't have to compile it; run as a script, the app compiles it once.
using System; using System.Collections.Generic; using System.ComponentModel; using System.Runtime.InteropServices; using System.Threading;
namespace ClaudeAccounts {
public static class Dpi {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int processId);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out int value, int size);
    // How many pixels at each edge Windows 11 covers with its own thin border. Older versions draw it outside the window.
    public static int Edge(IntPtr window) { int v; try { return DwmGetWindowAttribute(window, 37, out v, 4) == 0 && v > 0 && v < 9 ? v : 0; } catch { return 0; } }
}
// One account in the list. What changes is redrawn by itself, so the rest of the row stays still.
public class AccountRow : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    readonly Dictionary<string, object> all = new Dictionary<string, object>();
    object Get(string n) { object v; return all.TryGetValue(n, out v) ? v : null; }
    void Set(string n, object v) { if (Equals(Get(n), v)) return; all[n] = v; var p = PropertyChanged; if (p != null) p(this, new PropertyChangedEventArgs(n)); }
    public string Id { get { return (string)Get("Id"); } set { Set("Id", value); } }
    public string Name { get { return (string)Get("Name"); } set { Set("Name", value); } }
    public string Color { get { return (string)Get("Color"); } set { Set("Color", value); } }
    public string Letter { get { return (string)Get("Letter"); } set { Set("Letter", value); } }
    public string Glyph { get { return (string)Get("Glyph"); } set { Set("Glyph", value); } }
    public string LookName { get { return (string)Get("LookName"); } set { Set("LookName", value); } }
    public string Sub { get { return (string)Get("Sub"); } set { Set("Sub", value); } }
    public bool Here { get { return Equals(Get("Here"), true); } set { Set("Here", value); } }
    public bool Saved { get { return Equals(Get("Saved"), true); } set { Set("Saved", value); } }
    public string Action { get { return (string)Get("Action"); } set { Set("Action", value); } }
    public string GoTip { get { return (string)Get("GoTip"); } set { Set("GoTip", value); } }
    public string SubVis { get { return (string)Get("SubVis"); } set { Set("SubVis", value); } }
    public string SkelVis { get { return (string)Get("SkelVis"); } set { Set("SkelVis", value); } }
    public string HereVis { get { return (string)Get("HereVis"); } set { Set("HereVis", value); } }
    public string GoVis { get { return (string)Get("GoVis"); } set { Set("GoVis", value); } }
    public string Sort { get { return (string)Get("Sort"); } set { Set("Sort", value); } }
}
// One chat in the lists on the other pages. Setting Ticked updates its box.
public sealed class ChatRow : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    bool ticked;
    public bool Ticked { get { return ticked; } set { if (ticked == value) return; ticked = value; var p = PropertyChanged; if (p != null) p(this, new PropertyChangedEventArgs("Ticked")); } }
    public string Key { get; set; }
    public string Title { get; set; }
    public string Detail { get; set; }
    public string Tip { get; set; }
    public object Folder { get; set; }    // whose card it is in, and whether it is the first or last one there
    public bool Start { get; set; }
    public bool End { get; set; }
    public bool Last { get; set; }        // of the whole list
    public string When { get; set; }
    public object Who { get; set; }
    public object Row { get; set; }
    public bool First { get; set; }
    public bool Dismissed { get; set; }
}
// Tells Windows where the top bar's own Maximize button is, so pointing at it
// still offers Windows 11's snap layouts. Windows then handles the mouse there,
// so this also reports when the button is pointed at (1), pressed (2) or neither (0).
public static class MaxButton {
    delegate IntPtr Proc(IntPtr h, uint m, IntPtr w, IntPtr l, IntPtr id, IntPtr data);
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] struct Pt { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct Track { public int Size, Flags; public IntPtr Window; public int Time; }
    [DllImport("comctl32.dll")] static extern bool SetWindowSubclass(IntPtr h, Proc p, IntPtr id, IntPtr data);
    [DllImport("comctl32.dll")] static extern IntPtr DefSubclassProc(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] static extern bool ScreenToClient(IntPtr h, ref Pt p);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] static extern bool TrackMouseEvent(ref Track t);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    static Proc keep; static Action<int> tell; static int state;
    [DllImport("user32.dll")] static extern int GetSystemMetricsForDpi(int what, uint dpi);
    // How far a maximized window reaches beyond the screen on each side.
    public static double Overhang() { try { uint d = (uint)Math.Round(96 * Scale); return (GetSystemMetricsForDpi(32, d) + GetSystemMetricsForDpi(92, d)) / Scale; } catch (EntryPointNotFoundException) { return 8; } }
    public static double FromRight, Width, Height, Inset, Scale = 1;   // where it is, in the window's units
    public static void Attach(IntPtr window, Action<int> changed) { tell = changed; keep = Hook; SetWindowSubclass(window, keep, (IntPtr)1, IntPtr.Zero); }
    static void Set(int s) { if (s != state) { state = s; tell(s); } }
    static IntPtr Hook(IntPtr h, uint m, IntPtr w, IntPtr l, IntPtr id, IntPtr data) {
        bool on = (long)w == 9;
        if (m == 0x84) {                                      // what is under the mouse?
            long v = (long)l; Pt p; p.X = (short)(v & 0xFFFF); p.Y = (short)((v >> 16) & 0xFFFF);
            l = (IntPtr)unchecked((int)v);                    // WPF can fail on positions left of or above the main screen
            Rect r; ScreenToClient(h, ref p); GetClientRect(h, out r);
            double x = (r.R - p.X) / Scale - Inset - FromRight, y = p.Y / Scale - Inset;
            if (x > 0 && x <= Width && y >= 0 && y < Height) return (IntPtr)9;
        } else if (m == 0xA0) {                               // moving over the bar
            if (on) { if (state == 0) { Track t; t.Size = Marshal.SizeOf(typeof(Track)); t.Flags = 0x12; t.Window = h; t.Time = 0; TrackMouseEvent(ref t); Set(1); } } else Set(0);
        } else if (m == 0x2A2 || m == 0x200) Set(0);          // left it
        else if (on && (m == 0xA1 || m == 0xA3)) { Set(2); return IntPtr.Zero; }
        else if (on && m == 0xA2) {
            bool go = state == 2; Set(1);
            if (go) SendMessage(h, 0x112, (IntPtr)(IsZoomed(h) ? 0xF120 : 0xF030), IntPtr.Zero);
            return IntPtr.Zero;
        }
        return DefSubclassProc(h, m, w, l);
    }
}
// Tells the window when something happened, so it needn't keep looking:
// Windows' settings changed (1), or the app was opened a second time (2).
public static class Notice {
    delegate IntPtr Proc(IntPtr h, uint m, IntPtr w, IntPtr l, IntPtr id, IntPtr data);
    [DllImport("comctl32.dll")] static extern bool SetWindowSubclass(IntPtr h, Proc p, IntPtr id, IntPtr data);
    [DllImport("comctl32.dll")] static extern IntPtr DefSubclassProc(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    static Proc keep; static Action<int> tell; static RegisteredWaitHandle wait;
    public static void Attach(IntPtr window, WaitHandle opened, Action<int> happened) {
        tell = happened; keep = Hook; SetWindowSubclass(window, keep, (IntPtr)2, IntPtr.Zero);
        if (opened != null) wait = ThreadPool.RegisterWaitForSingleObject(opened, delegate { PostMessage(window, 0x8001, IntPtr.Zero, IntPtr.Zero); }, null, -1, false);
    }
    static IntPtr Hook(IntPtr h, uint m, IntPtr w, IntPtr l, IntPtr id, IntPtr data) {
        if (m == 0x8001) { tell(2); return IntPtr.Zero; }
        IntPtr r = DefSubclassProc(h, m, w, l);
        if (m == 0x1A) PostMessage(h, 0x8002, IntPtr.Zero, IntPtr.Zero);   // afterwards: Windows waits for the answer to this one
        else if (m == 0x8002) tell(1);
        return r;
    }
}
}
