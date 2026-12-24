using System.Collections.Concurrent;
using System.IO;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using Whisper.net;

namespace ChefDriver;

/// The speech models that turn talk into text on this PC (OpenAI's Whisper, as packed by whisper.cpp; MIT). Downloaded
/// once, checked against a known fingerprint, and never sent anything.
internal static class VoiceModel
{
    public readonly record struct Kind(string Id, string Title, string File, long Size, string Sha256);

    public static readonly Kind[] All =
    [
        new("best", "Best (574 MB)", "ggml-large-v3-turbo-q5_0.bin", 574041195, "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"),
        new("light", "Light (190 MB)", "ggml-small-q5_1.bin", 190085487, "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"),
    ];
    /// What the settings offer: the recommended one, or what Windows brings. Whisper isn't a choice of its own: it listens for
    /// his name and shows the words while somebody speaks, and reads everything where the recommended one isn't set up.
    public static (string id, string title)[] Choices => [(EgyptianEars.Id, EgyptianEars.IsHere ? L("Egyptian (recommended)", "المصري (الأفضل)") : L("Recommended", "الأفضل")), .. WindowsEars.IsHere ? [(WindowsEars.Id, WindowsEars.Title)] : Array.Empty<(string, string)>()];
    public static string Chosen(string id) => IsWindows(id) ? id : EgyptianEars.Id;
    public static bool IsWindows(string id) => id == WindowsEars.Id && WindowsEars.IsHere;
    public static bool IsEgyptian(string id) => !IsWindows(id) && EgyptianEars.IsHere;

    /// What suits this PC: the large model needs a graphics card of its own.
    public static readonly string Suited = HasGraphics() ? "best" : "light";
    private static bool HasGraphics()
    {
        try
        {
            using var factory = Vortice.DXGI.DXGI.CreateDXGIFactory1<Vortice.DXGI.IDXGIFactory1>();
            for (uint i = 0; factory.EnumAdapters1(i, out var card).Success; i++)
                using (card) if ((ulong)card.Description1.DedicatedVideoMemory > 2_000_000_000 && (card.Description1.Flags & Vortice.DXGI.AdapterFlags.Software) == 0) return true;
        }
        catch (SharpGen.Runtime.SharpGenException) { }
        return false;
    }

    public static Kind Of(string id) => All.First(k => k.Id == (id is "best" or "light" ? id : Suited));
    internal static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Chef Driver", "voice");
    private static string PathOf(Kind kind) => Path.Combine(Folder, kind.File);
    public static bool IsHere(string id) => File.Exists(PathOf(Of(id)));

    /// What the settings show: "Ready", "Downloading… 42%"…
    public static string State { get; private set; } = "";
    /// The same in the language of the interface.
    public static string Shown => !IsArabic ? State : State switch { "Ready" => "جاهز", "Preparing…" => "بجهّزه…", "Not downloaded" => "مش متنزّل", _ => State.Replace("Downloading…", "بنزّل موديل السمع…").Replace("Couldn't get it: ", "ما عرفتش أنزّله: ") };
    public static bool Busy { get; private set; }
    public static event Action? Changed;
    private static void Say(string state, bool busy) { (State, Busy) = (state, busy); Changed?.Invoke(); }

    private static readonly SemaphoreSlim gate = new(1, 1);
    private static WhisperFactory? loaded;
    private static string loadedId = "";

    /// The model in memory, downloaded first when needed.
    public static async Task<WhisperFactory> Get(string id, CancellationToken cancel = default)
    {
        use++;
        await gate.WaitAsync(cancel);
        try
        {
            // CHEF_VOICE_CPU=1 leaves the graphics card alone.
            if (Environment.GetEnvironmentVariable("CHEF_VOICE_CPU") == "1") Whisper.net.LibraryLoader.RuntimeOptions.RuntimeLibraryOrder = [Whisper.net.LibraryLoader.RuntimeLibrary.Cpu];
            var kind = Of(id);
            var egyptian = IsEgyptian(id);
            if (!egyptian) EgyptianEars.End();
            if (loaded is not null && loadedId == kind.Id) { if (egyptian) _ = Task.Run(EgyptianEars.Start); return loaded; }
            if (egyptian) _ = Task.Run(EgyptianEars.Start);
            if (!IsHere(id)) await Download(kind, cancel);
            Say("Preparing…", true);
            loaded?.Dispose();
            loaded = null;
            loaded = await Task.Run(() => WhisperFactory.FromPath(PathOf(kind)), cancel);
            loadedId = kind.Id;
            // The first run sets up the graphics card; better now than on the first words.
            await using (var processor = loaded.CreateBuilder().WithLanguage("en").Build())
                await foreach (var _ in processor.ProcessAsync(new float[16000 * 2], cancel)) { }
            Say("Ready", false);
            return loaded;
        }
        catch (Exception e) { Say(e is OperationCanceledException ? "Not downloaded" : "Couldn't get it: " + e.Message, false); throw; }
        finally { gate.Release(); }
    }

    private static int use;
    /// Gives the memory back some minutes after the last use.
    public static async void ReleaseLater()
    {
        var mine = ++use;
        // The Egyptian model needs half a minute to come back, so it stays longer.
        await Task.Delay(TimeSpan.FromMinutes(EgyptianEars.IsHere ? 30 : 4));
        if (mine != use) return;
        await gate.WaitAsync();
        try { if (mine == use) { loaded?.Dispose(); loaded = null; EgyptianEars.End(); } } finally { gate.Release(); }
    }

