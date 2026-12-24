using System.Text.Json.Nodes;

namespace ChefDriver;

/// Hears what is said while the finger is up, and only then. The sound stays in memory and is dropped once it is text.
/// `read`: turns sound into words; "" for something unclear, null when no speech model answered.
internal sealed class HandEars(HandLine line, Func<float[], Task<string?>> read) : IDisposable
{
    /// What was said, from when to when (`Now`), and what HandCore makes of it. On any thread, like everything here that is told.
    public Action<string, double, double, JsonObject> Said { get; set; } = (_, _, _, _) => { };
    public Action<bool> Voice { get; set; } = _ => { };
    /// What became of each sound that could have been a sentence (knock, unsure, late, dropped, noModel, words), how loud it and the room were, and how long. Never the words.
    public Action<string, double, double, double> Fate { get; set; } = (_, _, _, _) => { };
    /// Opens the microphone, or a recording for tests.
    public Func<MicrophoneInput.Piece, IDisposable> Microphone { get; init; } = hear => new MicrophoneInput(hear);

    public static double Now => Environment.TickCount64 / 1000.0;
    /// Until when what was said counts no more.
    public double DroppedAt { get; private set; }

    private readonly Lock gate = new();
    private IDisposable? microphone;
    private readonly List<float> sound = [];
    private bool isOpen, wasVoice, isReading;
    /// The finger is up. It may be down again before the microphone is open.
    private bool isWanted;
    private double? closesAt;
    /// Goes up when everything that was said so far counts no more.
    private int round;
    /// Read at the first short silence: a quick command is done then and there, and anything else is ready when the sentence ends.
    private (double key, Task<string?> text)? early;

    /// The finger is up. Doesn't wait for the microphone.
    public Task Begin() { lock (gate) isWanted = true; return Task.Run(Open); }

    internal void Open()
    {
        lock (gate)
        {
            if (!isWanted) return;
            closesAt = null;
            if (isOpen) return;
            sound.Clear();
            early = null;
            line.Ask("open");
            isOpen = true;
        }
        try
        {
            var mine = Microphone(Take);
            lock (gate) { if (isOpen && microphone is null) { microphone = mine; return; } }
            mine.Dispose();
        }
        catch (InvalidOperationException) { lock (gate) isOpen = false; } // no microphone: pointing goes on without it
    }

    /// The finger went down. Who is in the middle of a sentence is heard out, and who is about to say one has a moment.
    public void Close() { lock (gate) { isWanted = false; if (isOpen) closesAt ??= Now + 1.5; } }

    /// Stop, the lock screen, the switch: at once, and what was said is forgotten.
    public void Drop() { DroppedAt = Now; lock (gate) { round++; isWanted = false; } End(); }
    public void Dispose() => Drop();

    private void End()
    {
        IDisposable? old;
        bool spoke;
        lock (gate)
        {
            (old, microphone, spoke, wasVoice) = (microphone, null, wasVoice, false);
            (isOpen, closesAt, early) = (false, null, null);
            sound.Clear();
        }
        // The microphone waits for its own thread when it closes, and that thread may be right here.
        if (old is not null) Task.Run(old.Dispose);
        if (spoke) Voice(false);
    }

    private const double Rate = Listener.Rate;

