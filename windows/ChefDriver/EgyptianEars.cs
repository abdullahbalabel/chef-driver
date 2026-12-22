using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace ChefDriver;

/// QwenCleo-ASR, a speech model made for Egyptian Arabic, on this PC's graphics card. It runs in Python, so it is offered
/// only where it is set up: `egyptian.json` beside the other speech models says where Python and the model are. Whisper
/// still listens for his name and shows the words while somebody speaks; this one reads what was said once they pause.
internal static class EgyptianEars
{
    public const string Id = "egyptian";
    /// Below this the model is making words up: noise comes to 0.65 at most, clear words to 0.72 and more.
    public const double Sure = 0.7;

    private static readonly string script = Path.Combine(AppContext.BaseDirectory, "Ears", "egyptian-ears.py");
    private static readonly (string python, string model)? place = Find();
    private static readonly SemaphoreSlim gate = new(1, 1);
    private static Process? helper;
    private static int failures;
    private static volatile bool ready;

    public static bool IsHere => place is not null;

    private static (string, string)? Find()
    {
        try
        {
            var json = JsonNode.Parse(File.ReadAllText(Path.Combine(VoiceModel.Folder, "egyptian.json")));
            return json?["python"]?.GetValue<string>() is { } python && json["model"]?.GetValue<string>() is { } model && File.Exists(python) && Directory.Exists(model) && File.Exists(script) ? (python, model) : null;
        }
        catch (Exception e) when (e is IOException or JsonException or InvalidOperationException or UnauthorizedAccessException) { return null; }
    }

    /// Starts the model when it isn't running. False when it can't be.
    public static async Task<bool> Start()
    {
        await gate.WaitAsync();
        try { return await Running(); } finally { gate.Release(); }
    }

    private static async Task<bool> Running()
    {
        if (helper is { HasExited: false }) return true;
        if (place is not var (python, model) || failures >= 3) return false;
        End();
        var start = new ProcessStartInfo(python) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, StandardOutputEncoding = Encoding.UTF8 };
        foreach (var a in new[] { "-I", script, model }) start.ArgumentList.Add(a);
        var mine = Process.Start(start)!;
        helper = mine;
        mine.ErrorDataReceived += (_, _) => { };
        mine.BeginErrorReadLine();
        if (await Answer(mine, TimeSpan.FromMinutes(2)) is { } first && first["ready"] is not null) return ready = true;
        failures++;
        End();
        return false;
    }

    private static async Task<JsonNode?> Answer(Process from, TimeSpan limit)
    {
        try { return await from.StandardOutput.ReadLineAsync().WaitAsync(limit) is { } line ? JsonNode.Parse(line) : null; }
        catch (Exception e) when (e is TimeoutException or JsonException or IOException or InvalidOperationException) { return null; }
    }

    /// The words in `sound` ("" when it is only noise), or null when the model can't be used: then Whisper's words count.
    /// `atLeast`: less sure is enough where only one certain word counts.
    public static async Task<string?> Read(float[] sound, string? language, double atLeast = Sure)
    {
        // Getting it ready takes half a minute: nobody waits for that in the middle of talking. Whisper reads until then.
        if (!ready) { _ = Task.Run(Start); return null; }
        await gate.WaitAsync();
        try
        {
            if (helper is not { HasExited: false } mine) { ready = false; return null; }
            var into = mine.StandardInput.BaseStream;
            await into.WriteAsync(Encoding.UTF8.GetBytes(new JsonObject { ["count"] = sound.Length, ["language"] = language }.ToJsonString() + "\n"));
            await into.WriteAsync(MemoryMarshal.AsBytes(sound.AsSpan()).ToArray());
            await into.FlushAsync();
            if (await Answer(mine, TimeSpan.FromSeconds(5 + sound.Length / 16000.0 / 3)) is not { } said) { failures++; End(); return null; }
            if (said["text"] is not { } text) return null;
            failures = 0;
            return (said["sure"]?.GetValue<double>() ?? 0) >= atLeast ? text.GetValue<string>() : "";
        }
        catch (Exception e) when (e is IOException or InvalidOperationException) { failures++; End(); return null; }
        finally { gate.Release(); }
    }

    /// Gives the memory back.
    public static void End()
    {
        ready = false;
        var old = Interlocked.Exchange(ref helper, null);
        if (old is null) return;
        try { if (!old.HasExited) old.Kill(true); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
        old.Dispose();
    }
}