    private static async Task Download(Kind kind, CancellationToken cancel)
    {
        Directory.CreateDirectory(Folder);
        var part = PathOf(kind) + ".part";
        Say("Downloading… 0%", true);
        using var web = new HttpClient { Timeout = TimeSpan.FromMinutes(60) };
        using var answer = await web.GetAsync("https://huggingface.co/ggerganov/whisper.cpp/resolve/main/" + kind.File, HttpCompletionOption.ResponseHeadersRead, cancel);
        answer.EnsureSuccessStatusCode();
        string sum;
        await using (var from = await answer.Content.ReadAsStreamAsync(cancel))
        await using (var to = File.Create(part))
        {
            using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            var buffer = new byte[1 << 17];
            long done = 0;
            for (int n, shown = 0; (n = await from.ReadAsync(buffer, cancel)) > 0;)
            {
                hash.AppendData(buffer, 0, n);
                await to.WriteAsync(buffer.AsMemory(0, n), cancel);
                done += n;
                var percent = (int)(done * 100 / kind.Size);
                if (percent != shown) Say($"Downloading… {shown = percent}%", true);
            }
            sum = Convert.ToHexStringLower(hash.GetHashAndReset());
        }
        if (sum != kind.Sha256) { File.Delete(part); throw new InvalidDataException(L("the download was damaged. Please try again.", "التنزيل وصل تالف. جرّب تاني.")); }
        File.Move(part, PathOf(kind), true);
    }
}

/// Listens, shows the words while they are spoken, and hands over each finished instruction. Audio stays in memory and
/// is dropped as soon as it has been turned into text.
internal sealed partial class Listener : IDisposable
{
    public const int Rate = 16000;

    public Action<string> Heard { get; init; } = _ => { };
    /// A finished instruction, whether it began with his name, whether it began while he was speaking himself, and the seconds
    /// of silence since the one before (null for the first).
    public Action<string, bool, bool, double?> Finished { get; init; } = (_, _, _, _) => { };
    /// True while only his name counts: then the first moment of each thing said is looked at, and the rest is dropped unheard.
    public Func<bool> Asleep { get; init; } = () => false;
    /// Whether words are his name. Asked for the first moment of what is said while he sleeps, or for the last two seconds while he speaks himself.
    /// Whether these words call him, or come near enough for a second look. `own`: he was speaking; then they may also be a
    /// short answer ("yes", "no") to the plan he is reading out. "last": his name is the last thing in them.
    public Func<string, bool, Task<(bool called, bool near, string? answer)>> IsName { get; init; } = (_, _) => Task.FromResult((false, false, (string?)null));
    /// What to expect while he waits for his name, and in something short: in Arabic and in English. The speech model guesses
    /// badly at single words when it knows neither the language nor the topic.
    public Func<(string arabic, string english)> NameHint { get; init; } = () => ("", "");
    public Func<(string arabic, string english)> ShortHint { get; init; } = () => ("", "");
    /// How many seconds still count as short. Longer while he waits for an answer.
    public Func<double> ShortFor { get; init; } = () => 2.5;
    /// A certain word is on the screen and has to be said: anything heard may be it, however unsure, and no list of words is
    /// told to a model that would then hear one of them in anything.
    public Func<bool> WantsWord { get; init; } = () => false;
    /// He has asked something. "Yes … but without the mail" is one answer then, however short the breath in it is to a slow look.
    public Func<bool> Awaits { get; init; } = () => false;
    /// How many seconds of silence are the end of these words, which have been going on for so many seconds: a breath after something to
    /// start with, longer in the middle of a thought. Null: nobody knows, and `pause` counts.
    public Func<string, double, Task<double?>> Enough { get; init; } = (_, _) => Task.FromResult((double?)null);
    /// How long each look took (for tests).
    public Action<string>? Took { get; init; }
    /// He was called.
    public Action Called { get; init; } = () => { };
    public Action<double> Loudness { get; init; } = _ => { };
    public Action<string> Failed { get; init; } = _ => { };
    /// While true Chef himself is speaking: only his name gets through.
    public Func<bool> Speaking { get; init; } = () => false;
    /// Somebody is in the middle of saying something that may be for him.
    public bool InSpeech { get { lock (gate) return lastVoice >= 0 && !skipping && !own && !tail; } }
    /// Everything so far has been looked at (for tests, which feed faster than anybody speaks).
    internal bool CaughtUp => waiting && more.CurrentCount == 0;

    private readonly string model, language;
    private readonly double pause;
    private readonly object gate = new();
    private readonly List<float> sound = [];
    private readonly CancellationTokenSource stop = new();
    private double floor = 0.004;
    private int voiced, lastVoice = -1;
    private bool slow;
    /// The rest of something that didn't begin with his name: dropped until the next pause.
    private bool skipping;
    /// What is in `sound` was heard while he spoke himself.
    private bool own;
    /// He has just finished, and the end of his words is still in `sound`, up to `ownEnd`: looked at once more, because the
    /// user may have begun by then.
    private bool tail;
    /// Somebody called him in the middle of his words. From there on it is the user's, also before he is really quiet.
    private bool taken;
    /// Numbers taken from the start of `sound` so far, so that a place in it can be found again.
    private long gone, ownEnd;
    /// Everything taken in so far, and where in it the last finished instruction ended.
    private long fed;
    private long? said;
    /// Up to where his words have been looked at.
    private long seen;
    private int hush, news;
    private volatile bool waiting;
    /// He began to speak: what somebody had said until then, no longer in `sound`.
    private float[]? unread;
    private readonly SemaphoreSlim more = new(0);

    /// `language`: "auto" or a code like "ar". `pause`: seconds of silence that end an instruction when nobody knows better (`Enough`).
    public Listener(string model, string language, double pause)
    {
        (this.model, this.language, this.pause) = (model, language, pause);
        _ = Task.Run(Work);
    }

