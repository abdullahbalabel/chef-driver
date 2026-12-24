using System.Globalization;
using System.IO;
using System.Text;
using System.Text.Json.Nodes;

namespace ChefDriver;

/// How often each gesture came, and which of them were wrong. Times and names only: no pictures and no words.
internal sealed class HandDiary
{
    public static string Folder => Path.Combine(SettingsStore.Folder, "Hands");
    private static string File_ => Path.Combine(Folder, "diary.jsonl");
    public Dictionary<string, int> Today { get; private set; } = [];
    public string? Last { get; private set; }
    private string day = "";
    private int added;
    private static string Now => DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture);

    public HandDiary()
    {
        Roll();
        Shorten();
        try
        {
            foreach (var line in File.ReadLines(File_))
                if (JsonNode.Parse(line) is JsonObject one && ((string?)one["at"])?.StartsWith(day, StringComparison.Ordinal) == true && (string?)one["what"] is { } what) Today[what] = Today.GetValueOrDefault(what) + 1;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Text.Json.JsonException) { }
    }

    private void Roll() { var now = Now[..10]; if (now != day) (day, Today) = (now, []); }

    public void Add(string what)
    {
        Roll();
        Today[what] = Today.GetValueOrDefault(what) + 1;
        if (++added % 1000 == 0) Shorten();
        Write(File_, new() { ["at"] = Now, ["what"] = what, ["of"] = what == "wrong" ? Last ?? "" : "" });
        if (what != "wrong") Last = what;
    }

    /// Why a sentence did or didn't reach Chef: numbers and reasons, never the words.
    public static void Note(string key, string value, params (string key, string value)[] more)
    {
        var line = new JsonObject { ["at"] = Now, [key] = value };
        foreach (var (k, v) in more) line[k] = v;
        var file = Path.Combine(Folder, "ears.jsonl");
        try { if (new FileInfo(file) is { Exists: true, Length: > 500_000 }) File.Delete(file); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        Write(file, line);
    }

    /// Years of gestures: the older half goes. What was counted today is at the end and stays.
    internal const int Most = 1_000_000;
    private static void Shorten()
    {
        try
        {
            if (new FileInfo(File_) is not { Exists: true, Length: > Most }) return;
            var lines = File.ReadAllLines(File_);
            File.WriteAllLines(File_, lines[(lines.Length / 2)..]);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    private static void Write(string file, JsonObject line)
    {
        try { Directory.CreateDirectory(Folder); File.AppendAllText(file, line.ToJsonString() + "\n"); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}

/// Where the fingers were, as numbers and never a picture, to find out why a gesture isn't seen. Off, unless an empty file `traces` lies in the
/// folder Hands beside the settings. It stays on this PC, and begins again each time the hand is switched on. The same lines as on the Mac, so that the same
/// tests can play them again: time | width | busy, stops | mouth and width of the face | shape | events | each hand: joint:x,y
internal sealed class HandTrace : IDisposable
{
    public static HandTrace? IfWanted() => File.Exists(Path.Combine(HandDiary.Folder, "traces")) ? new HandTrace(Path.Combine(HandDiary.Folder, "trace.txt")) : null;
    private readonly StreamWriter? to;
    private long size;

    public HandTrace(string file) { try { to = new StreamWriter(file, append: false, new UTF8Encoding(false)); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }

    public static string Line(HandSeen seen, HandSight sight, bool isBusy, bool stops, double now)
    {
        string Short(double v) => v.ToString("0.0000", CultureInfo.InvariantCulture);
        var hands = seen.Hands.Select(h => string.Join(' ', h.Select((p, i) => (p, i)).Where(p => p.p is not null).Select(p => $"{p.i}:{Short(p.p!.Value.x)},{Short(p.p.Value.y)}")));
        var names = string.Join(';', sight.Events.Where(e => e.Name != "moved").Select(e => e.Name is "flick" or "swipe" ? $"{e.Name}({e.A:0})" : e.Name));
        return string.Join('|', now.ToString("0.000", CultureInfo.InvariantCulture), Short(sight.Width), (isBusy ? "b" : "") + (stops ? "s" : ""), seen.Face is { } f ? $"{Short(f.x)},{Short(f.y)},{Short(f.width)}" : "", sight.Shape, names) + "|" + string.Join('|', hands);
    }

    public void Add(HandSeen seen, HandSight sight, bool isBusy, bool stops, double now)
    {
        if (to is null || size > 8_000_000) return;
        var line = Line(seen, sight, isBusy, stops, now);
        size += line.Length + 1;
        try { to.WriteLine(line); } catch (IOException) { }
    }

    public void Dispose() { try { to?.Dispose(); } catch (IOException) { } }
}
