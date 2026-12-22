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

/// When a team works, and who is in it.
public class TeamTests(ITestOutputHelper output)
{
    private static string Root([System.Runtime.CompilerServices.CallerFilePath] string file = "") => Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!, "..", ".."));

    [Fact]
    public void AskedForInWords()
    {
        var lines = File.ReadAllLines(Path.Combine(Root(), "Tests", "team-words.txt")).Where(l => l.Length > 0 && l[0] != '#').ToList();
        Assert.True(lines.Count > 30);
        Assert.Empty(lines.Where(l => Team.IsWanted(l[2..]) != (l[0] == '+')));
    }

    [Fact]
    public void TheButtonCountsForOneTaskAndTheOldSwitchForNone()
    {
        var old = System.Text.Json.JsonSerializer.Deserialize<SettingsStore>("""{"TeamMode":true,"TeamNext":true}""")!;
        Assert.False(old.SplitsByItself || old.TeamNext);
        old.TeamNext = true;
        Assert.DoesNotContain("TeamNext", System.Text.Json.JsonSerializer.Serialize(old));
        Assert.True(old.TakeTeamNext());
        Assert.False(old.TakeTeamNext());
    }

    [Fact]
    public void KnowsBrowsers()
    {
        foreach (var name in new[] { "Google Chrome", "Microsoft Edge", "edge", "Firefox", "Brave Browser", "Opera GX", "Safari", "Arc", "browser", "chrome.exe" }) Assert.True(Apps.IsBrowser(name), name);
        foreach (var name in new[] { "Microsoft Excel", "Word", "Search", "Operator", "File Explorer" }) Assert.False(Apps.IsBrowser(name), name);
    }

    [Fact]
    public async Task TwoBrowsersAreOneAgent()
    {
        using var rig = new Rig();
        rig.Model.Replies.Enqueue("member | Basil | Google Chrome | search flats | ok\nmember | Pepper | Microsoft Edge | search hotels | ok\nlead | go");
        rig.Send("plan", new() { ["text"] = "as a team, find a flat in Medina", ["screen"] = new JsonArray(0, 0, 1600, 900) });
        Assert.True((bool?)(await rig.Next("plan"))["solo"]);
        rig.Model.Replies.Enqueue("member | Basil | Microsoft Edge | find the price and tell Pepper | ok\nmember | Pepper | Excel | write it down | ok\nlead | go");
        rig.Send("plan", new() { ["text"] = "as a team, find a price and put it in Excel", ["screen"] = new JsonArray(0, 0, 1600, 900) });
        var members = (await rig.Next("plan", 1))["members"]!.AsArray();
        Assert.Equal(2, members.Count);
        Assert.Contains("never open another window", (string)members[0]!["rules"]!);
        Assert.DoesNotContain("Mac", (string)members[0]!["rules"]!);
    }

    /// The user's page stays: his first page opens in a new tab, the next one in the same, and so again in the next task.
    [Fact]
    public async Task HisPagesHaveATabOfTheirOwn()
    {
        using var rig = new Rig();
        var fresh = false;
        rig.Answer = (method, p) => method switch
        {
            "frontApp" => new() { ["app"] = "Google Chrome", ["bundle"] = "win.chrome", ["pid"] = 5, ["fresh"] = fresh },
            "focusedField" => new() { ["role"] = "AXTextField", ["secure"] = false, ["pid"] = 5, ["inWebArea"] = false, ["token"] = "t" },
            _ => null,
        };
        string Tabs() => string.Join(" ", rig.Calls.Where(c => c.method == "press").SelectMany(c => c.p["keys"]!.AsArray()).Select(k => (string)k!["key"]!).Where(k => k is "t" or "l"));
        rig.Model.Replies.Enqueue("open \"https://one.example\"\nopen \"https://two.example\"\ndone");
        await rig.Run("find something");
        Assert.True(Tabs() == "t l", Tabs() + "  " + string.Join(" ", rig.Methods));
        rig.Model.Replies.Enqueue("open \"https://three.example\"\ndone");
        await rig.Run("find something else");
        Assert.Equal("t l t", Tabs());
        fresh = true; // the empty window he got
        rig.Model.Replies.Enqueue("open \"https://four.example\"\ndone");
        await rig.Run("and another");
        Assert.Equal("t l t l", Tabs());
        Assert.DoesNotContain("open", rig.Methods);
    }

    /// What a real model does first when its window is there already: CHEF_LIVE=1.
    internal static async Task<List<string>> FirstMoves(string rules)
    {
        using var rig = new Rig(more: new() { ["provider"] = "claude", ["model"] = Environment.GetEnvironmentVariable("CHEF_LIVE_MODEL") ?? "haiku", ["teamRules"] = rules });
        rig.Answer = (method, p) => method == "observe" ? (JsonObject)JsonNode.Parse("""
            {"app":"Google Chrome","bundle":"win.chrome","pid":5,"title":"New Tab - Google Chrome","display":[0,0,1920,1080],"cursor":[5,5],"accessible":true,"canCapture":true,"running":["Google Chrome","Notepad"],
             "elements":[{"id":1,"role":"AXTextField","label":"Address and search bar","frame":[200,60,600,30],"focused":true},{"id":2,"role":"AXButton","label":"New Tab","frame":[240,10,30,30]}]}
            """)! : null;
        rig.Submit("Find the height of Kingdom Centre in Riyadh on wikipedia.org and tell Pepper.");
        for (var i = 0; i < 300 && !rig.Calls.Any(c => c.method is "type" or "tell" || c.method == "open" && (string?)c.p["kind"] == "url"); i++) await Task.Delay(100);
        await Task.Delay(300);
        rig.Send("stop");
        return [.. rig.Calls.Where(c => c.method is "press" or "open" or "type").Select(c => c.method + " " + c.p.ToJsonString())];
    }

    [Fact]
    public async Task Live_ItStaysInItsWindow()
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        string rules;
        using (var rig = new Rig())
        {
            rig.Model.Replies.Enqueue("member | Basil | Google Chrome | find the height and tell Pepper | ok\nmember | Pepper | Notepad | write the height down | ok\nlead | go");
            rig.Send("plan", new() { ["text"] = "compare", ["screen"] = new JsonArray(0, 0, 1600, 900) });
            rules = (string)(await rig.Next("plan"))["members"]![0]!["rules"]!;
        }
        for (var i = 0; i < 5; i++)
        {
            var moves = string.Join("  ", await FirstMoves(rules));
            output.WriteLine($"run {i + 1}: " + moves);
            Assert.DoesNotContain("\"key\":\"n\"", moves);
        }
    }
}