    /// Takes the next piece of sound: 16,000 numbers a second from -1 to 1.
    public void Feed(ReadOnlySpan<float> piece)
    {
        double sum = 0;
        foreach (var s in piece) sum += s * s;
        var level = Math.Sqrt(sum / Math.Max(1, piece.Length));
        var speaks = Speaking();
        lock (gate) if (taken) speaks = false;
        // Quiet rooms and noisy ones: the floor follows the background slowly up and quickly down.
        floor = level < floor ? floor * 0.8 + level * 0.2 : Math.Min(0.03, floor * 1.004 + 0.000002);
        var isVoice = IsVoice(level);
        Loudness(speaks ? 0 : Math.Clamp(Math.Sqrt(level) * 3 - 0.2, 0, 1));
        lock (gate)
        {
            fed += piece.Length;
            hush = isVoice ? 0 : hush + piece.Length;
            if (speaks != own)
            {
                var goesOn = speaks && tail; // the other voice took over: what somebody has just said into it still counts
                if (speaks && !tail) { unread = lastVoice < 0 || skipping ? [] : [.. sound.Take(lastVoice + Rate / 5)]; Cut(sound.Count); }
                (ownEnd, tail, own) = (gone + sound.Count, !speaks, speaks);
                (voiced, lastVoice, skipping) = (0, -1, false);
                if (speaks && !goesOn) news = 0;
            }
            if (speaks || tail)
            {
                sound.AddRange(piece);
                if (sound.Count > Rate * 10) Cut(sound.Count - Rate * 10);
                if (isVoice) news += piece.Length;
                more.Release();
                return;
            }
            if (skipping)
            {
                if (hush < Rate / 4 && Asleep()) return;
                skipping = false;
                sound.Clear();
                (voiced, lastVoice) = (0, -1);
            }
            sound.AddRange(piece);
            if (isVoice) { voiced += piece.Length; lastVoice = sound.Count; }
            // Silence before the first word is kept only for a moment.
            else if (lastVoice < 0 && sound.Count > Rate * 4 / 10) sound.RemoveRange(0, sound.Count - Rate * 4 / 10);
        }
        more.Release();
    }

    private void Cut(int count) { count = Math.Clamp(count, 0, sound.Count); sound.RemoveRange(0, count); gone += count; }

    /// Which parts of 50 ms in `sound` are loud enough to be somebody speaking.
    private List<bool> Loud()
    {
        const int step = Rate / 20;
        var loud = new List<bool>();
        for (var at = 0; at + step <= sound.Count; at += step)
        {
            double sum = 0;
            for (var i = at; i < at + step; i++) sum += sound[i] * sound[i];
            loud.Add(IsVoice(Math.Sqrt(sum / step)));
        }
        return loud;
    }

    /// The breath after `from` in which somebody waited longest before going on, at least `Breath` long: where it begins and how long it is.
    /// Looking takes a second or more, and nobody holds their breath that long.
    private (int at, int length)? LongestBreath(int from)
    {
        const int step = Rate / 20;
        var loud = Loud();
        (int at, int length)? best = null;
        for (int i = 0, last = -1; i < loud.Count; i++)
        {
            if (!loud[i]) continue;
            if (last >= 0 && last * step > from && (i - last) * step >= Breath && (i - last) * step >= (best?.length ?? 0)) best = (last * step, (i - last) * step);
            last = i + 1;
        }
        return best;
    }
    private const int Breath = Rate * 4 / 10;

    /// How long it was quiet after `at` before somebody went on; null when nobody has.
    private int? WentOnAfter(int at)
    {
        const int step = Rate / 20;
        var loud = Loud();
        for (var i = (at + step - 1) / step; i < loud.Count; i++) if (loud[i]) return i * step - at;
        return null;
    }

    /// `sound` begins with something new from here on.
    private void Restart()
    {
        (voiced, lastVoice) = (0, -1);
        var loud = Loud();
        for (var i = 0; i < loud.Count; i++) if (loud[i]) { voiced += Rate / 20; lastVoice = (i + 1) * (Rate / 20); }
    }

    private bool IsVoice(double level) => level > Math.Max(0.007, floor * 3);

    /// Drops what turned out not to be for him: `looked` numbers of it, and the rest up to the next pause. What was said
    /// after a pause while he was looking stays; it may be his name.
    private void Forget(int looked)
    {
        const int step = Rate / 20, pause = 5; // 50 ms, 250 ms
        var loud = Loud();
        var from = -1;
        for (int i = Math.Max(0, looked / step - pause), quiet = 0; i < loud.Count && from < 0; i++) { quiet = loud[i] ? 0 : quiet + 1; if (quiet == pause) from = i + 1; }
        (voiced, lastVoice, skipping) = (0, -1, from < 0);
        if (from < 0) { sound.Clear(); return; }
        for (var i = from; i < loud.Count; i++) if (loud[i]) { voiced += step; lastVoice = (i + 1) * step; }
        var cut = Math.Min(sound.Count, Math.Max(0, (from - pause) * step));
        sound.RemoveRange(0, cut);
        if (lastVoice >= 0) lastVoice -= cut;
    }

