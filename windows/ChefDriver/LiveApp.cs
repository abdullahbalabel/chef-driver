using System.Windows.Threading;

namespace ChefDriver;

/// The live voice in the app: when its line opens, what it may hear, and what counts. The ears on this PC go on listening
/// beside it. They know his name, the short orders and the approvals; the live voice adds the better words for a wish, and speaks.
internal sealed partial class ChefApp
{
    private LiveVoice? live;
    private readonly LiveTurns turns = new();
    private readonly DispatcherTimer liveWatch = new() { Interval = TimeSpan.FromMilliseconds(250) };
    /// The words now being spoken began while the live voice heard them, too.
    private bool heardLive, wasInWords;
    /// The last task was spoken, so the answer is, too.
    private bool spokenTask;
    /// He was called by his name or with a click, not only told to wait. And until when the live voice may go on hearing without another word.
    private bool invited, orderOnly;
    private long hearsTo;
    private volatile bool isLocked, isAway;
    private bool sessionLocked => isLocked || isAway;
    /// What he said lately, with whichever voice: it comes back through the microphone.
    private readonly List<(string text, long at)> chefSaid = [];
    private long cleanAt = -10000;
    private volatile bool usesClean;
    private string noticed = "";
    private readonly HashSet<string> toldToday = [];

    private bool LiveChosen => settings.VoiceServer == LiveVoice.Id;
    /// The line needs longer to open than he stays awake after his name alone: he waits for it, or it would open to nobody.
    private bool LiveOpens => invited && live?.State == LiveState.Opening;
    private bool wasOpen;

    /// The user called him or clicked the microphone: the only two things that open the line.
    private void OpenLive()
    {
        if (!LiveChosen || task is not null || sessionLocked || Desktop.Locked()) return;
        (invited, orderOnly) = (true, false);
        HearsOn(20);
        LiveMayHear();
        _ = Live().Open();
        // It was tried a moment ago: he sees why nobody answers aloud.
        if (live!.State != LiveState.Off) EndSilence(); else if (!settings.LocalVoiceHelps) OnlyWritten();
    }

    private LiveVoice Live()
    {
        if (live is not null) return live;
        live = new LiveVoice(settings, new LiveUse(SettingsStore.Folder), async () => await CodexLink.Open(), () => new LiveSound(), act => Dispatcher.BeginInvoke(act))
        {
            Fed = tape is not null, Changed = ShowLive, Asked = OnLiveAsked, Broke = OnLiveBroke, Unsaid = Unsaid, Heard = piece => TakeIn(piece, clean: true), Log = text => { Log("live", text); live?.Use.Note(text); },
            Working = () => busy || team is not null, Wait = () => listener?.InSpeech == true && awake || speaker.IsValueCreated && speaker.Value.Busy || SpeechPane.Trial?.Busy == true,
        };
        liveWatch.Tick += (_, _) => WatchLive();
        liveWatch.Start();
        return live;
    }

    /// Chef ended, last time, while ChatGPT had another voice than its own.
    private void RepairLive() { if (tape is null && task is null && new LiveUse(SettingsStore.Folder).VoiceBefore is not null) _ = Live().Repair(); }

    /// The conversation goes on: the live voice may hear for so many seconds more.
    private void HearsOn(int seconds) => hearsTo = Math.Max(hearsTo, Environment.TickCount64 + seconds * 1000);

    private bool IsQuestionOpen => panel.IsAsking || panel.AsksValue;

    /// The user's voice leaves this PC only while he listens to them and they talk with him, and never while a question is open: its
    /// answer is for the ears here. Chef's own voice stays here, too, when nothing takes it out of the microphone.
    private void LiveMayHear()
    {
        if (live is null) return;
        var speaks = listener?.InSpeech == true;
        var may = LiveChosen && awake && invited && listener is not null && microphone is not null && !sessionLocked && !IsQuestionOpen
            && !(speaker.IsValueCreated && speaker.Value.Speaking) && SpeechPane.Trial?.Speaking != true && !(live.HearsHim && live.Speaking)
            && (Environment.TickCount64 < hearsTo || held != 0 || speaks && Environment.TickCount64 < hearsTo + 15000);
        // Half a sentence is worse than none: it begins to hear before somebody speaks, not in the middle.
        live.Listen(may && (live.Hears || !speaks));
    }

