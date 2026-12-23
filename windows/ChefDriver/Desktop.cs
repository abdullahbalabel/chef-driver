using System.Text.Json.Nodes;

namespace ChefDriver;

/// Carries out what the engine asks for: reads the screen, moves the mouse, types, opens apps.
internal sealed class Desktop : IDisposable
{
    private readonly ScreenReader reader = new();
    private readonly Native.WinEventProc foregroundChanged;
    private readonly nint hook;
    /// Windows calls these until their hook is taken away. Without this list one could be gone by then, which ends the whole app.
    private static readonly HashSet<Native.WinEventProc> watching = [];
    private nint lastFront;
    private CancellationTokenSource input = new();
    private readonly Stage stage = new();
    private nint own;
    private int ownPid;
    private bool shared; // it was already there when the task began
    private HashSet<nint> others = [];
    private bool working;
    private long actedAt;

    /// Works in its own window and borrows the keyboard and pointer only for moments, so the person can go on.
    public bool Background { get; set; }
    /// The one app this agent may use (agents of a team).
    public string? App { get; init; }
    /// Tests: windows that are none of their business.
    internal Func<nint, bool> Skip { get; init; } = _ => false;
    internal nint Mine => own;
    /// Its part of the screen, in pixels; its windows are put there and stay there.
    public Native.RECT? Area { init => place = value is { } area ? new Place(area) : null; }
    private readonly Place? place;
    /// Asks a teammate, and waits for one.
    public Func<string, string, Task<string?>> Tell { get; set; } = (_, _) => Task.FromResult<string?>("there are no teammates here");
    public Func<string?, CancellationToken, Task<string?>> Hear { get; set; } = (_, _) => Task.FromResult<string?>("there are no teammates here");
    /// The window being worked in changed (0: none).
    public Action<nint> Working { get; set; } = _ => { };

    /// Shows the agent's cursor going to a point; completes when it arrives.
    public Func<int, int, Task> ShowCursor { get; set; } = (_, _) => Task.CompletedTask;
    public Action<int, int> ShowClick { get; set; } = (_, _) => { };
    /// A question, and its Arabic when the engine knows it.
    /// One value the user has to say or write, with what it probably is; null when they don't want to.
    public Func<string, string, Task<string?>> AskValue { get; set; } = (_, _) => Task.FromResult<string?>(null);
    public Func<string, string?, Task<bool>> Confirm { get; set; } = (_, _) => Task.FromResult(false);
    /// Lets clicks pass through this app's own windows for a moment.
    public Action<bool> PassThrough { get; set; } = _ => { };

    /// Create on a thread with a message loop.
    public Desktop()
    {
        foregroundChanged = (_, _, h, _, _, _, _) => Remember(h);
        lock (watching) watching.Add(foregroundChanged);
        hook = Native.SetWinEventHook(3, 3, 0, foregroundChanged, 0, 0, 0);
        Remember(Native.GetForegroundWindow());
    }

    /// Which agent of a team has which window. Two of them can work in the same browser, and never take each other's.
    private static readonly System.Collections.Concurrent.ConcurrentDictionary<nint, Desktop> taken = new();
    private bool IsTeammates(nint window) => App is not null && taken.TryGetValue(window, out var who) && who != this;

    /// An agent of a team is done for good. On the thread that made it.
    public void Dispose()
    {
        Free();
        if (hook == 0 || Native.UnhookWinEvent(hook)) lock (watching) watching.Remove(foregroundChanged);
    }

    private void Remember(nint h)
    {
        if (h == 0 || Native.Pid(h) == Environment.ProcessId) return;
        lastFront = Native.GetAncestor(h, Native.GA_ROOT);
        if (!working || !Background || lastFront == own || Apps.IsShell(lastFront) || Stage.Returned(lastFront) || IsTeammates(lastFront)) return;
        // Its own dialogs and new windows, and what its last step opened; not where the person went.
        var acted = Environment.TickCount64 - actedAt < 1500;
        var isPartOfOwn = own != 0 && Native.GetWindow(lastFront, 4) == own;
        // What the user had open, and goes to now, isn't the agent's.
        if (App is not null ? acted && Apps.Is(lastFront, App) && (isPartOfOwn || !stage.AnotherWorks && !others.Contains(lastFront)) : own != 0 && acted && (Native.Pid(lastFront) == Native.Pid(own) || Stage.Untouched() > 1500)) Own(lastFront);
    }

