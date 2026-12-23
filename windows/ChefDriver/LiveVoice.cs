using System.IO;
using System.Text.Json.Nodes;

namespace ChefDriver;

internal enum LiveState { Off, Opening, On }

/// The live voice of ChatGPT (experimental): it hears what the user wants, hands it to Chef, and says aloud what Chef gives it
/// to say. It runs through the user's own Codex and ChatGPT plan. It decides nothing: orders, approvals and what is true stay
/// with Chef on this PC, and a sentence that isn't Chef's isn't let into the room.
///
/// Everything here happens on the app's thread; `post` brings what comes from others onto it.
internal sealed class LiveVoice(SettingsStore settings, LiveUse use, Func<Task<ICodex>> connect, Func<ILiveSound> makeSound, Action<Action> post, Func<long>? clock = null) : IDisposable
{
    public const string Id = "live";
    /// So long the next text waits for what the live voice still reads to itself, before the voice of this PC takes it.
    internal const int Holds = 6000;
    /// The rest of a sentence that it began itself waits longer.
    internal const int HoldsAgain = 10000;
    internal const int Silence = 20000, WhileWorking = 120000, Kept = 300000, Listening = 45000, OpensFor = 25000;
    /// Letters in one go. What it was given can't be taken back: it reads that to its end, also when nobody hears it any more.
    private const int Most = 240;

    public LiveState State { get; private set; }
    /// Something about it changed: the sign on the screen has to follow.
    public Action Changed { get; set; } = () => { };
    /// The user's wish, as the live voice understood it.
    public Action<string> Asked { get; set; } = _ => { };
    /// It can't go on; Chef goes on with the voice of this PC.
    public Action<LiveTrouble, string> Broke { get; set; } = (_, _) => { };
    /// When the plan's limit is over, as far as ChatGPT says so.
    public DateTimeOffset? BackAt { get; private set; }
    /// What it didn't say, or said wrongly: somebody else has to.
    public Action<string> Unsaid { get; set; } = _ => { };
    /// The microphone without Chef's own voice, for the ears on this PC. Any thread.
    public Action<float[]> Heard { get; set; } = _ => { };
    public Action<string> Log { get; set; } = _ => { };
    /// Chef works on something: the line stays open longer.
    public Func<bool> Working { get; set; } = () => false;
    /// Somebody is speaking: he doesn't talk over them.
    public Func<bool> Wait { get; set; } = () => false;
    /// The sound is handed in instead of taken from the microphone.
    public bool Fed { get; set; }

    private readonly Func<long> now = clock ?? (() => Environment.TickCount64);
    private ICodex? codex;
    private ILiveSound? sound;
    private string thread = "", folder = "";
    private int session;
    private bool micWanted, micOpen, gateOpen, sounds, owes, disposed;
    private Task? repairing;
    private bool onlySpeaks;
    /// It was opened for an answer, not because the user called: nobody is to be heard through it.
    public bool OnlySpeaks => onlySpeaks;
    /// When something was given up of which the sound may still come. Nothing new is let into the room before that is over.
    private long leftAt;
    private long lastUse, lastWords, counted, closedAt, blockedTo, began;
    /// When it last said a word, since when it still reads something that nobody wants any more, and since when the next text waits for that.
    private long lastSaid, owesFrom, heldFrom;
    private TaskCompletionSource<string>? answer;
    private TaskCompletionSource? connected;

    private sealed class Sentence(string text, int tries)
    {
        public readonly string Text = text;
        public readonly int Tries = tries;
        public SpokenCheck Check = new(text);
        public long Sent, Last;
        /// Something of its own came first: these words begin after it.
        public bool Later, WasHeard, IsOver;
        /// Codex said that it is over, but words are missing. It says so about the sentence before, too, when this one has begun already:
        /// only silence tells which of them it meant.
        public long PausedAt;
        public int Strays;
    }
    private readonly LinkedList<(string text, int tries)> waiting = new();
    private Sentence? saying;

