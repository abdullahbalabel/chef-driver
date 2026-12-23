using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace ChefDriver;

/// Why something that goes through ChatGPT can't be used now.
internal enum LiveTrouble { NoCodex, OldCodex, NotSignedIn, PlanLimit, DayLimit, Network, Changed, Sound, Microphone, /* no part of the live voice: the user's own server */ VoiceServer }

internal sealed class LiveProblem(LiveTrouble kind, string details = "", DateTimeOffset? backAt = null) : Exception(details)
{
    public LiveTrouble Kind { get; } = kind;
    /// When it is over, where that is known.
    public DateTimeOffset? BackAt { get; } = backAt;
}

/// What ChatGPT says about the plan's limits: how much of the fullest one is used, when that one begins again, and whether the
/// user has bought credits.
internal readonly record struct LiveLimits(int? Used, DateTimeOffset? BackAt, bool HasCredits)
{
    public static LiveLimits Of(JsonObject known)
    {
        static double Number(JsonNode? n) => double.TryParse(n?.ToJsonString(), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var d) ? d : -1;
        var all = known["rateLimits"] as JsonObject ?? [];
        // With both used up, it is the later one that counts.
        var windows = new[] { "primary", "secondary" }.Select(name => (used: Number(all[name]?["usedPercent"]), back: Number(all[name]?["resetsAt"]))).Where(w => w.used >= 0).OrderBy(w => Math.Min(w.used, 100)).ThenBy(w => w.back).ToList();
        if (windows.Count == 0) return default;
        var (used, back) = windows[^1];
        return new((int)used, used >= 100 && back > 0 ? DateTimeOffset.FromUnixTimeSeconds((long)back) : null, all["credits"] is JsonObject c && (Is(c["hasCredits"]) || Is(c["unlimited"])));
        static bool Is(JsonNode? n) => n is JsonValue v && v.TryGetValue<bool>(out var b) && b;
    }
}

/// What the live voice needs from Codex. Tests put a pretend one here.
internal interface ICodex : IDisposable
{
    Task<JsonObject> Ask(string method, JsonObject fields, int seconds = 25);
    /// What Codex says by itself, in order, on a background thread.
    Action<string, JsonObject> Heard { get; set; }
    Action Ended { get; set; }
}

/// The user's own Codex, with the user's own ChatGPT sign-in, spoken to line by line (`codex app-server`). Chef never sees
/// the sign-in: Codex keeps it, and only Codex uses it.
internal sealed class CodexLink : ICodex
{
    /// The oldest one the live voice was tried with.
    internal static readonly Version Least = new(0, 166);

    public Action<string, JsonObject> Heard { get; set; } = (_, _) => { };
    public Action Ended { get; set; } = () => { };

    private readonly Process process;
    private readonly ConcurrentDictionary<int, (string method, TaskCompletionSource<JsonObject> wait)> asked = new();
    private readonly SemaphoreSlim writing = new(1, 1);
    private int last;
    private volatile bool disposed;

    // Which Codex

