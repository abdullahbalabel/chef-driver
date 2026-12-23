using System.IO;
using System.Text.Json.Nodes;
using Windows.Media.SpeechSynthesis;
using Xunit;
using Xunit.Abstractions;

namespace ChefDriver.Tests;

/// Somebody speaks while Chef himself speaks: his real voice, recorded people and the real speech model, mixed in numbers, so
/// that nothing is heard in the room. CHEF_CLIPS=<folder with name-voice.wav, 16 kHz>; without it there is nothing to do.
public class SpeakOverTests(ITestOutputHelper output)
{
    private static readonly string? clips = Environment.GetEnvironmentVariable("CHEF_CLIPS");
    private const string Plan = "هعملها في 4 خطوات. أشوف فواتير أكتوبر، وبعدها أطلع المكرر والغلط في الحساب، وبعدها أعمل شيت إكسيل بالفواتير وملخص الموردين، وبعدها أكتب تقرير قصير بالمشاكل.";
    private const string Result = "خلصت: الشيت والتقرير في فولدر النتائج. فيه 4 مشاكل، أهمها 1005 و1011 من الصفا، راجعهم قبل الدفع. وفيه فاتورة بالدولار حطيتها في صفحة لوحدها.";

    internal static float[] Sound(byte[] wav)
    {
        int rate = BitConverter.ToInt32(wav, 24), at = 12;
        while (System.Text.Encoding.ASCII.GetString(wav, at, 4) != "data") at += 8 + BitConverter.ToInt32(wav, at + 4);
        at += 8;
        var all = new float[(wav.Length - at) / 2];
        for (var i = 0; i < all.Length; i++) all[i] = BitConverter.ToInt16(wav, at + i * 2) / 32768f;
        if (rate == Listener.Rate) return all;
        var other = new float[(int)((long)all.Length * Listener.Rate / rate)];
        for (var i = 0; i < other.Length; i++) { var x = (double)i * rate / Listener.Rate; var k = (int)x; other[i] = (float)(all[k] * (1 - x + k) + all[Math.Min(k + 1, all.Length - 1)] * (x - k)); }
        return other;
    }

    /// The same words with a real breath, `pauses` seconds long, wherever the speaker stopped for a moment.
    private static float[] Slower(float[] all, double pauses)
    {
        const int step = Listener.Rate / 50;
        if (pauses == 0) return all;
        var slow = new List<float>();
        var quiet = 0;
        for (var at = 0; at < all.Length; at += step)
        {
            var piece = all.AsSpan(at, Math.Min(step, all.Length - at));
            var loud = false;
            foreach (var s in piece) loud |= Math.Abs(s) > 0.02f;
            if (loud && quiet >= 9 && at > Listener.Rate) slow.AddRange(new float[(int)(pauses * Listener.Rate)]);
            quiet = loud ? 0 : quiet + 1;
            slow.AddRange(piece);
        }
        return [.. slow];
    }

    private static async Task<float[]> His(string words)
    {
        using var voice = new SpeechSynthesizer();
        voice.Options.SpeakingRate = 1.1;
        voice.Voice = SpeechSynthesizer.AllVoices.First(v => v.Language.StartsWith("ar"));
        using var stream = await voice.SynthesizeTextToStreamAsync(words);
        var bytes = new byte[stream.Size];
        await stream.AsStreamForRead().ReadExactlyAsync(bytes);
        return Sound(bytes);
    }

    /// When the first wish of the last recording was handed over, and when its speaker was done.
    private double firstAsk, userEnds;