    public bool IsChosen => settings.VoiceServer == Id;
    public bool IsOn => State == LiveState.On;
    /// The user's voice leaves this PC right now.
    public bool Hears => IsOn && micOpen;
    /// What he says now, or said a moment ago.
    public string Words { get; private set; } = "";
    public bool Speaking => gateOpen;
    public bool Busy => saying is not null || waiting.Count > 0;
    public LiveUse Use => use;
    /// The sound comes from the ears here, with Chef's own voice still in it.
    public bool HearsHim { get; private set; }

    // Opening and closing

    private static readonly string[] features = ["shell_tool", "unified_exec", "apps", "plugins", "hooks", "multi_agent", "multi_agent_v2", "js_repl", "browser_use", "computer_use", "image_generation", "memories", "code_mode", "in_app_browser", "goals", "tool_search", "web_search"];

    private const string Role = """
        You are only the voice and the ears of Chef, an assistant that works on this computer. Speak Egyptian Arabic, or the user's language when it is another one.
        Chef does all the thinking and all the work. Everything the user says is for Chef: hand it over at once, complete and in the user's own words, also when it is a single word.
        Never answer by yourself, never add words, and never say that something was started, stopped, sent, done or will be done. Stay silent until a developer message gives you something to read.
        """;
    private const string Rule = "Every user turn is a message to Chef, with no exception: delegate it exactly as it was heard. You don't introduce yourself and you don't ask what was meant. When a developer message begins with “Read aloud:”, say the text after it once, word for word, and nothing else.";

    /// Opens the line when it is the chosen voice and nothing speaks against it. Until it is open, and whenever it can't be, the
    /// voice of this PC does everything.
    /// `toSpeak`: only for an answer. The line gets no microphone of its own then.
    public async Task Open(bool toSpeak = false)
    {
        if (!toSpeak && State != LiveState.Off) onlySpeaks = false; // he is called now
        if (!IsChosen || State != LiveState.Off || disposed) return;
        onlySpeaks = toSpeak;
        if (use.IsOver(settings.LiveMinutes)) { Tell(LiveTrouble.DayLimit); return; }
        if (now() < blockedTo) return;
        var mine = ++session;
        State = LiveState.Opening;
        began = now();
        Changed();
        string? before = null;
        try
        {
            sound ??= Wired(makeSound());
            var offering = Offer(sound, mine);
            _ = offering.ContinueWith(t => t.Exception, TaskContinuationOptions.OnlyOnFaulted);
            if (codex is null)
            {
                var made = await connect();
                if (mine != session || disposed) { made.Dispose(); return; }
                codex = made;
                made.Heard = (method, p) => post(() =>
                {
                    if (codex != made) return;
                    try { Hear(method, p); } catch (InvalidOperationException e) { Fail(LiveTrouble.Changed, e.Message); } // it speaks in another way now
                });
                made.Ended = () => post(() => { if (codex != made) return; codex = null; if (State != LiveState.Off) Fail(LiveTrouble.Changed, "Codex ended"); });
            }
            var link = codex;
            var limits = Limits(link, settings.LiveCredits);
            var off = new JsonObject();
            if ((await link.Ask("config/read", new() { ["includeLayers"] = false }))["config"]?["mcp_servers"] is JsonObject servers) foreach (var (name, _) in servers) off[name] = new JsonObject { ["enabled"] = false };
            if (mine != session) return;
            folder = folder.Length > 0 ? folder : Directory.CreateTempSubdirectory("chef-live-").FullName;
            var started = await link.Ask("thread/start", new()
            {
                ["cwd"] = folder, ["ephemeral"] = true, ["sandbox"] = "read-only", ["approvalPolicy"] = "never", ["dynamicTools"] = new JsonArray(), ["baseInstructions"] = "Reply with one word: ok.",
                ["serviceTier"] = "default", // the faster one uses the plan up sooner
                ["config"] = new JsonObject { ["notify"] = new JsonArray(), ["skills"] = new JsonObject { ["include_instructions"] = false }, ["web_search"] = "disabled", ["mcp_servers"] = off, ["features"] = new JsonObject(features.Select(f => KeyValuePair.Create(f, (JsonNode?)false))), ["model_reasoning_effort"] = "low", ["include_environment_context"] = false },
            });
            if (mine != session) return;
            thread = (string?)started["thread"]?["id"] ?? throw new LiveProblem(LiveTrouble.Changed, "no thread");
            await limits;
            if (repairing is { } first) await first;
            if (settings.LiveVoiceName.Length > 0 || use.VoiceBefore is not null) before = await Lend(link, settings.LiveVoiceName);
            var offer = await offering;
            if (mine != session) return;
            answer = new(TaskCreationOptions.RunContinuationsAsynchronously);
            connected = new(TaskCreationOptions.RunContinuationsAsynchronously);
            await link.Ask("thread/realtime/start", new()
            {
                ["threadId"] = thread, ["outputModality"] = "audio", ["version"] = "v3", ["transport"] = new JsonObject { ["type"] = "webrtc", ["sdp"] = offer },
                ["includeStartupContext"] = false, ["delegationAckFiller"] = false, ["clientManagedHandoffs"] = true, ["prompt"] = Role,
                ["initialItems"] = new JsonArray(new JsonObject { ["role"] = "developer", ["text"] = Rule }),
            });
            sound.Answer(await answer.Task.WaitAsync(TimeSpan.FromSeconds(20)));
            await connected.Task.WaitAsync(TimeSpan.FromSeconds(20));
            if (mine != session) return;
            State = LiveState.On;
            (micOpen, gateOpen, sounds, owes) = (false, false, false, false);
            lastUse = lastWords = counted = limitsAt = now();
            overNow = null;
            Log("open");
            Mic();
            Changed();
            Next();
        }
        catch (LiveProblem p) { if (mine == session) Fail(p.Kind, p.Message, p.BackAt); }
        catch (TimeoutException) { if (mine == session) Fail(LiveTrouble.Network, "it took too long"); }
        catch (OperationCanceledException) { } // hung up while it opened
        // Whatever else it is: he must never wait for a line that doesn't open.
        catch (Exception e) { if (mine == session) Fail(LiveTrouble.Changed, $"{e.GetType().Name}: {e.Message}"); }
        finally { if (before is not null && !disposed) { if (codex is { } link) await GiveBack(link, before); else await Repair(); } }
    }