    private void Own(nint window)
    {
        if (window == 0 || own == window || IsTeammates(window)) return;
        own = window;
        if (App is not null) taken[window] = this;
        ownPid = Native.Pid(window);
        shared = App is not null && others.Contains(window);
        // Also one the user had open: next to the others, everybody can be seen.
        if (Native.GetWindow(window, 4) == 0) place?.Take(window);
        if (App is not null && !shared) Opened(window);
        Working(window);
    }

    // The windows this agent of a team opened, with the title each had while it was empty, and those it did something in.
    private readonly System.Collections.Concurrent.ConcurrentDictionary<nint, string> opened = new();
    private readonly System.Collections.Concurrent.ConcurrentDictionary<nint, bool> used = new();
    /// Every window an agent ever opened: nothing in them was the user's when they came, so later agents can have all of them.
    private static readonly HashSet<nint> made = [];

    private async void Opened(nint window)
    {
        lock (made) made.Add(window);
        if (!opened.TryAdd(window, "")) return;
        await Task.Delay(1500); // "Untitled" becomes "New Tab"
        opened[window] = Native.Text(window);
    }

    /// Its window back in its part of the screen, when a step or the program itself took it elsewhere.
    public void KeepPlace() => place?.Keep(actedAt);

    /// What the agent sees and what he clicks is always the window in its part. It takes a moment after a change.
    private async Task InPlace(CancellationToken cancel)
    {
        var pressed = false;
        for (var i = 0; place is not null && i < 24 && !place.Keep(actedAt); i++)
        {
            // Once: pressed again too soon, the same key would bring full screen back.
            if (!pressed && place.IsFullScreen)
            {
                pressed = true;
                try { await stage.Take(own, false, cancel); await InputSender.Press([], Apps.BrowserOf(own) is null ? "escape" : "f11", 1, cancel); await HasRead(own, cancel); }
                finally { stage.GiveBackSoon(() => false); }
            }
            await Task.Delay(50, cancel);
        }
    }

    private void Used() { if (own != 0) used[own] = true; }

    /// Which of the windows an agent opened are still as empty as they came: not used, not changed by the user since, and not there before.
    internal static IEnumerable<nint> Empty(IReadOnlyDictionary<nint, string> opened, IReadOnlySet<nint> used, IReadOnlySet<nint> before, Func<nint, string> titleNow) =>
        opened.Where(w => !used.Contains(w.Key) && !before.Contains(w.Key) && w.Value.Length > 0 && titleNow(w.Key) == w.Value).Select(w => w.Key);

    /// Closes the windows it opened and never needed. Everything else stays: the result is in there, or it is the user's.
    public int CloseEmpty()
    {
        var windows = Empty(opened, used.Keys.ToHashSet(), others, h => Native.IsWindow(h) && Native.IsWindowVisible(h) ? Native.Text(h) : "").ToList();
        foreach (var window in windows) Native.PostMessage(window, 0x10, 0, 0);
        opened.Clear();
        return windows.Count;
    }

    /// A task starts: what the person has in front now is what it is about.
    public void Begin()
    {
        (own, ownPid) = (0, 0);
        others = Apps.Windows().ToHashSet();
        opened.Clear();
        used.Clear();
        if (App is null) Own(Target());
        working = true;
        if (App is not null) Working(own);
    }

    /// The window of its program that is open already, for the first agent who needs one; 0 when there is none left. Of the
    /// user's own only one is taken, so the others get those that agents left open, or new ones.
    private nint OpenAlready()
    {
        if (taken.FirstOrDefault(t => t.Value == this && Native.IsWindowVisible(t.Key)).Key is not 0 and var mine) return mine; // chosen before, and then interrupted
        lock (made)
        {
            var hasUsers = taken.Any(t => t.Value != this && t.Value.App == App && !made.Contains(t.Key));
            var open = Apps.Windows().Where(h => Apps.Is(h, App!) && Apps.CanWorkIn(h) && !Skip(h) && (!hasUsers || made.Contains(h))).OrderBy(Native.IsIconic).FirstOrDefault(h => taken.TryAdd(h, this));
            if (open != 0) others = [.. others, open]; // it was there before, whenever that was: it is never closed
            return open;
        }
    }

