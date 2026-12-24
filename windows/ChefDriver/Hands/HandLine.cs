using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json.Nodes;

namespace ChefDriver;

/// What a hand means is decided by `chef-hands`, a small process beside the engine with the same rules as on the Mac (HandCore, in Swift). One
/// line goes there and one comes back. It gets numbers and names and never a picture.
internal sealed class HandLine : IDisposable
{
    private readonly Process process;
    private readonly Lock gate = new();
    private int last;
    public bool IsOver { get; private set; }

    public static string? Find()
    {
        var beside = Path.Combine(AppContext.BaseDirectory, "engine", "chef-hands.exe");
        if (File.Exists(beside)) return beside;
        var custom = Environment.GetEnvironmentVariable("CHEF_HANDS");
        return !string.IsNullOrEmpty(custom) && File.Exists(custom) ? custom : null;
    }

    public HandLine(string path)
    {
        var info = new ProcessStartInfo(path)
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetDirectoryName(path)!, RedirectStandardInput = true, RedirectStandardOutput = true,
            StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8,
        };
        process = Process.Start(info) ?? throw new InvalidOperationException("Couldn't start chef-hands.");
        process.StandardInput.AutoFlush = false;
    }

    /// Asks and waits for the answer: a fraction of a millisecond. Null once the process is gone or hangs; then this one is over.
    public JsonObject? Ask(string what, JsonObject? more = null)
    {
        lock (gate)
        {
            if (IsOver) return null;
            var asked = more ?? [];
            (asked["do"], asked["id"]) = (what, ++last);
            try
            {
                process.StandardInput.Write(asked.ToJsonString() + "\n");
                process.StandardInput.Flush();
                var line = process.StandardOutput.ReadLineAsync();
                if (line.Wait(TimeSpan.FromSeconds(2)) && line.Result is { } text && JsonNode.Parse(text) is JsonObject answer && (int?)answer["id"] == last) return answer;
            }
            catch (Exception e) when (e is IOException or InvalidOperationException or AggregateException or System.Text.Json.JsonException or ObjectDisposedException) { }
            End();
            return null;
        }
    }

    private void End()
    {
        IsOver = true;
        try { if (!process.HasExited) process.Kill(); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
        process.Dispose();
    }

    public void Dispose() { lock (gate) if (!IsOver) End(); }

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
