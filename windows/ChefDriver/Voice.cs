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
    private static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Chef Driver", "voice");
    private static string PathOf(Kind kind) => Path.Combine(Folder, kind.File);
    public static bool IsHere(string id) => File.Exists(PathOf(Of(id)));

    /// What the settings show: "Ready", "Downloading… 42%"…
    public static string State { get; private set; } = "";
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
            if (loaded is not null && loadedId == kind.Id) return loaded;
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
        await Task.Delay(TimeSpan.FromMinutes(4));
        if (mine != use) return;
        await gate.WaitAsync();
        try { if (mine == use) { loaded?.Dispose(); loaded = null; } } finally { gate.Release(); }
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
        if (sum != kind.Sha256) { File.Delete(part); throw new InvalidDataException("the download was damaged. Please try again."); }
        File.Move(part, PathOf(kind), true);
    }
}

/// Listens, shows the words while they are spoken, and hands over each finished instruction. Audio stays in memory and
/// is dropped as soon as it has been turned into text.
internal sealed partial class Listener : IDisposable
{
    public const int Rate = 16000;

    public Action<string> Words { get; init; } = _ => { };
    public Action<string> Finished { get; init; } = _ => { };
    public Action<double> Loudness { get; init; } = _ => { };
    public Action<string> Failed { get; init; } = _ => { };
    /// While true, what comes in is ignored (Chef himself is speaking).
    public Func<bool> Deaf { get; init; } = () => false;

    private readonly string model, language;
    private readonly double pause;
    private readonly bool early;
    private readonly object gate = new();
    private readonly List<float> sound = [];
    private readonly CancellationTokenSource stop = new();
    private double floor = 0.004;
    private int voiced, lastVoice = -1;
    private bool slow;
    private readonly SemaphoreSlim more = new(0);

    /// `language`: "auto" or a code like "ar". `pause`: seconds of silence that end an instruction. `early`: a short
    /// breath is enough once something can be done; the rest is added while Chef already works.
    public Listener(string model, string language, double pause, bool early)
    {
        (this.model, this.language, this.pause, this.early) = (model, language, pause, early);
        _ = Task.Run(Work);
    }

