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
            var text = Replies.TryDequeue(out var reply) ? reply : "done\n";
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
    private readonly TaskCompletionSource finished = new();
    private bool working;

    public Rig(string key = "")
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
        engine.Send("configure", new() { ["provider"] = "lmstudio", ["model"] = "test", ["baseURL"] = Model.Url + "/v1", ["apiKey"] = key, ["screenshots"] = "never", ["instantCommands"] = false });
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

    public async Task Run(string task)
    {
        engine.Send("submit", new() { ["text"] = task });
        try { await finished.Task.WaitAsync(TimeSpan.FromSeconds(12)); }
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
}
