using System.Windows.Threading;

namespace ChefDriver;

/// The live voice in the app: when its line opens, what it may hear, and what counts. The ears on this PC go on listening
/// beside it. They know his name, the short orders and the approvals; the live voice adds the better words for a wish, and speaks.
internal sealed partial class ChefApp
{
    private LiveVoice? live;
    private LiveSign? sign;
    private readonly LiveTurns turns = new();
    private readonly DispatcherTimer liveWatch = new() { Interval = TimeSpan.FromMilliseconds(250) };
    /// The words now being spoken began while the live voice heard them, too.
    private bool heardLive, wasInWords, askedLive;
    /// The last task was spoken, so the answer is, too.
    private bool spokenTask;
    /// Whether each thing the brain is asked about came from the live voice, in order.
    private readonly Queue<bool> fromLive = new();
    private long cleanAt = -10000;
    private volatile bool usesClean;
    private string noticed = "";

    private bool LiveChosen => settings.VoiceServer == LiveVoice.Id;

    /// The user called him or clicked the microphone: the only two things that open the line.
    private void OpenLive()
    {
        if (!LiveChosen || task is not null) return;
        if (live is null)
        {
            live = new LiveVoice(settings, new LiveUse(SettingsStore.Folder), async () => await CodexLink.Open(), () => new LiveSound(), act => Dispatcher.BeginInvoke(act))
            {
                Fed = tape is not null, Changed = ShowLive, Asked = OnLiveAsked, Broke = OnLiveBroke, Unsaid = SayHere, Heard = piece => TakeIn(piece, clean: true), Log = text => Log("live", text),
                Working = () => busy || team is not null, Wait = () => listener?.InSpeech == true && awake,
            };
            liveWatch.Tick += (_, _) => WatchLive();
            liveWatch.Start();
        }
        LiveMayHear();
        _ = live.Open();
    }

    /// The user's voice leaves this PC only while he listens to them, and never while a question is open: its answer is for the ears here.
    private void LiveMayHear() => live?.Listen(LiveChosen && awake && listener is not null && microphone is not null && !panel.IsAsking && !panel.AsksValue);

    private void WatchLive()
    {
        if (live is null) return;
        if (!LiveChosen || live.State != LiveState.Off && Desktop.Locked()) live.Close();
        LiveMayHear();
        live.Tick();
        if (turns.Due(Environment.TickCount64, listener?.InSpeech == true) is not { } due) return;
        if (!due.orphan) { Wish(due.text); return; }
        // The ears here heard nothing of it. Whether it is for him is still for the brain to say, and only a wish can come of it.
        if (!awake || panel.IsAsking || panel.AsksValue || listener is null) return;
        fromLive.Enqueue(true);
        Tell("heard", new() { ["text"] = due.text, ["called"] = false, ["open"] = true });
    }

    /// Sound for the ears here: from the microphone, or from the web engine, which has taken Chef's own voice out of it. They change
    /// places only between two things said, so that no word is cut. Any thread.
    private void TakeIn(ReadOnlySpan<float> piece, bool clean = false)
    {
        var time = Environment.TickCount64;
        if (clean)
        {
            Interlocked.Exchange(ref cleanAt, time);
            if (!usesClean && listener?.InSpeech == true) return;
            usesClean = true;
        }
        else
        {
            live?.Feed(piece);
            if (usesClean && time - Interlocked.Read(ref cleanAt) < 400) return;
            usesClean = false;
        }
        listener?.Feed(piece);
    }

    private void ShowLive()
    {
        if (live is null || live.State == LiveState.Off) { usesClean = false; sign?.Hide(); LiveMayHear(); return; }
        (sign ??= new()).Show(live.State, live.Hears, live.Use.Minutes, settings.LiveMinutes, BarWords.Arabic(settings));
    }

    /// The live voice handed a wish over.
    private void OnLiveAsked(string text)
    {
        // While a question is open the microphone is cut; what comes now is from before.
        if (panel.IsAsking || panel.AsksValue || listener is null) return;
        if (tape is not null) Log("live heard", text);
        if (turns.Live(text, Environment.TickCount64) is { } ready) Wish(ready);
    }

    /// A wish as the ears here heard it. With the live voice listening too, its reading is waited for a moment.
    private void OnWish(string text)
    {
        if (live is not { IsOn: true } || panel.IsAsking || panel.AsksValue) { Wish(text); return; }
        if (turns.Local(text, Environment.TickCount64, askedLive) is { } ready) Wish(ready);
    }

    private void Wish(string text)
    {
        if (!busy) begunTo = Environment.TickCount64 + 15000;
        spokenTask = true;
        Submit(text, spoken: true);
    }

    /// One line, and on with the voice of this PC. What was already heard isn't lost.
    private void OnLiveBroke(LiveTrouble kind, string details)
    {
        var line = LivePane.Why(kind, BarWords.Arabic(settings), now: true);
        if (turns.Alone() is { } wish) Wish(wish);
        if (line == noticed && kind is LiveTrouble.DayLimit) return;
        noticed = line;
        panel.Say(line);
        SayHere(line);
    }

    /// With the voice of this PC, whatever the live one was to say.
    private void SayHere(string text)
    {
        speaker.Value.Allowed = () => settings.SpeakReplies || LiveChosen;
        speaker.Value.Say(text);
    }

    /// An order in the middle of his words. It is done here and now; the live voice would need seconds to hear it.
    private bool ObeyOver(string text)
    {
        if (live is null || !LiveChosen || LiveWords.Order(text, ChefWords) is not { } order) return false;
        Log("heard", $"over his words: {order}");
        Hush();
        turns.Drop(Environment.TickCount64, everything: order == LiveOrder.Stop);
        lastWords = Environment.TickCount64;
        awakeTo = lastWords + 8000;
        if (panel.IsAsking) { if (order is LiveOrder.No or LiveOrder.Stop) panel.Answer(false); }
        else if (order == LiveOrder.Stop) { if (busy || team is not null) StopWork(); }
        else if (order == LiveOrder.GoOn) LetGo();
        else if (busy) Hold(30);
        Wake(true);
        return true;
    }

    private bool LiveSpeaks => live?.Speaking == true;
    private long liveSpokeAt = -10000;
    /// What he says aloud now, or said just before, with whichever voice.
    private string ChefWords
    {
        get
        {
            if (LiveSpeaks) liveSpokeAt = Environment.TickCount64;
            return Environment.TickCount64 - liveSpokeAt < 2500 && !(speaker.IsValueCreated && speaker.Value.Speaking) ? live!.Words : speaker.IsValueCreated ? speaker.Value.Words : "";
        }
    }
}