    /// Before the team begins, one after the other: so it is the first agent who gets the open window.
    public void Choose() => OpenAlready();

    /// Goes on in the window it had before a break. False when that is gone, or is another program's by now.
    public bool TakeBack(nint window)
    {
        if (App is null || window == 0 || !Native.IsWindow(window) || !Native.IsWindowVisible(window) || Native.IsCloaked(window) || Native.IsHungAppWindow(window) || !Apps.Is(window, App)) return false; // on another desktop it would take the user there
        if (Native.IsIconic(window)) Native.ShowWindow(window, 9);
        others.Remove(window); // his own, though it was there before this began
        Own(window);
        Used(); // what he did before is in there, so it is never closed as an empty one
        return true;
    }

    /// A second window next to the one it already has: Ctrl+N in a browser. More pages are tabs.
    internal static bool AsksForSecondWindow(string[] modifiers, string key) =>
        key.Equals("n", StringComparison.OrdinalIgnoreCase) && modifiers.Any(m => m == "control");

    private void Free() { foreach (var (window, who) in taken) if (who == this) taken.TryRemove(window, out _); }

    /// Its work is over. A window with a result in it stays its own until the whole team is done (`Dispose`).
    public void End() { if (App is null) Free(); working = false; stage.GiveBack(); own = 0; Working(0); }

    /// The window the user is working in: the front one, or the one before it while this app's own bubble has the focus.
    public nint Target()
    {
        if (working && Background)
        {
            if (own != 0 && Native.IsWindow(own) && Native.IsWindowVisible(own) && !Native.IsIconic(own)) return own;
            // Closed, or a start screen that made room for the real window: the program's next one, front to back.
            if (own != 0 && ownPid != 0 && Apps.Windows().FirstOrDefault(h => Native.Pid(h) == ownPid && !Native.IsIconic(h) && (shared || App is null || !others.Contains(h)) && !IsTeammates(h)) is var next && next != 0) { Own(next); return next; }
            if (App is not null) { own = 0; return 0; }
        }
        var front = Native.GetForegroundWindow();
        if (front != 0 && Native.Pid(front) != Environment.ProcessId) { Remember(front); return lastFront; }
        if (lastFront != 0 && Native.IsWindow(lastFront) && Native.IsWindowVisible(lastFront) && !Native.IsIconic(lastFront)) return lastFront;
        return Apps.Windows().FirstOrDefault(h => !Native.IsIconic(h));
    }

    /// Gives the keyboard back to the window being worked on.
    private async Task<nint> Front(bool pointer, CancellationToken cancel)
    {
        actedAt = Environment.TickCount64;
        if (!working || !Background) return FocusTarget();
        var target = Target();
        if (target == 0) throw new InvalidOperationException(App is null ? "no window to work in" : $"{App} isn't open yet; use open \"{App}\" first");
        await stage.Take(target, pointer, cancel);
        return Target();
    }

    public nint FocusTarget()
    {
        var target = Target();
        if (target != 0 && Native.GetForegroundWindow() is var front && (front == 0 || Native.Pid(front) == Environment.ProcessId)) Apps.Activate(target);
        return target;
    }

    public static bool Locked()
    {
        var front = Native.GetForegroundWindow();
        return front != 0 && Apps.Of(front).Bundle is "win.lockapp" or "win.logonui";
    }

    public void CancelInput()
    {
        var old = Interlocked.Exchange(ref input, new CancellationTokenSource());
        old.Cancel();
    }

    private static Native.RECT DisplayOf(Native.RECT frame) =>
        Native.MonitorRect(Native.MonitorFromPoint(new() { X = (frame.Left + frame.Right) / 2, Y = (frame.Top + frame.Bottom) / 2 }, 2));

    private static readonly HashSet<string> steps = ["click", "move", "drag", "scroll", "type", "press", "focusedField", "focusElement", "keyTarget", "open"];

    public async Task<JsonObject> Handle(string method, JsonObject p)
    {
        if (!steps.Contains(method)) return await Carry(method, p);
        // Asking for another window isn't work in this one.
        if (method is "click" or "drag" or "type" || method == "press" && !p["keys"]!.AsArray().All(k => (string?)k!["key"] == "n" && Strings(k["modifiers"]).Contains("control"))) Used();
        try
        {
            var cancel = input.Token;
            try { return await Carry(method, p); }
            // All windows of a browser share one queue: keys that still wait in it would go to the teammate's window that comes next.
            finally { if (App is not null && own != 0 && method is "type" or "press" or "click" or "drag") await HasRead(own, cancel); }
        }
        finally { actedAt = Environment.TickCount64; stage.GiveBackSoon(() => own != 0 && ScreenReader.HasMenu(own)); }
    }