    private async Task Work()
    {
        try
        {
            var factory = await VoiceModel.Get(model, stop.Token);
            var builder = factory.CreateBuilder().WithLanguage(language).WithThreads(Math.Clamp(Environment.ProcessorCount / 2, 2, 8)).WithNoContext();
            await using var processor = builder.Build();
            // Without a graphics card, short pieces get a shorter look: several times faster.
            slow = Whisper.net.LibraryLoader.RuntimeOptions.LoadedLibrary is Whisper.net.LibraryLoader.RuntimeLibrary.Cpu or Whisper.net.LibraryLoader.RuntimeLibrary.CpuNoAvx;
            await using var quick = slow ? builder.WithAudioContextSize(640).Build() : null;
            // Short looks for his name, first in the language it is most likely called in. One is enough without a graphics card.
            var tongues = (language is "en" ? new[] { "en", "ar" } : ["ar", "en"]).Take(slow ? 1 : 2).ToArray();
            await using var looks = new Looks(factory);
            // The language of what was said last; the best guess for a single word that comes next.
            var tongue = language is "ar" or "en" ? language : null;
            async Task<(bool called, string? answer, string words)> Named(float[] start, bool own)
            {
                string? half = null;
                var almost = false;
                var (arabic, english) = NameHint();
                foreach (var t in tongues)
                {
                    // With "Hey Chef" in mind the model hears "Chef" in any Arabic, so English is first read without it.
                    var words = await Read(looks.For(t, t == "ar" ? arabic : "", 640, own), start);
                    var (called, near, answer) = words.Length > 0 ? await IsName(words, own) : (false, false, null);
                    if (!called && near && t == "en" && english.Length > 0 && !almost) (called, _, answer) = await IsName(words = await Read(looks.For(t, english, 640, own), start), own);
                    if (!called && answer is not null) return (false, answer, words);
                    // Neither is his name for certain, but "نشيف" in one language and "Yes, chief" in the other are nothing else.
                    if (!called && near && !own && t == "en" && almost) called = true;
                    almost |= near && t == "ar" && words.TrimStart().FirstOrDefault() is >= '\u0621' and <= '\u064A'; // "chief" is somebody else
                    if (!called && near && own) half = "name"; // the rest of it may be in what comes next
                    if (!called) continue;
                    // "شيف" alone is what "Hey Chef" sounds like in Arabic, too: it says nothing about the language.
                    if (language == "auto" && t == "en") tongue = "en";
                    else if (language == "auto" && words.Any(c => c is >= '\u0621' and <= '\u064A') && !(words.Trim(' ', '.', '،', '؟') is "شيف" or "شف")) tongue = "ar";
                    return (true, answer, words);
                }
                return (false, half, "");
            }
            // Something short is read in the language spoken last, with what is likely now in mind.
            // The Egyptian model reads what is Arabic or English, once somebody pauses: while they still speak it would be too slow.
            var egyptian = VoiceModel.IsEgyptian(model) && (language is "auto" or "ar" or "en");
            var windows = VoiceModel.IsWindows(model);
            // More pieces of words than anybody says in that time: beyond them it goes round in circles, for seconds.
            static int Most(float[] piece) => piece.Length < Rate * 4 ? 50 : 160;
            async Task<string> Words(float[] piece, bool paused)
            {
                var (arabic, english) = ShortHint();
                // When it isn't sure of something short while an answer is expected, Whisper looks too: it knows what to expect, and never takes noise for one.
                var mayAnswer = arabic.Length > 0 && piece.Length < Rate * ShortFor();
                var wantsWord = WantsWord();
                if (windows && paused && await WindowsEars.Read(piece, language) is { } plain) return Tidy(plain, piece.Length / (double)Rate);
                // Told the language it is quicker; left to find it, it is surer of a single word.
                if (egyptian && paused && await EgyptianEars.Read(piece, language is "en" ? "English" : !wantsWord && (language is "ar" || piece.Length < Rate * 4 && tongue is not "en") ? "Arabic" : null, wantsWord ? 0.3 : EgyptianEars.Sure) is { } read && (read.Length > 0 || !mayAnswer || wantsWord)) return Tidy(read, piece.Length / (double)Rate);
                if ((paused || !(egyptian || windows)) && (language is "auto" or "ar" or "en") && piece.Length < Rate * ShortFor() && arabic.Length > 0 && (tongue ?? "ar") is var t) return await Read(looks.For(t, t == "ar" ? arabic : english, slow ? 640 : 0, once: true), piece);
                // What is only shown while somebody still speaks gets one try: a second and a third at something unclear took ten seconds,
                // and nothing else was heard in the meantime.
                var (words, spokenIn) = await ReadIn(quick is not null && piece.Length < Rate * 11 ? quick : !paused && (egyptian || windows) ? looks.For(language, "", 0, once: true, most: Most(piece)) : processor, piece);
                if (language != "auto" || words.Length == 0) return words;
                // Something short in Arabic comes back as Czech or Portuguese, or as a word or two of English. He is spoken to in Arabic or
                // English; which of them, the words before say better than two words of something new.
                var isSure = spokenIn is "ar" or "en" && (tongue is null || spokenIn == tongue || words.Count(c => c == ' ') >= 3);
                return isSure ? words : await Read(looks.For(tongue ?? "ar", "", slow ? 640 : 0, once: true, most: paused ? 0 : Most(piece)), piece);
            }
            var text = "";
            double? enough = null;
            var heardTo = 0;
            // Up to where `text` is all that was said, when the last look ended at a breath.
            var breathAt = 0;
            // The last look was only Whisper's, while somebody was still speaking.
            var rough = false;
            var called = false;
            // What his name was heard in, and where that ended: when nothing follows, a second reading ("Is she...") isn't a task.
            var (nameIn, nameTo) = ("", 0);
            // The words began while he spoke himself; and what the last look there took for an answer.
            var over = false;
            string? maybe = null;
            long maybeFrom = 0;
            // What is shown while somebody still speaks is read beside the rest: it may take seconds, and the end of a part can't wait for it.
            // `turn` tells whether it still belongs to what is being said.
            Task<(string words, int turn)>? sketch = null;
            var turn = 0;
            try { while (true)
            {
                waiting = true;
                await more.WaitAsync(stop.Token);
                waiting = false;
                while (more.CurrentCount > 0) await more.WaitAsync(stop.Token);
                float[]? piece = null;
                var paused = false;
                float[]? start = null;
                bool speaks, isLast = false, isOver = false;
                float[]? theirs;
                long startAt = 0, lookedTo = 0;
                lock (gate)
                {
                    speaks = own || tail;
                    (theirs, unread) = (unread, null);
                    var quiet = lastVoice < 0 ? 0 : sound.Count - lastVoice;
                    if (speaks)
                    {
                        // Now and then while he speaks, and as soon as somebody who said a word is quiet again.
                        isOver = hush >= Rate * 3 / 10;
                        isLast = tail;
                        if (tail ? isOver || gone + sound.Count - ownEnd >= Rate : sound.Count >= Rate / 2 && (maybe is not null ? gone + sound.Count - seen >= Rate * 4 / 10 : news >= Rate * 7 / 10 || news >= Rate / 5 && isOver))
                        {
                            // Two seconds, or more when the last look took long: nothing said in the meantime is left out.
                            var here = gone + sound.Count;
                            startAt = Math.Max(gone, Math.Clamp(seen - Rate * 12 / 10, here - Rate * 5, tail ? Math.Min(here - Rate * 2, ownEnd - Rate * 3 / 2) : here - Rate * 2));
                            // A word that may be an answer is looked at once more with what followed it.
                            if (maybe is not null) startAt = Math.Max(gone, Math.Max(maybeFrom, here - Rate * 5));
                            (seen, lookedTo) = (here, here);
                            start = [.. sound.Skip((int)(startAt - gone))];
                            news = 0;
                        }
                    }
                    else if (!called && !skipping && text.Length == 0 && Asleep())
                    {
                        if (voiced >= Rate / 5 && (quiet >= Rate / 4 || sound.Count >= Rate * 17 / 10)) start = [.. sound];
                        // A click or a cough.
                        else if (lastVoice >= 0 && quiet >= Rate / 2) { sound.Clear(); (voiced, lastVoice) = (0, -1); }
                    }
                }
                if (theirs is not null)
                {
                    // What somebody had said until he began to speak himself is theirs: all of it, not only what was read by then.
                    var (said, named) = (text, called);
                    turn++;
                    if (theirs.Length > Rate / 2 && (rough || text.Length == 0 || theirs.Length > heardTo + Rate / 2) && (called || text.Length > 0 || !Asleep()) && await Words(theirs, true) is { Length: > 0 } all) said = all;
                    // Only his name: a second reading of it ("Is she...") isn't a task.
                    if (named && theirs.Length - Rate / 5 <= nameTo && said.Count(c => c == ' ') < 3) said = nameIn;
                    (heardTo, breathAt, rough, text, enough, nameIn, nameTo) = (0, 0, false, "", null, "", 0);
                    if (said.Length > 0) { (called, over) = (false, false); Finished(said, named, false, null); }
                }
                if (start is not null)
                {
                    var (isHim, answer, words) = await Named(start, speaks);
                    if (isHim) Called();
                    // Half of "لازم" is "لا": it counts when it was followed by quiet, or is still there at the next look.
                    var isAnswer = answer is "yes" or "no" or "order" && (isOver || isLast || answer == maybe);
                    (maybe, maybeFrom) = (answer, startAt);
                    lock (gate)
                    {
                        if (isHim && speaks) { (taken, own, tail) = (own, false, false); Cut((int)(Math.Max(startAt, answer == "last" ? lookedTo - Rate * 13 / 10 : 0) - gone)); Restart(); (called, over, heardTo) = (true, true, 0); }
                        else if (isHim) (called, nameIn, nameTo) = (true, words, start.Length);
                        else if (!speaks) Forget(start.Length);
                        else if (isAnswer) { (maybe, news) = (null, 0); if (tail) { tail = false; Cut(sound.Count); Restart(); } }
                        else if (isLast && tail) { tail = false; Cut((int)(ownEnd - gone)); Restart(); }
                    }
                    if (isAnswer) Finished(words, false, true, null);
                    if (!isHim) continue;
                }
                else if (speaks || !called && text.Length == 0 && Asleep()) continue;
                int silence, spoken, length, end;
                var wentOn = false;
                // "لا" and "أيوه" are that short. While one is expected, a tenth of a second is enough; noise is never read as one of them.
                var least = ShortHint().arabic.Length > 0 ? Rate / 10 : Rate / 5 + 1;
                lock (gate)
                {
                    (length, end, spoken) = (sound.Count, lastVoice, voiced);
                    silence = end < 0 ? 0 : length - end;
                    // Something was said, and there is news since the last look.
                    paused = silence > Rate / 4;
                    // While the last look was taken, somebody may have taken a breath and gone on: that breath ends a part all the same.
                    if (breathAt > 0 && text.Length > 0 && WentOnAfter(breathAt) is { } waited)
                    {
                        if (waited >= (Awaits() || text.Count(c => c == ' ') < 2 ? Math.Max(enough ?? pause, pause) : enough ?? pause) * Rate) (wentOn, silence, end) = (true, waited, breathAt);
                        else breathAt = 0;
                    }
                    if (!wentOn && spoken >= least && LongestBreath(Math.Max(heardTo, Rate / 2)) is { } found) (paused, piece) = (true, [.. sound.Take(found.at + Rate / 5)]);
                    // As much as the speech model can take: all of it is looked at properly once, and what is said meanwhile is the next part.
                    var full = length >= Rate * 28;
                    if (!wentOn && piece is null && full && rough) (paused, piece) = (true, [.. sound.Take(end + Rate / 5)]);
                    else if (piece is not null) end = piece.Length - Rate / 5;
                    else if (!wentOn && full && !rough && heardTo > 0) (wentOn, end) = (true, heardTo); // also when nothing in it could be read
                    if (piece is null && !wentOn && spoken >= least && (rough && paused || end > heardTo) && (end - heardTo > Rate * 6 / 10 && !slow || silence > Rate / 4)) piece = [.. sound.Take(Math.Min(length, end + Rate / 4))];
                }
                if (sketch is { IsCompleted: true })
                {
                    var (words, of) = await sketch;
                    sketch = null;
                    if (of == turn && words.Length > 0 && words != text) { (text, enough) = (words, null); Heard(text); }
                }
                if (piece is not null && !paused && (egyptian || windows))
                {
                    if (sketch is not null || silence > Rate / 10) continue;
                    (heardTo, rough, breathAt) = (end, true, 0);
                    var (mine, now) = (turn, piece);
                    sketch = Task.Run(async () =>
                    {
                        var from = Environment.TickCount64;
                        var words = await Words(now, false);
                        Took?.Invoke($"{now.Length / (double)Rate:0.0} s of sound, so far: {Environment.TickCount64 - from} ms");
                        return (words, mine);
                    });
                    continue;
                }
                if (piece is not null)
                {
                    turn++;
                    heardTo = end;
                    rough = (egyptian || windows) && !paused;
                    var began = Environment.TickCount64;
                    var now = await Words(piece, paused);
                    var first = Environment.TickCount64;
                    breathAt = paused ? end : 0;
                    // His name, a long silence, and then the wish: read in one go, sometimes only the name comes back.
                    if (called && !over && nameTo > 0 && end > nameTo + Rate * 6 / 10 && now.Count(c => c == ' ') < 2) now = await Words(piece[Math.Min(nameTo, piece.Length - 1)..], paused) is { Length: > 0 } rest ? rest : now;
                    if (now != text || enough is null) { if (now != text) Heard(now); text = now; enough = text.Length > 0 ? await Enough(text, piece.Length / (double)Rate) : null; }
                    Took?.Invoke($"{piece.Length / (double)Rate:0.0} s of sound, {(paused ? "whole" : "so far")}: {first - began} ms, and {Environment.TickCount64 - first} ms more");
                    continue;
                }
                if (end < 0) continue;
                // Breath, or the end? A sound that is no word is forgotten sooner.
                if (!wentOn && silence < (enough ?? pause) * Rate && length < Rate * 28) continue;
                double? gap = null;
                lock (gate)
                {
                    if (text.Length > 0 || called)
                    {
                        var from = fed - sound.Count;
                        if (said is { } before) gap = Math.Max(0, (from + Math.Max(0, Loud().IndexOf(true)) * (Rate / 20) - before) / (double)Rate);
                        said = from + end;
                    }
                    sound.RemoveRange(0, Math.Min(sound.Count, wentOn ? end : Math.Max(end, length - Rate / 5)));
                    (voiced, lastVoice, taken) = (0, -1, false);
                    if (wentOn) Restart();
                }
                (heardTo, breathAt, rough) = (0, 0, false);
                turn++;
                var (byName, wasOver) = (called, over);
                (called, over) = (false, false);
                if (text.Length == 0 && !byName) continue;
                var whole = byName && !wasOver && text.Count(c => c == ' ') < 3 && end <= nameTo ? nameIn : text;
                (nameIn, nameTo) = ("", 0);
                (text, enough) = ("", null);
                if (language == "auto" && whole.Count(c => c == ' ') >= 2) tongue = Speaker.LanguageOf(whole) == "ar" ? "ar" : whole.Any(char.IsAsciiLetter) ? "en" : tongue;
                Finished(whole, byName, wasOver, gap);
            } }
            // The readers go away with this; nobody may be using one then.
            finally { if (sketch is not null) try { await sketch; } catch (Exception e) when (e is OperationCanceledException or InvalidOperationException) { } }
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { Failed(e.Message); }
    }

    /// Readers for short pieces, made when they are needed: one per language, for what it is told to expect.
    private sealed class Looks(WhisperFactory factory) : IAsyncDisposable
    {
        private readonly Dictionary<(string tongue, int context, bool plain, bool once, int most), (string hint, WhisperProcessor reader)> made = [];
        public WhisperProcessor For(string tongue, string hint, int context, bool once = false, int most = 0)
        {
            lock (made) return Make(tongue, hint, context, once, most);
        }
        private WhisperProcessor Make(string tongue, string hint, int context, bool once, int most)
        {
            if (made.TryGetValue((tongue, context, hint.Length == 0, once, most), out var known)) { if (known.hint == hint) return known.reader; known.reader.Dispose(); }
            var builder = factory.CreateBuilder().WithLanguage(tongue).WithThreads(Math.Clamp(Environment.ProcessorCount / 2, 2, 8)).WithNoContext();
            if (hint.Length > 0) builder = builder.WithPrompt(hint);
            if (context > 0) builder = builder.WithAudioContextSize(context);
            // No second and third try at something unclear: with his own voice in it, that takes seconds.
            if (once) builder = builder.WithTemperatureInc(0);
            if (most > 0) { builder.WithSingleSegment(); builder = builder.WithMaxTokensPerSegment(most); }
            var reader = builder.Build();
            made[(tongue, context, hint.Length == 0, once, most)] = (hint, reader);
            return reader;
        }
        public async ValueTask DisposeAsync() { foreach (var (_, reader) in made.Values) await reader.DisposeAsync(); }
    }

    private readonly SemaphoreSlim reading = new(1, 1);

    private async Task<string> Read(WhisperProcessor processor, float[] piece) => (await ReadIn(processor, piece)).text;

    /// The words, and the language they were read in.
    private async Task<(string text, string? language)> ReadIn(WhisperProcessor processor, float[] piece)
    {
        string? readAs = null;
        // The model wants at least a second.
        if (piece.Length < Rate * 11 / 10) Array.Resize(ref piece, Rate * 11 / 10);
        var parts = new List<string>();
        await reading.WaitAsync(stop.Token);
        try { await foreach (var part in processor.ProcessAsync(piece, stop.Token)) { parts.Add(part.Text.Trim()); readAs = part.Language; } }
        finally { reading.Release(); }
        return (Tidy(string.Join(' ', parts), piece.Length / (double)Rate), readAs);
    }

    [GeneratedRegex(@"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|♪")] private static partial Regex Noise();

    /// Drops what the model makes up when there is no speech: stage directions, thank-you lines and loops.
    internal static string Tidy(string text, double seconds)
    {
        text = Regex.Replace(Noise().Replace(text, " "), @"\s+", " ").Trim();
        var words = text.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(w => w.Trim('.', ',', '!', '?', '،', '؟')).ToArray();
        if (words.Length == 0 || !text.Any(char.IsLetterOrDigit)) return "";
        if (words.Length / Math.Max(seconds, 0.5) > 8) return "";
        for (int i = 1, run = 1; i < words.Length; i++) if ((run = words[i] == words[i - 1] ? run + 1 : 1) >= 5) return "";
        var line = string.Join(' ', words);
        return line is "thank you" or "thanks for watching" or "you" or "thank you for watching" or "شكرا" or "شكرا للمشاهدة" or "اشتركوا في القناة" or "ترجمة نانسي قنقر" or "نانسي قنقر" or "موسيقى" or "المترجمات لكثير من الوصف" ? "" : text;
    }

    public void Dispose() => stop.Cancel();
}

/// The microphone Windows uses by default, as a stream of 16,000 numbers a second.
internal sealed class MicrophoneInput : IDisposable
{
    [StructLayout(LayoutKind.Sequential, Pack = 1)] private struct Format { public ushort tag, channels; public uint rate, bytes; public ushort align, bits, extra; }
    [StructLayout(LayoutKind.Sequential)] private struct Header { public nint data; public uint length, recorded; public nint user; public uint flags, loops; public nint next, reserved; }
    [DllImport("winmm.dll")] private static extern int waveInOpen(out nint device, uint id, in Format format, nint callback, nint instance, uint flags);
    [DllImport("winmm.dll")] private static extern int waveInPrepareHeader(nint device, nint header, int size);
    [DllImport("winmm.dll")] private static extern int waveInUnprepareHeader(nint device, nint header, int size);
    [DllImport("winmm.dll")] private static extern int waveInAddBuffer(nint device, nint header, int size);
    [DllImport("winmm.dll")] private static extern int waveInStart(nint device);
    [DllImport("winmm.dll")] private static extern int waveInReset(nint device);
    [DllImport("winmm.dll")] private static extern int waveInClose(nint device);
    [DllImport("winmm.dll")] private static extern uint waveInGetNumDevs();