    /// The microphone of the web engine takes Chef's own voice out; when it can't be opened, the sound comes from the ears here.
    private async Task<string> Offer(ILiveSound from, int mine)
    {
        HearsHim = Fed || onlySpeaks;
        if (!HearsHim)
            try { return await from.Open(false); }
            catch (LiveProblem p) when (p.Kind == LiveTrouble.Microphone && mine == session) { Log("microphone: " + p.Message); }
        HearsHim = true;
        return await from.Open(true);
    }

    private static async Task Limits(ICodex link, bool credits)
    {
        LiveLimits? over;
        try { over = await OverLimit(link, credits); }
        catch (LiveProblem)
        {
            if (credits) return; // then the call itself will say so
            over = await OverLimit(link, credits); // not known: with nobody's word for it the credits aren't touched
        }
        if (over is { } used) throw new LiveProblem(LiveTrouble.PlanLimit, used.BackAt is { } back ? $"back at {back:u}" : "", used.BackAt);
    }

    /// The plan's limits when they are used up, and null as long as the voice may be used.
    private static async Task<LiveLimits?> OverLimit(ICodex link, bool credits)
    {
        var known = await link.Ask("account/rateLimits/read", []);
        if ((bool?)known["ordinaryUsageAllowed"] != false) return null;
        var limits = LiveLimits.Of(known);
        return credits && limits.HasCredits ? null : limits;
    }

    private LiveLimits? overNow;
    private long limitsAt;

    /// The limit can be reached while the line is open. He finishes what he is saying, and then it closes.
    private bool WatchLimits()
    {
        if (overNow is { } over && !Busy) { Fail(LiveTrouble.PlanLimit, "while it was open", over.BackAt); return true; }
        if (now() - limitsAt > 60000 && codex is { } link) { limitsAt = now(); _ = Look(link, session); }
        return false;
        async Task Look(ICodex link, int mine) { try { var over = await OverLimit(link, settings.LiveCredits); if (mine == session) overNow = over; } catch (LiveProblem) { } }
    }

    /// It was told in the middle of a call: until when, is asked for afterwards.
    private async Task AskBackAt(ICodex link)
    {
        try { if (await OverLimit(link, false) is { } over) { BackAt = over.BackAt; Changed(); } } catch (LiveProblem) { }
    }

