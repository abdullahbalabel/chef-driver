using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace ChefDriver;

// The connector lets another app (OpenBot, Claude Code or any tool that speaks MCP or plain HTTP) hand Chef a task and
// read how it went: the same door, addresses and answers as on the Mac. It is off until the user turns it on in
// Settings > Connections, listens on this PC only (127.0.0.1), and answers only requests with the secret token.

/// The secret other apps must send. It lives in a file only this user can read; Settings copies it but never shows it.
internal static class ConnectorToken
{
    public static string FilePath => Path.Combine(SettingsStore.Folder, "connector-token");

    public static string Current()
    {
        try { if (File.ReadAllText(FilePath).Trim() is { Length: >= 32 } token) return token; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return Renew();
    }

    public static string Renew()
    {
        var token = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(32));
        Directory.CreateDirectory(SettingsStore.Folder);
        var rules = new FileSecurity();
        rules.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
        rules.AddAccessRule(new(WindowsIdentity.GetCurrent().User!, FileSystemRights.FullControl, AccessControlType.Allow));
        File.Delete(FilePath);
        using var file = new FileInfo(FilePath).Create(FileMode.CreateNew, FileSystemRights.FullControl, FileShare.None, 256, FileOptions.None, rules);
        file.Write(Encoding.ASCII.GetBytes(token));
        return token;
    }

    public static bool Matches(string candidate) => CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(Current()), Encoding.UTF8.GetBytes(candidate));

    /// Copies it, and keeps it out of the clipboard history and the cloud clipboard.
    public static void Copy()
    {
        var data = new System.Windows.DataObject();
        data.SetText(Current());
        foreach (var format in new[] { "ExcludeClipboardContentFromMonitorProcessing", "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard" }) data.SetData(format, new MemoryStream(new byte[4]));
        System.Windows.Clipboard.SetDataObject(data, true);
    }
}

internal sealed class Connector : IDisposable
{
    /// Arabic and other letters as they are.
    internal static readonly JsonSerializerOptions Plain = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    /// Starts a task and gives its number, or says why not.
    public required Func<string, Task<(int id, string? refusal)>> Submit { get; init; }
    public required Func<Task<JsonObject>> Status { get; init; }
    public required Action Stop { get; init; }
    /// A yes or no to the question with this number. False: it isn't there any more, or only the user may say this.
    public Func<bool, string, Task<bool>> Answer { get; init; } = (_, _) => Task.FromResult(false);
    /// Opens his microphone, as a click on it does. False while the PC is locked.
    public Func<Task<bool>> Listen { get; init; } = () => Task.FromResult(false);
    /// Takes the answer card off the screen. False when there is none.
    public Func<Task<bool>> CloseCard { get; init; } = () => Task.FromResult(false);
    public string? Problem { get; private set; }
    public int? Port { get; private set; }
    private TcpListener? door;

    /// Opens, moves or closes the door.
    public void Use(int? port)
    {
        if (port == Port && Problem is null) return;
        door?.Stop();
        (door, Port, Problem) = (null, port, null);
        if (port is not { } number) return;
        try
        {
            door = new TcpListener(IPAddress.Loopback, number) { ExclusiveAddressUse = true };
            door.Start();
            ConnectorToken.Current(); // the file has to be there for the first app that reads it
            _ = Accept(door);
        }
        catch (Exception e) when (e is SocketException or ArgumentOutOfRangeException) { (door, Problem) = (null, L("Another app uses this port. Choose a different number.", "فيه برنامج تاني بيستخدم الرقم ده. اختار رقم غيره.")); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { door?.Stop(); (door, Problem) = (null, L("The secret token could not be saved: ", "ما عرفتش أحفظ الكود السري: ") + e.Message); }
    }

    public void Dispose() => door?.Stop();

    private async Task Accept(TcpListener listener)
    {
        while (true)
        {
            TcpClient client;
            try { client = await listener.AcceptTcpClientAsync(); }
            catch (Exception e) when (e is SocketException or ObjectDisposedException or InvalidOperationException) { return; }
            _ = Task.Run(async () =>
            {
                using (client)
                    try
                    {
                        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(20));
                        await Serve(client.GetStream(), limit.Token);
                    }
                    catch (Exception e) when (e is IOException or OperationCanceledException or SocketException) { }
            });
        }
    }