    public delegate void Piece(ReadOnlySpan<float> sound);

    private const int Samples = 800, Buffers = 8; // 50 ms each
    private readonly nint device, memory;
    private readonly AutoResetEvent filled = new(false);
    private readonly Thread thread;
    private volatile bool ended;

    public MicrophoneInput(Piece hear)
    {
        if (waveInGetNumDevs() == 0) throw new InvalidOperationException(L("No microphone was found. Connect one, or choose one in Windows Settings > System > Sound.", "مفيش ميكروفون. وصّل واحد، أو اختاره من إعدادات ويندوز: النظام، ثم الصوت."));
        var format = new Format { tag = 1, channels = 1, rate = Listener.Rate, bytes = Listener.Rate * 2, align = 2, bits = 16 };
        var problem = waveInOpen(out device, uint.MaxValue, format, filled.SafeWaitHandle.DangerousGetHandle(), 0, 0x50000);
        if (problem != 0) throw new InvalidOperationException(L($"Windows couldn't open the microphone ({problem}). Another app may be using it, or it is turned off in Privacy settings.", $"ويندوز ما عرفش يفتح الميكروفون ({problem}). ممكن برنامج تاني بيستخدمه، أو يكون مقفول من إعدادات الخصوصية."));
        var size = Marshal.SizeOf<Header>();
        memory = Marshal.AllocHGlobal(Buffers * (size + Samples * 2));
        for (var i = 0; i < Buffers; i++)
        {
            var header = memory + i * size;
            Marshal.StructureToPtr(new Header { data = memory + Buffers * size + i * Samples * 2, length = Samples * 2 }, header, false);
            waveInPrepareHeader(device, header, size);
            waveInAddBuffer(device, header, size);
        }
        thread = new Thread(() =>
        {
            var next = 0;
            var numbers = new short[Samples];
            var sound = new float[Samples];
            while (!ended)
            {
                filled.WaitOne(200);
                while (!ended)
                {
                    var header = memory + next * size;
                    var state = Marshal.PtrToStructure<Header>(header);
                    if ((state.flags & 1) == 0) break;
                    var count = Math.Min(Samples, (int)state.recorded / 2);
                    Marshal.Copy(state.data, numbers, 0, count);
                    for (var i = 0; i < count; i++) sound[i] = numbers[i] / 32768f;
                    waveInAddBuffer(device, header, size);
                    next = (next + 1) % Buffers;
                    if (count > 0) hear(sound.AsSpan(0, count));
                }
            }
        }) { IsBackground = true, Name = "microphone" };
        thread.Start();
        waveInStart(device);
    }

