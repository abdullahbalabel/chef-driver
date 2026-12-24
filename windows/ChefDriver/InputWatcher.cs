using System.Diagnostics;
using System.Runtime.InteropServices;

namespace ChefDriver;

/// Notices the person at the computer taking the mouse or keyboard while Chef works, and Escape pressed twice.
/// Listens only while `Active` (he works, or the hand in front of the camera is on). Input made by programs (Chef's own included) doesn't count, but what the hand in front of
/// the camera does is the person's own doing. What is typed is not kept.
internal sealed class InputWatcher
{
    public required Action TookOver { get; init; }
    public required Action Idle { get; init; }
    public required Action DoubleEscape { get; init; }

    [StructLayout(LayoutKind.Sequential)] private struct KeyInfo { public uint vk, scan, flags, time; public nint extra; }
    [StructLayout(LayoutKind.Sequential)] private struct MouseInfo { public int x, y; public uint data, flags, time; public nint extra; }

    private readonly System.Windows.Threading.Dispatcher thread;
    private readonly Native.HookProc onKey, onMouse;
    private nint keyHook, mouseHook;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly Timer idle;
    private long lastInput, lastEscape = long.MinValue / 2, lastMove;
    private double travel;
    private int lastX, lastY;
    private bool taken, active;

    public InputWatcher()
    {
        (onKey, onMouse) = (Key, Mouse);
        idle = new Timer(_ => thread!.BeginInvoke(CheckIdle)); // where the hooks are, so that nothing comes in between
        // Hooks slow down all input while their thread is busy, so they get a thread of their own.
        var ready = new TaskCompletionSource<System.Windows.Threading.Dispatcher>();
        var own = new Thread(() => { ready.SetResult(System.Windows.Threading.Dispatcher.CurrentDispatcher); System.Windows.Threading.Dispatcher.Run(); }) { IsBackground = true, Name = "input-watcher" };
        own.Start();
        thread = ready.Task.Result;
    }

    /// Milliseconds since the person last touched the mouse or keyboard, or had the hand in front of the camera do it, as far as this has been listening.
    public long Untouched => Math.Min(Since(ref touchedAt), Since(ref handAt));
    private long touchedAt, pressedAt, handAt, handPressedAt, chefAt;
    private static long Since(ref long when) => Volatile.Read(ref when) is var at && at == 0 ? long.MaxValue : Environment.TickCount64 - at;
    /// The mouse or the keyboard is in use, by the person or by Chef: a hand in the air would only come in between. What the hand itself does is no reason to stop it.
    public bool InUse => Since(ref touchedAt) < 700 || Since(ref chefAt) < 700;
    /// The same for clicks, the wheel and keys.
    public long Unpressed => Math.Min(Since(ref pressedAt), Since(ref handPressedAt));

    public bool Active
    {
        get => active;
        set
        {
            if (active == value) return;
            active = value;
            thread.BeginInvoke(() =>
            {
                if (value && keyHook == 0)
                {
                    (taken, travel, lastX) = (false, 0, int.MinValue);
                    var module = Native.GetModuleHandle(null);
                    keyHook = Native.SetWindowsHookEx(13, onKey, module, 0);
                    mouseHook = Native.SetWindowsHookEx(14, onMouse, module, 0);
                }
                else if (!value && keyHook != 0)
                {
                    Native.UnhookWindowsHookEx(keyHook);
                    Native.UnhookWindowsHookEx(mouseHook);
                    (keyHook, mouseHook) = (0, 0);
                    idle.Change(Timeout.Infinite, Timeout.Infinite);
                }
            });
        }
    }

    /// A task begins while this listens already (the hand is on): what the person did before counts no more.
    public void Renew() => thread.BeginInvoke(() =>
    {
        var was = taken;
        (taken, travel, lastX) = (false, 0, int.MinValue);
        idle.Change(Timeout.Infinite, Timeout.Infinite);
        // Whoever was told that he took over hears the end of it too, or Chef would wait for good.
        if (was) Idle();
    });

    private nint Key(int code, nint w, nint l)
    {
        if (code >= 0 && w is 0x100 or 0x104)
        {
            var info = Marshal.PtrToStructure<KeyInfo>(l);
            Keyed(info.vk, (info.flags & 0x10) != 0, info.extra);
        }
        return Native.CallNextHookEx(0, code, w, l);
    }

    internal void Keyed(uint vk, bool isInjected, nint extra)
    {
        if (isInjected && Sent(extra, isPress: true)) return;
        if (!isInjected || IsTest(extra))
        {
            Volatile.Write(ref touchedAt, Environment.TickCount64);
            Volatile.Write(ref pressedAt, Environment.TickCount64);
            var now = clock.ElapsedMilliseconds;
            if (vk == 0x1B)
            {
                if (now - lastEscape < 1000) { lastEscape = long.MinValue / 2; Task.Run(DoubleEscape); }
                else lastEscape = now;
            }
            else if (Native.Pid(Native.GetForegroundWindow()) != Environment.ProcessId) Take();
        }
    }

    /// Whether it came from Chef, or from the hand in front of the camera.
    private bool Sent(nint extra, bool isPress)
    {
        if (extra == Native.InputTag) { Volatile.Write(ref chefAt, Environment.TickCount64); return true; }
        if (extra != HandActs.Mark) return false;
        // Its Escape is no half of an Escape twice, and it doesn't make the hand count for nothing.
        Volatile.Write(ref handAt, Environment.TickCount64);
        if (isPress) Volatile.Write(ref handPressedAt, Environment.TickCount64);
        Take();
        return true;
    }

    private nint Mouse(int code, nint w, nint l)
    {
        if (code >= 0)
        {
            var info = Marshal.PtrToStructure<MouseInfo>(l);
            Moused(w, info.x, info.y, (info.flags & 1) != 0, info.extra);
        }
        return Native.CallNextHookEx(0, code, w, l);
    }

    internal void Moused(nint w, int x, int y, bool isInjected, nint extra)
    {
        if (isInjected && Sent(extra, isPress: w != 0x200)) { (lastX, lastY) = (x, y); return; }
        if (!isInjected || IsTest(extra))
        {
            Volatile.Write(ref touchedAt, Environment.TickCount64);
            var now = clock.ElapsedMilliseconds;
            if (w == 0x200)
            {
                if (now - lastMove > 500) travel = 0;
                if (lastX != int.MinValue) travel += Math.Abs(x - lastX) + Math.Abs(y - lastY);
                (lastX, lastY, lastMove) = (x, y, now);
                if (travel > 12 || taken) Take();
            }
            else { Volatile.Write(ref pressedAt, Environment.TickCount64); Take(); }
        }
        else if (w == 0x200) (lastX, lastY) = (x, y);
    }

    /// Tests stand in for a person's hands: input with this mark counts, only where a test started the app.
    private static readonly bool testing = Environment.GetEnvironmentVariable("CHEF_CAPTURABLE") == "1";
    private static bool IsTest(nint extra) => testing && extra == 0x48414E44; // "HAND"

    private void Take()
    {
        lastInput = clock.ElapsedMilliseconds;
        if (taken) return;
        taken = true;
        Task.Run(TookOver);
        idle.Change(300, 300);
    }

    private void CheckIdle()
    {
        if (!taken || clock.ElapsedMilliseconds - lastInput < 1200) return;
        taken = false;
        idle.Change(Timeout.Infinite, Timeout.Infinite);
        Idle();
    }
}