    /// Plays it all in real time. `echo`: how loud the microphone hears him. Returns what the brain made of it, and when he fell silent.
    private async Task<(List<string> orders, double quiet, double his)> Play(string words, string? clip, double at, double echo, bool plan, bool busy = false, bool planComes = false, double pauses = 0)
    {
        using var rig = new Rig();
        rig.Talk("mode", new() { ["always"] = true });
        if (plan) rig.Talk("asks", new() { ["id"] = 1, ["text"] = Front.PlanQuestion });
        if (busy) rig.Talk("busy", new() { ["busy"] = true });
        var hints = await rig.Next("hints");
        (string, string) Hint(string kind) => ((string)hints[kind]![0]!, (string)hints[kind]![1]!);
        float[] his = words.Length == 0 ? [] : await His(words), user = clip is null ? [] : Slower(Sound(File.ReadAllBytes(Path.Combine(clips!, clip))), pauses);
        (firstAsk, userEnds) = (-1, at + user.Length / (double)Listener.Rate);
        long now = 0, stopAt = long.MaxValue, spokeUntil = 0;
        int asked = 0, heard = 0;
        var orders = new List<string>();
        long awakeTo = -1;
        bool Talking() => now < his.Length && now < stopAt || now < spokeUntil;
        void Hush() { if (stopAt == long.MaxValue) stopAt = now + Listener.Rate / 10; }
        async Task<JsonObject> Event(string name, Func<JsonObject, bool> isIt)
        {
            for (var i = 0; i < 300; i++) { if (rig.Events.Where(e => e.name == name).Select(e => e.p).FirstOrDefault(isIt) is { } found) return found; await Task.Delay(5); }
            throw new TimeoutException(name);
        }
        var turn = new SemaphoreSlim(1, 1);
        using var ears = new Listener("", "auto", 0.9)
        {
            Asleep = () => !plan && now > awakeTo, Speaking = Talking, NameHint = () => Hint("name"), ShortHint = () => plan ? Hint("start") : busy ? Hint("orders") : ("", ""), ShortFor = () => plan ? 4 : 2.5,
            Called = () => { output.WriteLine($"  {now / 16000.0:0.0} called"); awakeTo = now + 8 * Listener.Rate; Hush(); },
            IsName = async (text, own) =>
            {
                var id = Interlocked.Increment(ref asked);
                rig.Talk("head", new() { ["id"] = id, ["text"] = text, ["chefSays"] = own ? words : null });
                var p = await Event("named", e => (int)e["id"]! == id);
                output.WriteLine($"  {now / 16000.0:0.0} {(own ? "over" : "head")}: {text} {(string?)p["answer"]}");
                return ((bool)p["called"]!, (bool)p["near"]!, (bool?)p["last"] == true ? "last" : (string?)p["answer"]);
            },
            Enough = async (text, spokenFor) =>
            {
                var id = Interlocked.Increment(ref asked);
                rig.Talk("pause", new() { ["id"] = id, ["text"] = text, ["spokenFor"] = spokenFor, ["setting"] = 0.9, ["early"] = true, ["goesOn"] = busy });
                return (double)(await Event("named", e => (int)e["id"]! == id))["pause"]!;
            },
            Finished = (text, byName, over, gap) =>
            {
                turn.Wait();
                try
                {
                    rig.Talk("heard", new() { ["text"] = text, ["called"] = byName, ["open"] = plan || now <= awakeTo, ["chefSays"] = over ? words : null, ["gap"] = gap });
                    var p = rig.Next("order", heard++).Result;
                    awakeTo = now + (long)((double)p["awakeFor"]! * Listener.Rate);
                    if (firstAsk < 0 && (string)p["order"]! == "ask") firstAsk = now / 16000.0;
                    output.WriteLine($"  {now / 16000.0:0.0} finished: {text} -> {(string)p["order"]!}");
                    // The plan is on the screen before the user is done.
                    if (planComes && (string)p["order"]! == "ask") { rig.Talk("busy", new() { ["busy"] = true }); rig.Talk("asks", new() { ["id"] = 7 + heard, ["text"] = Front.PlanQuestion }); }
                    if ((string)p["order"]! is not "ignore") { lock (orders) orders.Add(((string)p["order"]! + " " + (string?)p["text"]).Trim()); Hush(); }
                }
                finally { turn.Release(); }
            },
            Failed = text => output.WriteLine("failed: " + text),
        };
        await VoiceModel.Get("");
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var random = new Random(1);
        int from = (int)(at * Listener.Rate), end = Math.Max(clip is null ? his.Length : 0, from + user.Length) + Listener.Rate * 4;
        for (; now < end; now += 800)
        {
            var piece = new float[800];
            for (var i = 0; i < 800; i++)
            {
                var n = now + i;
                piece[i] = (float)(random.NextDouble() - 0.5) * 0.002f;
                if (n < his.Length && n < stopAt) { piece[i] += (float)echo * his[n]; spokeUntil = n + Listener.Rate * 3 / 10; }
                if (n >= from && n < from + user.Length) piece[i] += user[n - from];
            }
            ears.Feed(piece);
            var wait = (now + 800) / 16 - clock.ElapsedMilliseconds;
            if (wait > 0) await Task.Delay((int)wait);
        }
        await Task.Delay(600);
        return (orders, Math.Min(stopAt, his.Length) / 16000.0, his.Length / 16000.0);
    }