    private static string Local(string rest) => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), rest);

    /// Where Codex is when it was installed: by its installer, with npm, or with the ChatGPT app. Copies that other apps keep
    /// for themselves aren't used.
    internal static IEnumerable<string> Places()
    {
        if (Environment.GetEnvironmentVariable("CHEF_CODEX") is { Length: > 0 } custom) { yield return custom; yield break; }
        foreach (var folder in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            if (Joined(folder, "codex.exe") is { } found && !found.Contains(@"\WindowsApps\", StringComparison.OrdinalIgnoreCase)) yield return found;
        if (InTheApp() is { } own) yield return own;
        if (Joined(Local(@"Programs\OpenAI\Codex\bin"), "codex.exe") is { } installed) yield return installed;
        foreach (var root in new[] { Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"npm\node_modules\@openai"), Local(@"OpenAI\Codex\bin") })
        {
            string[] all = [];
            try { if (Directory.Exists(root)) all = Directory.GetFiles(root, "codex.exe", new EnumerationOptions { RecurseSubdirectories = true, MaxRecursionDepth = 8, IgnoreInaccessible = true }); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            foreach (var one in all) yield return one;
        }
    }

    /// The one in the ChatGPT app from the Store.
    private static string? InTheApp()
    {
        try { return new Windows.Management.Deployment.PackageManager().FindPackagesForUser("", "OpenAI.Codex_2p2nqsd0c76g0").Select(p => Joined(Path.Combine(p.InstalledLocation.Path, @"app\resources"), "codex.exe")).FirstOrDefault(p => p is not null); }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or UnauthorizedAccessException or IOException or ArgumentException) { return null; }
    }

    private static string? Joined(string folder, string file)
    {
        try { var path = Path.Combine(folder.Trim('"'), file); return File.Exists(path) ? path : null; }
        catch (ArgumentException) { return null; }
    }

    internal static Version? VersionIn(string text) => Regex.Match(text, @"\b(\d+)\.(\d+)\.(\d+)") is { Success: true } m ? new(int.Parse(m.Groups[1].Value), int.Parse(m.Groups[2].Value), int.Parse(m.Groups[3].Value)) : null;

    private static readonly ConcurrentDictionary<string, Version?> versions = new(StringComparer.OrdinalIgnoreCase);

    private static async Task<Version?> VersionOf(string path)
    {
        var key = path + File.GetLastWriteTimeUtc(path).Ticks;
        if (versions.TryGetValue(key, out var known)) return known;
        try
        {
            using var asks = Process.Start(new ProcessStartInfo(path, "--version") { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true })!;
            var says = asks.StandardOutput.ReadToEndAsync();
            _ = asks.StandardError.ReadToEndAsync();
            if (await Task.WhenAny(says, Task.Delay(15000)) != says) { asks.Kill(true); return null; }
            return versions[key] = VersionIn(await says);
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException or IOException) { return versions[key] = null; }
    }

    /// The newest one that can be started.
    public static async Task<(string path, Version version)> Find()
    {
        (string path, Version version)? best = null;
        foreach (var path in Places().Distinct(StringComparer.OrdinalIgnoreCase))
            if (await VersionOf(path) is { } version && (best is null || version > best.Value.version)) best = (path, version);
        if (best is not { } found) throw new LiveProblem(LiveTrouble.NoCodex);
        return found.version >= Least ? found : throw new LiveProblem(LiveTrouble.OldCodex, found.version.ToString());
    }

    /// Starts it, and makes sure that it is signed in with ChatGPT: an API key would be another bill.
    public static async Task<CodexLink> Open()
    {
        var (path, _) = await Find();
        CodexLink link;
        try { link = new(path); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { throw new LiveProblem(LiveTrouble.NoCodex, e.Message); }
        try
        {
            await link.Ask("initialize", new()
            {
                ["clientInfo"] = new JsonObject { ["name"] = "chef_driver", ["title"] = "Chef Driver", ["version"] = typeof(CodexLink).Assembly.GetName().Version?.ToString(3) ?? "0" },
                ["capabilities"] = new JsonObject { ["experimentalApi"] = true, ["requestAttestation"] = false },
            });
            await link.Send(new() { ["method"] = "initialized" });
            if ((string?)(await link.Ask("account/read", new() { ["refreshToken"] = false }))["account"]?["type"] != "chatgpt") throw new LiveProblem(LiveTrouble.NotSignedIn);
            return link;
        }
        catch { link.Dispose(); throw; }
    }

    private CodexLink(string path)
    {
        var start = new ProcessStartInfo(path)
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetTempPath(), RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
        };
        start.ArgumentList.Add("app-server");
        foreach (var key in new[] { "OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_ACCESS_TOKEN" }) start.Environment.Remove(key);
        process = Process.Start(start)!;
        process.ErrorDataReceived += (_, _) => { };
        process.BeginErrorReadLine();
        new Thread(Read) { IsBackground = true, Name = "codex-out" }.Start();
    }

    private void Read()
    {
        try
        {
            while (process.StandardOutput.ReadLine() is { } line)
            {
                JsonObject? message;
                try { message = JsonNode.Parse(line) as JsonObject; } catch (JsonException) { continue; }
                if (message is null) continue;
                var method = (string?)message["method"];
                // Codex asks for something (a tool, a permission): there is nothing here that it may use.
                if (method is not null && message["id"] is { } id) { _ = Send(new() { ["id"] = id.DeepClone(), ["error"] = new JsonObject { ["code"] = -32601, ["message"] = "Not available in Chef Driver." } }); continue; }
                if (method is not null) { Heard(method, message["params"] as JsonObject ?? []); continue; }
                if (message["id"] is not JsonValue value || !value.TryGetValue<int>(out var number) || !asked.TryRemove(number, out var one)) continue;
                if (message["error"] is JsonObject wrong) one.wait.TrySetException(new LiveProblem(Meaning((string?)wrong["message"] ?? ""), $"{one.method}: {(string?)wrong["message"]}"));
                else one.wait.TrySetResult(message["result"] as JsonObject ?? []);
            }
        }
        catch (Exception e) when (e is IOException or ObjectDisposedException or InvalidOperationException) { }
        foreach (var (number, _) in asked) if (asked.TryRemove(number, out var one)) one.wait.TrySetException(new LiveProblem(LiveTrouble.Changed, "Codex ended"));
        if (!disposed) Ended();
    }

    /// What an error from Codex or OpenAI means for the user.
    internal static LiveTrouble Meaning(string error)
    {
        bool Has(string pattern) => Regex.IsMatch(error, pattern, RegexOptions.IgnoreCase);
        if (Has(@"unknown (field|variant|parameter)|missing field|invalid (params|type|request)|not found|experimentalApi|unsupported|unrecognized")) return LiveTrouble.Changed;
        return Has(@"\b401\b|unauthorized|not signed in|sign in|log ?in|api key auth|refresh token") ? LiveTrouble.NotSignedIn
            : Has(@"\b429\b|usage limit|rate limit|quota|limit reached|out of credits") ? LiveTrouble.PlanLimit
            : Has(@"network|connect|dns|timed? ?out|timeout|stream|offline|unreachable|\b50\d\b|transport") ? LiveTrouble.Network
            : LiveTrouble.Changed;
    }

    public async Task<JsonObject> Ask(string method, JsonObject fields, int seconds = 25)
    {
        var number = Interlocked.Increment(ref last);
        var wait = new TaskCompletionSource<JsonObject>(TaskCreationOptions.RunContinuationsAsynchronously);
        asked[number] = (method, wait);
        try
        {
            await Send(new() { ["id"] = number, ["method"] = method, ["params"] = fields });
            return await wait.Task.WaitAsync(TimeSpan.FromSeconds(seconds));
        }
        catch (TimeoutException) { throw new LiveProblem(LiveTrouble.Network, method + ": no answer"); }
        catch (Exception e) when (e is IOException or ObjectDisposedException or InvalidOperationException) { throw new LiveProblem(LiveTrouble.Changed, e.Message); }
        finally { asked.TryRemove(number, out _); }
    }

    private async Task Send(JsonObject message)
    {
        var line = message.ToJsonString() + "\n";
        await writing.WaitAsync();
        try { await process.StandardInput.WriteAsync(line); await process.StandardInput.FlushAsync(); }
        catch (Exception e) when (e is IOException or ObjectDisposedException or InvalidOperationException) { if (message["id"] is null || message["method"] is not null) throw; }
        finally { writing.Release(); }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        _ = Task.Run(() =>
        {
            try { process.StandardInput.Close(); if (!process.WaitForExit(1500)) process.Kill(true); }
            catch (Exception e) when (e is InvalidOperationException or IOException or System.ComponentModel.Win32Exception) { }
            process.Dispose();
        });
    }
}
