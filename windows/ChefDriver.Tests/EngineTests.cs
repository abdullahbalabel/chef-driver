using System.IO;
using System.Collections.Concurrent;
using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Xunit;

namespace ChefDriver.Tests;

/// A stand-in model server: answers each chat request with the next line of commands.
internal sealed class FakeModel : IDisposable
{
    private readonly HttpListener listener = new();
    public readonly ConcurrentQueue<string> Replies = new();
    public readonly ConcurrentQueue<(string path, string? authorization, string body)> Requests = new();
    public string? RedirectTo;
    /// Answers by what is asked, for several agents at once; null: the server is gone.
    public Func<string, string?>? ReplyTo;
    public string Url { get; }

    public FakeModel()
    {
        for (var port = Random.Shared.Next(20000, 40000); ; port++)
            try { Url = $"http://127.0.0.1:{port}"; listener.Prefixes.Clear(); listener.Prefixes.Add(Url + "/"); listener.Start(); break; } catch (HttpListenerException) { }
        _ = Task.Run(Serve);
    }

    private async Task Serve()
    {
        while (listener.IsListening)
        {
            HttpListenerContext c;
            try { c = await listener.GetContextAsync(); } catch (Exception e) when (e is HttpListenerException or ObjectDisposedException) { return; }
            var body = await new StreamReader(c.Request.InputStream).ReadToEndAsync();
            Requests.Enqueue((c.Request.Url!.AbsolutePath, c.Request.Headers["Authorization"], body));
            if (RedirectTo is not null)
            {
                c.Response.StatusCode = 307;
                c.Response.RedirectLocation = RedirectTo + c.Request.Url.AbsolutePath;
                c.Response.Close();
                continue;
            }
            if (c.Request.HttpMethod == "HEAD") { c.Response.Close(); continue; } // the engine opens the connection early
            c.Response.ContentType = "text/event-stream";
            var text = ReplyTo is not null ? ReplyTo(body) : Replies.TryDequeue(out var reply) ? reply : "done\n";
            if (text is null) { c.Response.StatusCode = 503; c.Response.Close(); continue; }
            foreach (var chunk in text.Chunk(7))
            {
                var delta = new JsonObject { ["choices"] = new JsonArray(new JsonObject { ["index"] = 0, ["delta"] = new JsonObject { ["content"] = new string(chunk) } }) };
                await c.Response.OutputStream.WriteAsync(Encoding.UTF8.GetBytes($"data: {delta.ToJsonString()}\n\n"));
            }
            await c.Response.OutputStream.WriteAsync(Encoding.UTF8.GetBytes("data: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"));
            c.Response.Close();
        }
    }

    public void Dispose() => listener.Close();
}

/// Drives the real chef-engine.exe with a pretend desktop.
internal sealed class Rig : IDisposable
{
    public readonly FakeModel Model = new();
    public readonly ConcurrentQueue<(string method, JsonObject p)> Calls = new();
    public readonly ConcurrentQueue<(string name, JsonObject p)> Events = new();
    public Func<string, JsonObject, JsonObject?> Answer = (_, _) => null;
    private readonly EngineClient engine;
    private TaskCompletionSource finished = new();
    private bool working;

    public void Send(string type, JsonObject? p = null) => engine.Send(type, p);

    public Rig(string key = "", JsonObject? more = null)
    {
        engine = new EngineClient
        {
            Handler = (method, p) => { Calls.Enqueue((method, p)); return Task.FromResult(Answer(method, p) ?? Default(method)); },
            Event = (name, p) =>
            {
                Events.Enqueue((name, p));
                if (name != "phase") return;
                if ((bool)p["busy"]!) working = true;
                else if (working) finished.TrySetResult();
            },
        };
        engine.Start(EngineClient.FindEngine() ?? throw new InvalidOperationException("Set CHEF_ENGINE to chef-engine.exe (see docs/WINDOWS.md)."));
        var settings = new JsonObject { ["provider"] = "lmstudio", ["model"] = "test", ["baseURL"] = Model.Url + "/v1", ["apiKey"] = key, ["screenshots"] = "never", ["instantCommands"] = false };
        foreach (var (name, value) in more ?? []) settings[name] = value?.DeepClone();
        engine.Send("configure", settings);
    }

    private static JsonObject Default(string method) => method switch
    {
        "observe" => (JsonObject)JsonNode.Parse("""
            {"app":"Notes","bundle":"win.notes","pid":5,"title":"Página ١","display":[0,0,1920,1080],"cursor":[5,5],"accessible":true,"canCapture":true,"running":["Notes"],
             "elements":[{"id":1,"role":"AXButton","label":"Open","frame":[100,100,80,30]},{"id":2,"role":"AXTextArea","label":"Text","frame":[100,200,400,300],"focused":true}]}
            """)!,
        "resolve" => new() { ["found"] = true, ["point"] = new JsonArray(140, 115), ["role"] = "AXButton", ["label"] = "Open", ["enabled"] = true },
        "focusedField" => new() { ["role"] = "AXTextArea", ["secure"] = false, ["token"] = "t" },
        _ => new(),
    };