    internal async Task Serve(Stream stream, CancellationToken cancel)
    {
        var data = new MemoryStream();
        var piece = new byte[16384];
        int head;
        while ((head = data.GetBuffer().AsSpan(0, (int)data.Length).IndexOf("\r\n\r\n"u8)) < 0)
        {
            var n = await stream.ReadAsync(piece, cancel);
            if (n == 0) return;
            data.Write(piece, 0, n);
            if (data.Length > 65536) { await Reply(stream, 413, Error("request too large"), cancel); return; }
        }
        var lines = Encoding.UTF8.GetString(data.GetBuffer(), 0, head).Split("\r\n");
        var first = lines[0].Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in lines.Skip(1)) if (line.IndexOf(':') is > 0 and var colon) headers[line[..colon]] = line[(colon + 1)..].Trim();
        if (first.Length < 2 || !int.TryParse(headers.GetValueOrDefault("content-length", "0"), out var length) || length < 0) { await Reply(stream, 400, Error("bad request"), cancel); return; }
        if (length > 262_144) { await Reply(stream, 413, Error("request too large"), cancel); return; }
        // Before anything else is read: only a request addressed to this PC, with the secret, is answered (web pages and
        // rebinding tricks can't send the secret).
        var host = headers.GetValueOrDefault("host", "").Split(':')[0].ToLowerInvariant();
        if (host is not ("127.0.0.1" or "localhost")) { await Reply(stream, 403, Error("forbidden"), cancel); return; }
        if (headers.GetValueOrDefault("authorization", "") is not ['B', 'e', 'a', 'r', 'e', 'r', ' ', .. var secret] || !ConnectorToken.Matches(secret)) { await Reply(stream, 401, Error("missing or wrong token"), cancel); return; }
        while (data.Length < head + 4 + length)
        {
            var n = await stream.ReadAsync(piece, cancel);
            if (n == 0) return;
            data.Write(piece, 0, n);
        }
        var (status, answer) = await Handle(first[0], first[1].Split('?')[0], Encoding.UTF8.GetString(data.GetBuffer(), head + 4, length));
        await Reply(stream, status, answer, cancel);
    }

    private async Task<(int, JsonObject)> Handle(string method, string path, string body)
    {
        switch (method, path)
        {
            case ("GET", "/v1/status"): return (200, await Status());
            case ("GET", "/v1/manifest"): return (200, Manifest());
            case ("POST", "/v1/stop"): Stop(); return (200, new() { ["stopped"] = true });
            case ("POST", "/v1/tasks"):
                string? task = null;
                try { task = (JsonNode.Parse(body) as JsonObject)?["task"] is JsonValue v && v.TryGetValue<string>(out var text) ? text.Trim() : null; } catch (JsonException) { }
                if (string.IsNullOrEmpty(task)) return (400, Error("send JSON like {\"task\": \"open Edge\"}"));
                var (id, refusal) = await Submit(task);
                return refusal is null ? (202, new() { ["accepted"] = true, ["task_id"] = id }) : (409, new() { ["accepted"] = false, ["error"] = refusal });
            case ("POST", "/v1/answer"):
                var (yes, question) = ((string?)null, (string?)null);
                try { if (JsonNode.Parse(body) is JsonObject given) (yes, question) = (Text(given["answer"]), Text(given["ask_id"])); } catch (JsonException) { }
                if (yes is not ("yes" or "no") || question is null) return (400, Error("send JSON like {\"answer\": \"yes\", \"ask_id\": \"…\"}"));
                return await Answer(yes == "yes", question) ? (200, new() { ["answered"] = true }) : (409, new() { ["answered"] = false, ["error"] = "there is no plan to agree to; a risky step is answered by the user on the PC" });
            case ("POST", "/v1/listen"): return await Listen() ? (200, new() { ["listening"] = true }) : (409, new() { ["listening"] = false, ["error"] = "the PC is locked, or its microphone can't be used" });
            case ("POST", "/v1/card/close"): return (200, new() { ["closed"] = await CloseCard() });
            default: return (404, Error("unknown endpoint"));
        }
    }

    private static string? Text(JsonNode? node) => node is JsonValue v && v.TryGetValue<string>(out var text) ? text : null;
    private static JsonObject Error(string text) => new() { ["error"] = text };

    private static JsonObject Manifest() => new()
    {
        ["name"] = "Chef Driver",
        ["description"] = "Operates this PC's apps on request (open, click, type, read the screen). One task at a time.",
        ["auth"] = "Authorization: Bearer <token> (copy it in Settings > Connections)",
        ["endpoints"] = new JsonArray(
            new JsonObject { ["method"] = "POST", ["path"] = "/v1/tasks", ["body"] = "{\"task\": \"plain-language instruction\"}", ["returns"] = "202 {task_id}, or 409 when busy" },
            new JsonObject { ["method"] = "GET", ["path"] = "/v1/status", ["returns"] = "{state, busy, task_id, task, reply, error, now, listens, asks, ask_id}; state is idle, starting, thinking, acting, confirming, paused or error; now is the running task; listens is awake or name while the microphone is on; asks is plan (see /v1/answer), risk or value (only the user answers those, on the PC)" },
            new JsonObject { ["method"] = "POST", ["path"] = "/v1/stop", ["returns"] = "stops the current task" },
            new JsonObject { ["method"] = "POST", ["path"] = "/v1/answer", ["body"] = "{\"answer\": \"yes\", \"ask_id\": \"from the status\"}", ["returns"] = "starts or drops the plan he asks about; a risky step can only be answered with no; 409 otherwise" },
            new JsonObject { ["method"] = "POST", ["path"] = "/v1/listen", ["returns"] = "opens the microphone, as a click on it does; it closes again when nothing is said" },
            new JsonObject { ["method"] = "POST", ["path"] = "/v1/card/close", ["returns"] = "takes the answer card off the screen" }),
        ["mcp"] = "Run `ChefDriver.exe --mcp-stdio` as an MCP server to use the same three actions as tools: run_task, get_status, stop_task.",
        ["notes"] = "Risky steps (sending, paying, deleting) still ask the user for approval on the PC.",
    };

    private static async Task Reply(Stream stream, int status, JsonObject answer, CancellationToken cancel)
    {
        var body = Encoding.UTF8.GetBytes(answer.ToJsonString(Plain));
        var head = $"HTTP/1.1 {status} {(HttpStatusCode)status}\r\nContent-Type: application/json\r\nContent-Length: {body.Length}\r\nConnection: close\r\n\r\n";
        await stream.WriteAsync((byte[])[.. Encoding.ASCII.GetBytes(head), .. body], cancel);
        await stream.FlushAsync(cancel);
    }
}