    /// Takes the next piece of sound: 16,000 numbers a second from -1 to 1.
    public void Feed(ReadOnlySpan<float> piece)
    {
        double sum = 0;
        foreach (var s in piece) sum += s * s;
        var level = Math.Sqrt(sum / Math.Max(1, piece.Length));
        if (Deaf()) { Loudness(0); lock (gate) { sound.Clear(); (voiced, lastVoice) = (0, -1); } return; }
        // Quiet rooms and noisy ones: the floor follows the background slowly up and quickly down.
        floor = level < floor ? floor * 0.8 + level * 0.2 : Math.Min(0.03, floor * 1.004 + 0.000002);
        var isVoice = level > Math.Max(0.007, floor * 3);
        Loudness(Math.Clamp(Math.Sqrt(level) * 3 - 0.2, 0, 1));
        lock (gate)
        {
            sound.AddRange(piece);
            if (isVoice) { voiced += piece.Length; lastVoice = sound.Count; }
            // Silence before the first word is kept only for a moment.
            else if (lastVoice < 0 && sound.Count > Rate * 4 / 10) sound.RemoveRange(0, sound.Count - Rate * 4 / 10);
        }
        more.Release();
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
            var text = "";
            var heardTo = 0;
            while (true)
            {
                await more.WaitAsync(stop.Token);
                while (more.CurrentCount > 0) await more.WaitAsync(stop.Token);
                float[]? piece = null;
                int silence, spoken, length, end;
                lock (gate)
                {
                    (length, end, spoken) = (sound.Count, lastVoice, voiced);
                    silence = end < 0 ? 0 : length - end;
                    // Something was said, and there is news since the last look.
                    if (spoken > Rate / 5 && end > heardTo && (end - heardTo > Rate * 6 / 10 && !slow || silence > Rate / 4)) piece = [.. sound.Take(Math.Min(length, end + Rate / 4))];
                }
                if (piece is not null)
                {
                    heardTo = end;
                    var now = await Read(quick is not null && piece.Length < Rate * 11 ? quick : processor, piece);
                    if (now != text) { text = now; Words(text); }
                    continue;
                }
                if (end < 0) continue;
                // Breath, or the end? A sound that is no word is forgotten sooner.
                var enough = early && text.Split(' ').Length >= 3 && !Unfinished().IsMatch(text) ? Math.Min(pause, 0.42) : pause;
                if (silence < enough * Rate && length < Rate * 28) continue;
                lock (gate)
                {
                    sound.RemoveRange(0, Math.Min(sound.Count, Math.Max(end, length - Rate / 5)));
                    (voiced, lastVoice) = (0, -1);
                }
                heardTo = 0;
                if (text.Length == 0) continue;
                var said = text;
                text = "";
                Finished(said);
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { Failed(e.Message); }
    }

    private async Task<string> Read(WhisperProcessor processor, float[] piece)
    {
        // The model wants at least a second.
        if (piece.Length < Rate * 11 / 10) Array.Resize(ref piece, Rate * 11 / 10);
        var parts = new List<string>();
        await foreach (var part in processor.ProcessAsync(piece, stop.Token)) parts.Add(part.Text.Trim());
        return Tidy(string.Join(' ', parts), piece.Length / (double)Rate);
    }

    /// Ends in the middle of a thought.
    [GeneratedRegex(@"(\b(and|then|the|a|an|to|of|in|on|with|for|or|my|from|at)|\sو|ثم|وبعدين|في|على|من|عشان|بتاع|[,،:-])\s*$", RegexOptions.IgnoreCase)] private static partial Regex Unfinished();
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
        return line is "thank you" or "thanks for watching" or "you" or "thank you for watching" or "شكرا" or "شكرا للمشاهدة" or "اشتركوا في القناة" or "ترجمة نانسي قنقر" or "نانسي قنقر" ? "" : text;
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
        if (waveInGetNumDevs() == 0) throw new InvalidOperationException("No microphone was found. Connect one, or choose one in Windows Settings > System > Sound.");
        var format = new Format { tag = 1, channels = 1, rate = Listener.Rate, bytes = Listener.Rate * 2, align = 2, bits = 16 };
        var problem = waveInOpen(out device, uint.MaxValue, format, filled.SafeWaitHandle.DangerousGetHandle(), 0, 0x50000);
        if (problem != 0) throw new InvalidOperationException($"Windows couldn't open the microphone ({problem}). Another app may be using it, or it is turned off in Privacy settings.");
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

/// Reads Chef's answers aloud with the voices of Windows.
internal sealed class Speaker : IDisposable
{
    private readonly Windows.Media.SpeechSynthesis.SpeechSynthesizer voice = new();
    private readonly Windows.Media.Playback.MediaPlayer player = new() { AudioCategory = Windows.Media.Playback.MediaPlayerAudioCategory.Speech };
    private readonly ConcurrentQueue<string> waiting = new();
    private int running, turn;
    private long quietFrom;

    public bool Speaking => running > 0 || Environment.TickCount64 < quietFrom;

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
                var language = LanguageOf(text);
                var voices = Windows.Media.SpeechSynthesis.SpeechSynthesizer.AllVoices;
                if ((voices.FirstOrDefault(v => v.Language == "ar-EG" && language == "ar") ?? voices.FirstOrDefault(v => v.Language.StartsWith(language, StringComparison.OrdinalIgnoreCase))) is not { } chosen) continue;
                voice.Voice = chosen;
                using var sound = await voice.SynthesizeTextToStreamAsync(text);
                var done = new TaskCompletionSource();
                void End(Windows.Media.Playback.MediaPlayer p, object? _) => done.TrySetResult();
                void Broken(Windows.Media.Playback.MediaPlayer p, Windows.Media.Playback.MediaPlayerFailedEventArgs _) => done.TrySetResult();
                player.MediaEnded += End;
                player.MediaFailed += Broken;
                player.Source = Windows.Media.Core.MediaSource.CreateFromStream(sound, sound.ContentType);
                player.Play();
                while (mine == turn && await Task.WhenAny(done.Task, Task.Delay(100)) != done.Task) { }
                player.MediaEnded -= End;
                player.MediaFailed -= Broken;
                player.Pause();
            }
        }
        catch (Exception) { /* no sound device: the text is on the screen */ }
        finally { quietFrom = Environment.TickCount64 + 300; Interlocked.Exchange(ref running, 0); }
        if (!waiting.IsEmpty && Interlocked.Exchange(ref running, 1) == 0) _ = Task.Run(Play);
    }

    public void Stop() { turn++; waiting.Clear(); }
    public void Dispose() { Stop(); player.Dispose(); voice.Dispose(); }
}