    public void Talk(string what, JsonObject? more = null) { more ??= []; more["what"] = what; engine.Send("talk", more); }

    public async Task<JsonObject> Next(string name, int skip = 0)
    {
        for (var i = 0; i < 600; i++) { if (Events.Where(e => e.name == name).Skip(skip).Select(e => e.p).FirstOrDefault() is { } found) return found; await Task.Delay(10); }
        throw new TimeoutException($"no {name}");
    }

    public void Submit(string task, bool spoken = false) => engine.Send("submit", new() { ["text"] = task, ["voice"] = spoken });

    public void Configure(JsonObject settings) => engine.Send("configure", settings);

    public async Task Run(string task, int seconds = 12)
    {
        await Run(() => engine.Send("submit", new() { ["text"] = task }), seconds);
    }

    /// Starts something and waits until he is done with it.
    public async Task Run(Action start, int seconds = 12)
    {
        (finished, working) = (new(), false);
        start();
        try { await finished.Task.WaitAsync(TimeSpan.FromSeconds(seconds)); }
        catch (TimeoutException)
        {
            throw new TimeoutException("The task didn't end. Events: " + string.Join("\n", Events.Where(e => e.name != "providers").Select(e => e.name + " " + e.p.ToJsonString()))
                + "\nCalls: " + string.Join(" ", Methods) + "\nRequests: " + Model.Requests.Count);
        }
        await Task.Delay(300);
    }

    public IEnumerable<string> Methods => Calls.Select(c => c.method);
    public void Dispose() { engine.Dispose(); Model.Dispose(); }
}

public class EngineTests
{
    [Fact]
    public async Task RunsATaskOnTheDesktop()
    {
        using var rig = new Rig();
        rig.Model.Replies.Enqueue("click #1\ntype \"مرحبا, world\"\nsay \"تمام\"\ndone\n");
        await rig.Run("write hello");
        Assert.Contains("click", rig.Methods);
        Assert.Equal("مرحبا, world", (string?)rig.Calls.First(c => c.method == "type").p["text"]);
        Assert.Contains(rig.Events, e => e.name == "said" && (string?)e.p["text"] == "تمام");
        var body = rig.Model.Requests.First(r => r.body.Length > 0).body;
        Assert.Contains("Windows PC", body);
        Assert.Contains("write hello", body);
    }

    [Fact]
    public async Task ANoToAQuestionStopsTheClick()
    {
        using var rig = new Rig();
        rig.Answer = (method, _) => method == "confirm" ? new() { ["approved"] = false } : null;
        rig.Model.Replies.Enqueue("confirm \"Send it?\"\nclick #1\ndone\n");
        await rig.Run("send it");
        Assert.Contains("confirm", rig.Methods);
        Assert.DoesNotContain("click", rig.Methods);
    }

    [Fact]
    public async Task RiskyButtonIsAskedAboutEvenWhenTheModelForgets()
    {
        using var rig = new Rig();
        rig.Answer = (method, _) => method switch
        {
            "observe" => (JsonObject)JsonNode.Parse("""{"app":"Mail","bundle":"win.olk","pid":5,"display":[0,0,1920,1080],"accessible":true,"elements":[{"id":1,"role":"AXButton","label":"Send","frame":[100,100,80,30]}]}""")!,
            "resolve" => new() { ["found"] = true, ["point"] = new JsonArray(1, 1), ["role"] = "AXButton", ["label"] = "Send", ["enabled"] = true },
            "confirm" => new() { ["approved"] = false }, _ => null,
        };
        rig.Model.Replies.Enqueue("click #1\ndone\n");
        await rig.Run("finish the mail");
        Assert.Contains("confirm", rig.Methods);
        Assert.DoesNotContain("click", rig.Methods);
    }

    [Fact]
    public async Task TheKeyIsNeverSentToAnotherServer()
    {
        using var rig = new Rig(key: "test-key");
        using var other = new FakeModel();
        rig.Model.RedirectTo = other.Url;
        await rig.Run("hello");
        Assert.Contains(rig.Model.Requests, r => r.authorization == "Bearer test-key");
        Assert.Empty(other.Requests);
        Assert.Contains(rig.Events, e => e.p.ToJsonString().Contains("redirected"));
    }

    [Fact]
    public async Task AConversationGoesThroughTheRealEngine()
    {
        using var rig = new Rig();
        rig.Talk("mode", new() { ["always"] = true });
        rig.Talk("head", new() { ["id"] = 1, ["text"] = "الشيف قال" });
        rig.Talk("head", new() { ["id"] = 2, ["text"] = "يشيف افتح" });
        Assert.False((bool)(await rig.Next("named"))["called"]!);
        Assert.True((bool)(await rig.Next("named", 1))["called"]!);
        rig.Talk("heard", new() { ["id"] = 5, ["text"] = "يشيف افتح الإكسل", ["called"] = true });
        var order = await rig.Next("order");
        Assert.Equal(5, (int)order["id"]!); // the app knows by it which of the things that were heard this answers
        rig.Talk("heard", new() { ["id"] = 6, ["text"] = "يا شيف استنى" });
        Assert.Equal("wait", (string?)(await rig.Next("order", 1))["told"]);
        Assert.Equal(("ask", "افتح الإكسل"), ((string?)order["order"], (string?)order["text"]));
        rig.Talk("asks", new() { ["id"] = 7, ["text"] = "Delete “a.txt”?" });
        var word = (string)(await rig.Next("approval"))["arabic"]!;
        rig.Talk("heard", new() { ["text"] = "أيوه" });
        Assert.Equal("tryAgain", (string?)(await rig.Next("order", 2))["order"]);
        rig.Talk("heard", new() { ["text"] = word });
        Assert.Equal("approve", (string?)(await rig.Next("order", 3))["order"]);
        Assert.DoesNotContain(rig.Model.Requests, r => r.body.Length > 0); // nothing of it went to a model
    }