    /// The next piece of sound, on the microphone's thread.
    internal void Take(ReadOnlySpan<float> piece)
    {
        if (piece.Length == 0) return;
        double sum = 0, now = Now;
        foreach (var s in piece) sum += s * s;
        var ends = false;
        bool? speaks = null;
        lock (gate)
        {
            if (!isOpen) return;
            if (line.Ask("gate", new() { ["level"] = Math.Sqrt(sum / piece.Length), ["seconds"] = piece.Length / Rate, ["at"] = now }) is not { } heard) return;
            sound.AddRange(piece);
            var isVoice = (bool?)heard["voice"] == true;
            if (isVoice != wasVoice) speaks = wasVoice = isVoice;
            double loudest = (double)heard["loudest"]!, room = (double)heard["room"]!, last = (double)heard["last"]!;
            var began = (double?)heard["began"];
            if (heard["from"] is not null)
            {
                double from = (double)heard["from"]!, to = (double)heard["to"]!;
                var (samples, mine, before) = (sound.ToArray(), round, early);
                sound.Clear();
                early = null;
                if ((bool?)heard["counts"] != true) Fate("knock", loudest, room, to - from);
                else _ = Tell(before is { } b && b.key == to ? b.text : read(samples), from, to, mine, loudest, room);
            }
            // Only for something short, which could be a command, and one at a time: a long talk is read once, at its end.
            else if (began is { } start && last - start < 3.5 && !isReading && (bool?)heard["rests"] == true && early?.key != last)
            {
                isReading = true;
                var text = read(sound.ToArray());
                early = (last, text);
                _ = Early(text, start, last, round, loudest, room);
            }
            // A moment from before the voice belongs to the sentence: words begin softly.
            else if (began is null && sound.Count > Rate * 0.5) sound.RemoveRange(0, sound.Count - (int)(Rate * 0.5));
            if (closesAt is { } at && now > at && began is null) ends = true;
        }
        if (speaks is { } on) Voice(on);
        if (ends) End();
    }

    private async Task Early(Task<string?> reading, double from, double to, int mine, double loudest, double room)
    {
        string? text = null;
        try { text = await reading; } catch (Exception) { }
        JsonObject? meant = null;
        lock (gate)
        {
            isReading = false;
            // Nothing more was said since, and it is a command: it is done now, without the wait for the end of the sentence.
            if (mine != round || early?.key != to || text is not { Length: > 0 }) return;
            meant = line.Ask("heard", new() { ["text"] = text, ["from"] = from, ["to"] = to });
            if (meant?["quick"] is null) return;
            line.Ask("cut");
            sound.Clear();
            early = null;
        }
        await Tell(Task.FromResult<string?>(text), from, to, mine, loudest, room, meant);
    }

    private async Task Tell(Task<string?> reading, double from, double to, int mine, double loudest, double room, JsonObject? meant = null)
    {
        string? text = null;
        try { text = await reading; } catch (Exception) { }
        // An answer that comes long after (the model was still loading) could do something nobody expects any more.
        var fate = text is null ? "noModel" : mine != round ? "dropped" : Now - to > 8 ? "late" : text.Length == 0 ? "unsure" : "words";
        Fate(fate, loudest, room, to - from);
        if (fate != "words") return;
        meant ??= line.Ask("heard", new() { ["text"] = text, ["from"] = from, ["to"] = to });
        if (meant is not null) Said(text!, from, to, meant);
    }

    /// Chef's own speech model, the one he listens with, once in memory.
    public static async Task<string?> Read(float[] samples, SettingsStore settings)
    {
        if (ChefDriver.VoiceModel.IsWindows(settings.VoiceModel)) return await WindowsEars.Read(samples, settings.VoiceLanguage);
        if (ChefDriver.VoiceModel.IsEgyptian(settings.VoiceModel) && await EgyptianEars.Read(samples, settings.VoiceLanguage == "auto" ? null : settings.VoiceLanguage) is { } said) return said;
        if (!ChefDriver.VoiceModel.IsHere(settings.VoiceModel)) return null;
        var factory = await ChefDriver.VoiceModel.Get(settings.VoiceModel);
        if (samples.Length < Listener.Rate * 11 / 10) Array.Resize(ref samples, Listener.Rate * 11 / 10);
        await using var reader = factory.CreateBuilder().WithLanguage(settings.VoiceLanguage).WithThreads(Math.Clamp(Environment.ProcessorCount / 2, 2, 8)).WithNoContext().Build();
        var parts = new List<string>();
        await foreach (var part in reader.ProcessAsync(samples)) parts.Add(part.Text.Trim());
        return Listener.Tidy(string.Join(' ', parts), samples.Length / Rate);
    }

    /// A speech model is on this PC.
    public static bool IsReady(SettingsStore settings) => ChefDriver.VoiceModel.IsWindows(settings.VoiceModel) || ChefDriver.VoiceModel.IsEgyptian(settings.VoiceModel) || ChefDriver.VoiceModel.IsHere(settings.VoiceModel);
}
