using System.IO;
using System.Text.Json.Nodes;
using Xunit;

namespace ChefDriver.Tests;

/// Longer tasks, routines and panels with the real engine and a pretend model.
public sealed class AbilityTests(Xunit.Abstractions.ITestOutputHelper output) : IDisposable
{
    private readonly string folder = Directory.CreateDirectory(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "chef-abilities-" + Guid.NewGuid().ToString("N")[..8])).FullName;
    public void Dispose() => Directory.Delete(folder, true);

    private JsonObject Own(bool alone = false) => new() { ["placeFile"] = Path.Combine(folder, "task.json"), ["routinesFolder"] = folder, ["goesOnAlone"] = alone };
    private string At(string name) => Path.Combine(folder, name).Replace('\\', '/');
    private static JsonObject? Yes(string method, JsonObject p) => method == "confirm" ? new() { ["approved"] = true } : null;

    [Fact]
    public async Task ATaskGoesOnAfterTheEngineDied()
    {
        using (var rig = new Rig(more: Own()))
        {
            rig.Answer = Yes;
            rig.Model.Replies.Enqueue("plan \"First file\" \"Second file\"\n");
            rig.Model.Replies.Enqueue($"file write \"{At("one.txt")}\" \"1\"\nfinished 1 \"one.txt is there\"\nwait 9000\nfile write \"{At("two.txt")}\" \"2\"\ndone\n");
            rig.Submit("make two files");
            for (var i = 0; i < 400 && !(File.Exists(Path.Combine(folder, "task.json")) && File.ReadAllText(Path.Combine(folder, "task.json")).Contains("one.txt is there")); i++) await Task.Delay(20);
            Assert.Equal("Start with this plan?", (string?)rig.Calls.First(c => c.method == "confirm").p["text"]);
        } // gone in the middle, as after a crash
        Assert.False(File.Exists(Path.Combine(folder, "two.txt")));
        using var next = new Rig(more: Own());
        var place = await next.Next("place");
        Assert.Equal("closed", (string?)place["interrupted"]);
        Assert.Equal(1, (int?)place["at"]);
        next.Send("route", new() { ["id"] = 7, ["text"] = "كمّل" });
        Assert.Equal("goOn", (string?)(await next.Next("routed"))["kind"]);
        next.Model.Replies.Enqueue($"file write \"{At("two.txt")}\" \"2\"\nfinished 2 \"ok\"\n");
        next.Model.Replies.Enqueue("done\n");
        await next.Run(() => next.Send("goOn"));
        Assert.True(File.Exists(Path.Combine(folder, "two.txt")));
        var asked = next.Model.Requests.First(r => r.body.Contains("make two files")).body;
        Assert.Contains("one.txt is there", asked);
        Assert.Contains("you were here", asked);
        Assert.False(File.Exists(Path.Combine(folder, "task.json")));
    }

    /// The lead forgets nothing when it dies: who had finished with what, and what they told each other.
    [Fact]
    public async Task ATeamGoesOnWithWhatIsLeft()
    {
        var screen = new JsonArray(0, 0, 1600, 900);
        using (var rig = new Rig(more: Own()))
        {
            rig.Model.Replies.Enqueue("member | Basil | Microsoft Edge | Find the price and tell Pepper. | On it.\nmember | Pepper | Excel | Hear Basil and write it down. | I wait.\nlead | Go.");
            rig.Send("plan", new() { ["text"] = "as a team, find a price and put it in Excel", ["screen"] = screen.DeepClone() });
            await rig.Next("plan");
            rig.Send("teamTold", new() { ["from"] = "Basil", ["to"] = "Pepper", ["text"] = "It is 45." });
            rig.Send("teamWindow", new() { ["name"] = "Pepper", ["window"] = 991 });
            rig.Send("teamDone", new() { ["name"] = "Basil", ["said"] = "The price is 45." });
            for (var i = 0; i < 300 && !(File.Exists(Path.Combine(folder, "task.json")) && File.ReadAllText(Path.Combine(folder, "task.json")).Contains("The price is 45.")); i++) await Task.Delay(20);
        }
        using var next = new Rig(more: Own());
        var place = await next.Next("place");
        Assert.Equal(("closed", 1), ((string?)place["interrupted"], (int)place["at"]!));
        next.Send("route", new() { ["id"] = 7, ["text"] = "كمّل" });
        Assert.Equal("goOn", (string?)(await next.Next("routed"))["kind"]);
        next.Send("goOn");
        var task = (string)(await next.Next("teamGoesOn"))["text"]!;
        next.Send("plan", new() { ["text"] = task, ["goesOn"] = true, ["screen"] = screen.DeepClone() });
        var plan = await next.Next("plan");
        var member = Assert.Single(plan["members"]!.AsArray())!;
        Assert.Equal(("Pepper", 991, "It is 45."), ((string)member["name"]!, (int)member["window"]!, (string)member["told"]![0]!["text"]!));
        Assert.Contains("[finished: “The price is 45.”]", (string)member["rules"]!);
        Assert.Equal("Basil", (string?)Assert.Single(plan["finished"]!.AsArray())!["name"]);
        Assert.Empty(next.Model.Requests.Where(r => r.path.Contains("chat"))); // the plan is known, so no model is asked
        next.Send("teamFinished", new() { ["ok"] = true, ["text"] = task, ["result"] = "ok" });
        for (var i = 0; i < 100 && File.Exists(Path.Combine(folder, "task.json")); i++) await Task.Delay(20);
        Assert.False(File.Exists(Path.Combine(folder, "task.json")));
    }

    /// One agent of a team: its engine is stopped in the middle, and the next one knows what was done.
    [Fact]
    public async Task AnAgentOfATeamGoesOnWithItsPart()
    {
        var member = Own();
        (member["teamRules"], member["teamName"]) = ("You are Pepper.", "Pepper");
        var own = Path.Combine(folder, "task-pepper.json");
        using (var rig = new Rig(more: member))
        {
            rig.Model.Replies.Enqueue("click #1\nwait 9000\ndone\n");
            rig.Submit("write the price down");
            for (var i = 0; i < 300 && !File.Exists(own); i++) await Task.Delay(20);
            rig.Send("sleep", new() { ["why"] = "limit" });
            Assert.Equal("limit", (string?)(await rig.Next("place", 1))["interrupted"]);
        }
        using var next = new Rig(more: member);
        await Task.Delay(300);
        Assert.DoesNotContain(next.Events, e => e.name == "place"); // it waits for the lead
        next.Model.Replies.Enqueue("done\n");
        await next.Run("write the price down");
        var asked = next.Model.Requests.Last(r => r.body.Contains("write the price down")).body;
        Assert.Contains("You have worked on this task before", asked);
        Assert.Contains("Click", asked);
        Assert.False(File.Exists(own));
    }

    /// "Save it as…" while he works: he says so at once, and it is saved when he is done.
    [Fact]
    public async Task SavedWhileHeWorks()
    {
        using var rig = new Rig(more: Own(alone: true));
        rig.Model.Replies.Enqueue($"wait 1500\nfile write \"{At("december.txt")}\" \"6 invoices\"\nsay \"6 invoices.\"\ndone\n");
        rig.Model.Replies.Enqueue("""{"task":"write the invoices of the month","steps":["write it"],"asks":[]}""");
        await rig.Run(() =>
        {
            rig.Submit("write the invoices of December");
            _ = Task.Run(async () => { await Task.Delay(500); rig.Send("route", new() { ["id"] = 5, ["text"] = "شيف احفظها باسم فواتير الشهر" }); });
        });
        Assert.Equal("handled", (string?)(await rig.Next("routed"))["kind"]);
        Assert.Contains(rig.Events, e => e.name == "said" && ((string)e.p["text"]!).StartsWith("هحفظها باسم «فواتير الشهر»"));
        var saved = await rig.Next("routines");
        Assert.Equal("فواتير الشهر", (string?)saved["routines"]![0]!["name"]);
    }

    /// "How far are you?" in the middle: answered from what he knows, and the work is neither stopped nor asked about again.
    [Fact]
    public async Task HowFarAreYouDoesNotDisturbHim()
    {
        using var rig = new Rig(more: Own(alone: true));
        rig.Model.Replies.Enqueue($"plan \"First file\" \"Second file\"\nfile write \"{At("one.txt")}\" \"1\"\nfinished 1 \"one.txt\"\nwait 2000\nfile write \"{At("two.txt")}\" \"2\"\ndone\n");
        await rig.Run(() =>
        {
            rig.Submit("make two files");
            _ = Task.Run(async () =>
            {
                for (var i = 0; i < 300 && !rig.Events.Any(e => e.name == "place" && (int?)e.p["at"] == 1); i++) await Task.Delay(10);
                rig.Send("route", new() { ["id"] = 5, ["text"] = "وصلت لفين؟" });
            });
        });
        Assert.Equal("progress", (string?)(await rig.Next("routed"))["kind"]);
        Assert.Equal("خلصت 1 من 2. دلوقتي: Second file.", (string?)(await rig.Next("progress"))["text"]);
        Assert.True(File.Exists(Path.Combine(folder, "two.txt")));
        Assert.Single(rig.Model.Requests.Where(r => r.body.Contains("make two files")));
    }

    /// He began at the first breath and asks about his plan; what the user goes on to say belongs to the task, and the plan is told again.
    [Fact]
    public async Task TheRestOfTheSentenceChangesThePlan()
    {
        using var rig = new Rig(more: Own());
        var first = new ManualResetEventSlim();
        var asked = 0;
        rig.Answer = (method, p) => { if (method == "confirm" && ++asked == 1) { first.Wait(8000); return new() { ["approved"] = false }; } return Yes(method, p); };
        rig.Model.Replies.Enqueue("plan \"First file\" \"Second file\"\n");
        rig.Model.Replies.Enqueue($"plan \"First file\" \"Second file\" \"Report\"\n");
        rig.Model.Replies.Enqueue($"file write \"{At("report.txt")}\" \"r\"\ndone\n");
        rig.Talk("mode", new() { ["always"] = true });
        rig.Talk("heard", new() { ["text"] = "يا شيف اعمل ملفين" });
        await rig.Run(() =>
        {
            rig.Submit("اعمل ملفين", spoken: true);
            _ = Task.Run(async () =>
            {
                for (var i = 0; i < 500 && asked == 0; i++) await Task.Delay(10);
                rig.Talk("busy", new() { ["busy"] = true });
                rig.Talk("asks", new() { ["id"] = 1, ["text"] = Front.PlanQuestion });
                rig.Talk("heard", new() { ["text"] = "الأكل جاهز على السفرة", ["gap"] = 9.0 });
                rig.Talk("heard", new() { ["text"] = "يا شيف واكتب تقرير", ["gap"] = 1.0 });
                rig.Submit("واكتب تقرير", spoken: true);
                await Task.Delay(200);
                first.Set();
            });
        }, 20);
        Assert.Equal(["ask", "unclear", "ask"], new[] { 0, 1, 2 }.Select(i => (string?)rig.Next("order", i).Result["order"]));
        Assert.Equal(2, asked);
        Assert.True(File.Exists(Path.Combine(folder, "report.txt")));
        Assert.Contains("still talking and goes on", rig.Model.Requests.Last(r => r.body.Contains("واكتب تقرير")).body);
    }

    [Fact]
    public async Task ARoutineIsSavedAskedForAndRecorded()
    {
        using var rig = new Rig(more: Own(alone: true));
        rig.Answer = (method, p) => method == "askValue" ? new() { ["text"] = "أيوه" } : Yes(method, p);
        rig.Model.Replies.Enqueue($"file write \"{At("december.txt")}\" \"6 invoices\"\n");
        rig.Model.Replies.Enqueue("say \"6 invoices.\"\ndone\n");
        await rig.Run("write the invoices of December");
        rig.Model.Replies.Enqueue($$"""{"task":"write the invoices of {month}","steps":["find {month}","write it"],"asks":[{"name":"month","question":"Which month?","last":"December","rule":"same"}]}""");
        rig.Send("route", new() { ["id"] = 1, ["text"] = "احفظها باسم فواتير الشهر" });
        Assert.Equal("handled", (string?)(await rig.Next("routed"))["kind"]);
        var saved = await rig.Next("routines");
        Assert.Equal("فواتير الشهر", (string?)saved["routines"]![0]!["name"]);
        rig.Send("route", new() { ["id"] = 2, ["text"] = "شغّل فواتير الشهر" });
        var route = await rig.Next("routed", 1);
        Assert.Equal("routine", (string?)route["kind"]);
        rig.Model.Replies.Enqueue("finished 1 \"found\"\nfinished 2 \"written\"\nsay \"Written.\"\ndone\n");
        await rig.Run(() => rig.Send("runRoutine", new() { ["routine"] = (string)route["routine"]!, ["rest"] = "" }));
        Assert.Equal("December", (string?)rig.Calls.First(c => c.method == "askValue").p["suggestion"]);
        Assert.Contains(rig.Model.Requests, r => r.body.Contains("write the invoices of December") && r.body.Contains("find December"));
        var run = JsonNode.Parse(File.ReadAllText(Path.Combine(folder, "routine-runs.json")))![0]!;
        Assert.Equal("done", (string?)run["end"]);
        Assert.Equal("Written.", (string?)run["result"]);
        Assert.Equal(2, run["steps"]!.AsArray().Count);
    }

    [Fact]
    public async Task ARoutineStartsAtItsTime()
    {
        var past = DateTime.Now.AddMinutes(-3);
        File.WriteAllText(Path.Combine(folder, "routines.json"), new JsonArray(new JsonObject
        {
            ["id"] = "r", ["name"] = "a", ["task"] = "say hello", ["steps"] = new JsonArray(), ["asks"] = new JsonArray(), ["isOn"] = true, ["approval"] = "ask", ["recipients"] = new JsonArray(), ["currency"] = "",
            ["schedule"] = new JsonObject { ["every"] = "day", ["hour"] = past.Hour, ["minute"] = past.Minute, ["weekday"] = 1, ["day"] = 1 }, ["created"] = "2026-01-01T00:00:00Z", ["handled"] = DateTime.UtcNow.AddMinutes(-10).ToString("yyyy-MM-ddTHH:mm:ssZ"),
        }).ToJsonString());
        using var rig = new Rig(more: Own());
        Assert.Equal("r", (string?)(await rig.Next("routineDue"))["routine"]);
        rig.Model.Replies.Enqueue("say \"hello\"\ndone\n");
        await rig.Run(() => rig.Send("runRoutine", new() { ["routine"] = "r", ["bySchedule"] = true }));
        Assert.True((bool?)JsonNode.Parse(File.ReadAllText(Path.Combine(folder, "routine-runs.json")))![0]!["bySchedule"]);
    }

    [Fact]
    public async Task APanelShowsOnlyWhatWasRead()
    {
        File.WriteAllText(Path.Combine(folder, "costs.csv"), "Month,Cost\nOct,120\nNov,150\n");
        using var rig = new Rig(more: Own());
        rig.Model.Replies.Enqueue($"file read \"{At("costs.csv")}\"\n");
        const string show = """show {"title":"Costs","parts":[{"kind":"bars","labels":["Oct","Nov"],"series":[{"values":[120,#]}]}],"sources":["costs.csv"]}""";
        rig.Model.Replies.Enqueue(show.Replace("#", "155") + "\nsay \"There.\"\ndone\n");
        rig.Model.Replies.Enqueue(show.Replace("#", "150") + "\nsay \"There.\"\ndone\n");
        await rig.Run("show my costs");
        var panels = rig.Events.Where(e => e.name == "panel").ToList();
        Assert.Equal(150, (double?)Assert.Single(panels).p["panel"]!["parts"]![0]!["series"]![0]!["values"]![1]);
        Assert.Contains(rig.Model.Requests, r => r.body.Contains("in nothing you have read here: 155"));
        rig.Send("route", new() { ["id"] = 3, ["text"] = "اقفلها" });
        Assert.Equal("handled", (string?)(await rig.Next("routed"))["kind"]);
        Assert.True((bool?)(await rig.Next("panel", 1))["close"]);
    }

    // With CHEF_LIVE=1: a real model (Claude Code, Haiku), real files and a pretend screen.

    private static string Told(Rig rig) => string.Join(" ", rig.Methods) + "\n" + string.Join("\n", rig.Events.Where(e => e.name is not ("providers" or "routines")).Select(e => e.name + " " + e.p.ToJsonString()));

    private Rig Live(bool alone = true)
    {
        var rig = new Rig(more: Own(alone));
        var settings = Own(alone);
        (settings["provider"], settings["model"], settings["screenshots"]) = ("claude", Environment.GetEnvironmentVariable("CHEF_LIVE_MODEL") ?? "haiku", "never");
        rig.Configure(settings);
        rig.Answer = (method, p) => method == "confirm" ? new() { ["approved"] = true } : method == "askValue" ? new() { ["text"] = "January" } : method is "readCells" or "writeCells" or "documentText" ? DirectFiles.Handle(method, p).GetAwaiter().GetResult() : null;
        return rig;
    }

    private void Invoices()
    {
        File.WriteAllText(Path.Combine(folder, "a.txt"), "Invoice from Paper House, December, total 1,240 SAR");
        File.WriteAllText(Path.Combine(folder, "b.txt"), "Invoice from Ink Bros, December, total 860 SAR");
        File.WriteAllText(Path.Combine(folder, "c.txt"), "Invoice from City Water, December, total 315 SAR");
    }

    [Theory]
    [InlineData("في فولدر {0} فيه 3 فواتير نصية. اقراهم، واعمل ملف table.csv فيه المورد والمبلغ، وبعدين اكتب ملف mail.txt فيه رسالة قصيرة للحسابات بالإجمالي")]
    public async Task Live_ALongTaskHasAPlan(string task)
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        Invoices();
        using var rig = Live();
        await rig.Run(string.Format(task, folder.Replace('\\', '/')), 110);
        Assert.True(File.Exists(Path.Combine(folder, "table.csv")) && File.Exists(Path.Combine(folder, "mail.txt")), Told(rig));
        Assert.Contains("2415", File.ReadAllText(Path.Combine(folder, "mail.txt")).Replace(",", "").Replace("٬", ""));
        Assert.True(rig.Events.Count(e => e.name == "place" && e.p["steps"] is JsonArray { Count: > 1 }) >= 2, Told(rig));
    }

    [Theory]
    [InlineData("What does {0}/a.txt say the total is?")]
    [InlineData("في فولدر {0} اعمل نسخة من a.txt اسمها copy.txt")]
    public async Task Live_AShortTaskHasNone(string task)
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        Invoices();
        using var rig = Live();
        await rig.Run(string.Format(task, folder.Replace('\\', '/')), 100);
        Assert.DoesNotContain(rig.Events, e => e.name == "place" && e.p["steps"] is JsonArray { Count: > 0 });
        Assert.DoesNotContain(rig.Events, e => e.name == "panel" && e.p["panel"] is not null);
    }

    /// The sentence that lost its end on the Mac, with a real model: the plan is told again with all of it.
    [Fact]
    public async Task Live_TheRestOfALongSentence()
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        Invoices();
        using var rig = Live(alone: false);
        var asked = 0;
        var first = new ManualResetEventSlim();
        var yes = rig.Answer;
        rig.Answer = (method, p) => { if (method == "confirm" && ++asked == 1) { first.Wait(60000); return new() { ["approved"] = false }; } return yes(method, p); };
        await rig.Run(() =>
        {
            rig.Submit($"في فولدر {folder.Replace('\\', '/')} فيه 3 فواتير نصية، راجعهم واحدة واحدة واعمل ملف table.csv فيه المورد والمبلغ", spoken: true);
            _ = Task.Run(async () =>
            {
                for (var i = 0; i < 6000 && asked == 0; i++) await Task.Delay(10);
                rig.Submit("وبعدين اكتب ملف report.txt فيه الإجمالي", spoken: true);
                await Task.Delay(300);
                first.Set();
            });
        }, 150);
        output.WriteLine(Told(rig));
        Assert.True(asked >= 2, Told(rig));
        Assert.True(File.Exists(Path.Combine(folder, "table.csv")), Told(rig));
        Assert.Contains("2415", File.ReadAllText(Path.Combine(folder, "report.txt")).Replace(",", "").Replace("٬", ""));
    }

    /// A condition and a question in the middle of the work: both are heard, and nothing finished is done again.
    [Theory]
    [InlineData("استنى، خلي الرسالة بالإنجليزي واكتب فيها كلمة urgent", "urgent")]
    [InlineData("هو أغلى مورد فيهم مين؟", "")]
    [InlineData("الساعة كام دلوقتي", "clock")]
    [InlineData("ساكم دلوت", "odd")]
    [InlineData("لا قصدي سمّي الرسالة letter.txt مش mail.txt", "letter")]
    public async Task Live_TalkInTheMiddleOfTheWork(string words, string wanted)
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        Invoices();
        using var rig = Live();
        string table = Path.Combine(folder, "table.csv"), mail = Path.Combine(folder, wanted == "letter" ? "letter.txt" : "mail.txt");
        var written = DateTime.MinValue;
        await rig.Run(() =>
        {
            rig.Submit($"في فولدر {folder.Replace('\\', '/')} فيه 3 فواتير نصية. اقراهم، واعمل ملف table.csv فيه المورد والمبلغ، وبعدين اكتب ملف mail.txt فيه رسالة قصيرة للحسابات بالإجمالي", spoken: true);
            _ = Task.Run(async () =>
            {
                for (var i = 0; i < 9000 && !File.Exists(table); i++) await Task.Delay(10);
                await Task.Delay(60);
                written = File.GetLastWriteTimeUtc(table);
                rig.Submit(words, spoken: true);
            });
        }, 150);
        output.WriteLine(Told(rig));
        Assert.True(File.Exists(mail), Told(rig));
        Assert.Contains("2415", File.ReadAllText(mail).Replace(",", "").Replace("٬", ""));
        Assert.Equal(written, File.GetLastWriteTimeUtc(table)); // not done twice
        if (wanted == "urgent") Assert.Contains("urgent", File.ReadAllText(mail), StringComparison.OrdinalIgnoreCase);
        if (wanted == "") Assert.Contains(rig.Events, e => e.name == "said" && ((string)e.p["text"]!).Contains("Paper"));
    }

    [Fact]
    public async Task Live_ItGoesOnWhereItWas()
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        Invoices();
        File.WriteAllText(Path.Combine(folder, "table.csv"), "Supplier,Amount\nPaper House,1240\nInk Bros,860\nCity Water,315\n");
        var before = File.GetLastWriteTimeUtc(Path.Combine(folder, "table.csv"));
        File.WriteAllText(Path.Combine(folder, "task.json"), new JsonObject
        {
            ["task"] = $"In the folder {folder.Replace('\\', '/')} are 3 invoices. Put supplier and amount in table.csv there, then write mail.txt with a short mail to accounting that says the total",
            ["steps"] = new JsonArray(new JsonObject { ["text"] = "Read the invoices", ["done"] = true, ["note"] = "3 invoices: 1240, 860, 315 SAR" }, new JsonObject { ["text"] = "Write table.csv", ["done"] = true, ["note"] = "table.csv has 3 rows" }, new JsonObject { ["text"] = "Write mail.txt", ["done"] = false }),
            ["since"] = new JsonArray(), ["approved"] = new JsonArray(), ["started"] = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ"), ["touched"] = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ"), ["interrupted"] = "sleep",
        }.ToJsonString());
        using var rig = Live(alone: false);
        await rig.Next("place");
        await rig.Run(() => rig.Send("goOn"), 100);
        Assert.Contains("2415", File.ReadAllText(Path.Combine(folder, "mail.txt")).Replace(",", ""));
        Assert.Equal(before, File.GetLastWriteTimeUtc(Path.Combine(folder, "table.csv"))); // not done twice
    }

    [Theory]
    [InlineData("ورّيني المصاريف اللي في {0}/costs.csv في رسم، وقول لي أعلى شهر")]
    [InlineData("Compare the months in {0}/costs.csv for me in a chart, with the total")]
    public async Task Live_AnAnswerToLookAt(string task)
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        File.WriteAllText(Path.Combine(folder, "costs.csv"), "Month,Cost\nSep,12400\nOct,15100\nNov,14820\nDec,18220\n");
        using var rig = Live();
        await rig.Run(string.Format(task, folder.Replace('\\', '/')), 100);
        var panel = rig.Events.LastOrDefault(e => e.name == "panel" && e.p["panel"] is not null).p?["panel"];
        Assert.True(panel is not null, Told(rig));
        Assert.Contains("18220", panel!.ToJsonString().Replace(",", ""));
        await rig.Run(task.StartsWith("Comp") ? "make it a table" : "خليها جدول", 100);
        Assert.Contains("table", rig.Events.Last(e => e.name == "panel" && e.p["panel"] is not null).p["panel"]!["parts"]!.AsArray().Select(p => (string?)p!["kind"]));
    }

    [Fact]
    public async Task Live_SavedAsARoutineItAsksForTheMonth()
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        Invoices();
        File.WriteAllText(Path.Combine(folder, "d.txt"), "Invoice from Paper House, January, total 990 SAR");
        using var rig = Live();
        await rig.Run($"In {folder.Replace('\\', '/')} are invoices as txt files. Write the total of the December ones in total.txt there", 100);
        Assert.Contains("2415", File.ReadAllText(Path.Combine(folder, "total.txt")).Replace(",", ""));
        rig.Send("route", new() { ["id"] = 1, ["text"] = "save it as Monthly total" });
        var routine = (await Task.Run(async () => { for (var i = 0; i < 5; i++) try { return await rig.Next("routines"); } catch (TimeoutException) { } throw new TimeoutException(Told(rig)); }))["routines"]![0]!;
        Assert.True(routine["asks"]!.AsArray().Count == 1, routine.ToJsonString());
        await rig.Run(() => rig.Send("runRoutine", new() { ["routine"] = (string)routine["id"]!, ["rest"] = "" }), 100);
        Assert.True(File.ReadAllText(Path.Combine(folder, "total.txt")).Contains("990"), Told(rig));
    }
}
