namespace ChefDriver;

/// Keeps the window of an agent of a team in its part of the screen. Windows has no way for an app to put another app's
/// window into a Snap layout, so this does what Microsoft's own FancyZones does: the window's normal position is set, and
/// the invisible borders are counted in. It looks again every moment: a window that was maximized, minimized or moved by
/// the agent, or that chose its own size when it opened, goes back. Where the user put it, it stays.
internal sealed class Place(Native.RECT area)
{
    private readonly record struct State(bool Zoomed, bool Iconic, Native.RECT Seen);

    /// So long after his last step a change is the agent's own doing.
    private const int Reaction = 1500;
    /// So long after the user touched something, a change can be his.
    private const int Hands = 3000;
    /// A window needs this long to follow.
    private const int Settling = 350;

    private nint window;
    private State belongs;
    private int tries;
    private long asked = long.MinValue / 2;

    /// Another window is the agent's now.
    public void Take(nint next)
    {
        lock (this)
        {
            if (next == window) return;
            (window, tries) = (next, 0);
            Put();
        }
    }

    /// Whether the window is where it belongs. When it isn't, it is on its way. `actedAt`: the agent's last step.
    public bool Keep(long actedAt)
    {
        lock (this)
        {
            if (window == 0 || !Native.IsWindow(window) || !Native.IsWindowVisible(window) || Native.IsHungAppWindow(window)) return true;
            if (Native.GetAsyncKeyState(1) < 0) return true; // somebody is dragging it
            var now = Now();
            if (Same(now, belongs)) { tries = 0; return true; }
            var time = Environment.TickCount64;
            if (Stage.Untouched() < Hands && time - actedAt > Reaction) { (belongs, tries) = (now, 0); return true; }
            if (time - asked < Settling) return false;
            if (IsFullScreen) return false; // `LeavesFullScreen` does that one
            if (tries < 3) { Put(); return false; }
            // It doesn't get that small, or keeps its own size: as it is, but nothing of it off the screen.
            tries = 0;
            if (now is { Zoomed: false, Iconic: false } && Inside(now.Seen) is var fits && !Near(fits, now.Seen)) Apps.Put(window, fits);
            else fits = now.Seen;
            (belongs, asked) = (now with { Seen = fits }, time);
            return true;
        }
    }

    /// The whole screen without a frame: a browser after F11, or a film. Its own keys end that, nothing else does.
    public bool IsFullScreen
    {
        get
        {
            if (window == 0 || Native.IsZoomed(window) || Native.IsIconic(window) || (Native.GetWindowLongPtr(window, -16) & 0xC00000) == 0xC00000) return false;
            var (seen, screen) = (Apps.Seen(window), Native.MonitorRect(Native.MonitorFromWindow(window, 2)));
            return seen.Left <= screen.Left && seen.Top <= screen.Top && seen.Right >= screen.Right && seen.Bottom >= screen.Bottom;
        }
    }

    private State Now() => new(Native.IsZoomed(window), Native.IsIconic(window), Apps.Seen(window));

    private void Put()
    {
        if (window == 0) return;
        tries++;
        asked = Environment.TickCount64;
        var place = area;
        // A window without a sizing border keeps its size, in the middle of the part.
        if ((Native.GetWindowLongPtr(window, -16) & 0x40000) == 0 && !Native.IsIconic(window) && Apps.Seen(window) is { Width: > 0 } own)
        {
            var (left, top) = (area.Left + Math.Max(0, (area.Width - own.Width) / 2), area.Top + Math.Max(0, (area.Height - own.Height) / 2));
            place = Inside(new() { Left = left, Top = top, Right = left + own.Width, Bottom = top + own.Height });
        }
        belongs = new(false, false, place);
        Apps.Put(window, place);
    }

    /// Moved, not made smaller, so that nothing sticks out of the screen.
    private Native.RECT Inside(Native.RECT seen)
    {
        var work = Native.WorkArea(Native.MonitorFromPoint(new() { X = (area.Left + area.Right) / 2, Y = (area.Top + area.Bottom) / 2 }, 2));
        var left = Math.Max(work.Left, Math.Min(seen.Left, work.Right - seen.Width));
        var top = Math.Max(work.Top, Math.Min(seen.Top, work.Bottom - seen.Height));
        return new() { Left = left, Top = top, Right = left + seen.Width, Bottom = top + seen.Height };
    }

    private static bool Same(State a, State b) => a.Zoomed == b.Zoomed && a.Iconic == b.Iconic && (a.Iconic || Near(a.Seen, b.Seen));
    private static bool Near(Native.RECT a, Native.RECT b) => Math.Abs(a.Left - b.Left) < 12 && Math.Abs(a.Top - b.Top) < 12 && Math.Abs(a.Right - b.Right) < 12 && Math.Abs(a.Bottom - b.Bottom) < 12;
}
