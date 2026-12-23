using System.Diagnostics;
using System.IO;
using System.Net;
using System.Text.Json.Nodes;
using System.Text.Json;
using System.Text;
using System.Windows.Interop;
using System.Windows.Threading;
using System.Windows;
using Xunit.Abstractions;
using Xunit;

namespace ChefDriver.Tests;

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
        Assert.False(old.SplitsAlone || old.TeamNext);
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
    public async Task TwoBrowsersAreOneBrowser()
    {
        using var rig = new Rig();
        rig.Model.Replies.Enqueue("member | Basil | Google Chrome | search flats | ok\nmember | Pepper | Microsoft Edge | search hotels | ok\nlead | go");
        rig.Send("plan", new() { ["text"] = "as a team, find a flat in Medina", ["screen"] = new JsonArray(0, 0, 1600, 900) });
        var both = (await rig.Next("plan"))["members"]!.AsArray();
        Assert.Equal(["Google Chrome", "Google Chrome"], both.Select(m => (string)m!["app"]!)); // a window each in one browser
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

    [Fact]
    public void AnotherPageIsATabNotAWindow()
    {
        Assert.True(Desktop.AsksForSecondWindow(["control"], "n"));
        Assert.True(Desktop.AsksForSecondWindow(["control", "shift"], "N"));
        Assert.False(Desktop.AsksForSecondWindow(["control"], "t"));
        Assert.False(Desktop.AsksForSecondWindow([], "n"));
    }

    /// The whole team with its engines and a pretend model, on the screen but without any app. The server goes away in the
    /// middle: Pepper loses his part, Mango waits for it, Basil has finished. Then only the two of them go on.
    [Fact]
    public void AfterABreakOnlyTheRestIsDone()
    {
        var folder = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), "chef-team-" + Guid.NewGuid().ToString("N")[..8])).FullName;
        var before = Environment.GetEnvironmentVariable("CHEF_SETTINGS_DIR");
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", folder);
        using var model = new FakeModel();
        var gone = false;
        var asked = new System.Collections.Concurrent.ConcurrentQueue<string>();
        model.ReplyTo = body =>
        {
            if (body.Contains("You lead a small team")) return "member | Basil | Nowhere One | Find the price and tell Pepper. | On it.\nmember | Pepper | Nowhere Two | Hear Basil and write it down. | I wait.\nmember | Mango | Nowhere Three | Hear Pepper and check it. | Me too.\nlead | Go.";
            var who = new[] { "Basil", "Pepper", "Mango" }.First(n => body.Contains($"You are {n}."));
            asked.Enqueue(who + ": " + body);
            if (who == "Basil") return "tell Pepper \"It is 45.\"\nsay \"The price is 45.\"\nsay \"It can change.\"\ndone\n";
            if (who == "Mango") return body.Contains("I wrote 45.") ? "say \"45 is right.\"\ndone\n" : "hear Pepper\nlook\n";
            if (!body.Contains("It is 45.")) return "hear Basil\nlook\n";
            if (!gone) return null;
            return "tell Mango \"I wrote 45.\"\nsay \"45 is written down.\"\ndone\n";
        };
        try
        {
            LookTests.OnScreenThread(() =>
            {
                var settings = new SettingsStore { Provider = "lmstudio", BaseUrls = { ["lmstudio"] = model.Url + "/v1" }, Models = { ["lmstudio"] = "test" }, Screenshots = "never", Memory = false };
                Team? team = null;
                var goOn = "";
                var chef = new Overlay();
                var lead = new EngineClient { Handler = (_, _) => Task.FromResult(new JsonObject()), Event = (name, p) => Application.Current.Dispatcher.BeginInvoke(() =>
                {
                    if (name == "plan") team!.Planned(p);
                    if (name == "teamGoesOn") goOn = (string)p["text"]!;
                }) };
                lead.Start(EngineClient.FindEngine()!);
                lead.Send("configure", settings.ForEngine());
                (Team.Outcome, string) Work(string task, bool goesOn)
                {
                    IReadOnlyList<TeamRow> rows = [];
                    team = new Team(settings, lead, chef, _ => { }, _ => { }, (_, _) => Task.FromResult(false), (who, what) => output.WriteLine($"{who}: {what}")) { Rows = (now, _) => rows = now };
                    var run = team.Run(task, goesOn);
                    while (!run.IsCompleted) LookTests.Pump(40);
                    Assert.Equal(3, rows.Count);
                    return run.Result;
                }
                try
                {
                    var (outcome, result) = Work("as a team, find the price and write it down", false);
                    output.WriteLine($"== {outcome} {team!.Why}: {result}");
                    Assert.Equal(Team.Outcome.Broken, outcome);
                    Assert.Equal("connection", team.Why);
                    Assert.Contains("Basil: The price is 45. It can change.", result);
                    Assert.Contains("Mango didn't finish: it waits for Pepper", result);
                    Assert.True(File.Exists(Path.Combine(folder, "task-pepper.json")) && !File.Exists(Path.Combine(folder, "task-basil.json")));
                    lead.Send("teamLeft", new() { ["why"] = team.Why, ["problem"] = result });
                    lead.Send("goOn");
                    for (var i = 0; i < 100 && goOn.Length == 0; i++) LookTests.Pump(30);
                    (gone, var turns) = (true, asked.Count);
                    (outcome, result) = Work(goOn, true);
                    output.WriteLine($"== {outcome}: {result}");
                    Assert.Equal(Team.Outcome.Finished, outcome);
                    Assert.Equal(["Basil: The price is 45. It can change.", "Pepper: 45 is written down.", "Mango: 45 is right."], result.Split('\n'));
                    Assert.DoesNotContain(asked.Skip(turns), a => a.StartsWith("Basil"));
                    Assert.Contains(asked.Skip(turns), a => a.StartsWith("Pepper") && a.Contains("You have worked on this task before"));
                }
                finally { chef.Close(); lead.Dispose(); }
            });
        }
        finally { Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", before); Directory.Delete(folder, true); }
    }

    /// The bright frame lies on the window it belongs to and under Chef's bar and the answer panel, also after that window came to the front again.
    [Fact]
    public void TheFrameNeverCoversTheBarOrAnAnswer()
    {
        using var app = new Stage(() => new Window { Title = "Worked in", Width = 500, Height = 360, Left = 120, Top = 120 });
        nint frame = 0, bar = 0;
        List<nint> Order() { var all = new List<nint>(); Native.EnumWindows((h, _) => { all.Add(h); return true; }, 0); return all; }
        LookTests.OnScreenThread(() =>
        {
            var top = Look.Floating(false);
            (top.SizeToContent, top.Width, top.Height, top.Left, top.Top) = (SizeToContent.Manual, 200, 40, 200, 110);
            top.Show();
            bar = new WindowInteropHelper(top).Handle;
            var panel = new AnswerWindow(new SettingsStore());
            panel.Show(new JsonObject { ["title"] = "Prices", ["parts"] = new JsonArray(new JsonObject { ["kind"] = "steps", ["steps"] = new JsonArray("Open it", "Read it"), ["at"] = 1 }) });
            var overlay = new Overlay();
            try
            {
                overlay.Frame(app.Handle);
                frame = overlay.FrameHandle;
                void Check(string when)
                {
                    LookTests.Pump(200);
                    var order = Order();
                    Assert.True(order.IndexOf(bar) < order.IndexOf(frame), $"{when}: the bar is over the frame");
                    Assert.True(order.IndexOf(panel.Handle) is >= 0 and var at && at < order.IndexOf(frame), $"{when}: the answer is over the frame");
                    Assert.True(order.IndexOf(frame) < order.IndexOf(app.Handle), $"{when}: the frame is over its window");
                }
                Check("at first");
                Native.SetWindowPos(app.Handle, 0, 0, 0, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 2);
                Check("after the window came forward");
                Native.SetWindowPos(app.Handle, 0, 160, 150, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
                Check("after it moved");
            }
            finally { overlay.Close(); panel.Close(); top.Close(); }
        });
    }
}