    /// The voice belongs to the user's ChatGPT, not to one call. Another one is lent for the moment in which the call begins,
    /// and ChatGPT gets its own back. Returns the one it had when it has to be given back.
    private async Task<string?> Lend(ICodex link, string wanted)
    {
        try
        {
            var known = await link.Ask("account/voiceSettings/read", [], 6); // not worth a longer wait: then it speaks with the one it has
            var has = (string?)known["selected"] ?? "";
            // Chef ended in just that moment last time.
            if (use.VoiceBefore?.Split('\n') is [var old, var lent])
            {
                if (has == lent) { await link.Ask("account/voiceSettings/write", new() { ["voice"] = old }); has = old; }
                use.VoiceBefore = null;
            }
            if (wanted.Length == 0 || wanted == has || has.Length == 0 || known["voices"]?.AsArray().Any(v => (string?)v?["voice"] == wanted) != true) return null;
            use.VoiceBefore = has + "\n" + wanted;
            await link.Ask("account/voiceSettings/write", new() { ["voice"] = wanted });
            return has;
        }
        catch (LiveProblem p) { Log("voice: " + p.Message); return use.VoiceBefore?.Split('\n')[0]; } // it speaks with the one it has
    }

    private async Task GiveBack(ICodex link, string old)
    {
        try { await link.Ask("account/voiceSettings/write", new() { ["voice"] = old }); use.VoiceBefore = null; }
        catch (LiveProblem p) { Log("voice: " + p.Message); } // the next call begins with this
    }

    /// Chef ended, or lost Codex, while another voice was lent: ChatGPT gets its own back, whether or not the live voice is still chosen.
    public Task Repair() => use.VoiceBefore is null || repairing is not null || disposed || State != LiveState.Off ? Task.CompletedTask : repairing = PutBack();

    private async Task PutBack()
    {
        await Task.Yield();
        try
        {
            if (codex is { } link) { await Lend(link, ""); return; }
            using var own = await connect();
            await Lend(own, "");
        }
        catch (LiveProblem p) { Log("voice: " + p.Message); }
        finally { repairing = null; }
    }

    private ILiveSound Wired(ILiveSound made)
    {
        made.Connected = () => connected?.TrySetResult();
        made.Lost = why => { if (State != LiveState.Off) Fail(LiveTrouble.Network, why); };
        made.Speaks = on => { sounds = on; if (!on && saying is { } mine && (mine.IsOver || mine.WasHeard && mine.Check.IsWhole)) Finished(); };
        made.Heard = piece => { if (State != LiveState.Off) Heard(piece); };
        return made;
    }

    /// Hangs up. What it had still to say goes to the voice of this PC.
    public void Close() => End(null, "");

    private void Fail(LiveTrouble kind, string details, DateTimeOffset? backAt = null)
    {
        BackAt = backAt;
        if (kind == LiveTrouble.PlanLimit && backAt is null && codex is { } link) _ = AskBackAt(link);
        Log($"{kind}: {details}");
        if (kind != LiveTrouble.DayLimit) blockedTo = now() + (kind is LiveTrouble.Network or LiveTrouble.Sound ? 30000 : 120000);
        End(kind, details);
    }

    private void End(LiveTrouble? why, string details)
    {
        if (State == LiveState.Off) return;
        var left = new List<string>();
        if (saying is { IsOver: false } open) left.Add(open.WasHeard ? open.Check.Rest : open.Text);
        left.AddRange(waiting.Select(w => w.text));
        HangUp();
        renewed = false;
        Log("closed");
        Changed();
        if (why is { } kind) Broke(kind, details);
        if (string.Join(" ", left.Where(l => l.Length > 0)) is { Length: > 0 } rest) Unsaid(rest);
    }

    private void HangUp()
    {
        Count();
        session++;
        answer?.TrySetCanceled();
        connected?.TrySetCanceled();
        saying = null;
        waiting.Clear();
        sound?.Gate(false);
        sound?.Mic(false);
        sound?.Shut();
        if (codex is { } link && thread.Length > 0) _ = Stop(link, thread);
        (State, thread, micOpen, gateOpen, sounds, owes, closedAt) = (LiveState.Off, "", false, false, false, false, now());
        (heldFrom, leftAt) = (0, 0);
    }