    /// Until the window has read everything that was typed and clicked, two seconds at most.
    internal static async Task HasRead(nint window, CancellationToken cancel = default)
    {
        Native.AskToPaint(window);
        // Stopped in the middle of a text there are only a few keys left.
        for (var began = Environment.TickCount64; Environment.TickCount64 - began < (cancel.IsCancellationRequested ? 400 : 2000) && !Native.HasPainted(window) && Native.IsWindow(window) && !Native.IsHungAppWindow(window);) await Task.Delay(5);
    }

    private async Task<JsonObject> Carry(string method, JsonObject p)
    {
        var cancel = input.Token;
        // Behind the lock screen, keys would land in the PIN field.
        if (method is not ("confirm" or "resolve" or "codex") && Locked()) throw new InvalidOperationException("this PC is locked; the user has to unlock it first");
        int Int(string name) => (int)Math.Round((double)p[name]!);
        int? Element() => p["element"] is { } e ? (int)e : null;
        switch (method)
        {
            case "observe": return await Observe((bool?)p["screenshot"] ?? false, (int?)p["longEdge"] ?? 1280, cancel);
            case "resolve":
            {
                var answer = await reader.Resolve((int)p["element"]!, DisplayOf);
                // Another app's window over ours is no obstacle: ours comes to the front before the pointer is used.
                if (working && Background && (bool?)answer["coveredByOther"] == true) answer.Remove("coveredBy");
                return answer;
            }
            case "tell": return await Tell((string)p["to"]!, (string)p["text"]!) is { } problem ? new() { ["problem"] = problem } : new();
            case "hear": stage.GiveBack(); return await Hear((string?)p["from"], cancel) is { } note ? new() { ["note"] = note } : new();
            case "click": return await Click(Int("x"), Int("y"), Element(), (string?)p["button"] ?? "left", (int?)p["count"] ?? 1, Strings(p["modifiers"]), (bool?)p["pointer"] ?? false, cancel);
            case "move":
                await ShowCursor(Int("x"), Int("y"));
                if (working && Background) await Front(true, cancel);
                InputSender.MoveTo(Int("x"), Int("y"));
                return new();
            case "drag":
            {
                var from = Point(p["from"]); var to = Point(p["to"]);
                await ShowCursor(from.x, from.y);
                await Front(true, cancel);
                PassThrough(true);
                try { await InputSender.Drag(from.x, from.y, to.x, to.y, cancel); } finally { PassThrough(false); }
                await ShowCursor(to.x, to.y);
                return new();
            }
            case "scroll":
            {
                int x, y;
                if (p["x"] is not null) (x, y) = (Int("x"), Int("y"));
                else if (Native.GetWindowRect(Target(), out var r)) (x, y) = ((r.Left + r.Right) / 2, (r.Top + r.Bottom) / 2);
                else throw new InvalidOperationException("no window to scroll");
                await ShowCursor(x, y);
                if (working && Background) await Front(true, cancel);
                PassThrough(true);
                try
                {
                    InputSender.MoveTo(x, y);
                    await InputSender.Scroll((int?)p["dx"] ?? 0, (int?)p["dy"] ?? 0, cancel);
                }
                finally { PassThrough(false); }
                return new();
            }
            case "type": await Front(false, cancel); await InputSender.Type((string)p["text"]!, cancel); return new();
            case "press":
                if (App is not null && Apps.BrowserOf(own) is not null && p["keys"]!.AsArray().Any(k => AsksForSecondWindow(Strings(k!["modifiers"]), (string)k["key"]!)))
                    throw new InvalidOperationException("you already have a window of your own; press ctrl+t for a new tab in it");
                await Front(false, cancel);
                var before = own;
                foreach (var key in p["keys"]!.AsArray()) await InputSender.Press(Strings(key!["modifiers"]), (string)key["key"]!, (int?)key["repeat"] ?? 1, cancel);
                // A new document gets a window of its own after a moment. What is typed next belongs in there, not in the user's.
                if (App is not null && p["keys"]!.AsArray().Any(k => AsksForSecondWindow(Strings(k!["modifiers"]), (string)k["key"]!)))
                    for (var i = 0; i < 50 && own == before; i++) await Task.Delay(40, cancel);
                return new();
            case "focusedField": await Front(false, cancel); return await FocusedField(Element(), cancel);
            case "focusElement":
                await Front(false, cancel);
                await reader.Focus((int)p["element"]!);
                await Task.Delay(30, cancel);
                return await FocusedField(Element(), cancel);
            case "keyTarget":
            {
                var target = await Front(false, cancel);
                var answer = await reader.KeyTarget(target);
                var app = Apps.Of(target);
                (answer["app"], answer["bundle"]) = (app.Name, app.Bundle);
                if (app.Bundle == "win.explorer") answer["selected"] = await reader.SelectedNames();
                return answer;
            }
            case "frontApp":
            {
                var app = Apps.Of(Target());
                return new() { ["app"] = app.Name, ["bundle"] = app.Bundle, ["pid"] = app.Pid, ["fresh"] = opened.ContainsKey(own) && !used.ContainsKey(own) };
            }
            case "open": return await Open((string)p["kind"]!, (string)p["target"]!, cancel);
            case "confirm": return new() { ["approved"] = await Confirm((string)p["text"]!, (string?)p["arabic"]) };
            // The engine works with ChatGPT's models: where is the Codex of this PC?
            case "codex":
                try { return new() { ["path"] = (await CodexLink.Find()).path }; }
                catch (LiveProblem missing) { return new() { ["old"] = missing.Kind == LiveTrouble.OldCodex }; }
            case "askValue": return new() { ["text"] = await AskValue((string)p["question"]!, (string?)p["suggestion"] ?? "") ?? "" };
            default: return await DirectFiles.Handle(method, p) ?? throw new InvalidOperationException($"unknown request {method}");
        }
    }

