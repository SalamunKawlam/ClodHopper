// What the window needs from Windows itself. Built into the exe, so opening the
// app doesn't have to compile it; run as a script, the app compiles it once.
using System; using System.Runtime.InteropServices; using System.Threading;
namespace ClaudeAccounts {
public static class Dpi {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int processId);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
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
