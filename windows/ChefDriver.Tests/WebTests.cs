using System.Diagnostics;
using System.IO;
using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using System.Windows.Threading;
using Xunit;
using Xunit.Abstractions;

namespace ChefDriver.Tests;

/// A thread with a message loop, as the app has: Windows reports the front window there.
internal sealed class Loop : IDisposable
{
    private readonly Dispatcher dispatcher;
    public Loop()
    {
        var ready = new TaskCompletionSource<Dispatcher>();
        var thread = new Thread(() => { ready.SetResult(Dispatcher.CurrentDispatcher); Dispatcher.Run(); }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        dispatcher = ready.Task.Result;
    }
    public Task Run(Func<Task> work) => dispatcher.InvokeAsync(work).Task.Unwrap();
    public void Dispose() => dispatcher.InvokeShutdown();
}

/// Real Chrome and Edge windows with a folder of their own, never the user's: only with CHEF_BROWSERS=1.
internal sealed class Browsers : IDisposable
{
    private readonly string folder = Path.Combine(Path.GetTempPath(), "chef-browsers-" + Guid.NewGuid().ToString("N"));
    private readonly HttpListener pages = new();
    private readonly List<Process> mine = [];
    private readonly Action<ProcessStartInfo> real = Apps.Start;
    public readonly string Url;
    public readonly List<string> Started = [];
    /// The pages that were asked for.
    public readonly List<string> Asked = [];

    public Browsers(int port)
    {
        Url = $"http://127.0.0.1:{port}/";
        pages.Prefixes.Add(Url);
        pages.Start();
        _ = Task.Run(async () =>
        {
            while (pages.IsListening)
            {
                HttpListenerContext c;
                try { c = await pages.GetContextAsync(); } catch (Exception e) when (e is HttpListenerException or ObjectDisposedException) { return; }
                lock (Asked) Asked.Add(c.Request.Url!.PathAndQuery);
                var body = Encoding.UTF8.GetBytes($"<title>Page {c.Request.Url!.AbsolutePath.Trim('/')}</title><h1>test</h1>");
                c.Response.ContentType = "text/html";
                c.Response.OutputStream.Write(body);
                c.Response.Close();
            }
        });
        Apps.Start = info =>
        {
            var arguments = info.ArgumentList.Count > 0 ? string.Join(' ', info.ArgumentList) : info.Arguments;
            Started.Add($"{(info.FileName.StartsWith("http") ? "(default browser)" : Path.GetFileName(info.FileName))} {arguments}".Trim());
            // A link given to Windows goes to the default browser: here that is Edge.
            var (exe, rest) = info.FileName.StartsWith("http") ? ("msedge.exe", info.FileName) : (info.FileName, arguments);
            var own = Path.Combine(folder, Path.GetFileNameWithoutExtension(exe));
            mine.Add(Process.Start(new ProcessStartInfo(Exe(exe), $"--user-data-dir=\"{own}\" --no-first-run --no-default-browser-check --disable-sync --window-size=700,500 {rest}") { UseShellExecute = false })!);
        };
    }

    private static string Exe(string name) => File.Exists(name) ? name : (string?)Microsoft.Win32.Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\" + name, "", null) ?? name;

    /// Only windows of the browsers started here.
    public List<nint> New => Apps.Windows().Where(h => mine.Any(p => p.Id == Native.Pid(h))).ToList();
    public string Told => string.Join(" | ", New.Select(h => $"{Apps.Of(h).Name}: {Native.Text(h)}")) + "   started: " + string.Join(" ; ", Started);