    [Fact]
    public async Task CalledWhileHeWorksHeStopsAndGoesOnWithTheNewPlan()
    {
        using var rig = new Rig();
        rig.Model.Replies.Enqueue("click #1\nwait 4000\ntype \"April\"\ndone\n");
        rig.Model.Replies.Enqueue("type \"March\"\ndone\n");
        rig.Submit("write April");
        for (var i = 0; i < 500 && !rig.Methods.Contains("click"); i++) await Task.Delay(10);
        rig.Talk("hold");
        for (var i = 0; i < 200 && !rig.Events.Any(e => (string?)e.p["phase"] == "paused"); i++) await Task.Delay(10);
        await Task.Delay(400);
        Assert.DoesNotContain("type", rig.Methods);
        rig.Submit("make it March", spoken: true);
        for (var i = 0; i < 800 && !rig.Methods.Contains("type"); i++) await Task.Delay(10);
        Assert.Equal(["March"], rig.Calls.Where(c => c.method == "type").Select(c => (string?)c.p["text"]));
        Assert.Contains(rig.Model.Requests, r => r.body.Contains("Keep what is already done"));
        Assert.Single(rig.Calls, c => c.method == "click");
    }

    [Fact]
    public async Task WorksOnFilesWithoutTheMouse()
    {
        var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "chef-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        try
        {
            using var rig = new Rig();
            rig.Answer = (method, _) => method == "confirm" ? new() { ["approved"] = false } : null;
            var at = folder.Replace('\\', '/');
            rig.Model.Replies.Enqueue($"file write \"{at}/a.txt\" \"سطر\\nline\"\nfile read \"{at}/a.txt\"\n");
            rig.Model.Replies.Enqueue($"file trash \"{at}/a.txt\"\ndone\n");
            await rig.Run("note it");
            Assert.Equal("سطر\nline", File.ReadAllText(Path.Combine(folder, "a.txt")));
            Assert.Contains(rig.Model.Requests, r => r.body.Contains("  | line"));
            Assert.Contains("confirm", rig.Methods);
            Assert.DoesNotContain("trash", rig.Methods);
            Assert.DoesNotContain("click", rig.Methods);
        }
        finally { Directory.Delete(folder, true); }
    }

    /// With CHEF_LIVE=1: a real model (Claude Code, Haiku) on real files, with a pretend screen. Does it take the short way?
    [Theory]
    [InlineData("في فولدر {0} فيه ملف إكسل اسمه costs. اجمع عمود Cost واكتب المجموع في ملف نصي جديد اسمه total.txt في نفس الفولدر")]
    [InlineData("In the Excel file costs in the folder {0}, add a row for Pens with cost 7, then write total.txt next to it with the new sum of Cost")]
    public async Task ARealModelTakesTheShortWay(string task)
    {
        if (Environment.GetEnvironmentVariable("CHEF_LIVE") != "1") return;
        var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "chef-live-" + Guid.NewGuid().ToString("N")[..8]);
        Directory.CreateDirectory(folder);
        try
        {
            await DirectFiles.Handle("writeCells", new() { ["path"] = Path.Combine(folder, "costs.xlsx"), ["at"] = "A1", ["text"] = "Item\tCost\nPaper\t12\nInk\t30" });
            using var rig = new Rig();
            rig.Configure(new() { ["provider"] = "claude", ["model"] = "haiku", ["screenshots"] = "never" });
            rig.Answer = (method, p) => method == "confirm" ? new() { ["approved"] = true } : method is "readCells" or "writeCells" or "documentText" ? DirectFiles.Handle(method, p).GetAwaiter().GetResult() : null;
            await rig.Run(string.Format(task, folder.Replace('\\', '/')), 90);
            var calls = string.Join(" ", rig.Methods);
            Assert.True(File.Exists(Path.Combine(folder, "total.txt")), calls + "\n" + string.Join("\n", rig.Events.Where(e => e.name != "providers").Select(e => e.p.ToJsonString())));
            Assert.Contains(task.Contains("Pens") ? "49" : "42", File.ReadAllText(Path.Combine(folder, "total.txt")));
            Assert.DoesNotContain(rig.Methods, m => m is "click" or "type" or "press" or "open");
        }
        finally { Directory.Delete(folder, true); }
    }
}
