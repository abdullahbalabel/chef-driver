using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using Interop.UIAutomationClient;

namespace ChefDriver;

/// What is under the finger: what it is called, where it is, and whose.
internal sealed record HandTarget(string Kind, string Name, string App, string Window, int X, int Y)
{
    public JsonObject Json(string? word = null) => new() { ["word"] = word, ["kind"] = Kind, ["name"] = Name, ["app"] = App, ["window"] = Window, ["x"] = X, ["y"] = Y };
}

/// `Frame` is null when only the app and its window are known.
internal sealed class HandFound
{
    public Native.RECT? Frame { get; init; }
    public required HandTarget Target { get; init; }
    public IUIAutomationElement? Element { get; init; }
    /// The top window it is in, and its program ("win.explorer").
    public nint Window { get; init; }
    public string Bundle { get; init; } = "";
    /// Only a picture on it and no word: nobody can tell what it does.
    public bool HasNoName { get; init; }
    public JsonArray? Box => Frame is { } f ? new JsonArray(f.Left, f.Top, f.Width, f.Height) : null;
}

internal enum WindowMoved { Done, Already, Fixed, None }
internal enum WindowClosed { Gone, Asks, No }

/// Looks for what is under the finger. A finger in the air is not exact, so the nearest thing that can be pressed counts. Everything is asked on one
/// thread of its own, with little patience: a program that is slow to answer holds up neither the pointer nor this app.
internal sealed class HandTargets : IDisposable
{
    private readonly BlockingCollection<Action> work = [];
    private IUIAutomation automation = null!;
    private Thread? thread;
    /// Its thread runs: from the first question on, so never while the hand isn't used.
    internal bool IsAsked => thread is not null;
    private int looking;
    private volatile int era;
    private readonly List<(int key, HandFound found)> lately = [];
    private int last;
    public const string WindowButton = "window button";

    private void Run()
    {
        foreach (var one in work.GetConsumingEnumerable())
        {
            // Without UI Automation nothing is found, and windows are moved all the same. The next question tries again.
            if (automation is null)
                try
                {
                    automation = new CUIAutomation8();
                    if (automation is IUIAutomation2 timed) { timed.ConnectionTimeout = 200; timed.TransactionTimeout = 200; timed.AutoSetFocus = 0; }
                }
                catch (Exception) { }
            // What other programs answer here can go wrong in any way at all, and an exception on this thread would end the whole app.
            try { one(); } catch (Exception) { }
        }
    }

    /// On the thread of the windows. It begins with the first of them.
    private void Add(Action one)
    {
        if (work.IsAddingCompleted) return;
        if (thread is null)
        {
            // Free threaded: what one program answers late is not waited for by messages of this one.
            thread = new Thread(Run) { IsBackground = true, Name = "hand-targets" };
            thread.SetApartmentState(ApartmentState.MTA);
            thread.Start();
        }
        work.Add(one);
    }
    public void Dispose() => work.CompleteAdding();

    /// What the pointer holds on to now, with the number HandCore knows it by. On the thread of the windows, like `Of`.
    public int Mark(HandFound found)
    {
        if (lately.Count > 0 && lately[^1].found.Target == found.Target) return lately[^1].key;
        lately.Add((++last, found));
        if (lately.Count > 60) lately.RemoveAt(0);
        return last;
    }
    public HandFound? Of(int key) => lately.FirstOrDefault(l => l.key == key).found;

    /// Skipped while the last look isn't done, unless it `matters`. `then` gets the answer on the targets' thread.
    public void Look(Native.POINT at, Action<HandFound?> then, bool matters = false)
    {
        if (Volatile.Read(ref looking) > 0 && !matters || work.IsAddingCompleted) return;
        Interlocked.Increment(ref looking);
        Add(() => { HandFound? found = null; try { found = Nearest(at); } finally { Interlocked.Decrement(ref looking); then(found); } });
    }

    /// What was called off meanwhile (Stop, the palm, the lock screen) isn't begun, and what is under way sends no more keys.
    public void Act(Func<Func<bool>, bool> what, Action<bool> then)
    {
        var mine = era;
        Add(() => { if (era != mine) return; var done = false; try { done = what(() => era == mine); } finally { if (era == mine) then(done); } });
    }
    /// A window that is on its way: what is called off meanwhile is something else.
    public void Move(Action what) => Add(what);
    public void CallOff() => era++;

    // What is there

    private static readonly (int x, int y)[] around = [(0, 0), (0, -22), (0, 22), (-26, 0), (26, 0), (-34, -30), (34, -30), (-34, 30), (34, 30)];