    private static async Task Stop(ICodex link, string thread) { try { await link.Ask("thread/realtime/stop", new() { ["threadId"] = thread }, 5); } catch (LiveProblem) { } }

    private void Tell(LiveTrouble kind) { if (now() < blockedTo) return; blockedTo = now() + 600000; Broke(kind, ""); }

    /// The user changed something in the settings: what went wrong before may be right now.
    public void TryAgain() => (blockedTo, limitsAt, overNow) = (0, 0, null);

    /// It is counted every few seconds: a longer step is a PC that slept.
    private void Count()
    {
        if (!IsOn) return;
        use.Add(Math.Min(now() - counted, 15000) / 1000.0);
        counted = now();
    }

    /// A few times a second.
    public void Tick()
    {
        if (State == LiveState.Off)
        {
            if ((codex is not null || sound is not null) && now() - closedAt > Kept) Release();
            return;
        }
        if (!IsOn) { if (now() - began > OpensFor) Fail(LiveTrouble.Network, "it didn't open"); return; }
        if (now() - counted > 5000) { Count(); Changed(); }
        if (use.Seconds + Math.Min(now() - counted, 15000) / 1000.0 >= settings.LiveMinutes * 60 && settings.LiveMinutes > 0) { Fail(LiveTrouble.DayLimit, ""); return; }
        if (WatchLimits()) return;
        if (saying is { } mine)
        {
            var quiet = now() - Math.Max(mine.Sent, mine.Last);
            if (mine.PausedAt > 0 && !mine.IsOver && now() - mine.PausedAt > 1200) { Over(mine); if (saying == mine && !sounds) Finished(); }
            else if (mine.IsOver) { if (!sounds && quiet > 900 || quiet > 5000) Finished(); }
            else if (mine.WasHeard && !sounds && quiet > 1200 && mine.Check.IsWhole) Finished();
            else if (!mine.WasHeard && now() - mine.Sent > 7000 || mine.WasHeard && !sounds && quiet > 6000) GiveUp(mine);
        }
        else Next();
        // An open microphone alone keeps the line only for a while: the user's voice doesn't leave this PC for nothing.
        if (Busy || micOpen && now() - lastWords < Listening) lastUse = now();
        else if (now() - lastUse > (Working() ? WhileWorking : Silence)) Close();
    }