    public void Dispose()
    {
        if (ended) return;
        ended = true;
        thread.Join(500);
        waveInReset(device);
        var size = Marshal.SizeOf<Header>();
        for (var i = 0; i < Buffers; i++) waveInUnprepareHeader(device, memory + i * size, size);
        waveInClose(device);
        Marshal.FreeHGlobal(memory);
    }
}

/// Plays recordings as if they were said into a microphone: whenever next.wav (16 kHz, one channel) is put into the folder it
/// is heard once, at its own pace, with silence before and after. For tests of the whole app.
internal sealed class TapeInput : IDisposable
{
    private volatile bool ended;
    public TapeInput(string folder, MicrophoneInput.Piece hear) => new Thread(() =>
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        float[] sound = [];
        for (long at = 0, played = 0; !ended; at++)
        {
            var next = Path.Combine(folder, "next.wav");
            if (played >= sound.Length && File.Exists(next))
                try
                {
                    var bytes = File.ReadAllBytes(next);
                    File.Delete(next);
                    sound = new float[(bytes.Length - 44) / 2];
                    for (var i = 0; i < sound.Length; i++) sound[i] = BitConverter.ToInt16(bytes, 44 + i * 2) / 32768f;
                    played = 0;
                }
                catch (IOException) { }
            var piece = new float[800];
            for (var i = 0; i < 800 && played < sound.Length; i++) piece[i] = sound[played++];
            hear(piece);
            var wait = (at + 1) * 50 - clock.ElapsedMilliseconds;
            if (wait > 0) Thread.Sleep((int)wait);
        }
    }) { IsBackground = true, Name = "tape" }.Start();
    public void Dispose() => ended = true;
}