    internal static double Away(Native.RECT f, Native.POINT p) { double x = Math.Max(Math.Max(f.Left - p.X, 0), p.X - f.Right), y = Math.Max(Math.Max(f.Top - p.Y, 0), p.Y - f.Bottom); return Math.Sqrt(x * x + y * y); }

    private HandFound? Nearest(Native.POINT point)
    {
        // On this app's own window or menu the place itself is meant. It never asks itself: its windows wait for this thread sometimes, and both
        // sides would wait for each other for good.
        if (IsOwn(point)) return null;
        var scale = Native.GetDpiForSystem() / 96.0;
        (HandFound found, double away)? best = null;
        foreach (var (dx, dy) in around)
        {
            if (Thing(new() { X = point.X + (int)(dx * scale), Y = point.Y + (int)(dy * scale) }) is not { Frame: { } f } found) continue;
            // They are small and next to each other, and close things: only for a finger that is right on them.
            var away = Away(f, point);
            if (found.Target.Kind == WindowButton && away > 2) continue;
            if (away == 0) return found;
            if (away < 44 * scale && away < (best?.away ?? double.MaxValue)) best = (found, away);
        }
        if (best is { } near) return near.found;
        // Nothing that can be pressed: a place in a page or a picture is still something to talk about.
        var window = TopAt(point);
        if (window == 0 || Apps.IsShell(window) && Native.Class(window) is not ("Progman" or "WorkerW")) return null;
        var app = Apps.Of(window);
        return new() { Target = new("place", "", app.Name, Native.Text(window), point.X, point.Y), Window = window, Bundle = app.Bundle };
    }

    private static nint TopAt(Native.POINT p) => Native.WindowFromPoint(p) is var h && h == 0 ? 0 : Native.GetAncestor(h, Native.GA_ROOT);
    private static bool IsOwn(Native.POINT p) => TopAt(p) is var h && h != 0 && Native.Pid(h) == Environment.ProcessId;

    /// Kinds of controls that can be pressed (UIAutomationClient.h), and what HandCore calls them.
    internal static string? KindOf(int control) => control switch
    {
        50000 => "button", 50002 => "checkbox", 50003 => "field", 50004 => "field", 50005 => "link", 50006 => "picture", 50007 => "item", 50011 => "menu item", 50013 => "tab or choice", 50015 => "slider",
        50019 => "tab or choice", 50024 => "row", 50029 => "item", 50030 => "text", 50031 => "menu button", 50035 => "button", _ => null,
    };

    private HandFound? Thing(Native.POINT point)
    {
        var top = TopAt(point);
        if (top == 0 || Native.Pid(top) == Environment.ProcessId || Native.IsHungAppWindow(top)) return null;
        var one = automation.ElementFromPoint(new tagPOINT { x = point.X, y = point.Y });
        for (var i = 0; i < 6 && one is not null; i++)
        {
            if (one.CurrentProcessId == Environment.ProcessId) return null;
            var control = one.CurrentControlType;
            if (control is 50032 or 50033 && one.CurrentNativeWindowHandle is var h && h != 0 && h == top) return null;
            var r = one.CurrentBoundingRectangle;
            var frame = new Native.RECT { Left = r.left, Top = r.top, Right = r.right, Bottom = r.bottom };
            if (KindOf(control) is { } kind && frame.Width > 4 && frame.Height > 4 && (long)frame.Width * frame.Height < 700_000)
            {
                var app = Apps.Of(top);
                var title = Native.Text(top);
                Native.GetWindowRect(top, out var whole);
                if (IsWindowButton(one, control, frame, whole)) kind = WindowButton;
                else if (Native.Class(top) is "Shell_TrayWnd" or "Shell_SecondaryTrayWnd") kind = "taskbar icon";
                var name = NameOf(one, control);
                return new() { Frame = frame, Target = new(kind, name, app.Name, title, (frame.Left + frame.Right) / 2, (frame.Top + frame.Bottom) / 2), Element = one, Window = top, Bundle = app.Bundle, HasNoName = name.Length == 0 };
            }
            one = automation.ControlViewWalker.GetParentElement(one);
        }
        return null;
    }

