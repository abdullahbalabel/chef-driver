using System.Text.Json.Nodes;

namespace ChefDriver;

/// Carries out what the engine asks for: reads the screen, moves the mouse, types, opens apps.
internal sealed class Desktop
{
    private readonly ScreenReader reader = new();
    private readonly Native.WinEventProc foregroundChanged; // kept alive for the hook
    private nint lastFront;
    private CancellationTokenSource input = new();

    /// Shows the agent's cursor going to a point; completes when it arrives.
    public Func<int, int, Task> ShowCursor { get; set; } = (_, _) => Task.CompletedTask;
    public Action<int, int> ShowClick { get; set; } = (_, _) => { };
    public Func<string, Task<bool>> Confirm { get; set; } = _ => Task.FromResult(false);
    /// Lets clicks pass through this app's own windows for a moment.
    public Action<bool> PassThrough { get; set; } = _ => { };

    /// Create on a thread with a message loop.
    public Desktop()
    {
        foregroundChanged = (_, _, h, _, _, _, _) => Remember(h);
        Native.SetWinEventHook(3, 3, 0, foregroundChanged, 0, 0, 0);
        Remember(Native.GetForegroundWindow());
    }

    private void Remember(nint h) { if (h != 0 && Native.Pid(h) != Environment.ProcessId) lastFront = Native.GetAncestor(h, Native.GA_ROOT); }

    /// The window the user is working in: the front one, or the one before it while this app's own bubble has the focus.
    public nint Target()
    {
        var front = Native.GetForegroundWindow();
        if (front != 0 && Native.Pid(front) != Environment.ProcessId) { Remember(front); return lastFront; }
        if (lastFront != 0 && Native.IsWindow(lastFront) && Native.IsWindowVisible(lastFront) && !Native.IsIconic(lastFront)) return lastFront;
        return Apps.Windows().FirstOrDefault(h => !Native.IsIconic(h));
    }

    /// Gives the keyboard back to the window being worked on.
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

    public async Task<JsonObject> Handle(string method, JsonObject p)
    {
        var cancel = input.Token;
        // Behind the lock screen, keys would land in the PIN field.
        if (method is not ("confirm" or "resolve") && Locked()) throw new InvalidOperationException("this PC is locked; the user has to unlock it first");
        int Int(string name) => (int)Math.Round((double)p[name]!);
        int? Element() => p["element"] is { } e ? (int)e : null;
        switch (method)
        {
            case "observe": return await Observe((bool?)p["screenshot"] ?? false, (int?)p["longEdge"] ?? 1280);
            case "resolve": return await reader.Resolve((int)p["element"]!, DisplayOf);
            case "click": return await Click(Int("x"), Int("y"), Element(), (string?)p["button"] ?? "left", (int?)p["count"] ?? 1, Strings(p["modifiers"]), (bool?)p["pointer"] ?? false, cancel);
            case "move":
                await ShowCursor(Int("x"), Int("y"));
                InputSender.MoveTo(Int("x"), Int("y"));
                return new();
            case "drag":
            {
                var from = Point(p["from"]); var to = Point(p["to"]);
                await ShowCursor(from.x, from.y);
                FocusTarget();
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
                PassThrough(true);
                try
                {
                    InputSender.MoveTo(x, y);
                    await InputSender.Scroll((int?)p["dx"] ?? 0, (int?)p["dy"] ?? 0, cancel);
                }
                finally { PassThrough(false); }
                return new();
            }
            case "type": FocusTarget(); await InputSender.Type((string)p["text"]!, cancel); return new();
            case "press":
                FocusTarget();
                foreach (var key in p["keys"]!.AsArray()) await InputSender.Press(Strings(key!["modifiers"]), (string)key["key"]!, (int?)key["repeat"] ?? 1, cancel);
                return new();
            case "focusedField": FocusTarget(); return await FocusedField(Element(), cancel);
            case "focusElement":
                FocusTarget();
                await reader.Focus((int)p["element"]!);
                await Task.Delay(30, cancel);
                return await FocusedField(Element(), cancel);
            case "keyTarget":
            {
                var target = FocusTarget();
                var answer = await reader.KeyTarget(target);
                var app = Apps.Of(target);
                (answer["app"], answer["bundle"]) = (app.Name, app.Bundle);
                if (app.Bundle == "win.explorer") answer["selected"] = await reader.SelectedNames();
                return answer;
            }
            case "frontApp":
            {
                var app = Apps.Of(Target());
                return new() { ["app"] = app.Name, ["bundle"] = app.Bundle, ["pid"] = app.Pid };
            }
            case "open": return await Open((string)p["kind"]!, (string)p["target"]!, cancel);
            case "confirm": return new() { ["approved"] = await Confirm((string)p["text"]!) };
            default: throw new InvalidOperationException($"unknown request {method}");
        }
    }

    /// While the focus moves (Tab in Excel), the window itself has it for a moment and the answer is unknown:
    /// wait a little for the real control before the user is asked about a possible password field.
    private async Task<JsonObject> FocusedField(int? element, CancellationToken cancel)
    {
        for (var look = 0; ; look++)
        {
            var answer = await reader.FocusedField(element);
            if (answer.ContainsKey("secure") || look == 8) return answer;
            await Task.Delay(50, cancel);
        }
    }

    private static string[] Strings(JsonNode? node) => node is JsonArray a ? a.Select(v => (string)v!).ToArray() : [];
    private static (int x, int y) Point(JsonNode? node) => ((int)Math.Round((double)node![0]!), (int)Math.Round((double)node[1]!));

    private async Task<JsonObject> Observe(bool screenshot, int longEdge)
    {
        var window = Target();
        var display = Native.MonitorRect(window == 0 ? Native.MonitorFromPoint(default, 1) : Native.MonitorFromWindow(window, 2));
        var picture = screenshot ? Task.Run(() => ScreenCapture.Jpeg(display, longEdge)) : Task.FromResult<byte[]?>(null);
        Native.GetCursorPos(out var cursor);
        var running = Task.Run(Apps.Running);
        var o = new JsonObject
        {
            ["display"] = new JsonArray(display.Left, display.Top, display.Width, display.Height), ["cursor"] = new JsonArray(cursor.X, cursor.Y),
        };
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
        PassThrough(true);
        try { await InputSender.Click(x, y, button, count, modifiers.Select(InputSender.Modifier).ToList(), cancel); }
        finally { PassThrough(false); }
        await Task.Delay(30, cancel);
        return new() { ["how"] = "pointer" };
    }

    private static async Task<JsonObject> Open(string kind, string target, CancellationToken cancel)
    {
        var opened = kind switch
        {
            "url" => await Apps.OpenUrl(target, cancel),
            "path" => await Apps.OpenPath(target, cancel),
            _ => await Apps.OpenApp(target, cancel),
        };
        var o = new JsonObject { ["message"] = opened.Message, ["front"] = opened.Front };
        if (opened.App is { } app) { o["pid"] = app.Pid; o["app"] = app.Name; }
        return o;
    }
}