    /// While the focus moves (Tab in Excel), the window itself has it for a moment and the answer is unknown:
    /// wait a little for the real control. One that still tells nothing about itself is an ordinary field, unless
    /// something in its window speaks for a password: asking about every such field taught him to say yes unread.
    private async Task<JsonObject> FocusedField(int? element, CancellationToken cancel)
    {
        for (var look = 0; ; look++)
        {
            var answer = await reader.FocusedField(element);
            if (answer.ContainsKey("secure")) return answer;
            if (look == 8)
            {
                // The window in front too: a sign-in box that just came up gets the keys before it counts as the task's window.
                var front = Native.GetForegroundWindow();
                if (!await reader.AsksForPassword(Target()) && (Native.Pid(front) == Environment.ProcessId || !await reader.AsksForPassword(front))) answer["secure"] = false;
                return answer;
            }
            await Task.Delay(50, cancel);
        }
    }

    private static string[] Strings(JsonNode? node) => node is JsonArray a ? a.Select(v => (string)v!).ToArray() : [];
    private static (int x, int y) Point(JsonNode? node) => ((int)Math.Round((double)node![0]!), (int)Math.Round((double)node[1]!));

    private async Task<JsonObject> Observe(bool screenshot, int longEdge, CancellationToken cancel)
    {
        await InPlace(cancel);
        var window = Target();
        var display = Native.MonitorRect(window == 0 ? Native.MonitorFromPoint(default, 1) : Native.MonitorFromWindow(window, 2));
        // Behind the person's windows: only its own window, as if nothing lay over it.
        List<nint>? only = null;
        if (screenshot && working && Background && window != 0)
        {
            List<nint> pieces = [];
            var cover = ScreenCapture.CoverOf(window, pieces);
            if (cover == ScreenCapture.Cover.All && Native.Class(window).StartsWith("Chrome_WidgetWin"))
            {
                // Browsers stop drawing a page nobody can see: show it for a moment.
                try { await stage.Take(window, false, cancel); await Task.Delay(150, cancel); }
                finally { stage.GiveBackSoon(() => false); }
            }
            else if (cover != ScreenCapture.Cover.None) only = pieces;
        }
        var picture = screenshot ? Task.Run(() => ScreenCapture.Jpeg(display, longEdge, only)) : Task.FromResult<byte[]?>(null);
        Native.GetCursorPos(out var cursor);
        var running = Task.Run(Apps.Running);
        var o = new JsonObject
        {
            ["display"] = new JsonArray(display.Left, display.Top, display.Width, display.Height), ["cursor"] = new JsonArray(cursor.X, cursor.Y),
        };
        if (window == 0 && App is not null) (o["app"], o["title"], o["elements"], o["accessible"]) = (App, "(not open yet)", new JsonArray(), true);
        if (window != 0)
        {
            var app = Apps.Of(window);
            var (elements, truncated, accessible) = await reader.Read(window, display);
            o["app"] = app.Name;
            o["bundle"] = app.Bundle;
            o["pid"] = app.Pid;
            o["title"] = Native.Class(window) is "Progman" or "WorkerW" ? "Desktop" : Native.Text(window);
            o["elements"] = elements;
            o["truncated"] = truncated;
            o["accessible"] = accessible;
        }
        var jpeg = await picture;
        if (jpeg is not null) o["jpeg"] = Convert.ToBase64String(jpeg);
        o["canCapture"] = !screenshot || jpeg is not null;
        o["running"] = new JsonArray((await running).Select(n => (JsonNode)n!).ToArray());
        return o;
    }

