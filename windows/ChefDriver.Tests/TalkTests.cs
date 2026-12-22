using System.IO;
using System.Text.Json.Nodes;
using Xunit;

namespace ChefDriver.Tests;

/// What the user says while Chef works, or while his plan waits for a yes. With CHEF_LIVE=1: a real model, real files
/// and a pretend screen. CHEF_LIVE_LOG=<file> gets one line for each try.
public sealed class TalkTests : IDisposable
{
    private readonly string folder = Directory.CreateDirectory(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "chef-talk-" + Guid.NewGuid().ToString("N")[..8])).FullName;
    public void Dispose() => Directory.Delete(folder, true);

    private static bool Live => Environment.GetEnvironmentVariable("CHEF_LIVE") == "1";
    private string Place => Path.Combine(folder, "task.json");
    private string Task => $"في فولدر {folder.Replace('\\', '/')}/invoices فواتير نصية. راجعهم كلهم واحدة واحدة، وشوف المكرر واللي حسابه غلط، واعمل ملف table.csv فيه كل الفواتير، وبعدين اكتب ملف report.txt فيه تقرير قصير بالمشاكل. الملفين في {folder.Replace('\\', '/')}";
    private bool AllThere => File.Exists(Path.Combine(folder, "table.csv")) && File.Exists(Path.Combine(folder, "report.txt"));

    private Rig Start(bool alone)
    {
        Invoices();
        return Go(alone);
    }

    private void Invoices()
    {
        var invoices = Directory.CreateDirectory(Path.Combine(folder, "invoices")).FullName;
        string[] suppliers = ["النور للتوريدات", "Blue Desk", "الصفا", "Ink Bros"];
        for (var i = 1; i <= 9; i++) File.WriteAllText(Path.Combine(invoices, $"inv-10{i:00}.txt"), $"فاتورة 10{i:00}\nالمورد: {suppliers[i % 4]}\nقبل الضريبة: {i * 400}\nالضريبة 15%: {i * 60}\nالإجمالي: {(i == 5 ? 2900 : i * 460)} ريال\n");
        File.Copy(Path.Combine(invoices, "inv-1003.txt"), Path.Combine(invoices, "inv-1010-copy.txt"));
    }

    private Rig Go(bool alone)
    {
        var settings = new JsonObject { ["placeFile"] = Place, ["routinesFolder"] = folder, ["goesOnAlone"] = alone, ["provider"] = "claude", ["model"] = Environment.GetEnvironmentVariable("CHEF_LIVE_MODEL") ?? "haiku", ["screenshots"] = "never" };
        var rig = new Rig(more: settings);
        rig.Answer = (method, p) => method == "confirm" ? new() { ["approved"] = true } : null;
        return rig;
    }

    private static async Task<bool> Until(Func<bool> condition, int seconds)
    {
        for (var i = 0; i < seconds * 20; i++) { if (condition()) return true; await System.Threading.Tasks.Task.Delay(50); }
        return condition();
    }

    private static string Steps(JsonObject? place) => string.Join(" / ", (place?["steps"] as JsonArray ?? []).Select(s => (string?)s!["text"]));

    private static void Note(string line) { if (Environment.GetEnvironmentVariable("CHEF_LIVE_LOG") is { Length: > 0 } log) lock (typeof(TalkTests)) File.AppendAllText(log, line + "\n"); }

    /// He answers and goes on: the task ends with everything there, by the same plan, and the words are no part of it.
    [Theory]
    [InlineData("وصلت لفين؟", false)]
    [InlineData("الساعة كام دلوقتي؟", false)]
    [InlineData("ساكم دلوات", false)] // the same, heard wrong
    [InlineData("لا لا، استنى أنا", false)]
    [InlineData("خلي الجدول فيه الفواتير اللي أقل من 3000 بس", true)]
    public async Task Live_WordsWhileHeWorks(string words, bool changesIt)
    {
        if (!Live) return;
        using var rig = Start(alone: true);
        rig.Submit(Task, spoken: true);
        Assert.True(await Until(() => rig.Events.Any(e => e.name == "activity" && ((string?)e.p["text"])?.StartsWith("Read") == true), 60), "never began");
        var plan = Steps(rig.Events.Last(e => e.name == "place").p);
        var before = rig.Events.Count;
        rig.Talk("hold");
        await System.Threading.Tasks.Task.Delay(500);
        rig.Submit(words, spoken: true);
        // What the disk knew of the task the last time he saved it.
        var kept = "";
        bool Ended()
        {
            try { if (File.Exists(Place)) kept = (string?)JsonNode.Parse(File.ReadAllText(Place))!["task"] ?? kept; } catch (Exception e) when (e is IOException or System.Text.Json.JsonException or UnauthorizedAccessException) { }
            return rig.Events.Last(e => e.name == "phase").p is { } p && (bool?)p["busy"] == false;
        }
        var ended = await Until(Ended, 150);
        var after = rig.Events.Skip(before).ToList();
        var plans = after.Where(e => e.name == "place" && e.p["steps"] is JsonArray { Count: > 0 }).Select(e => Steps(e.p)).Distinct().Where(s => s != plan).ToList();
        var said = string.Join(" | ", after.Where(e => e.name == "said").Select(e => (string?)e.p["text"]));
        var isRight = ended && AllThere && kept.Contains(words) == changesIt && (changesIt || plans.Count == 0);
        Note($"{(isRight ? "ok  " : "FAIL")} works «{words}» ended={ended} files={AllThere} inTask={kept.Contains(words)} kept={kept.Length} newPlans={plans.Count} said: {said}");
        Assert.True(isRight, said);
    }

    /// He says it instead of a yes: nothing is touched, and he asks again.
    [Theory]
    [InlineData("وصلت لفين؟", true)]
    [InlineData("هو إيه ده بقى", true)]
    [InlineData("خلي التقرير بالإنجليزي مش بالعربي", true)]
    [InlineData("تمام بس رتبهم من الأغلى للأرخص", true)]
    [InlineData("خلاص سيبك منها", false)]
    public async Task Live_WordsInsteadOfAYes(string words, bool asksAgain)
    {
        if (!Live) return;
        using var rig = Start(alone: false);
        int asked = 0, early = 0, worksBefore = 0;
        int Works() => rig.Events.Count(e => e.name == "activity" && ((string?)e.p["text"]) is { } t && (t.StartsWith("Read") || t.StartsWith("Look") || t.StartsWith("Write") || t.StartsWith("Find")));
        rig.Answer = (method, p) =>
        {
            if (method != "confirm") return null;
            if ((string?)p["text"] != "Start with this plan?") return new() { ["approved"] = true };
            if (++asked == 1) { worksBefore = Works(); rig.Submit(words, spoken: true); return new() { ["approved"] = false }; }
            if (asked == 2) early = Works() - worksBefore;
            return new() { ["approved"] = true };
        };
        rig.Submit(Task, spoken: true);
        var ended = await Until(() => asked > 0 && rig.Events.Last(e => e.name == "phase").p is { } p && (bool?)p["busy"] == false, 170);
        if (asked == 1) early = Works() - worksBefore;
        var said = string.Join(" | ", rig.Events.Where(e => e.name == "said").Select(e => (string?)e.p["text"]));
        var isRight = ended && early == 0 && (asksAgain ? asked >= 2 && AllThere : asked == 1 && !AllThere);
        Note($"{(isRight ? "ok  " : "FAIL")} plan  «{words}» ended={ended} asked={asked} workedBeforeYes={early} files={AllThere} plan: {Steps(rig.Events.LastOrDefault(e => e.name == "place" && e.p["steps"] is JsonArray { Count: > 0 }).p)} said: {said}");
        Assert.True(isRight, said);
    }

    private static int Reads(IEnumerable<(string name, JsonObject p)> events) => events.Count(e => e.name == "activity" && ((string?)e.p["text"])?.StartsWith("Read “inv") == true);

    /// The app died after he had read everything: what he read is still there.
    [Fact]
    public async Task Live_AfterARestartHeReadsNothingAgain()
    {
        if (!Live) return;
        int first;
        using (var rig = Start(alone: true))
        {
            rig.Submit(Task, spoken: true);
            // All of it read, and on its way to the model.
            Assert.True(await Until(() => Reads(rig.Events) >= 10 && rig.Events.Reverse().TakeWhile(e => !((string?)e.p["text"] ?? "").StartsWith("Read “inv")).Any(e => (string?)e.p["phase"] == "thinking"), 100), "he never read them");
            first = Reads(rig.Events);
        }
        var had = AllThere;
        using var next = Go(alone: false);
        await next.Next("place");
        next.Send("goOn");
        var ended = await Until(() => next.Events.LastOrDefault(e => e.name == "phase").p is { } p && (bool?)p["busy"] == false && next.Events.Any(e => e.name == "taskStarted"), 120);
        var again = Reads(next.Events);
        var isRight = ended && AllThere && again == 0;
        Note($"{(isRight ? "ok  " : "FAIL")} break readBefore={first} readAgain={again} ended={ended} files={AllThere} wereThereBefore={had}");
        Assert.True(isRight, $"{first} then {again}");
    }

    /// Work, a question, thanks, and then "save it": the work is what is kept, with its folders.
    [Fact]
    public async Task Live_TheWorkIsWhatIsSaved()
    {
        if (!Live) return;
        using var rig = Start(alone: true);
        await rig.Run(() => rig.Submit(Task, spoken: true), 150);
        await rig.Run(() => rig.Submit("مين أغلى مورد فيهم؟", spoken: true), 60);
        await rig.Run(() => rig.Submit("تمام، ماشي", spoken: true), 60);
        rig.Send("route", new() { ["id"] = 1, ["text"] = "احفظها باسم فواتير الشهر" });
        await Until(() => rig.Events.Any(e => e.name == "routines"), 60);
        var routine = rig.Events.LastOrDefault(e => e.name == "routines").p?["routines"]?[0];
        var task = (string?)routine?["task"] ?? "";
        var isRight = task.Contains(Path.GetFileName(folder)) && task.Contains("table.csv") && task.Contains("report.txt") && !task.Contains("مين");
        Note($"{(isRight ? "ok  " : "FAIL")} save  {routine?.ToJsonString(new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping })}");
        Assert.True(isRight, task);
    }
}