    /// Close, minimize and maximize: in the title bar, or drawn by the program itself in the same corner.
    private static bool IsWindowButton(IUIAutomationElement one, int control, Native.RECT frame, Native.RECT window) =>
        control == 50000 && IsCorner(frame, window) && (one.CurrentAutomationId is "Close" or "Minimize" or "Maximize" or "Restore" or "Minimize-Restore" or "Maximize-Restore" or "MinimizeButton" or "MaximizeButton" or "CloseButton" or "view_1000" || one.CurrentClassName is { } c && (c.Contains("CaptionButton", StringComparison.Ordinal) || c.Contains("caption", StringComparison.Ordinal)) || frame.Top <= window.Top + 12);
    internal static bool IsCorner(Native.RECT frame, Native.RECT window) => frame.Top < window.Top + 40 && (frame.Left > window.Right - 240 || frame.Right < window.Left + 240 && window.Width > 600) && frame.Width < 90 && frame.Height < 70;

    /// Its name, or what stands in it. Never what somebody typed into a field.
    private string NameOf(IUIAutomationElement one, int control)
    {
        if (one.CurrentIsPassword != 0) return "";
        var name = Plain(one.CurrentName);
        if (name.Length > 0 || control is 50003 or 50004 or 50030) return name;
        var child = automation.ControlViewWalker.GetFirstChildElement(one);
        for (var i = 0; i < 8 && child is not null; i++) { if (Plain(child.CurrentName) is { Length: > 0 } inside) return inside; child = automation.ControlViewWalker.GetNextSiblingElement(child); }
        return "";
    }
    private static string Plain(string? text) => (text ?? "").Replace('\n', ' ').Replace('\r', ' ').Trim();

    /// The middle of a button. In something large, like a text or a row of a table, the place in it that was meant.
    public static Native.POINT Press(Native.RECT frame, Native.POINT near)
    {
        static int Inside(int v, int from, int to) => to - from < 160 ? (from + to) / 2 : Math.Clamp(v, from + 12, to - 12);
        return new() { X = Inside(near.X, frame.Left, frame.Right), Y = Inside(near.Y, frame.Top, frame.Bottom) };
    }

    /// Where a file in a list is taken hold of: its picture or its name. Beside them a drag only draws a frame around files.
    public Native.POINT? Handle(HandFound found)
    {
        if (found.Bundle != "win.explorer" || found.Element is not { } one) return null;
        Native.POINT? Look(IUIAutomationElement? e, int depth)
        {
            for (var i = 0; e is not null && i < 6; i++)
            {
                var r = e.CurrentBoundingRectangle;
                if (e.CurrentControlType is 50006 or 50020 or 50004 && r.right - r.left > 8 && r.bottom - r.top > 8) return new() { X = e.CurrentControlType == 50006 ? (r.left + r.right) / 2 : r.left + Math.Min(12, (r.right - r.left) / 2), Y = (r.top + r.bottom) / 2 };
                if (depth < 3 && Look(automation.ControlViewWalker.GetFirstChildElement(e), depth + 1) is { } inside) return inside;
                e = automation.ControlViewWalker.GetNextSiblingElement(e);
            }
            return null;
        }
        try { return Look(automation.ControlViewWalker.GetFirstChildElement(one), 0); } catch (Exception e) when (e is COMException or TimeoutException) { return null; }
    }

    /// Whether a click there would reach it, and not something that lies over it.
    private bool IsOnTop(IUIAutomationElement one, Native.POINT at)
    {
        if (IsOwn(at)) return false;
        var there = automation.ElementFromPoint(new tagPOINT { x = at.X, y = at.Y });
        for (var i = 0; i < 10 && there is not null; i++) { if (automation.CompareElements(there, one) != 0) return true; there = automation.ControlViewWalker.GetParentElement(there); }
        return false;
    }

    /// Presses it, or opens it when it is a file. False: it isn't there any more, or something else is in its place.
    public bool Press(HandFound found, bool opens)
    {
        if (found.Element is not { } one || found.Frame is null) return false;
        var control = one.CurrentControlType;
        if (NameOf(one, control) != found.Target.Name) return false;
        var r = one.CurrentBoundingRectangle;
        var now = new Native.RECT { Left = r.left, Top = r.top, Right = r.right, Bottom = r.bottom };
        if (now.Width <= 0 || now.Height <= 0) return false;
        var at = Handle(found) ?? Press(now, new() { X = (now.Left + now.Right) / 2, Y = (now.Top + now.Bottom) / 2 });
        if (!IsOnTop(one, at)) return false;
        HandActs.Click(at, opens && found.Bundle == "win.explorer" && found.Target.Kind is "item" or "row" or "picture" ? 2 : 1);
        return true;
    }

    // Windows