    private void Release()
    {
        codex?.Dispose();
        sound?.Dispose();
        (codex, sound) = (null, null);
        try { if (folder.Length > 0) Directory.Delete(folder, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        folder = "";
    }

    public void Dispose()
    {
        if (disposed) return;
        (Changed, Broke, Unsaid) = (() => { }, (_, _) => { }, _ => { });
        Close();
        disposed = true;
        // The app may be gone in a moment: the user's own ChatGPT voice goes back first.
        if (codex is { } link && use.VoiceBefore?.Split('\n') is [var old, _])
            try { if (Task.Run(() => link.Ask("account/voiceSettings/write", new() { ["voice"] = old }, 2)).Wait(2500)) use.VoiceBefore = null; }
            catch (AggregateException) { } // the next start begins with this
        Release();
    }

    // Hearing

    /// Whether the user's voice may leave this PC now: while Chef listens to them, and never while a question is open.
    public void Listen(bool on) { if (micWanted == on) return; micWanted = on; Mic(); }

    private void Mic()
    {
        if (!IsOn || micOpen == micWanted) return;
        micOpen = micWanted;
        lastUse = lastWords = now();
        sound!.Mic(micOpen);
        Log(micOpen ? "hears the user" : "hears nobody");
        Changed();
    }

    /// The sound of the ears here. Any thread.
    public void Feed(ReadOnlySpan<float> piece) => sound?.Feed(piece);

    private void Hear(string method, JsonObject p)
    {
        if (State == LiveState.Off || (string?)p["threadId"] != thread) return;
        switch (method)
        {
            case "thread/realtime/sdp": answer?.TrySetResult((string?)p["sdp"] ?? ""); break;
            case "thread/realtime/error": Fail(CodexLink.Meaning((string?)p["message"] ?? ""), (string?)p["message"] ?? ""); break;
            case "thread/realtime/closed": Fail(LiveTrouble.Network, (string?)p["reason"] ?? "closed"); break;
            // Codex starts work of its own on everything that is handed over. Chef does the work.
            case "turn/started":
            {
                var turn = (string?)p["turn"]?["id"];
                if (turn is not null && codex is { } link) _ = Interrupt(link, thread, turn);
                break;
            }
            case "thread/realtime/itemAdded" when p["item"] is JsonObject item && (string?)item["type"] == "handoff_request":
                lastUse = lastWords = now();
                if (IsOn) Asked((string?)item["input_transcript"] ?? "");
                break;
            case "thread/realtime/transcript/delta" when (string?)p["role"] == "assistant": Said((string?)p["delta"] ?? ""); break;
            case "thread/realtime/transcript/done" when (string?)p["role"] == "assistant": SaidAll(); break;
            case "thread/realtime/transcript/delta": lastUse = lastWords = now(); break;
        }
    }

    private static async Task Interrupt(ICodex link, string thread, string turn) { try { await link.Ask("turn/interrupt", new() { ["threadId"] = thread, ["turnId"] = turn }, 10); } catch (LiveProblem) { } }

    // Speaking

    /// Says it aloud. False when it can't: then the voice of this PC does.
    public bool Say(string text)
    {
        if (!IsChosen || State == LiveState.Off || disposed) return false;
        foreach (var part in LiveWords.Parts(text, Most)) waiting.AddLast((part, 0));
        Next();
        return true;
    }

    /// Quiet at once, here on this PC: the live voice itself needs seconds to stop.
    public void Quiet()
    {
        waiting.Clear();
        renewed = false;
        Leave();
        Gate(false);
    }

    private void Gate(bool on) { if (gateOpen == on) return; gateOpen = on; sound?.Gate(on); Changed(); }

    private async void Next()
    {
        if (!IsOn || saying is not null || waiting.First is not { } first || Wait()) return;
        // It still reads what was given up. One more text behind that would only come later still.
        if (owes && now() - (lastSaid > owesFrom ? lastSaid : owesFrom + 6000) > 1500) owes = false;
        var stillSounds = leftAt > 0 && sounds && now() - Math.Max(leftAt, lastSaid) < 4000;
        if (owes || stillSounds)
        {
            if (heldFrom == 0) heldFrom = now();
            if (now() - heldFrom > (first.Value.tries > 0 ? HoldsAgain : Holds)) { heldFrom = 0; HandOver(""); }
            return;
        }
        (heldFrom, leftAt) = (0, 0);
        waiting.RemoveFirst();
        var mine = saying = new(first.Value.text, first.Value.tries) { Sent = now() };
        var (link, to) = (codex!, thread);
        try { await link.Ask("thread/realtime/appendText", new() { ["threadId"] = to, ["role"] = "developer", ["text"] = "Read aloud: " + mine.Text }, 8); }
        catch (Exception e) { if (saying == mine && thread == to) Fail((e as LiveProblem)?.Kind ?? LiveTrouble.Changed, e.Message); }
    }

    /// Nobody waits any more for what it was given last; it reads on for itself.
    private void Leave()
    {
        if (saying is not null) leftAt = now();
        if (saying is { IsOver: false } left && !left.Check.IsWhole) (owes, owesFrom) = (true, now());
        saying = null;
    }

    /// The rest goes to the voice of this PC, with everything that was to follow: never two voices at once.
    private void HandOver(string rest)
    {
        Leave();
        Gate(false);
        var all = string.Join(" ", waiting.Select(w => w.text).Prepend(rest).Where(t => t.Length > 0));
        waiting.Clear();
        if (all.Length == 0) return;
        if (renewed || !IsOn) { renewed = false; Unsaid(all); return; }
        // Another voice sounds like another person: this one gets a new line first, where nothing of before is still being read.
        Log("once more on a new line");
        HangUp();
        renewed = true;
        foreach (var part in LiveWords.Parts(all, Most)) waiting.AddLast((part, 0));
        _ = Open(onlySpeaks);
        if (State != LiveState.Off || waiting.Count == 0) return; // it opens, or the text was given on already
        waiting.Clear();
        renewed = false;
        Changed();
        Unsaid(all);
    }
    /// It is a new line already, because the one before said something else than it was given.
    private bool renewed;

    /// It went wrong in the middle. The same voice says it once more: another one in the middle of a sentence sounds like another person.
    private void Again(Sentence mine)
    {
        var rest = mine.Check.Rest;
        if (mine.Tries > 0) { HandOver(rest); return; }
        Leave();
        Gate(false);
        if (rest.Length > 0) waiting.AddFirst((rest, 1));
        Next();
    }

    private void Said(string more)
    {
        var pause = now() - lastSaid;
        lastSaid = now();
        // His sentence is over, and it goes on by itself: nothing of that is for the room.
        if (saying is { IsOver: true } && more.Any(char.IsLetterOrDigit)) { Log("went on by itself"); Finished(); return; }
        if (saying is { Later: true } next && pause > 700) next.Later = false;
        if (saying is not { IsOver: false, Later: false } mine) return;
        (mine.Last, mine.PausedAt) = (now(), 0);
        var verdict = mine.Check.Hear(more);
        // The name before what somebody says ("Basil: …") is often left out: then the rest is the text.
        if (verdict == SpokenCheck.Verdict.Other && !mine.WasHeard && LiveWords.WithoutLabel(mine.Text) is { Length: > 0 } plain && plain != mine.Text)
        {
            var check = new SpokenCheck(plain);
            if (check.Hear(mine.Check.Said) != SpokenCheck.Verdict.Other) (mine.Check, verdict) = (check, check.Now);
        }
        switch (verdict)
        {
            case SpokenCheck.Verdict.Same when !mine.WasHeard:
                mine.WasHeard = true;
                Words = mine.Text;
                Log("speaks");
                Gate(true);
                break;
            case SpokenCheck.Verdict.Other:
                Gate(false);
                Log("not Chef's words: " + mine.Check.Said + " | for: " + mine.Text);
                if (mine.WasHeard) { Again(mine); break; }
                if (++mine.Strays > 1) { HandOver(mine.Text); break; }
                // Something of its own came first; what it was given may follow.
                (mine.Later, mine.Check) = (true, new(mine.Text));
                break;
        }
    }

    private void SaidAll()
    {
        owes = false;
        if (saying is null) { Next(); return; }
        if (saying is not { IsOver: false } mine) return;
        if (mine.Later) { mine.Later = false; mine.Sent = now(); return; }
        if (!mine.WasHeard && mine.Check.Now == SpokenCheck.Verdict.Unknown) return;
        if (mine.WasHeard && mine.Check.Share < 0.97 && !mine.Check.IsWhole && mine.Check.MayGoOn) { mine.PausedAt = now(); return; }
        Over(mine);
    }

    private void Over(Sentence mine)
    {
        var isWrong = mine.WasHeard && mine.Check.End() == SpokenCheck.Verdict.Other;
        (mine.IsOver, mine.Last) = (true, now()); // also a wrong one: nothing more comes of it, and the next one needn't wait
        if (isWrong) { Log("not Chef's words at the end: " + mine.Check.Said + " | for: " + mine.Text); Again(mine); }
    }

    /// The words are over and it is quiet.
    private void Finished()
    {
        if (saying is not { } mine) return;
        var isWhole = mine.Check.IsWhole;
        saying = null;
        Gate(false);
        // Somebody spoke in between, and it stopped too early.
        if (!isWhole && mine.Check.Share < 0.8 && mine.Check.Rest is { Length: > 0 } rest) { if (mine.Tries == 0) waiting.AddFirst((rest, 1)); else { HandOver(rest); return; } }
        else renewed = false;
        Next();
    }

    private void GiveUp(Sentence mine)
    {
        Log("said nothing");
        // It said nothing of it, so there is nothing to wait for either: the next one is for the live voice again.
        if (!mine.WasHeard) { HandOver(mine.Text); owes = false; return; }
        mine.IsOver = true; // it stopped by itself: nothing of it is still to come
        Again(mine);
    }
}