/// `ChefDriver.exe --mcp-stdio`: the Model Context Protocol on stdin and stdout, so that an app that speaks it can use
/// Chef as a tool. It only forwards to the running app's connector (same token, same safety rules).
internal static class ConnectorMcp
{
    private static readonly HttpClient http = new(new SocketsHttpHandler { UseProxy = false }) { Timeout = TimeSpan.FromSeconds(15) };

    private static JsonArray Tools() =>
    [
        Tool("run_task", "Ask Chef Driver to do something on the user's PC (open apps, click, type, read the screen) and wait for the result. One task at a time. Risky steps still need the user's approval on the PC.",
            new() { ["task"] = new JsonObject { ["type"] = "string", ["description"] = "The instruction in plain language" }, ["wait_seconds"] = new JsonObject { ["type"] = "number", ["description"] = "How long to wait for the result (default 120)" } }, "task"),
        Tool("get_status", "Shows whether Chef Driver is idle or busy and the last reply.", []),
        Tool("stop_task", "Stops the task Chef Driver is working on.", []),
    ];

    private static JsonObject Tool(string name, string description, JsonObject properties, params string[] required) => new()
    { ["name"] = name, ["description"] = description, ["inputSchema"] = new JsonObject { ["type"] = "object", ["properties"] = properties, ["required"] = new JsonArray(required.Select(r => (JsonNode)r!).ToArray()) } };

