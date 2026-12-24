using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Text;
using System.Text.Json.Nodes;
using Xunit;

namespace ChefDriver.Tests;

/// The door for other apps, on this PC only and with the secret.
public class ConnectorTests
{
    [Fact]
    public async Task OtherAppsAnswerAPlanOpenTheMicrophoneAndCloseTheCard()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-connector-tests-" + Environment.ProcessId));
        var free = new TcpListener(IPAddress.Loopback, 0);
        free.Start();
        var port = ((IPEndPoint)free.LocalEndpoint).Port;
        free.Stop();
        var (did, locked) = (new List<string>(), false);
        using var connector = new Connector
        {
            Submit = t => { did.Add(t); return Task.FromResult((1, (string?)null)); }, Stop = () => did.Add("stop"), Status = () => Task.FromResult(new JsonObject { ["state"] = "confirming", ["asks"] = "plan", ["ask_id"] = "3" }),
            // As the app does it: only the question that is open, and a yes only to a plan.
            Answer = (yes, id) => { if (id != "3") return Task.FromResult(false); did.Add(yes ? "yes" : "no"); return Task.FromResult(true); },
            Listen = () => Task.FromResult(!locked), CloseCard = () => Task.FromResult(did.Count == 0),
        };
        connector.Use(port);
        Assert.Null(connector.Problem);
        using var web = new HttpClient(new SocketsHttpHandler { UseProxy = false });
        async Task<(int, JsonObject)> Ask(string method, string path, string? body = null, bool withSecret = true)
        {
            using var request = new HttpRequestMessage(new(method), $"http://127.0.0.1:{port}{path}");
            if (withSecret) request.Headers.Authorization = new("Bearer", ConnectorToken.Current());
            if (body is not null) request.Content = new StringContent(body, Encoding.UTF8, "application/json");
            using var answer = await web.SendAsync(request);
            return ((int)answer.StatusCode, (JsonObject)JsonNode.Parse(await answer.Content.ReadAsStringAsync())!);
        }
        foreach (var path in new[] { "/v1/answer", "/v1/listen", "/v1/card/close" }) Assert.Equal(401, (await Ask("POST", path, "{}", withSecret: false)).Item1);
        Assert.True((bool?)(await Ask("POST", "/v1/card/close")).Item2["closed"]);
        foreach (var wrong in new[] { "", "{}", "[]", """{"answer":"yes"}""", """{"answer":true,"ask_id":"3"}""", """{"answer":"maybe","ask_id":"3"}""", """{"answer":"yes","ask_id":3}""" }) Assert.Equal(400, (await Ask("POST", "/v1/answer", wrong)).Item1);
        Assert.Equal(409, (await Ask("POST", "/v1/answer", """{"answer":"yes","ask_id":"2"}""")).Item1); // the question before
        Assert.Empty(did);
        Assert.Equal(200, (await Ask("POST", "/v1/answer", """{"answer":"yes","ask_id":"3"}""")).Item1);
        Assert.Equal(200, (await Ask("POST", "/v1/answer", """{"answer":"no","ask_id":"3"}""")).Item1);
        Assert.Equal(["yes", "no"], did);
        Assert.False((bool?)(await Ask("POST", "/v1/card/close")).Item2["closed"]);
        Assert.Equal(200, (await Ask("POST", "/v1/listen")).Item1);
        locked = true;
        Assert.Equal(409, (await Ask("POST", "/v1/listen")).Item1);
        Assert.Equal("3", (string?)(await Ask("GET", "/v1/status")).Item2["ask_id"]);
        var all = (await Ask("GET", "/v1/manifest")).Item2["endpoints"]!.AsArray().Select(e => (string)e!["path"]!).ToList();
        Assert.Equal(["/v1/tasks", "/v1/status", "/v1/stop", "/v1/answer", "/v1/listen", "/v1/card/close"], all);
        Assert.Equal(404, (await Ask("GET", "/v1/answer")).Item1);
    }
}