    /// The window something is in. What was only a place: another window may have come up there since he said it.
    public static nint WindowOf(HandFound found) => Native.IsWindow(found.Window) && (found.Frame is not null || TopAt(new() { X = found.Target.X, Y = found.Target.Y }) == found.Window) && Native.Text(found.Window) is var title && (found.Frame is not null || title == found.Target.Window) ? found.Window : 0;

    private const int Style = -16;
    private static bool Has(nint window, long flag) => (Native.GetWindowLongPtr(window, Style) & (nint)flag) != 0;
    /// It covers a whole screen and has no title bar: a show, a film or a game.
    public static bool IsBare(nint window)
    {
        if (window == 0 || Apps.IsShell(window) || Has(window, 0xC00000)) return false;
        Native.GetWindowRect(window, out var frame);
        var screen = Native.MonitorRect(Native.MonitorFromWindow(window, 2));
        return frame.Left <= screen.Left && frame.Top <= screen.Top && frame.Right >= screen.Right && frame.Bottom >= screen.Bottom;
    }

    /// The window he works in: the one in front, or, when that is only the desktop or the taskbar, the topmost one of a program.
    internal static nint InFront()
    {
        var front = Native.GetForegroundWindow() is var f && f != 0 ? Native.GetAncestor(f, Native.GA_ROOT) : 0;
        if (front != 0 && Native.Pid(front) == Environment.ProcessId) return 0;
        // A dialog moves with the window it belongs to.
        for (var i = 0; i < 4 && front != 0 && Native.GetWindow(front, 4) is var owner && owner != 0 && Native.IsWindowVisible(owner); i++) front = owner;
        if (front != 0 && !Apps.IsShell(front) && Native.IsWindowVisible(front) && !Native.IsIconic(front)) return front;
        return Apps.Windows().FirstOrDefault(w => !Native.IsIconic(w) && !Apps.IsShell(w) && Native.GetWindowRect(w, out var r) && r.Width > 100 && r.Height > 80);
    }

    private static bool Waits(Func<bool> isDone, int milliseconds) { for (var i = 0; i < milliseconds / 50; i++) { if (isDone()) return true; Thread.Sleep(50); } return isDone(); }

    /// As large as the screen leaves room for.
    public static WindowMoved Fill()
    {
        var window = InFront();
        if (window == 0) return WindowMoved.None;
        if (Native.IsZoomed(window) || IsBare(window)) return WindowMoved.Already;
        if (!Has(window, 0x10000)) return WindowMoved.Fixed;
        Native.ShowWindowAsync(window, 3);
        return Waits(() => Native.IsZoomed(window), 900) ? WindowMoved.Done : WindowMoved.Fixed;
    }

    /// Down to the taskbar. Returns the window too, to bring it back.
    public static (WindowMoved, nint) Lower()
    {
        var window = InFront();
        if (window == 0) return (WindowMoved.None, 0);
        if (!Has(window, 0x20000)) return (WindowMoved.Fixed, 0);
        Native.ShowWindowAsync(window, 6);
        return Waits(() => Native.IsIconic(window), 1100) ? (WindowMoved.Done, window) : (WindowMoved.Fixed, 0);
    }

    /// False: it isn't there any more, or he brought it back himself.
    public static bool BringBack(nint window)
    {
        if (!Native.IsWindow(window) || !Native.IsIconic(window)) return false;
        Native.ShowWindowAsync(window, 9);
        if (!Waits(() => !Native.IsIconic(window), 900)) return false;
        Apps.Activate(window);
        return true;
    }

    public static bool Minimize(nint window) { if (!Has(window, 0x20000)) return false; Native.ShowWindowAsync(window, 6); return Waits(() => Native.IsIconic(window), 1100); }

    /// Whether it really went, or the program asks first what to do with something unsaved. It isn't believed just because it was asked to.
    public static WindowClosed IsGone(nint window, int milliseconds, Func<bool>? isOther = null)
    {
        for (var until = Environment.TickCount64 + milliseconds; ; Thread.Sleep(60))
        {
            if (!Native.IsWindow(window) || !Native.IsWindowVisible(window)) return WindowClosed.Gone;
            if (!Native.IsWindowEnabled(window) || Native.GetWindow(window, 6) is var dialog && dialog != 0 && dialog != window && Native.IsWindowVisible(dialog)) return WindowClosed.Asks;
            if (isOther?.Invoke() == true) return WindowClosed.Gone;
            if (Environment.TickCount64 > until) return WindowClosed.No;
        }
    }
}