    public static async Task<int> Run()
    {
        using var input = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
        using var output = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush = true, NewLine = "\n" };
        while (await input.ReadLineAsync() is { } line)
        {
            JsonObject? message = null;
            try { message = JsonNode.Parse(line) as JsonObject; } catch (JsonException) { }
            if (message?["id"] is not { } id) continue; // notifications need no answer
            var answer = new JsonObject { ["jsonrpc"] = "2.0", ["id"] = id.DeepClone() };
            var p = message["params"] as JsonObject;
            switch ((string?)message["method"])
            {
                case "initialize":
                    answer["result"] = new JsonObject
                    {
                        ["protocolVersion"] = (string?)p?["protocolVersion"] ?? "2024-11-05", ["capabilities"] = new JsonObject { ["tools"] = new JsonObject() },
                        ["serverInfo"] = new JsonObject { ["name"] = "chef-driver", ["version"] = typeof(ConnectorMcp).Assembly.GetName().Version?.ToString(3) ?? "0" },
                    };
                    break;
                case "ping": answer["result"] = new JsonObject(); break;
                case "tools/list": answer["result"] = new JsonObject { ["tools"] = Tools() }; break;
                case "tools/call":
                    var (text, failed) = await Call((string?)p?["name"], p?["arguments"] as JsonObject ?? []);
                    answer["result"] = new JsonObject { ["content"] = new JsonArray(new JsonObject { ["type"] = "text", ["text"] = text }), ["isError"] = failed };
                    break;
                default: answer["error"] = new JsonObject { ["code"] = -32601, ["message"] = "method not found" }; break;
            }
            await output.WriteLineAsync(answer.ToJsonString(Connector.Plain));
        }
        return 0;
    }

    private static async Task<(string text, bool failed)> Call(string? name, JsonObject arguments)
    {
        switch (name)
        {
            case "get_status": return await Request("GET", "/v1/status");
            case "stop_task": return await Request("POST", "/v1/stop", "{}");
            case "run_task":
                if (arguments["task"] is not JsonValue v || !v.TryGetValue<string>(out var task) || task.Length == 0) return ("task is required", true);
                var started = await Request("POST", "/v1/tasks", new JsonObject { ["task"] = task }.ToJsonString());
                if (started.failed) return started;
                var seconds = arguments["wait_seconds"] is JsonValue w && w.TryGetValue<double>(out var asked) ? Math.Clamp(asked, 5, 600) : 120;
                for (var end = DateTime.UtcNow.AddSeconds(seconds); DateTime.UtcNow < end; await Task.Delay(700))
                {
                    var (text, failed) = await Request("GET", "/v1/status");
                    if (failed) return (text, true);
                    var status = JsonNode.Parse(text)!;
                    if ((bool?)status["busy"] != false) continue;
                    var error = (string?)status["error"];
                    return ((string?)status["reply"] is { Length: > 0 } reply ? reply : error ?? "Done.", error is not null);
                }
                return ("Still working after the wait time. Ask again with get_status.", false);
            default: return ($"unknown tool {name}", true);
        }
    }

    private static async Task<(string text, bool failed)> Request(string method, string path, string? body = null)
    {
        try
        {
            using var request = new HttpRequestMessage(new(method), $"http://127.0.0.1:{SettingsStore.Load().ConnectorPort}{path}");
            request.Headers.Authorization = new("Bearer", ConnectorToken.Current());
            if (body is not null) request.Content = new StringContent(body, Encoding.UTF8, "application/json");
            using var response = await http.SendAsync(request);
            return (await response.Content.ReadAsStringAsync(), !response.IsSuccessStatusCode);
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { return ("Chef Driver can't be reached. Open the app and turn on Settings > Connections > Let other apps send tasks.", true); }
    }
}