    private void WatchLive()
    {
        if (live is null) return;
        if (!LiveChosen || live.State != LiveState.Off && (sessionLocked || Desktop.Locked())) live.Close();
        LiveMayHear();
        live.Tick();
        if (silence is { } quiet && (Environment.TickCount64 >= silentTo || !LiveChosen && quiet.Why != LiveTrouble.VoiceServer)) EndSilence();
        // What only the live voice heard waits until the question is answered.
        if (IsQuestionOpen || turns.Due(Environment.TickCount64, listener?.InSpeech == true || weighed.Count > 0, early: settings.StartEarly && listener?.InSpeech == true) is not { } due) return;
        if (!due.orphan) { Wish(due.text); return; }
        // The ears here heard nothing of it. Whether it is for him is still for the brain to say, and only a wish can come of it.
        chefSaid.RemoveAll(s => Environment.TickCount64 - s.at > 60000);
        if (chefSaid.Any(s => LiveWords.Share(due.text, s.text) >= 0.6)) { Log("live", "his own words came back"); return; }
        Tell("heard", new() { ["id"] = Weigh(due.text, live: true), ["text"] = due.text, ["called"] = false, ["open"] = true });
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
        if (lastTrouble?.Why == LiveTrouble.PlanLimit) lastTrouble = lastTrouble.Value with { BackAt = live?.BackAt };
        if (silence?.Why == LiveTrouble.PlanLimit) silence = silence.Value with { BackAt = live?.BackAt };
        if (live is null || live.State == LiveState.Off) { (usesClean, wasOpen) = (false, false); panel.Live(silence is null ? default : new(LiveState.Off, false, 0, 0, silence)); LiveMayHear(); return; }
        if (live.IsOn && !wasOpen) (silence, lastTrouble) = (null, null);
        if (live.IsOn && !wasOpen && invited && awake) awakeTo = Math.Max(awakeTo, Environment.TickCount64 + 8000);
        wasOpen = live.IsOn;
        if (!wasOpen) usesClean = false;
        // That his voice leaves this PC comes before everything else.
        panel.Live(silence is not null && !live.Hears ? new(LiveState.Off, false, 0, 0, silence) : new(live.State, live.Hears, live.Use.Minutes, settings.LiveMinutes));
    }

    /// The live voice handed a wish over.
    private void OnLiveAsked(string text)
    {
        // Also while a question is open: the microphone is cut then, so this was said before.
        if (tape is not null) Log("live heard", text);
        HearsOn(12);
        if (turns.Live(text, Environment.TickCount64) is { } ready) Wish(ready);
    }

    /// A wish as the ears here heard it. With the live voice listening too, its reading is waited for a moment.
    private void OnWish(string text, bool whileLive)
    {
        if (live is not { IsOn: true } || IsQuestionOpen) { Wish(text); return; }
        if (turns.Local(text, Environment.TickCount64, whileLive) is { } ready) Wish(ready);
    }

    /// A question is about to open. What still waits for better words was said before it, and is no answer to it.
    private void WishFirst() { if (turns.Alone(Environment.TickCount64) is { } wish) Wish(wish); }

    private void Wish(string text)
    {
        if (!busy || Environment.TickCount64 < begunTo) begunTo = Environment.TickCount64 + 15000;
        spokenTask = true;
        Submit(text, spoken: true);
    }

    /// One line, and on with the voice of this PC. What was already heard isn't lost.
    private void OnLiveBroke(LiveTrouble kind, string details)
    {
        lastTrouble = new(kind, kind == LiveTrouble.PlanLimit ? live?.BackAt : null);
        WishFirst();
        if (!settings.LocalVoiceHelps) { OnlyWritten(); return; }
        var line = LivePane.Why(kind, IsArabic, now: true, withServer: settings.ServerHelps);
        var today = $"{DateTime.Now:yyyy-MM-dd} {line}";
        if (today == noticed && kind is LiveTrouble.DayLimit) return;
        if (live is { OnlySpeaks: true } && !toldToday.Add(today)) return; // he only wanted to answer: once a day is enough
        noticed = today;
        panel.Say(line);
        SayHere(LivePane.Why(kind, BarWords.Speaks(settings), now: true, withServer: settings.ServerHelps));
    }

    /// Why an answer is only written now, for a moment: the bar says it.
    private LiveSilence? silence, lastTrouble;
    private long silentTo;

