namespace ChefDriver;

/// Agents take turns with the real keyboard and pointer, and with the person at the PC. A batch of commands takes a
/// fraction of a second and thinking takes seconds, so nobody waits long. Whoever has the turn has its own app in
/// front; afterwards the window and the pointer go back to where the person had them. Looking needs no turn.
internal sealed class Stage
{
    private static readonly SemaphoreSlim floor = new(1, 1);
    /// How long the person hasn't touched the mouse or keyboard, in milliseconds.
    public static Func<long> Untouched { get; set; } = () => long.MaxValue;

    /// The same for clicks and keys only: moving the mouse moves no window.
    public static Func<long> Unpressed { get; set; } = () => long.MaxValue;

    private static (nint Window, long At) returned;
    /// Whether this window comes to the front only because it was given back to the person.
    public static bool Returned(nint window) => window == returned.Window && Environment.TickCount64 - returned.At < 1500;

    public static Action<string> Log { get; set; } = _ => { };

    private static (IReadOnlyList<Native.RECT> Parts, long Since) shared = ([], 0);
    /// A team shares the screen now, each agent in one of these parts; with none that is over.
    public static void Share(IReadOnlyList<Native.RECT> parts) => shared = (parts, Environment.TickCount64);
    /// A window over the team's parts comes back only for a person who works in it. While they watch, the team stays in sight.
    private static bool HidesTeam(nint window) =>
        shared is { Parts.Count: > 0 } now && Untouched() > Environment.TickCount64 - now.Since
        && Apps.Seen(window) is var seen && now.Parts.Any(p => Math.Min(p.Right, seen.Right) > Math.Max(p.Left, seen.Left) && Math.Min(p.Bottom, seen.Bottom) > Math.Max(p.Top, seen.Top));

    private bool mine;
    private static Stage? holder;
    /// Another agent has the turn, so what opens now is that one's.
    public bool AnotherWorks => holder is not null && holder != this;
    private int turn;
    private nint before;
    private Native.POINT pointer, left;
    private bool pointerUsed;

    /// Waits for the turn and for a pause of the person's hands, then brings `window` to the front.
    public async Task Take(nint window, bool usesPointer, CancellationToken cancel)
    {
        turn++;
        if (!mine)
        {
            await floor.WaitAsync(cancel);
            (mine, holder) = (true, this);
            try
            {
                for (var i = 0; i < 100 && Untouched() < 450; i++) await Task.Delay(50, cancel);
            }
            catch (OperationCanceledException) { GiveBack(); throw; }
            (before, pointerUsed) = (Native.GetForegroundWindow(), false);
            Native.GetCursorPos(out pointer);
            Log($"takes the turn from {Native.Text(before)}");
        }
        pointerUsed |= usesPointer;
        if (window == 0 || Native.GetForegroundWindow() == window) return;
        // One of its own menus or dialogs is in front: that is where the work is.
        if (Native.GetForegroundWindow() is var front && front != 0 && Native.Pid(front) == Native.Pid(window) && Native.GetWindow(front, 4) == window) return;
        for (var i = 0; i < 25 && Native.GetForegroundWindow() != window; i++)
        {
            if (i % 8 == 0) Apps.Activate(window);
            await Task.Delay(20, cancel);
        }
        await Task.Delay(40, cancel); // the keyboard follows
    }

    /// The step is over. The next one of the same batch keeps the turn; so does an open menu, which would close.
    public async void GiveBackSoon(Func<bool> menuIsOpen)
    {
        if (!mine) return;
        Native.GetCursorPos(out left);
        var last = ++turn;
        await Task.Delay(180);
        for (var i = 0; i < 60 && last == turn && menuIsOpen(); i++) await Task.Delay(100);
        if (last == turn) GiveBack();
    }

    public void GiveBack()
    {
        turn++;
        if (!mine) return;
        (mine, holder) = (false, null);
        Log($"gives back to {Native.Text(before)}, in front {Native.Text(Native.GetForegroundWindow())}, hands off for {Untouched()} ms");
        // Only when the person hasn't moved on by themselves.
        if (Untouched() > 200)
        {
            Native.GetCursorPos(out var now);
            if (pointerUsed && now.X == left.X && now.Y == left.Y) InputSender.MoveTo(pointer.X, pointer.Y);
            if (before != 0 && before != Native.GetForegroundWindow() && Native.IsWindow(before) && !Native.IsIconic(before) && Native.Pid(before) != Environment.ProcessId && !HidesTeam(before))
            {
                returned = (Native.GetAncestor(before, Native.GA_ROOT), Environment.TickCount64);
                Apps.Activate(before);
            }
        }
        floor.Release();
    }
}