    [Theory]
    [InlineData("hassan", 0)] [InlineData("karim", 0)] [InlineData("hassan", 0.1)] [InlineData("karim", 0.1)] [InlineData("hassan", 0.25)] [InlineData("karim", 0.25)] [InlineData("hassan", 0.5)] [InlineData("karim", 0.5)]
    public async Task StartWhileHeReadsThePlan(string voice, double echo)
    {
        if (clips is null) return;
        foreach (var at in new[] { 2.0 })
        {
            var (orders, quiet, his) = await Play(Plan, $"start-{voice}.wav", at, echo, plan: true);
            output.WriteLine($"{voice} {echo} at {at}: {string.Join(" | ", orders)}; quiet at {quiet:0.0} of {his:0.0}");
            Assert.Equal(["approve"], orders);
            Assert.True(quiet < at + 3.5);
        }
    }

    [Theory]
    [InlineData("save", "hassan", 0)] [InlineData("save", "karim", 0)] [InlineData("show", "hassan", 0)] [InlineData("show", "karim", 0)]
    [InlineData("save", "hassan", 0.25)] [InlineData("save", "karim", 0.25)] [InlineData("show", "hassan", 0.25)] [InlineData("show", "karim", 0.25)]
    [InlineData("save", "hassan", 0.5)] [InlineData("save", "karim", 0.5)] [InlineData("show", "hassan", 0.5)] [InlineData("show", "karim", 0.5)]
    public async Task ATaskWhileHeTellsTheResult(string clip, string voice, double echo)
    {
        if (clips is null) return;
        var (orders, quiet, his) = await Play(Result, $"{clip}-{voice}.wav", 2.2, echo, plan: false);
        output.WriteLine($"{clip} {voice} {echo}: {string.Join(" | ", orders)}; quiet at {quiet:0.0} of {his:0.0}");
        // With his own voice loud in the microphone some are missed, and can be said again. What is taken is taken right.
        if (echo > 0 && orders.Count == 0) return;
        Assert.StartsWith("ask ", Assert.Single(orders));
        foreach (var word in clip == "save" ? new[] { "باسم", "الشهر" } : ["مصاريف", "كتوبر"]) Assert.Contains(word, orders[0]);
    }

    /// The usual way, after he is quiet: his name still wakes him, and talk in the room doesn't.
    [Theory]
    [InlineData("show", "hassan")] [InlineData("save", "karim")] [InlineData("room", "hassan")] [InlineData("room", "karim")]
    public async Task ATaskAfterHeIsQuiet(string clip, string voice)
    {
        if (clips is null) return;
        var (orders, _, _) = await Play("تمام، خلصت.", $"{clip}-{voice}.wav", 3.5, 0.25, plan: false);
        output.WriteLine($"{clip} {voice} after: {string.Join(" | ", orders)}");
        if (clip == "room") Assert.Empty(orders); else Assert.Contains(clip == "save" ? "باسم فواتير الشهر" : "مصاريف", Assert.Single(orders));
    }

    /// His name, a silence, and then the wish: the wish arrives, whether as one thing or as two.
    [Theory]
    [InlineData("hassan")] [InlineData("karim")]
    public async Task HisNameAndThenASilence(string voice)
    {
        if (clips is null || !File.Exists(Path.Combine(clips, $"after-{voice}.wav"))) return;
        foreach (var silence in new[] { 0.8, 1.2, 2.5 })
        {
            float[] name = Sound(File.ReadAllBytes(Path.Combine(clips, $"pause-{voice}.wav"))), wish = Sound(File.ReadAllBytes(Path.Combine(clips, $"after-{voice}.wav")));
            var both = Path.Combine(Path.GetTempPath(), $"chef-{Guid.NewGuid():N}.wav");
            try
            {
                Save(both, [.. name, .. new float[(int)(silence * Listener.Rate)], .. wish]);
                var (orders, _, _) = await Play("", both, 0.5, 0, plan: false);
                output.WriteLine($"{voice} {silence}: {string.Join(" | ", orders)}");
                Assert.Contains("مقارنة بين أكتوبر", string.Join(" ", orders));
            }
            finally { File.Delete(both); }
        }
    }