    private void EndSilence()
    {
        if (silence is null) return;
        silence = null;
        ShowLive();
    }

    private void OnlyWritten(LiveSilence? why = null)
    {
        Live(); // its clock takes the line away again
        (silence, silentTo) = (why ?? lastTrouble ?? new(), Environment.TickCount64 + 20000);
        ShowLive();
    }

    /// The live voice was chosen and can't say this. The words are on the screen already; another voice comes in only when the user
    /// wants that: two voices are worse than one that is quiet for a while.
    private void Unsaid(string text)
    {
        if (settings.LocalVoiceHelps) { SayHere(text); return; }
        Log("live", "only written");
        OnlyWritten();
    }

    /// With the voice that isn't the live one: the one of this PC, or the user's own server. That one failing brings no other voice in.
    private void SayHere(string text)
    {
        EndSilence();
        SpeechPane.Trial?.Stop();
        speaker.Value.Server = () => SpeechServer.Chosen(settings);
        speaker.Value.Chosen = () => $"{settings.VoiceServer} {settings.LocalVoiceHelps} {settings.ServerHelps}";
        speaker.Value.Failed = why => Dispatcher.BeginInvoke(() => { Log("voice server", why); OnlyWritten(new(LiveTrouble.VoiceServer, null)); });
        speaker.Value.Allowed = () => settings.SpeaksWhen != "never";
        speaker.Value.Say(text);
        LiveMayHear();
    }

    private void Remember(string text) { chefSaid.Add((text, Environment.TickCount64)); if (chefSaid.Count > 20) chefSaid.RemoveAt(0); }

    /// An order in the middle of his words. It is done here and now; the live voice would need seconds to hear it.
    private bool ObeyOver(string text)
    {
        if (live is null || !LiveChosen || LiveWords.Order(text, ChefWords) is not { } order) return false;
        Log("heard", $"over his words: {order}");
        Hush();
        Tell("obeyed", new() { ["text"] = order == LiveOrder.Stop || order == LiveOrder.No && panel.IsAsking ? "stop" : order == LiveOrder.GoOn ? "goOn" : "wait" });
        // A wish that still waits for its better words: he doesn't begin with it, or waits again once he has it.
        turns.Drop(Environment.TickCount64, text, everything: order == LiveOrder.Stop || order != LiveOrder.GoOn && !busy && team is null);
        thenWaits = turns.Waits && order != LiveOrder.GoOn;
        obeyedAt = lastWords = Environment.TickCount64;
        awakeTo = lastWords + 8000;
        // "Stop" is for the work, also while he asks something in the middle of it.
        if (order == LiveOrder.Stop && (busy || team is not null)) StopWork();
        else if (panel.IsAsking) { if (order is LiveOrder.No or LiveOrder.Stop) panel.Answer(false); }
        else if (order == LiveOrder.Stop) { }
        else if (order == LiveOrder.GoOn) LetGo();
        else if (busy) Hold(30);
        Wake(true);
        return true;
    }

    private bool LiveSpeaks { get { if (live?.Speaking != true) return false; liveSpokeAt = Environment.TickCount64; return true; } }
    private long liveSpokeAt = -10000;
    /// What he had only just finished saying, with whichever voice, when somebody's words began.
    private string? saidBefore;
    private long heardAt;
    private string? JustSaid => Talking ? null : speaker.IsValueCreated && speaker.Value.QuietFor < EchoLasts(speaker.Value.Words) ? speaker.Value.Words : live?.Words is { } said && Environment.TickCount64 - liveSpokeAt < EchoLasts(said) ? said : null;
    /// How long after he fell silent the first words can still be his; only a moment after a question, which is answered with its own words.
    internal static int EchoLasts(string said) => said.TrimEnd() is [.., '?' or '؟'] ? 700 : 2000;
    /// What he says aloud now, or said just before, with whichever voice.
    private string ChefWords
    {
        get
        {
            if (LiveSpeaks) liveSpokeAt = Environment.TickCount64;
            return Environment.TickCount64 - liveSpokeAt < 2500 && !(speaker.IsValueCreated && speaker.Value.Speaking) ? live!.Words : speaker.IsValueCreated && speaker.Value.Speaking || SpeechPane.Trial is null ? speaker.IsValueCreated ? speaker.Value.Words : "" : SpeechPane.Trial.Words;
        }
    }
}