    private async Task<JsonObject> Click(int x, int y, int? element, string button, int count, string[] modifiers, bool pointer, CancellationToken cancel)
    {
        await ShowCursor(x, y);
        cancel.ThrowIfCancellationRequested();
        ShowClick(x, y);
        if (element is { } id && !pointer && button == "left" && count == 1 && modifiers.Length == 0 && await reader.Invoke(id)) return new() { ["how"] = "direct" };
        cancel.ThrowIfCancellationRequested();
        if (working && Background)
        {
            await Front(true, cancel);
            var there = Native.GetAncestor(Native.WindowFromPoint(new() { X = x, Y = y }), Native.GA_ROOT);
            if (there != 0 && Native.Pid(there) != Environment.ProcessId && Native.Pid(there) != Native.Pid(own) && !Apps.SameApp(there, own)) throw new InvalidOperationException($"{Apps.Of(there).Name} is on top of that point");
        }
        PassThrough(true);
        try { await InputSender.Click(x, y, button, count, modifiers.Select(InputSender.Modifier).ToList(), cancel); }
        finally { PassThrough(false); }
        await Task.Delay(30, cancel);
        return new() { ["how"] = "pointer" };
    }

    private async Task<JsonObject> Open(string kind, string target, CancellationToken cancel)
    {
        if (App is not null && kind == "app" && Apps.Match(target, [App]) < 0 && Apps.Match(App, [target]) < 0) throw new InvalidOperationException($"you work in {App} only; a teammate does the rest");
        if (App is not null && kind == "path" && System.IO.Path.GetExtension(target.Trim()).ToLowerInvariant() is ".exe" or ".lnk" or ".com" or ".bat" or ".cmd" or ".msi" or ".appref-ms") throw new InvalidOperationException($"you work in {App} only; that starts another program");
        actedAt = Environment.TickCount64;
        if (App is not null && kind == "app")
        {
            var has = own != 0 && Native.IsWindow(own) && Native.IsWindowVisible(own);
            if ((has ? own : OpenAlready()) is not 0 and var open)
            {
                await stage.Take(open, false, cancel);
                Own(open);
                var program = Apps.Of(open);
                return new() { ["message"] = has ? $"switched to your window of {program.Name}" : $"{program.Name} was open already: this window is yours now, what is in it is the user's", ["front"] = Native.GetForegroundWindow() == open, ["pid"] = program.Pid, ["app"] = program.Name };
            }
        }
        if (working && Background) await stage.Take(0, false, cancel);
        var result = App is not null && kind == "app" ? await Apps.OpenNew(target, cancel) : kind switch
        {
            "url" => await Apps.OpenLink(target, working && Background ? own : Target(), App, cancel),
            "path" => await Apps.OpenPath(target, cancel),
            _ => await Apps.OpenApp(target, cancel),
        };
        var o = new JsonObject { ["message"] = result.Message, ["front"] = result.Front };
        if (result.App is { } app)
        {
            o["pid"] = app.Pid;
            o["app"] = app.Name;
            // An agent of a team stays in its own app, whatever a link or a file opened.
            if (working && Background && result.Window != 0 && (App is null || Apps.Is(result.Window, App))) { Own(result.Window); if (kind != "app") Used(); }
        }
        return o;
    }
}
