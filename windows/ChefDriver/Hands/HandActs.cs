using System.Runtime.InteropServices;

namespace ChefDriver;

/// What a gesture does to Windows.
internal static class HandActs
{
    /// On everything the hand sends: it is the user's own doing. But not the mouse: what can't be undone wants the real one.
    public const nint Mark = 0x48614E64; // "HaNd"
    [DllImport("user32.dll")] private static extern nint GetMessageExtraInfo();
    /// Whether the click that is dealt with right now came from the hand.
    public static bool IsHand => GetMessageExtraInfo() == Mark;

    /// Tests: takes what would be sent, in place of Windows.
    internal static Action<Native.INPUT[]>? Instead { get; set; }
    private static readonly int size = Marshal.SizeOf<Native.INPUT>();
    private static readonly Lock one = new();

    /// Tests: Windows takes nothing, as on the lock screen and while it asks for permission.
    internal static bool Refused { get; set; }
    /// What is held down, and what lets go of it. Windows may refuse that when the PC is locked in the middle of a drag, and then a button would
    /// stay down for good.
    private static readonly Dictionary<(uint, uint), Native.INPUT> held = [];
    /// Something is still held, and nobody holds it any more.
    public static event Action? Stuck;
    public static bool HoldsSomething => holds > 0;
    private static volatile int holds;
    /// The button went down to carry something: let go of late, it must not land wherever the pointer is by then.
    private static bool carries;