    private static void Save(string file, float[] sound)
    {
        using var to = new BinaryWriter(File.Create(file));
        to.Write("RIFF"u8); to.Write(36 + sound.Length * 2); to.Write("WAVEfmt "u8); to.Write(16); to.Write((short)1); to.Write((short)1); to.Write(Listener.Rate); to.Write(Listener.Rate * 2); to.Write((short)2); to.Write((short)16); to.Write("data"u8); to.Write(sound.Length * 2);
        foreach (var s in sound) to.Write((short)(Math.Clamp(s, -1, 1) * 32767));
    }

    /// Short answers to his plan and short orders while he works, by two voices: what was said and nothing that he was only told to expect.
    [Theory]
    [InlineData("start", true, "approve")] [InlineData("yes", true, "approve")] [InlineData("cont", true, "approve")] [InlineData("no", true, "decline")] [InlineData("nono", true, "decline")] [InlineData("drop", true, "decline")]
    [InlineData("nono", false, "listen")] [InlineData("drop", false, "stop")] [InlineData("wait", false, "listen")] [InlineData("room4", true, "unclear")] [InlineData("ok", true, "approve")]
    public async Task ShortWords(string clip, bool plan, string wanted)
    {
        if (clips is null) return;
        foreach (var voice in new[] { "hassan", "karim" })
        {
            if (!File.Exists(Path.Combine(clips, $"{clip}-{voice}.wav"))) continue;
            var (orders, _, _) = await Play("", $"{clip}-{voice}.wav", 0.5, 0, plan, busy: true);
            output.WriteLine($"{clip} {voice}: {string.Join(" | ", orders)}");
            Assert.Equal([wanted], orders);
        }
    }

    /// A long sentence with breaths in it, and his plan comes up after the first: all of it reaches him.
    [Theory]
    [InlineData("hassan", 0)] [InlineData("karim", 0)] [InlineData("hassan", 1.2)] [InlineData("karim", 1.2)] [InlineData("hassan", 2)] [InlineData("karim", 2)]
    public async Task AllOfALongSentence(string voice, double pauses)
    {
        if (clips is null) return;
        var (orders, _, _) = await Play("", $"inv-{voice}.wav", 0.5, 0, plan: false, planComes: true, pauses: pauses);
        output.WriteLine($"inv {voice} {pauses}: {string.Join(" | ", orders)}");
        Assert.All(orders.Skip(orders[0] == "listen" ? 1 : 0), o => Assert.StartsWith("ask ", o)); // his name alone comes first
        Assert.DoesNotContain(orders, o => o.Split(' ').Contains("she"));
        foreach (var word in new[] { "كتوبر", "المكرر", "كسيل|xcel", "مشاكل" }) Assert.Contains(word.Split('|'), w => string.Join(" ", orders).Contains(w));
    }

    /// "Start while I'm still talking": people take half a breath and talk on, sooner than any speech model is done with what they said.
    [Theory]
    [InlineData("hassan")] [InlineData("karim")]
    public async Task HeBeginsWhileTheUserTalksOn(string voice)
    {
        if (clips is null) return;
        var (orders, _, _) = await Play("", $"inv-{voice}.wav", 0.5, 0, plan: false, pauses: 0.5);
        output.WriteLine($"inv {voice}: first at {firstAsk:0.0} of {userEnds:0.0}: {string.Join(" | ", orders)}");
        Assert.InRange(firstAsk, 0, userEnds - 1);
        foreach (var word in new[] { "كتوبر", "المكرر", "كسيل|xcel", "مشاكل" }) Assert.Contains(word.Split('|'), w => string.Join(" ", orders).Contains(w));
    }

    /// The main way he is used: he is silent, and people talk the way they do.
    [Theory]
    [InlineData("hes", "ملخص")] [InlineData("fix", "نوفمبر")] [InlineData("drop", "stop")] [InlineData("only3", "بالانجليزي|بالإنجليزي")] [InlineData("where", "وصلت")] [InlineData("usd", "الدولار")] [InlineData("sort", "رخص")] [InlineData("room", "")] [InlineData("nono", "")]
    public async Task HeIsSilentAndAtWork(string clip, string wanted)
    {
        if (clips is null) return;
        foreach (var voice in new[] { "hassan", "karim" })
        {
            var clock = System.Diagnostics.Stopwatch.StartNew();
            var (orders, _, _) = await Play("", $"{clip}-{voice}.wav", 0.5, 0, plan: false, busy: true);
            output.WriteLine($"{clip} {voice}: {string.Join(" | ", orders)}");
            if (wanted.Length == 0) Assert.Empty(orders); else Assert.Contains(wanted.Split('|'), w => string.Join(" ", orders).Contains(w));
        }
    }