    public void Dispose()
    {
        Apps.Start = real;
        pages.Close();
        foreach (var process in mine) try { process.Kill(entireProcessTree: true); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
        for (var i = 0; i < 20 && Directory.Exists(folder); i++) try { Directory.Delete(folder, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Thread.Sleep(200); }
    }
}

public class WebTests(ITestOutputHelper output)
{
    private static bool Real => Environment.GetEnvironmentVariable("CHEF_BROWSERS") == "1";

    /// Works on a thread with a message loop, with browsers that aren't the user's.
    private async Task With(int port, Func<Browsers, Task> work)
    {
        if (!Real) return;
        var users = Apps.Windows().Where(h => Apps.Of(h).Bundle is "win.chrome" or "win.msedge").ToHashSet();
        using var loop = new Loop();
        using (var browsers = new Browsers(port)) await loop.Run(async () => { try { await work(browsers); } finally { output.WriteLine(browsers.Told); } });
        Assert.True(users.SetEquals(Apps.Windows().Where(users.Contains)), "the user's own windows are all still there");
    }

    private static Task<JsonObject> Open(Desktop desktop, string kind, string target) => desktop.Handle("open", new() { ["kind"] = kind, ["target"] = target });

    [Fact]
    public Task Real_ATeamAgentKeepsToOneWindow() => With(18471, async browsers =>
    {
        var desktop = new Desktop { App = "Google Chrome", Background = true };
        desktop.Begin();
        await Open(desktop, "app", "Google Chrome");
        await Task.Delay(1800);
        Assert.True((bool)(await desktop.Handle("frontApp", []))["fresh"]!);
        await Open(desktop, "url", browsers.Url + "one");
        await Open(desktop, "url", browsers.Url + "two");
        Assert.Single(browsers.New);
        Assert.StartsWith("Page two", Native.Text(browsers.New[0]));
        var front = await desktop.Handle("frontApp", []);
        Assert.Equal(("Google Chrome", false), ((string)front["app"]!, (bool)front["fresh"]!));
        Assert.Equal(0, desktop.CloseEmpty()); // the result is in there
        desktop.End();
        Assert.Single(browsers.New);
    });

    [Fact]
    public Task Real_AWindowNobodyNeededGoesAgain() => With(18472, async browsers =>
    {
        var desktop = new Desktop { App = "Google Chrome", Background = true };
        desktop.Begin();
        await Open(desktop, "app", "Google Chrome");
        await Task.Delay(1800);
        Assert.Single(browsers.New);
        Assert.Equal(1, desktop.CloseEmpty());
        desktop.End();
        for (var i = 0; i < 30 && browsers.New.Count > 0; i++) await Task.Delay(100);
        Assert.Empty(browsers.New);
    });

    [Fact]
    public Task Real_OneAgentUsesTheBrowserThatIsOpen() => With(18473, async browsers =>
    {
        await Apps.OpenNew("Google Chrome", default);
        Apps.Start(new("chrome.exe", browsers.Url + "users") { UseShellExecute = true });
        await Task.Delay(1200);
        var window = Assert.Single(browsers.New);
        Apps.Activate(window);
        browsers.Started.Clear();
        var desktop = new Desktop { Background = true };
        desktop.Begin();
        await Open(desktop, "url", browsers.Url + "found");
        Assert.Equal(window, Assert.Single(browsers.New));
        Assert.StartsWith("Page found", Native.Text(window));
        Assert.Equal("chrome.exe " + browsers.Url + "found", Assert.Single(browsers.Started)); // not the default browser, which is Edge here
        desktop.End();
    });

    /// Of a team in one browser the first uses the window that is open, each of the others gets a new one; nobody takes another's.
    [Fact]
    public Task Real_ATeamUsesTheOpenWindowFirst() => With(18474, async browsers =>
    {
        await Apps.OpenNew("Google Chrome", default);
        Apps.Start(new("chrome.exe", browsers.Url + "users") { UseShellExecute = true });
        await Task.Delay(1200);
        var users = Assert.Single(browsers.New);
        // The user's own windows of Chrome aren't for this test.
        var team = Enumerable.Range(0, 3).Select(_ => new Desktop { App = "Google Chrome", Background = true, Skip = h => !browsers.New.Contains(h) }).ToList();
        foreach (var d in team) d.Begin();
        await Task.WhenAll(team.Select(d => Open(d, "app", "Google Chrome")));
        Assert.Equal(3, browsers.New.Count);
        Assert.Equal(users, team[0].Mine);
        Assert.Equal(3, team.Select(d => d.Mine).Distinct().Count());
        Assert.False((bool)(await team[0].Handle("frontApp", []))["fresh"]!); // so his first page is a new tab
        await Open(team[0], "app", "Google Chrome"); // again: still his own
        Assert.Equal(users, team[0].Mine);
        Assert.Equal(3, browsers.New.Count);
        await Task.Delay(1800);
        Assert.Equal([0, 1, 1], team.Select(d => d.CloseEmpty()));
        foreach (var d in team) { d.End(); d.Dispose(); }
        for (var i = 0; i < 30 && browsers.New.Count > 1; i++) await Task.Delay(100);
        Assert.Equal(users, Assert.Single(browsers.New)); // his stays
        // The next team finds it open again, although an agent had it before.
        var next = new Desktop { App = "Google Chrome", Background = true, Skip = h => !browsers.New.Contains(h) };
        next.Begin();
        await Open(next, "app", "Google Chrome");
        Assert.Equal(users, next.Mine);
        next.End();
        next.Dispose();
    });

    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern nint SetThreadDpiAwarenessContext(nint context);

    /// A page or a menu can still bring full screen: the agent never looks at that, his window goes back to its part first.
    [Fact]
    public Task Real_FullScreenEndsBeforeHeLooks() => With(18477, async browsers =>
    {
        SetThreadDpiAwarenessContext(-4); // real pixels, as in the app
        var work = Native.WorkArea(Native.MonitorFromPoint(default, 1));
        var part = new Native.RECT { Left = work.Left + work.Width / 2, Top = work.Top, Right = work.Right, Bottom = work.Bottom };
        var desktop = new Desktop { App = "Microsoft Edge", Background = true, Area = part, Skip = h => !browsers.New.Contains(h) };
        desktop.Begin();
        await Open(desktop, "app", "Microsoft Edge");
        await Task.Delay(1200);
        await desktop.Handle("press", new() { ["keys"] = new JsonArray(new JsonObject { ["key"] = "f11", ["modifiers"] = new JsonArray() }) });
        for (var i = 0; i < 30 && !Apps.IsFullScreen(desktop.Mine); i++) await Task.Delay(50);
        Assert.True(Apps.IsFullScreen(desktop.Mine));
        await desktop.Handle("observe", []);
        await desktop.Handle("observe", []);
        var seen = Apps.Seen(desktop.Mine);
        output.WriteLine($"{seen.Left},{seen.Top} – {seen.Right},{seen.Bottom}");
        Assert.True(Math.Abs(seen.Left - part.Left) < 5 && Math.Abs(seen.Right - part.Right) < 5 && Math.Abs(seen.Bottom - part.Bottom) < 5);
        desktop.End();
        desktop.Dispose();
    });

    /// All windows of a browser share one queue: what an agent typed must be in his window before a teammate's comes to the front.
    [Fact]
    public Task Real_NobodysTypingEndsUpAtATeammate() => With(18476, async browsers =>
    {
        JsonObject Key(string key, params string[] modifiers) => new() { ["keys"] = new JsonArray(new JsonObject { ["key"] = key, ["modifiers"] = new JsonArray([.. modifiers.Select(m => (JsonNode)m)]) }) };
        var team = Enumerable.Range(0, 3).Select(_ => new Desktop { App = "Microsoft Edge", Background = true, Skip = h => !browsers.New.Contains(h) }).ToList();
        foreach (var d in team) d.Begin();
        foreach (var d in team) await Open(d, "app", "Microsoft Edge");
        await Task.Delay(1500);
        var clock = Stopwatch.StartNew();
        async Task Work(Desktop d, string name)
        {
            for (var round = 0; round < 4; round++)
            {
                await d.Handle("press", Key("l", "control"));
                await d.Handle("type", new() { ["text"] = browsers.Url + name + round + "?" + string.Join("&", Enumerable.Range(0, 14).Select(i => name + "=" + i)) });
                await d.Handle("press", Key("return"));
                await Task.Delay(250);
            }
        }
        await Task.WhenAll(team.Select((d, i) => Work(d, new[] { "basil", "pepper", "mango" }[i])));
        output.WriteLine($"took {clock.ElapsedMilliseconds} ms");
        clock.Restart();
        await Desktop.HasRead(team[0].Mine);
        output.WriteLine($"an idle window answers in {clock.ElapsedMilliseconds} ms");
        await Task.Delay(800);
        output.WriteLine(string.Join(" ; ", browsers.Asked));
        foreach (var name in new[] { "basil", "pepper", "mango" })
            for (var round = 0; round < 4; round++)
                Assert.Contains($"/{name}{round}?" + string.Join("&", Enumerable.Range(0, 14).Select(i => name + "=" + i)), browsers.Asked);
        foreach (var d in team) { d.End(); d.Dispose(); }
    });

    /// In a workbook the user has open: a new one is made for the agent's work, and what is typed next goes in there.
    [Fact]
    public async Task Real_ANewWorkbookNextToTheUsers()
    {
        if (!Real || Type.GetTypeFromProgID("Excel.Application") is null) return;
        using var loop = new Loop();
        var before = Apps.Windows().ToHashSet();
        var file = Path.Combine(Path.GetTempPath(), $"users-{Guid.NewGuid():N}.csv");
        File.WriteAllText(file, "his,1");
        Process.Start(new ProcessStartInfo("excel.exe", $"/x \"{file}\"") { UseShellExecute = true })?.Dispose();
        nint users = 0;
        for (var i = 0; i < 150 && users == 0; i++) { await Task.Delay(100); users = Apps.Windows().FirstOrDefault(h => !before.Contains(h) && Native.Class(h) == "XLMAIN"); }
        Assert.NotEqual(0, users);
        await Task.Delay(2500);
        var pid = Native.Pid(users);
        try
        {
            await loop.Run(async () =>
            {
                JsonObject Key(string key, params string[] modifiers) => new() { ["keys"] = new JsonArray(new JsonObject { ["key"] = key, ["modifiers"] = new JsonArray([.. modifiers.Select(m => (JsonNode)m)]) }) };
                var desktop = new Desktop { App = "Excel", Background = true, Skip = h => Native.Pid(h) != pid };
                desktop.Begin();
                await desktop.Handle("press", Key("escape")).ContinueWith(_ => { }); // nothing is open yet for it: refused
                await Open(desktop, "app", "Excel");
                output.WriteLine($"{Native.Text(users)} / {desktop.Mine == users}");
                Assert.Equal(users, desktop.Mine);
                await desktop.Handle("press", Key("n", "control"));
                output.WriteLine($"now {Native.Text(desktop.Mine)}");
                Assert.NotEqual(users, desktop.Mine);
                Assert.Equal(pid, Native.Pid(desktop.Mine));
                desktop.End();
                desktop.Dispose();
            });
        }
        finally { try { using var excel = Process.GetProcessById(pid); excel.Kill(); excel.WaitForExit(3000); } catch (ArgumentException) { } File.Delete(file); }
    }

    [Fact]
    public async Task AWriterDoesntOpenPages()
    {
        using var loop = new Loop();
        var real = Apps.Start;
        var started = new List<string>();
        Apps.Start = info => started.Add(info.FileName);
        try
        {
            await loop.Run(async () =>
            {
                var desktop = new Desktop { App = "Microsoft Excel", Background = true };
                desktop.Begin();
                var error = await Assert.ThrowsAsync<InvalidOperationException>(() => Open(desktop, "url", "https://example.com"));
                Assert.Contains("a teammate does the web", error.Message);
                desktop.End();
            });
        }
        finally { Apps.Start = real; }
        Assert.Empty(started);
    }

    [Fact]
    public void OnlyWindowsNobodyUsedAreClosed()
    {
        var titles = new Dictionary<nint, string> { [1] = "New Tab", [2] = "New Tab", [3] = "New Tab", [4] = "Booking", [5] = "" };
        var opened = new Dictionary<nint, string> { [1] = "New Tab", [2] = "New Tab", [3] = "New Tab", [4] = "New Tab", [5] = "New Tab", [6] = "" };
        // 2 was worked in, 3 was there before, the user went on in 4, 5 is closed, 6 was only just opened.
        Assert.Equal([1], Desktop.Empty(opened, new HashSet<nint> { 2 }, new HashSet<nint> { 3 }, h => titles.GetValueOrDefault(h, "")));
    }
}