    private static void Send(Native.INPUT input)
    {
        var isTaken = !Refused;
        if (isTaken) { if (Instead is { } test) test([input]); else isTaken = Native.SendInput(1, [input], size) == 1; }
        var isKey = input.type == 1;
        (uint what, bool isDown, bool isUp) = isKey ? (input.u.ki.wVk, (input.u.ki.dwFlags & 2) == 0, (input.u.ki.dwFlags & 2) != 0)
            : (input.u.mi.dwFlags & 0x0006) != 0 ? (1u, (input.u.mi.dwFlags & 0x0002) != 0, (input.u.mi.dwFlags & 0x0004) != 0) : (2u, (input.u.mi.dwFlags & 0x0008) != 0, (input.u.mi.dwFlags & 0x0010) != 0);
        if (isDown && isTaken) held[(input.type, what)] = isKey ? Key((ushort)what, false) : Mouse(what == 1 ? 0x0004u : 0x0010u);
        if (isUp && isTaken) held.Remove((input.type, what));
        holds = held.Count;
        if (isUp && !isTaken && held.ContainsKey((input.type, what))) Stuck?.Invoke();
        if (!held.ContainsKey((0, 1))) carries = false;
    }
    /// Lets go of what stayed down. Not while something is being carried.
    public static void Release()
    {
        lock (one)
        {
            // What is up already was let go of by somebody else: another click of it now would be one that nobody made. While Windows shows a screen of
            // its own nobody can tell, and then it waits.
            foreach (var what in held.Keys.ToList())
            {
                if (IsDown(KeyOf(what)) is not { } isDown) return;
                if (!isDown) held.Remove(what);
            }
            holds = held.Count;
            var carried = carries && held.ContainsKey(Left);
            carries = carried;
            if (holds == 0) return;
            // Escape ends a move of files or of a window.
            if (carried) { Press(0x1B); Thread.Sleep(30); }
            foreach (var (what, up) in held.ToList())
            {
                Send(up);
                Thread.Sleep(10);
                // Taken, and still it is down: once more the next time.
                if (IsDown(KeyOf(what)) != false) held[what] = up;
            }
            (holds, carries) = (held.Count, carried && held.ContainsKey(Left));
        }
    }
    private static readonly (uint, uint) Left = (0, 1);
    private static int KeyOf((uint type, uint what) one) => (int)one.what; // 1 and 2 are the buttons of the mouse there too
    [DllImport("user32.dll")] private static extern nint OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] private static extern bool CloseDesktop(nint desktop);
    /// Whether a key or a button is down; null while the lock screen or a question of Windows has the keys.
    internal static Func<int, bool?> IsDown { get; set; } = Really;
    internal static bool? Really(int key)
    {
        var desktop = OpenInputDesktop(0, false, 1);
        if (desktop == 0) return null;
        CloseDesktop(desktop);
        return Native.GetAsyncKeyState(key) < 0;
    }
    private static Native.INPUT Mouse(uint flags, int data = 0, int x = 0, int y = 0) => new() { type = 0, u = new() { mi = new() { dx = x, dy = y, dwFlags = flags, mouseData = unchecked((uint)data), dwExtraInfo = Mark } } };
    private static Native.INPUT Key(ushort vk, bool down) => new() { type = 1, u = new() { ki = new() { wVk = vk, dwFlags = (down ? 0u : 2u) | (vk is >= 0x21 and <= 0x28 ? 1u : 0u), dwExtraInfo = Mark } } };

    public static void Move(Native.POINT to)
    {
        int left = Native.GetSystemMetrics(76), top = Native.GetSystemMetrics(77), width = Math.Max(1, Native.GetSystemMetrics(78)), height = Math.Max(1, Native.GetSystemMetrics(79));
        Send(Mouse(0x0001 | 0x8000 | 0x4000, 0, (int)((to.X - left + 0.5) * 65536 / width), (int)((to.Y - top + 0.5) * 65536 / height)));
    }

    /// Not on the thread of the windows: it takes a moment.
    public static void Click(Native.POINT at, int times = 1, bool right = false)
    {
        lock (one)
        {
            Move(at);
            Thread.Sleep(30);
            for (var turn = 1; turn <= times; turn++)
            {
                Send(Mouse(right ? 0x0008u : 0x0002u));
                Thread.Sleep(30);
                Send(Mouse(right ? 0x0010u : 0x0004u));
                if (turn < times) Thread.Sleep(50);
            }
        }
    }

    // A thing that is taken along: button down, moved, and up again.
    public static void Take(Native.POINT at) { lock (one) { Move(at); Thread.Sleep(15); Send(Mouse(0x0002)); carries = holds > 0; Thread.Sleep(15); } }
    public static void Carry(Native.POINT to) { lock (one) Move(to); }
    public static void Drop(Native.POINT at) { lock (one) { Move(at); Thread.Sleep(60); Send(Mouse(0x0004)); } }
    /// Back to where it was. A file: Escape ends the move, and nothing is dropped. A window or a slider: the same way back.
    public static void LetFall(Native.POINT at, Native.POINT from, bool isFile)
    {
        lock (one)
        {
            if (isFile) { Press(0x1B); Thread.Sleep(30); Send(Mouse(0x0004)); return; }
            for (var i = 1; i <= 6; i++) { Move(new() { X = at.X + (from.X - at.X) * i / 6, Y = at.Y + (from.Y - at.Y) * i / 6 }); Thread.Sleep(8); }
            Send(Mouse(0x0004));
        }
    }

    /// One key, with Ctrl and Shift or without.
    public static void Press(ushort key, bool control = false, bool shift = false)
    {
        lock (one)
        {
            if (control) Send(Key(0x11, true));
            if (shift) Send(Key(0x10, true));
            Send(Key(key, true));
            Thread.Sleep(8);
            Send(Key(key, false));
            if (shift) Send(Key(0x10, false));
            if (control) Send(Key(0x11, false));
        }
    }

    // The wheel. 120 is one notch, which most programs take for 100 points of a page.

    private static double leftY, leftX;
    private static void Wheel(double up, double right)
    {
        (leftY, leftX) = (leftY + up, leftX + right);
        // Smaller pieces than this are lost in older programs.
        if (Math.Abs(leftY) >= 12) { var now = (int)leftY; leftY -= now; Send(Mouse(0x0800, now)); }
        if (Math.Abs(leftX) >= 12) { var now = (int)leftX; leftX -= now; Send(Mouse(0x1000, now)); }
    }

    /// The page goes with the hand, as if it was held. `x`, `y`: how far the hand went, in its own sizes; down and right are more.
    public static void Scroll(double x, double y) { const double k = 420 * 1.2; lock (one) Wheel(y * k, -x * k); }
    public static void ScrollBegins() { lock (one) (leftX, leftY) = (0, 0); }

    /// Most of a view of the page, in small steps so that the eye can follow. 1 is down. `height`: of the screen, in points of a page.
    public static void Page(int way, Native.POINT at, double height)
    {
        lock (one)
        {
            Move(at);
            (leftX, leftY) = (0, 0);
            const int steps = 14;
            for (var i = 0; i < steps; i++)
            {
                Wheel(-way * height * 0.6 * 1.2 * 2 * (1 - (i + 0.5) / steps) / steps, 0);
                Thread.Sleep(14);
            }
        }
    }

    // The sound

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] private class Devices;
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevices { [PreserveSig] int All(int flow, int state, out nint all); [PreserveSig] int Usual(int flow, int role, out IDevice device); }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevice { [PreserveSig] int Activate(in Guid id, int context, nint more, [MarshalAs(UnmanagedType.IUnknown)] out object made); }
    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IVolume
    {
        int A(nint p); int B(nint p); int C(out uint n); int D(float v, in Guid g); int E(float v, in Guid g); int F(out float v); int G(out float v); int H(uint c, float v, in Guid g); int I(uint c, float v, in Guid g); int J(uint c, out float v); int K(uint c, out float v);
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool on, in Guid g);
        [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool on);
    }

    /// Silence for the whole PC, or its sound again. Returns whether it is silent now; null when there is nothing to turn off.
    public static bool? Hush()
    {
        try
        {
            if (((IDevices)new Devices()).Usual(0, 1, out var device) != 0) return null;
            if (device.Activate(typeof(IVolume).GUID, 23, 0, out var made) != 0) return null;
            var volume = (IVolume)made;
            var none = Guid.Empty;
            if (volume.GetMute(out var isMute) != 0) return null;
            return volume.SetMute(!isMute, none) >= 0 ? !isMute : null;
        }
        catch (Exception e) when (e is COMException or InvalidCastException or NotSupportedException) { return null; }
    }
}