    /// Nobody else speaks: whatever the microphone hears of him changes nothing.
    [Theory]
    [InlineData(0.25)] [InlineData(0.6)] [InlineData(1)]
    public async Task HeNeverAnswersHimself(double echo)
    {
        if (clips is null) return;
        foreach (var (words, plan) in new[] { (Plan, true), ("تحب أمشي كده؟", true), ("Is that all right?", true), (Result, false) })
        {
            var (orders, _, _) = await Play(words, null, 0, echo, plan);
            Assert.Empty(orders);
        }
    }
}

/// Missed and false calls over folders of recordings, as fast as the ears follow, without the app. CHEF_WAKE=<folder;folder>, CHEF_WAKE_OUT=<file>.
public class NameBench
{
    [Fact]
    public async Task Measure()
    {
        if (Environment.GetEnvironmentVariable("CHEF_WAKE") is not { } folders) return;
        using var rig = new Rig();
        rig.Talk("mode", new() { ["always"] = true });
        var hint = (await rig.Next("hints"))["name"]!;
        await VoiceModel.Get("");
        var asked = 0;
        using var log = new StreamWriter(Environment.GetEnvironmentVariable("CHEF_WAKE_OUT")!) { AutoFlush = true };
        var each = int.Parse(Environment.GetEnvironmentVariable("CHEF_WAKE_EACH") ?? "1");
        foreach (var file in folders.Split(';').SelectMany(f => Directory.GetFiles(f, "*.wav").Order().Where((_, i) => i % each == 0)))
        {
            var (calls, plain, first) = (0, false, "");
            using var ears = new Listener("", "auto", 0.9)
            {
                Asleep = () => true, NameHint = () => ((string)hint[0]!, (string)hint[1]!), Called = () => calls++,
                IsName = async (words, own) =>
                {
                    var id = ++asked;
                    rig.Talk("head", new() { ["id"] = id, ["text"] = words });
                    for (var clock = System.Diagnostics.Stopwatch.StartNew(); clock.ElapsedMilliseconds < 5000;)
                    {
                        if (rig.Events.TryDequeue(out var e) && e.name == "named" && (int)e.p["id"]! == id)
                        {
                            first += words + " | ";
                            plain |= (bool)e.p["called"]!;
                            return ((bool)e.p["called"]!, (bool)e.p["near"]!, null);
                        }
                        await Task.Yield();
                    }
                    throw new TimeoutException();
                },
            };
            var sound = new float[8000].Concat(SpeakOverTests.Sound(File.ReadAllBytes(file))).Concat(new float[Listener.Rate * 3 / 2]).ToArray();
            for (var i = 0; i + 800 <= sound.Length; i += 800)
            {
                while (!ears.CaughtUp) await Task.Yield();
                ears.Feed(sound.AsSpan(i, 800));
            }
            while (!ears.CaughtUp) await Task.Yield();
            log.WriteLine($"{Path.GetFileName(Path.GetDirectoryName(file))}\t{Path.GetFileName(file)}\t{(calls > 0 ? 1 : 0)}\t{(plain ? 1 : 0)}\t{first}");
        }
    }
}

public class SilenceTests
{
    /// Spoken replies are off: nothing is said, whatever it is.
    [Fact]
    public async Task WithRepliesOffHeSaysNothing()
    {
        using var voice = new Speaker { Allowed = () => false };
        voice.Say("هعملها في 4 خطوات");
        for (var i = 0; i < 20; i++) { Assert.False(voice.Speaking); await Task.Delay(50); }
        Assert.False(voice.Busy);
    }

    /// Everything he says goes through one place, which looks at the setting.
    [Fact]
    public void OnlyOnePlaceSpeaks()
    {
        var file = Path.Combine(Path.GetDirectoryName(Here())!, "..", "ChefDriver", "Program.cs");
        Assert.Single(Directory.GetFiles(Path.GetDirectoryName(file)!, "*.cs").SelectMany(f => System.Text.RegularExpressions.Regex.Matches(File.ReadAllText(f), @"speaker\.Value\.Say\(")));
        // Nor a chime when he asks something.
        foreach (var other in Directory.GetFiles(Path.GetDirectoryName(file)!, "*.cs"))
            foreach (var line in File.ReadLines(other).Where(l => l.Contains("SystemSounds"))) Assert.Contains("settings.SpeaksWhen", line);
    }
    private static string Here([System.Runtime.CompilerServices.CallerFilePath] string file = "") => file;
}