/// Reads Chef's answers aloud, with the voices of Windows or with the user's own voice server.
internal sealed class Speaker : IDisposable
{
    private readonly Windows.Media.SpeechSynthesis.SpeechSynthesizer voice = new();
    private readonly Windows.Media.Playback.MediaPlayer player = new() { AudioCategory = Windows.Media.Playback.MediaPlayerAudioCategory.Speech };
    private readonly ConcurrentQueue<string> waiting = new();
    private int running, turn;
    private long quietFrom;

    public bool Speaking => sounding || Environment.TickCount64 < quietFrom;
    private volatile bool sounding;
    /// Since when he is quiet, in thousandths of a second.
    public long QuietFor => Speaking ? 0 : Words.Length == 0 ? long.MaxValue : Environment.TickCount64 - quietFrom;
    /// What he says now, or said a moment ago.
    public string Words { get; private set; } = "";
    /// He doesn't talk over somebody.
    public Func<bool> Wait { get; set; } = () => false;
    /// Spoken replies are on. Turned off in the middle of a sentence, he stops there.
    public Func<bool> Allowed { get; set; } = () => true;
    /// The user's own voice server speaks, not Windows. When it can't, no other voice comes in.
    public Func<SpeechServer?> Server { get; set; } = () => null;
    /// Which voice is chosen. Another one in the middle of a sentence: he stops there.
    public Func<string> Chosen { get; set; } = () => "";
    /// The server began to speak, or couldn't, and why. Any thread.
    public Action Began { get; set; } = () => { };
    public Action<string> Failed { get; set; } = _ => { };
    private CancellationTokenSource? asking;

