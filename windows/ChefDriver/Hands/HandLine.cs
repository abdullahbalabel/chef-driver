using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json.Nodes;

namespace ChefDriver;

/// What a hand means is decided by `chef-hands`, a small process beside the engine with the same rules as on the Mac (HandCore, in Swift). One
/// line goes there and one comes back. It gets numbers and names and never a picture.
internal sealed class HandLine(string path) : IDisposable
{
    private Process? process;
    private readonly Lock gate = new();
    private readonly List<long> starts = [];
    private JsonObject? rules;
    private int last;
    private bool ended;
    /// Nothing was answered yet: right after the PC started, and with a virus scanner at work, the first line takes longer.
    private bool isNew;
    private readonly System.Collections.Concurrent.ConcurrentQueue<(string what, JsonObject? more)> told = [];
    /// It ended again and again, and nothing is asked any more.
    public bool IsOver { get; private set; }

    public static string? Find()
    {
        var beside = Path.Combine(AppContext.BaseDirectory, "engine", "chef-hands.exe");
        if (File.Exists(beside)) return beside;
        var custom = Environment.GetEnvironmentVariable("CHEF_HANDS");
        return !string.IsNullOrEmpty(custom) && File.Exists(custom) ? custom : null;
    }

    private void Begin()
    {
        starts.RemoveAll(s => Environment.TickCount64 - s > 60000);
        if (starts.Count >= 3) { IsOver = true; return; }
        starts.Add(Environment.TickCount64);
        var info = new ProcessStartInfo(path)
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetDirectoryName(path)!, RedirectStandardInput = true, RedirectStandardOutput = true,
            StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8,
        };
        process = Process.Start(info);
        isNew = true;
        if (process is null) { IsOver = true; return; }
        process.StandardInput.AutoFlush = false;
        // One that takes the place of another knows what was chosen.
        if (rules is not null) Send("rules", (JsonObject)rules.DeepClone());
    }

    /// Says something that needs no answer, and doesn't wait: for the thread of the windows. It comes before whatever is asked next.
    public void Tell(string what, JsonObject? more = null) { told.Enqueue((what, more)); Task.Run(() => { lock (gate) Pass(); }); }
    private void Pass() { while (told.TryDequeue(out var one)) Answer(one.what, one.more); }

    /// Asks and waits for the answer: a fraction of a millisecond. Null when there is none; the process is started again with the next question.
    public JsonObject? Ask(string what, JsonObject? more = null) { lock (gate) { Pass(); return Answer(what, more); } }

    private JsonObject? Answer(string what, JsonObject? more)
    {
        if (what == "rules" && more is not null) { rules ??= []; foreach (var (key, value) in more) rules[key] = value?.DeepClone(); }
        if (ended || IsOver) return null;
        // It begins when it is needed, and knows nothing yet that could be put away.
        if (process is null && what is "rules" or "reset" or "free") return null;
        try
        {
            if (process is null) { Begin(); if (process is null || IsOver) return null; }
            if (Send(what, more ?? []) is { } answer) return answer;
        }
        catch (Exception e) when (e is IOException or InvalidOperationException or AggregateException or System.Text.Json.JsonException or System.ComponentModel.Win32Exception) { }
        End();
        return null;
    }

    private JsonObject? Send(string what, JsonObject asked)
    {
        (asked["do"], asked["id"]) = (what, ++last);
        process!.StandardInput.Write(asked.ToJsonString() + "\n");
        process.StandardInput.Flush();
        var line = process.StandardOutput.ReadLineAsync();
        if (!line.Wait(isNew ? FirstAnswer : TimeSpan.FromSeconds(2)) || line.Result is not { } text || JsonNode.Parse(text) is not JsonObject answer || (int?)answer["id"] != last) return null;
        isNew = false;
        return answer;
    }

    internal static readonly TimeSpan FirstAnswer = TimeSpan.FromSeconds(10);

    private void End()
    {
        var old = process;
        process = null;
        if (old is null) return;
        try { if (!old.HasExited) old.Kill(); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
        old.Dispose();
    }

    /// The hand is off for a while: the process begins again when it is needed.
    public void Sleep() { lock (gate) End(); }

    public void Dispose() { lock (gate) { ended = true; End(); } }

    // What one picture showed

    public JsonObject? See(HandSeen seen, double width, bool busy, bool stops, double now, double clock)
    {
        var asked = new JsonObject
        {
            ["at"] = now, ["width"] = width, ["busy"] = busy, ["stops"] = stops,
            ["hands"] = new JsonArray([.. seen.Hands.Select(h => (JsonNode)new JsonArray([.. h.Select(p => p is { } s ? (JsonNode)new JsonArray(Math.Round(s.x, 5), Math.Round(s.y, 5)) : null)]))]),
        };
        if (seen.Face is { } face) asked["face"] = new JsonArray(face.x, face.y, face.width);
        if (seen.Head is { } head) (asked["turn"], asked["another"], asked["unsure"]) = (new JsonArray(head.pitch, head.yaw), head.another, head.unsure);
        if (seen.There is { } there) (asked["there"], asked["clock"]) = (there, clock);
        return Ask("see", asked);
    }
}
