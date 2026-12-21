using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json.Nodes;

namespace ChefDriver;

/// Runs `chef-engine` (the shared Swift brain) and speaks its line protocol. See docs/WINDOWS.md.
internal sealed class EngineClient : IDisposable
{
    /// Answers the engine's requests. Runs off the UI thread; an exception becomes the error the model reads.
    public required Func<string, JsonObject, Task<JsonObject>> Handler { get; init; }
    /// Events, in order, on a background thread.
    public required Action<string, JsonObject> Event { get; init; }
    /// The engine ended without being asked to.
    public Action<string>? Exited { get; init; }

    private Process? process;
    private readonly BlockingCollection<string> outbox = new();
    private volatile bool disposing;
    private readonly Queue<string> stderr = new();

    public static string? FindEngine()
    {
        var beside = Path.Combine(AppContext.BaseDirectory, "engine", "chef-engine.exe");
        if (File.Exists(beside)) return beside;
        var custom = Environment.GetEnvironmentVariable("CHEF_ENGINE");
        return !string.IsNullOrEmpty(custom) && File.Exists(custom) ? custom : null;
    }

    public void Start(string path)
    {
        var info = new ProcessStartInfo(path)
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetDirectoryName(path)!,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
        };
        process = Process.Start(info) ?? throw new InvalidOperationException("Couldn't start chef-engine.");
        new Thread(ReadLoop) { IsBackground = true, Name = "engine-out" }.Start();
        new Thread(WriteLoop) { IsBackground = true, Name = "engine-in" }.Start();
        process.ErrorDataReceived += (_, e) =>
        {
            if (e.Data is null) return;
            lock (stderr) { stderr.Enqueue(e.Data); while (stderr.Count > 20) stderr.Dequeue(); }
        };
        process.BeginErrorReadLine();
    }

    public void Send(string type, JsonObject? fields = null)
    {
        var message = fields is null ? new JsonObject() : (JsonObject)fields.DeepClone();
        message["type"] = type;
        Post(message);
    }

    private void Post(JsonObject message) { if (!outbox.IsAddingCompleted) try { outbox.Add(message.ToJsonString()); } catch (InvalidOperationException) { } }

    private void WriteLoop()
    {
        try
        {
            foreach (var line in outbox.GetConsumingEnumerable())
            {
                process!.StandardInput.Write(line + "\n");
                process.StandardInput.Flush();
            }
            process!.StandardInput.Close();
        }
        catch (IOException) { }
    }

    private void ReadLoop()
    {
        while (process!.StandardOutput.ReadLine() is { } line)
        {
            JsonObject? message;
            try { message = JsonNode.Parse(line) as JsonObject; } catch (System.Text.Json.JsonException) { continue; }
            if (message is null) continue;
            var fields = message["params"] as JsonObject ?? new JsonObject();
            if ((string?)message["type"] == "event") Event((string?)message["event"] ?? "", fields);
            else if ((string?)message["type"] == "call") _ = Answer((int)message["id"]!, (string?)message["method"] ?? "", fields);
        }
        if (disposing) return;
        process.WaitForExit(2000);
        string tail;
        lock (stderr) tail = string.Join("\n", stderr);
        Exited?.Invoke(tail);
    }

    private async Task Answer(int id, string method, JsonObject fields)
    {
        var reply = new JsonObject { ["type"] = "reply", ["id"] = id };
        try { reply["result"] = await Task.Run(() => Handler(method, fields)); }
        catch (Exception e) { reply["error"] = e is OperationCanceledException ? "cancelled" : e.Message; }
        Post(reply);
    }

    public void Dispose()
    {
        disposing = true;
        outbox.CompleteAdding(); // closes stdin; the engine stops its work and exits
        if (process is { } p && !p.WaitForExit(2500)) p.Kill(entireProcessTree: true);
    }
}