    public Speaker()
    {
        voice.Options.SpeakingRate = 1.1;
        player.IsMuted = Environment.GetEnvironmentVariable("CHEF_MUTE") == "1"; // tests
    }

    /// The language a text is in, as far as choosing a voice goes.
    internal static string LanguageOf(string text) => text.Any(c => c is >= '\u0600' and <= '\u06FF') ? "ar" : System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName is "ar" or "iv" ? "en" : System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;

    public static bool HasVoice(string language) => Windows.Media.SpeechSynthesis.SpeechSynthesizer.AllVoices.Any(v => v.Language.StartsWith(language, StringComparison.OrdinalIgnoreCase));

    public void Say(string text)
    {
        waiting.Enqueue(text);
        if (Interlocked.Exchange(ref running, 1) == 0) _ = Task.Run(Play);
    }

    private async Task Play()
    {
        var mine = turn;
        try
        {
            while (mine == turn && waiting.TryDequeue(out var text))
            {
                if (!Allowed()) continue;
                var who = Chosen();
                if (Server() is { } server) { await Play(server, text, mine); continue; }
                var language = LanguageOf(text);
                var voices = Windows.Media.SpeechSynthesis.SpeechSynthesizer.AllVoices;
                if ((voices.FirstOrDefault(v => v.Language == "ar-EG" && language == "ar") ?? voices.FirstOrDefault(v => v.Language.StartsWith(language, StringComparison.OrdinalIgnoreCase))) is not { } chosen) continue;
                voice.Voice = chosen;
                using var sound = await voice.SynthesizeTextToStreamAsync(text);
                await Play(sound, sound.ContentType, text, mine, () => Allowed() && Chosen() == who);
            }
        }
        catch (Exception) { /* no sound device: the text is on the screen */ }
        finally { quietFrom = sounding ? Environment.TickCount64 + 300 : quietFrom; sounding = false; Interlocked.Exchange(ref running, 0); }
        if (!waiting.IsEmpty && Interlocked.Exchange(ref running, 1) == 0) _ = Task.Run(Play);
    }

    /// One sound to its end, or to where he is stopped. False when it can't be played.
    private async Task<bool> Play(Windows.Storage.Streams.IRandomAccessStream sound, string type, string text, int mine, Func<bool> goesOn)
    {
        for (var i = 0; i < 60 && mine == turn && Wait(); i++) await Task.Delay(100);
        if (mine != turn) return true;
        (Words, sounding) = (text, true);
        var done = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        void End(Windows.Media.Playback.MediaPlayer p, object? _) => done.TrySetResult(true);
        void Broken(Windows.Media.Playback.MediaPlayer p, Windows.Media.Playback.MediaPlayerFailedEventArgs _) => done.TrySetResult(false);
        player.MediaEnded += End;
        player.MediaFailed += Broken;
        player.Source = Windows.Media.Core.MediaSource.CreateFromStream(sound, type);
        player.Play();
        while (mine == turn && goesOn() && await Task.WhenAny(done.Task, Task.Delay(100)) != done.Task) { }
        player.MediaEnded -= End;
        player.MediaFailed -= Broken;
        player.Pause();
        quietFrom = Environment.TickCount64 + 300;
        sounding = false;
        return !done.Task.IsCompleted || done.Task.Result;
    }

    /// A text from the server: the first sentence as soon as it is there, and each next one is made while he says the one before.
    private async Task Play(SpeechServer server, string text, int mine)
    {
        using var stop = asking = new CancellationTokenSource();
        var who = Chosen();
        bool GoesOn() => mine == turn && Allowed() && Chosen() == who;
        try
        {
            var pieces = SpeechServer.Pieces(text);
            Task<(byte[] sound, string type)>? next = null;
            for (var i = 0; i < pieces.Count && GoesOn(); i++)
            {
                var made = next ?? server.Say(pieces[i], stop.Token);
                while (await Task.WhenAny(made, Task.Delay(100)) != made) if (!GoesOn()) { _ = made.ContinueWith(t => t.Exception, TaskContinuationOptions.OnlyOnFaulted); return; }
                var (bytes, type) = await made;
                next = i + 1 < pieces.Count ? server.Say(pieces[i + 1], stop.Token) : null;
                _ = next?.ContinueWith(t => t.Exception, TaskContinuationOptions.OnlyOnFaulted); // seen when its turn comes, or not needed any more
                if (!GoesOn()) return;
                if (i == 0) Began();
                using var sound = new MemoryStream(bytes).AsRandomAccessStream();
                if (!await Play(sound, type, text, mine, GoesOn)) throw new InvalidDataException(L("its sound can't be played", "صوته ما بيشتغلش"));
            }
        }
        catch (Exception e) // whatever it is, the user is told why nobody speaks
        {
            if (!GoesOn()) return; // he was told to be quiet
            waiting.Clear();
            Failed(e is OperationCanceledException ? L("it took too long", "اتأخر قوي") : e.Message);
        }
        finally { asking = null; try { stop.Cancel(); } catch (AggregateException) { } }
    }

    /// Something is being said or waits to be.
    public bool Busy => running > 0;

    /// Quiet at once.
    public void Stop()
    {
        turn++;
        waiting.Clear();
        player.Pause();
        try { asking?.Cancel(); } catch (ObjectDisposedException) { }
    }
    public void Dispose() { Stop(); player.Dispose(); voice.Dispose(); }
}
