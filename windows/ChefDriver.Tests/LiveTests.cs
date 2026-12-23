using System.Collections.Concurrent;
using System.IO;
using System.Text.Json.Nodes;
using Xunit;

namespace ChefDriver.Tests;

/// The live voice with a pretend Codex, a pretend sound and a clock that is moved by hand: nothing goes to OpenAI.
public sealed class LiveTests : IDisposable
{
    /// Everything on one thread, as in the app.
    private sealed class OneThread : SynchronizationContext
    {
        private readonly BlockingCollection<Action> waiting = [];
        public override void Post(SendOrPostCallback d, object? state) => waiting.Add(() => d(state));
        public void Run(int quiet = 40) { while (waiting.TryTake(out var act, quiet)) act(); }
    }

    private sealed class FakeCodex : ICodex
    {
        public readonly List<(string method, JsonObject fields)> Asks = [];
        public Dictionary<string, Func<JsonObject, JsonObject>> Answers = [];
        public string Voice = "orbit";
        public bool Disposed;
        /// Every line is a thread of its own.
        private int threads;
        public Action<string, JsonObject> Heard { get; set; } = (_, _) => { };
        public Action Ended { get; set; } = () => { };
        public Task<JsonObject> Ask(string method, JsonObject fields, int seconds = 25)
        {
            Asks.Add((method, (JsonObject)fields.DeepClone()));
            try
            {
                if (Answers.TryGetValue(method, out var own)) return Task.FromResult(own(fields));
                switch (method)
                {
                    case "config/read": return Task.FromResult(new JsonObject { ["config"] = new JsonObject { ["mcp_servers"] = new JsonObject { ["files"] = new JsonObject() } } });
                    case "thread/start": return Task.FromResult(new JsonObject { ["thread"] = new JsonObject { ["id"] = $"t{++threads}" } });
                    case "account/voiceSettings/read": return Task.FromResult(new JsonObject { ["selected"] = Voice, ["voices"] = new JsonArray(new JsonObject { ["voice"] = "orbit", ["name"] = "Orbit", ["accent"] = "English" }, new JsonObject { ["voice"] = "noor", ["name"] = "Noor", ["accent"] = "Arabic (Egypt)" }) });
                    case "account/voiceSettings/write": Voice = (string)fields["voice"]!; break;
                    case "thread/realtime/start": Says("thread/realtime/sdp", new() { ["sdp"] = "answer" }); break;
                }
                return Task.FromResult(new JsonObject());
            }
            catch (LiveProblem p) { return Task.FromException<JsonObject>(p); }
        }
        public void Says(string method, JsonObject? p = null) { p ??= []; p["threadId"] = $"t{threads}"; Heard(method, p); }
        public void Speaks(string text) { foreach (var part in text.Chunk(4)) Says("thread/realtime/transcript/delta", new() { ["role"] = "assistant", ["delta"] = new string(part) }); }
        public void SpeaksAll(string text) { Speaks(text); Says("thread/realtime/transcript/done", new() { ["role"] = "assistant", ["text"] = text }); }
        public void HandsOver(string text) => Says("thread/realtime/itemAdded", new() { ["item"] = new JsonObject { ["type"] = "handoff_request", ["input_transcript"] = text } });
        public IEnumerable<string> Read => Asks.Where(a => a.method == "thread/realtime/appendText").Select(a => (string)a.fields["text"]!);
        public void Dispose() => Disposed = true;
    }

    private sealed class FakeSound : ILiveSound
    {
        public Action Connected { get; set; } = () => { };
        public Action<string> Lost { get; set; } = _ => { };
        public Action<bool> Speaks { get; set; } = _ => { };
        public Action<float[]> Heard { get; set; } = _ => { };
        public bool MicOn, GateOn, IsOpen, Fed, NoMicrophone, IsGone;
        public Task<string> Open(bool fed) { if (!fed && NoMicrophone) return Task.FromException<string>(new LiveProblem(LiveTrouble.Microphone)); (IsOpen, Fed) = (true, fed); return Task.FromResult("offer"); }
        public void Answer(string sdp) => Connected();
        public void Mic(bool on) => MicOn = on;
        public void Gate(bool on) => GateOn = on;
        public void Feed(ReadOnlySpan<float> sound) { }
        public void Shut() => (IsOpen, MicOn, GateOn) = (false, false, false);
        public void Dispose() => IsGone = true;
    }

    private readonly OneThread thread = new();
    private readonly SynchronizationContext? before = SynchronizationContext.Current;
    private readonly string folder = Directory.CreateTempSubdirectory("chef-live-tests-").FullName;
    private readonly SettingsStore settings = new() { VoiceServer = LiveVoice.Id };
    private readonly FakeCodex codex = new();
    private readonly FakeSound sound = new();
    private readonly List<string> unsaid = [], asked = [];
    private readonly List<LiveTrouble> broke = [];
    private long now = 1000000;
    private bool working;
    private Func<Task<ICodex>> connect;
    private LiveVoice? made;

    public LiveTests() { SynchronizationContext.SetSynchronizationContext(thread); connect = () => Task.FromResult<ICodex>(codex); }
    public void Dispose() { made?.Dispose(); SynchronizationContext.SetSynchronizationContext(before); Directory.Delete(folder, true); }

    private LiveVoice Make() => made = new(settings, new LiveUse(folder), () => connect(), () => sound, act => thread.Post(_ => act(), null), () => now) { Unsaid = unsaid.Add, Asked = asked.Add, Broke = (kind, _) => broke.Add(kind), Working = () => working };
    private LiveVoice Open(bool listens = true) { var live = Make(); live.Listen(listens); _ = live.Open(); thread.Run(); return live; }
    private void After(int ms, LiveVoice live) { for (var gone = 0; gone < ms; gone += 250) { now += 250; live.Tick(); } thread.Run(5); }

    private const string Done = "خلصت. لقيت اتنين مكررين، والشيت على سطح المكتب.";

    // Opening and closing

    [Fact]
    public void ItStaysShutUnlessItIsChosen()
    {
        settings.VoiceServer = new SettingsStore().VoiceServer;
        var live = Open();
        Assert.Equal((LiveState.Off, 0, false), (live.State, codex.Asks.Count, live.Say("أهلا")));
    }

    [Fact]
    public void ItOpensWithoutAnyToolsAndTheMicrophoneOnlyWhenHeListens()
    {
        var live = Open(listens: false);
        Assert.Equal((LiveState.On, false, false), (live.State, live.Hears, sound.MicOn));
        var start = codex.Asks.Single(a => a.method == "thread/start").fields;
        Assert.Equal(("read-only", "never", true, 0), ((string)start["sandbox"]!, (string)start["approvalPolicy"]!, (bool)start["ephemeral"]!, start["dynamicTools"]!.AsArray().Count));
        Assert.False((bool)start["config"]!["mcp_servers"]!["files"]!["enabled"]!);
        Assert.All(start["config"]!["features"]!.AsObject(), f => Assert.False((bool)f.Value!));
        live.Listen(true);
        Assert.True(live.Hears && sound.MicOn);
        live.Listen(false);
        Assert.False(live.Hears || sound.MicOn);
    }

    [Fact]
    public void WorkThatCodexBeginsByItselfIsStopped()
    {
        Open();
        codex.Says("turn/started", new() { ["turn"] = new JsonObject { ["id"] = "x7" } });
        thread.Run();
        Assert.Equal("x7", (string)codex.Asks.Single(a => a.method == "turn/interrupt").fields["turnId"]!);
    }

    [Fact]
    public void ItClosesAfterASilenceAndLaterWhileHeWorks()
    {
        var live = Open();
        After(40000, live);
        Assert.True(live.IsOn); // he listens: the ears here say when that ends
        live.Listen(false);
        After(LiveVoice.Silence - 1000, live);
        Assert.True(live.IsOn);
        After(2000, live);
        Assert.Equal((LiveState.Off, false), (live.State, sound.IsOpen));
        Assert.Contains(codex.Asks, a => a.method == "thread/realtime/stop");
        Assert.Empty(broke);

        working = true;
        _ = live.Open();
        thread.Run();
        live.Listen(true);
        live.Listen(false);
        After(LiveVoice.Silence + 5000, live);
        Assert.True(live.IsOn);
        After(LiveVoice.WhileWorking, live);
        Assert.False(live.IsOn);
    }

    [Fact]
    public void TodaysTimeIsCountedKeptAndTheEnd()
    {
        settings.LiveMinutes = 5;
        var live = Open();
        for (var i = 0; i < 8; i++) { After(30000, live); codex.HandsOver("كمان حاجة"); thread.Run(5); }
        Assert.InRange(live.Use.Seconds, 230, 241);
        Assert.InRange(new LiveUse(folder).Seconds, 230, 241);
        live.Say(Done);
        codex.SpeaksAll(Done);
        thread.Run(5);
        After(61000, live);
        Assert.Equal((LiveState.Off, LiveTrouble.DayLimit), (live.State, Assert.Single(broke)));
        _ = live.Open();
        thread.Run();
        Assert.Equal(LiveState.Off, live.State);
        settings.LiveMinutes = 15;
        live.TryAgain();
        _ = live.Open();
        thread.Run();
        Assert.True(live.IsOn);
    }

    [Fact]
    public void AnotherDayBeginsAtNothing()
    {
        var day = new DateTime(2026, 12, 23, 23, 50, 0);
        var use = new LiveUse(folder, () => day);
        use.Add(600);
        Assert.True(use.IsOver(10));
        day = day.AddMinutes(20);
        Assert.Equal((0, false), (use.Minutes, use.IsOver(10)));
        Assert.False(use.IsOver(0));
    }

    // Trouble

    [Theory]
    [InlineData(LiveTrouble.NoCodex), InlineData(LiveTrouble.OldCodex), InlineData(LiveTrouble.NotSignedIn)]
    public void WithoutCodexItSaysWhyOnceAndTheTextIsSaidHere(object trouble)
    {
        var kind = (LiveTrouble)trouble;
        connect = async () => { await Task.Yield(); throw new LiveProblem(kind); };
        var live = Make();
        var opening = live.Open();
        live.Say(Done);
        thread.Run();
        Assert.Equal((LiveState.Off, kind, Done), (live.State, Assert.Single(broke), Assert.Single(unsaid)));
        _ = live.Open();
        thread.Run();
        Assert.Single(broke);
        Assert.False(live.Say("كمان"));
    }

    [Fact]
    public void ThePlansLimitIsToldBeforeTheLineOpens()
    {
        codex.Answers["account/rateLimits/read"] = _ => new() { ["ordinaryUsageAllowed"] = false };
        var live = Open();
        Assert.Equal((LiveState.Off, LiveTrouble.PlanLimit), (live.State, Assert.Single(broke)));
        Assert.DoesNotContain(codex.Asks, a => a.method == "thread/realtime/start");
        Assert.Null(live.BackAt);
    }

    [Theory]
    [InlineData(false, true, false), InlineData(true, false, false), InlineData(true, true, true)]
    public void CreditsAreOnlySpentWhenTheUserSaysSo(bool wants, bool has, bool opens)
    {
        settings.LiveCredits = wants;
        codex.Answers["account/rateLimits/read"] = _ => new() { ["ordinaryUsageAllowed"] = false, ["rateLimits"] = new JsonObject { ["primary"] = new JsonObject { ["usedPercent"] = 100, ["resetsAt"] = 1798046064 }, ["credits"] = new JsonObject { ["hasCredits"] = has } } };
        var live = Open();
        Assert.Equal(opens, live.IsOn);
        Assert.Equal(opens ? null : DateTimeOffset.FromUnixTimeSeconds(1798046064), live.BackAt);
    }

    [Theory]
    [InlineData(false), InlineData(true)]
    public void CreditsStayUntouchedWhenTheLimitIsNotKnown(bool wants)
    {
        settings.LiveCredits = wants;
        codex.Answers["account/rateLimits/read"] = _ => throw new LiveProblem(LiveTrouble.Network);
        Assert.Equal(wants, Open().IsOn);
    }

    /// He finishes what he says, and then the line closes: nothing goes on beyond the plan.
    [Fact]
    public void TheLimitCanBeReachedWhileTheLineIsOpen()
    {
        var live = Open();
        codex.Answers["account/rateLimits/read"] = _ => new() { ["ordinaryUsageAllowed"] = false, ["rateLimits"] = new JsonObject { ["primary"] = new JsonObject { ["usedPercent"] = 100, ["resetsAt"] = 1798046064 } } };
        working = true;
        for (var i = 0; i < 250 && live.IsOn; i++) { now += 250; live.Tick(); thread.Run(); }
        Assert.Equal((LiveState.Off, LiveTrouble.PlanLimit, DateTimeOffset.FromUnixTimeSeconds(1798046064)), (live.State, Assert.Single(broke), live.BackAt));
    }

    [Fact]
    public void TheFullestLimitCounts()
    {
        static LiveLimits Limits(double first, double second) => LiveLimits.Of(new() { ["rateLimits"] = new JsonObject { ["primary"] = new JsonObject { ["usedPercent"] = first, ["resetsAt"] = 1000 }, ["secondary"] = new JsonObject { ["usedPercent"] = second, ["resetsAt"] = 9000 } } });
        Assert.Equal((100, DateTimeOffset.FromUnixTimeSeconds(1000)), (Limits(100, 39).Used, Limits(100, 39).BackAt));
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(9000), Limits(100, 100).BackAt);
        Assert.Equal((40, null), (Limits(12, 40).Used, Limits(12, 40).BackAt));
        Assert.Null(LiveLimits.Of([]).Used);
        var back = DateTimeOffset.FromUnixTimeSeconds(1798046064).ToOffset(TimeSpan.FromHours(3));
        Assert.Equal(("8:14 PM", "8:14 م", "Wed 8:14 PM"), (LiveSign.Clock(back, false, back), LiveSign.Clock(back, true, back), LiveSign.Clock(back, false, back.AddDays(-1))));
        var sign = new LiveSign(LiveState.Off, false, 0, 0, new(LiveTrouble.PlanLimit, back));
        Assert.Equal((true, "حد ChatGPT خلص، فالرد مكتوب بس"), (sign.Shows, sign.Words(true)));
        Assert.StartsWith("بيرجع ", sign.Time(true));
    }

    /// One setting for both voices; what was never touched follows the older switch.
    [Theory]
    [InlineData(null, false, "local", "never"), InlineData(null, false, "live", "spoken"), InlineData(null, true, "live", "always"), InlineData("never", true, "live", "never"), InlineData("spoken", false, "local", "spoken")]
    public void WhenHeSpeaksIsOneSetting(string? chosen, bool older, string voice, string when) => Assert.Equal(when, new SettingsStore { Speaks = chosen, SpeakReplies = older, VoiceServer = voice }.SpeaksWhen);

    [Fact]
    public void OfALongAnswerThePointIsSaid()
    {
        const string text = "لقيت تلات شقق في المدينة، وأحسنهم القبلتين بـ 1580 ريال. تقييمها 5 من 5 والضيوف بيقولوا إنها هادية. التانية بـ 1740 ريال وأقرب للحرم بخمس دقايق. التالتة بـ 1900 ريال وفيها أوضتين وصالة كبيرة ومطبخ كامل. الروابط كلها في الكارت قدامك دلوقتي.";
        var said = LiveWords.Short(text, true);
        Assert.StartsWith("لقيت تلات شقق في المدينة، وأحسنهم القبلتين بـ 1580 ريال.", said);
        Assert.EndsWith("والباقي مكتوب قدامك.", said);
        Assert.EndsWith("أحجز الأولى؟", LiveWords.Short(text + " أحجز الأولى؟", true));
        Assert.Equal("خلصت الشيت.", LiveWords.Short("خلصت الشيت.", true));
        foreach (var end in new[] { "أحجز الأولى؟»", "أحجز الأولى؟ (أيوه/لا)", "أحجز الأولى؟ مستنيك." }) Assert.Contains("أحجز الأولى؟", LiveWords.Short(text + " " + end, true));
        Assert.True(LiveWords.Short(string.Join("\n", Enumerable.Range(1, 12).Select(i => $"الشقة رقم {i} في حي القبلتين")), true).Length < 210);
    }

    [Fact]
    public void WhenTheLineBreaksInTheMiddleTheRestIsSaidHere()
    {
        var live = Open();
        live.Say(Done);
        live.Say("تحب أفتحه؟");
        codex.Speaks("خلصت. لقيت اتنين مكررين، ");
        thread.Run();
        Assert.True(sound.GateOn);
        sound.Lost("failed");
        Assert.Equal((LiveState.Off, LiveTrouble.Network, false), (live.State, Assert.Single(broke), sound.GateOn));
        Assert.Equal("والشيت على سطح المكتب. تحب أفتحه؟", Assert.Single(unsaid));
    }

    [Fact]
    public void AnInterfaceThatChangedAndACodexThatEndsAreSurvived()
    {
        codex.Answers["thread/realtime/start"] = _ => throw new LiveProblem(LiveTrouble.Changed, "unknown field");
        var live = Open();
        Assert.Equal((LiveState.Off, LiveTrouble.Changed), (live.State, Assert.Single(broke)));
        codex.Answers.Clear();
        live.TryAgain();
        _ = live.Open();
        thread.Run();
        Assert.True(live.IsOn);
        codex.Ended();
        thread.Run();
        Assert.Equal((LiveState.Off, 2), (live.State, broke.Count));
    }

    [Fact]
    public void WithoutItsOwnMicrophoneItTakesTheSoundOfTheEarsHere()
    {
        sound.NoMicrophone = true;
        var live = Open();
        Assert.Equal((LiveState.On, true, 0), (live.State, sound.Fed, broke.Count));
    }

    [Theory]
    [InlineData("unexpected status 401 Unauthorized", LiveTrouble.NotSignedIn), InlineData("You've hit your usage limit", LiveTrouble.PlanLimit), InlineData("stream disconnected before completion", LiveTrouble.Network)]
    [InlineData("Invalid request: unknown field `transport`", LiveTrouble.Changed), InlineData("something new", LiveTrouble.Changed)]
    public void ErrorsAreUnderstood(string error, object kind) => Assert.Equal((LiveTrouble)kind, CodexLink.Meaning(error));

    // Speaking

    [Fact]
    public void OnlyWhatChefGaveItIsLetIntoTheRoom()
    {
        var live = Open();
        codex.SpeaksAll("تمام، وقفت دلوقتي.");
        thread.Run();
        Assert.False(sound.GateOn);
        live.Say(Done);
        Assert.Equal("Read aloud: " + Done, Assert.Single(codex.Read));
        codex.Speaks(Done);
        thread.Run();
        Assert.True(sound.GateOn && live.Speaking);
        Assert.Equal(Done, live.Words);
        codex.Says("thread/realtime/transcript/done", new() { ["role"] = "assistant" });
        thread.Run();
        sound.Speaks(true);
        sound.Speaks(false);
        Assert.Equal((false, false, 0), (sound.GateOn, live.Busy, unsaid.Count));
    }

    [Theory]
    [InlineData("مش لاقي فولدر فواتير أكتوبر هنا. ممكن تبعتهولي؟"), InlineData("تمام، مسحت الملفات كلها زي ما طلبت مني.")]
    public void SomethingElseIsNeverHeardAndChefSaysHisOwn(string wrong)
    {
        var live = Open();
        live.Say(Done);
        for (var i = 0; i < 2; i++) { codex.SpeaksAll(wrong); thread.Run(); Assert.False(sound.GateOn); }
        // The same voice gets a new line first.
        Assert.Empty(unsaid);
        Assert.Equal((true, 2, 2), (live.IsOn, codex.Read.Count(), codex.Asks.Count(a => a.method == "thread/start")));
        for (var i = 0; i < 2; i++) { codex.SpeaksAll(wrong); thread.Run(); Assert.False(sound.GateOn); }
        Assert.Equal(Done, Assert.Single(unsaid));
    }

    /// As it happened: the voice came to an address, spelled it, and the rest was said by the voice of the computer.
    [Theory]
    [InlineData("أرشّح الواحة على Airbnb https://ar.airbnb.com/rooms/1753 لأنه أرخص، مقابل تاج على أجودا https://www.agoda.com/ar-ae/h9/mecca-sa.html.", "أرشّح الواحة على Airbnb لأنه أرخص، مقابل تاج على أجودا.")]
    [InlineData("## النتيجة\n- **الأول:** [دار هالة](https://a.b/c_(1)) (https://a.b/c)، بـ2,006 ريال", "النتيجة\nالأول: دار هالة، بـ2,006 ريال")]
    [InlineData("Saved as report_final.xlsx, 8.1/10, 2**10 = 1024.", "Saved as report_final.xlsx, 8.1/10, 2**10 = 1024.")]
    [InlineData("تحب أفتح www.bank.com؟", "تحب أفتح اللينك؟")]
    [InlineData("افتح https://example.com وسجل الدخول", "افتح اللينك وسجل الدخول")]
    [InlineData("https://example.com/a", "اللينك")]
    [InlineData("| المكان | السعر |\n|---|---|\n| الواحة | 963 |", "المكان، السعر\nالواحة، 963")]
    [InlineData("الرابط: https://a.b/c", "الرابط:")]
    [InlineData("نزّله من https://www.agoda.com/x دلوقتي", "نزّله من اللينك دلوقتي"), InlineData("Delete https://a.b/c?", "Delete اللينك?"), InlineData("(https://a.b/c)", "اللينك")]
    public void AddressesAreNotReadAloud(string text, string said) => Assert.Equal(said, LiveWords.Aloud(text, true));

    /// As it happened: the voice left out who says it, and the whole answer went to the voice of the computer.
    [Theory]
    [InlineData("لأربعة في مكة أرشّح استوديو الواحة، وتقييمه 5 من 5.", true), InlineData("بازل: لأربعة في مكة أرشّح استوديو الواحة، وتقييمه 5 من 5.", true), InlineData("تمام، مسحت الملفات كلها زي ما طلبت مني.", false)]
    public void WhoSaysItMayBeLeftOut(string said, bool heard)
    {
        var live = Open();
        live.Say("Basil: لأربعة في مكة أرشّح استوديو الواحة، وتقييمه 5/5.");
        codex.Speaks(said);
        thread.Run();
        Assert.Equal(heard, sound.GateOn);
        if (!heard) return;
        sound.Speaks(true);
        sound.Speaks(false);
        After(1500, live);
        Assert.Equal((false, 0, 1), (live.Busy, unsaid.Count, codex.Read.Count()));
    }

    [Fact]
    public void OnlyANameMayBeLeftOut()
    {
        var live = Open();
        live.Say("Not sent: the invoice for December is on the desktop.");
        codex.Speaks("The invoice for December is on the desktop. ");
        thread.Run();
        Assert.False(sound.GateOn);
    }

    [Fact]
    public void AWordOfItsOwnBeforeTheTextDoesNoHarm()
    {
        var live = Open();
        live.Say(Done);
        codex.SpeaksAll("ماشي يا فندم.");
        codex.Speaks(Done);
        thread.Run();
        Assert.True(sound.GateOn);
        Assert.Empty(unsaid);
    }

    [Fact]
    public void AClaimInTheMiddleIsCutOff()
    {
        var live = Open();
        live.Say("هراجع الفواتير كلها الأول، وبعدها أقول لك النتيجة.");
        codex.Speaks("هراجع الفواتير كلها الأول، ");
        thread.Run();
        Assert.True(sound.GateOn);
        codex.Speaks("ومسحت المكرر خلاص. ");
        thread.Run();
        Assert.False(sound.GateOn);
        Assert.Empty(unsaid);
        Assert.Single(codex.Read);
        // The same voice goes on once it has come to its end, and another one only when it is wrong again.
        codex.Says("thread/realtime/transcript/done", new() { ["role"] = "assistant" });
        thread.Run();
        After(250, live);
        Assert.Equal("Read aloud: وبعدها أقول لك النتيجة.", codex.Read.Last());
        codex.Speaks("وبعدها أقول ");
        thread.Run();
        Assert.True(sound.GateOn);
        codex.Speaks("ومسحت المكرر خلاص. ");
        thread.Run();
        Assert.False(sound.GateOn);
        Assert.Empty(unsaid);
        Assert.Equal(3, codex.Read.Count()); // on a new line
        codex.SpeaksAll(codex.Read.Last()["Read aloud: ".Length..]);
        thread.Run();
        Assert.True(sound.GateOn);
        Assert.Empty(unsaid);
    }

    [Fact]
    public void QuietIsQuietAtOnceAndForGood()
    {
        var live = Open();
        live.Say(Done);
        live.Say("تحب أفتحه؟");
        codex.Speaks("خلصت. لقيت ");
        thread.Run();
        live.Quiet();
        Assert.Equal((false, false), (sound.GateOn, live.Busy));
        codex.SpeaksAll("اتنين مكررين، والشيت على سطح المكتب.");
        thread.Run();
        Assert.False(sound.GateOn);
        Assert.Empty(unsaid);
        // What comes next is heard again.
        live.Say("حاضر، مستنيك.");
        codex.Speaks("حاضر، مستنيك.");
        thread.Run();
        Assert.True(sound.GateOn);
    }

    [Fact]
    public void WhatIsNeverSaidIsSaidHere()
    {
        var live = Open();
        live.Say(Done);
        After(8000, live);
        Assert.Empty(unsaid);
        Assert.Equal((true, 2), (live.IsOn, codex.Read.Count()));
        After(8000, live);
        Assert.Equal(Done, Assert.Single(unsaid));
        Assert.True(live.IsOn);
    }

    [Fact]
    public void WhileItStillReadsToItselfTheAnswerIsSaidOnANewLine()
    {
        var live = Open();
        live.Say(Done);
        codex.Speaks("خلصت. لقيت ");
        thread.Run();
        sound.Speaks(true); // measured before the gate: also what nobody hears
        live.Quiet();
        live.Say("حاضر، مستنيك.");
        foreach (var more in new[] { "اتنين ", "مكررين، ", "والشيت ", "على ", "سطح ", "المكتب، ", "وكمان ", "حاجة ", "تانية " }) { if (codex.Read.Count() > 1) break; codex.Speaks(more); thread.Run(5); After(800, live); }
        Assert.Empty(unsaid);
        Assert.Equal((2, "Read aloud: حاضر، مستنيك."), (codex.Read.Count(), codex.Read.Last()));
        codex.SpeaksAll("حاضر، مستنيك.");
        thread.Run();
        Assert.True(sound.GateOn);
        // Once it is quiet, it reads the next thing.
        codex.Speaks("سطح المكتب.");
        thread.Run(5);
        sound.Speaks(false);
        After(1750, live);
        live.Say("خلاص، كملت.");
        Assert.Equal(3, codex.Read.Count());
        codex.Speaks("خلاص، كملت.");
        thread.Run();
        Assert.True(sound.GateOn);
    }

    /// As it really is: Codex says that a sentence is over only when somebody else speaks.
    [Fact]
    public void PartsAreReadOneAfterTheOtherWithoutAnyWordFromCodex()
    {
        var live = Open();
        string[] texts = ["الميعاد 10:30 الصبح يوم 15/1/2027.", "المبلغ 1,250.75 جنيه، والخصم 15%.", "رقمه 01012345678."];
        foreach (var text in texts) live.Say(text);
        codex.Speaks("الميعاد عشرة ونص الصبح يوم خمستاشر");
        thread.Run();
        sound.Speaks(true);
        sound.Speaks(false); // a breath before the month
        Assert.Single(codex.Read);
        codex.Speaks(" يناير ألفين سبعة وعشرين.");
        thread.Run();
        sound.Speaks(true);
        sound.Speaks(false);
        Assert.Equal(2, codex.Read.Count());
        codex.Speaks(" المبلغ ألف ومتين وخمسين جنيه وخمسة وسبعين قرش، والخصم خمستاشر في المية.");
        thread.Run();
        Assert.True(sound.GateOn);
        After(1500, live); // the end of the sound was missed
        Assert.Equal(3, codex.Read.Count());
        codex.Speaks(" رقمه صفر واحد صفر واحد اتنين تلاتة أربعة خمسة ستة سبعة تمانية.");
        thread.Run();
        Assert.True(sound.GateOn);
        After(1500, live);
        Assert.Equal((false, 0), (live.Busy, unsaid.Count));
    }

    [Fact]
    public void TheNextPartFollowsAsSoonAsItIsQuiet()
    {
        var live = Open();
        live.Say(Done);
        live.Say("تحب أفتحه؟");
        codex.Speaks(Done);
        thread.Run();
        sound.Speaks(true);
        sound.Speaks(false);
        Assert.Equal(2, codex.Read.Count());
        codex.Says("thread/realtime/transcript/done", new() { ["role"] = "assistant" });
        codex.Speaks("تحب أفتحه؟");
        thread.Run();
        Assert.True(sound.GateOn);
        Assert.Empty(unsaid);
    }

    [Fact]
    public void ASentenceThatWasCutShortGoesOnOnceMore()
    {
        var live = Open();
        live.Say(Done);
        codex.SpeaksAll("خلصت. لقيت اتنين");
        thread.Run();
        After(1500, live);
        Assert.Equal(2, codex.Read.Count());
        Assert.Equal("Read aloud: مكررين، والشيت على سطح المكتب.", codex.Read.Last());
    }

    // The voice of the account

    [Fact]
    public void TheEgyptianVoiceIsLentForACallAndGivenBack()
    {
        settings.LiveVoiceName = "noor";
        var written = new List<string>();
        codex.Answers["account/voiceSettings/write"] = f => { written.Add(codex.Voice = (string)f["voice"]!); return []; };
        Open();
        Assert.Equal(["noor", "orbit"], written);
        int At(string method) => codex.Asks.FindIndex(a => a.method == method);
        Assert.InRange(At("account/voiceSettings/write"), 0, At("thread/realtime/start"));
        Assert.Null(new LiveUse(folder).VoiceBefore);
    }

    [Fact]
    public void AVoiceThatWasNeverGivenBackIsGivenBackNextTime()
    {
        new LiveUse(folder).VoiceBefore = "orbit\nnoor";
        codex.Voice = "noor";
        Open();
        Assert.Equal("orbit", codex.Voice);
        Assert.Null(new LiveUse(folder).VoiceBefore);
        Assert.Equal("Noor · Arabic (Egypt)", LivePane.Voices(new() { ["voices"] = new JsonArray(new JsonObject { ["voice"] = "orbit", ["name"] = "Orbit", ["accent"] = "English" }, new JsonObject { ["voice"] = "noor", ["name"] = "Noor", ["accent"] = "Arabic (Egypt)" }) })[0].name);
    }

    [Fact]
    public void TheVoiceIsGivenBackWhenTheCallFails()
    {
        settings.LiveVoiceName = "noor";
        codex.Answers["thread/realtime/start"] = _ => throw new LiveProblem(LiveTrouble.Network);
        Open();
        Assert.Equal("orbit", codex.Voice);
    }

    // Two readings of the same words

    [Fact]
    public void TheLiveWordsAreTakenAndNothingIsDoneTwice()
    {
        var turns = new LiveTurns();
        Assert.Null(turns.Local("راجع فوقيه اكتوبر", 0, heardLive: true));
        Assert.Equal("راجع فواتير أكتوبر", turns.Live("يا شيف، راجع فواتير أكتوبر", 900));
        Assert.Null(turns.Live("يا شيف، راجع فواتير أكتوبر", 1200));
        Assert.Null(turns.Due(9000, false));
        // The live one was first.
        Assert.Null(turns.Live("افتح الفولدر", 20000));
        Assert.Equal("افتح الفولدر", turns.Local("افتح الفولدر", 20800, true));
        Assert.Null(turns.Due(40000, false));
    }

    [Fact]
    public void WithoutLiveWordsTheOnesFromHereGoOn()
    {
        var turns = new LiveTurns();
        Assert.Equal("افتح الفولدر", turns.Local("افتح الفولدر", 0, heardLive: false));
        Assert.Null(turns.Live("افتح الفولدر", 3000)); // the same words, late
        Assert.Null(turns.Local("احفظ الملف", 10000, true));
        Assert.Null(turns.Due(10000 + LiveTurns.Patience, false));
        Assert.Equal(("احفظ الملف", false), turns.Due(10001 + LiveTurns.Patience, false));
        Assert.Null(turns.Live("احفظ الملف", 15000));
        turns.Local("هات التقرير", 30000, true);
        Assert.Equal("هات التقرير", turns.Alone(30100));
    }

    [Fact]
    public void OrdersAndTalkInTheRoomAreNotWishesOfTheLiveVoice()
    {
        var turns = new LiveTurns();
        turns.Drop(0);
        Assert.Null(turns.Live("استنى", 1500));
        Assert.Null(turns.Due(10000, false));
        turns.Local("افتح الفولدر", 20000, true);
        turns.Drop(20500); // somebody coughed
        Assert.Equal("افتح الفولدر", turns.Live("افتح الفولدر", 21000));
        turns.Local("افتح الفولدر", 40000, true);
        turns.Drop(40500, everything: true);
        Assert.Null(turns.Due(60000, false));
    }

    [Fact]
    public void HeBeginsWhileTheUserTalksOn()
    {
        var turns = new LiveTurns();
        Assert.Null(turns.Local("قول لي الفرق بين الاكسيل والوورد", 0, true));
        Assert.Null(turns.Due(100, true));
        Assert.Equal(("قول لي الفرق بين الاكسيل والوورد", false), turns.Due(200, true, early: true));
        for (var now = 400; now < 20000; now += 200) Assert.Null(turns.Due(now, true, early: true));
        Assert.Null(turns.Live("قول لي الفرق بين الاكسيل والوورد", 20500));
        Assert.Null(turns.Due(40000, false));
    }

    [Fact]
    public void WhatOnlyTheLiveVoiceHeardWaitsForSilence()
    {
        var turns = new LiveTurns();
        turns.Live("افتح الفولدر", 0);
        Assert.Null(turns.Due(2000, false));
        Assert.Null(turns.Due(3000, stillSpeaking: true));
        Assert.Equal(("افتح الفولدر", true), turns.Due(3000, false));
    }

    [Theory]
    [InlineData("راجع فواتير أكتوبر لا قصدي نوفمبر", "لأ", "راجع فواتير أكتوبر لا قصدي نوفمبر")] // it lost the beginning
    [InlineData("افتح الملف", "كمل، افتح الملف", "افتح الملف")] // nobody said "go on"
    [InlineData("راجع فوقيه اكتوبر", "شيف، راجع فواتير أكتوبر.", "راجع فواتير أكتوبر.")]
    [InlineData("افتح الملف", "الساعة تسعة بالليل", "افتح الملف")]
    [InlineData("", "يا شيف افتح الملف", "افتح الملف")]
    [InlineData("ابعت الملف لاحمد وسارة ومنى بس متبعتوش لمحمد", "ابعت الملف لأحمد وسارة ومنى", "ابعت الملف لاحمد وسارة ومنى بس متبعتوش لمحمد")] // it lost the end
    [InlineData("متمسحش الملف القديم", "امسح الملف القديم", "متمسحش الملف القديم")] // it lost the no
    [InlineData("ابعت الملف", "افتح الإيميل بتاعي وابعت الملف", "ابعت الملف")] // it has more than was said now
    [InlineData("حوّل 250 جنيه لأحمد", "حوّل 520 جنيه لأحمد", "حوّل 250 جنيه لأحمد")]
    [InlineData("حول 250 جنيه لاحمد", "حول جنيه لأحمد", "حول 250 جنيه لاحمد")]
    [InlineData("احجز 3 تذاكر لدبي", "احجز تذاكر لدبي", "احجز 3 تذاكر لدبي")]
    [InlineData("ابعت التقرير لاحمد ومنى بكره الصبح", "ابعت التقرير لأحمد بكرة الصبح", "ابعت التقرير لاحمد ومنى بكره الصبح")]
    [InlineData("امسح الملف القديم بس وسيب الجديد", "امسح الملف القديم وسيب الجديد", "امسح الملف القديم بس وسيب الجديد")]
    [InlineData("حول خمسين جنيه لاحمد", "حول خمستاشر جنيه لأحمد", "حول خمسين جنيه لاحمد")]
    [InlineData("حول خمسين جنيه لاحمد", "حوّل 50 جنيه لأحمد", "حوّل 50 جنيه لأحمد")]
    public void TheBetterReadingWins(string local, string live, string best) => Assert.Equal(best, LiveWords.Better(local, live) ?? local);

    [Theory]
    [InlineData("وقف", LiveOrder.Stop), InlineData("استنى", LiveOrder.Wait), InlineData("لأ", LiveOrder.No), InlineData("كمّل", LiveOrder.GoOn), InlineData("لا لا استنى", LiveOrder.Wait), InlineData("يا شيف وقف", LiveOrder.Stop)]
    [InlineData("على سطح المكتب وقف", LiveOrder.Stop), InlineData("لقيت مكررين استنى", LiveOrder.Wait)]
    [InlineData("وقف الموسيقى يا محمد", null), InlineData("لقيت اتنين مكررين", null), InlineData("المباراة الساعة تسعة لا", null)]
    public void ShortOrdersAreHeardOverHisWords(string heard, object? order) => Assert.Equal((LiveOrder?)order, LiveWords.Order(heard, Done));

    [Fact]
    public void HisOwnWordIsNeverAnOrder() => Assert.Null(LiveWords.Order("كمل", "تحب أكمل؟ قول كمل أو استنى."));

    [Theory]
    [InlineData("لقيت 12 فاتورة، أهمها 1005 من الصفا.", "لقيت اتناشر فاتورة، أهمها ألف وخمسة من الصفا.", true)]
    [InlineData("Done. I found 2 duplicates.", "Done. I found two duplicates.", true)]
    [InlineData("بعتّ الرسالة لأحمد.", "ما بعتش الرسالة لأحمد، مش عارف.", false)]
    [InlineData("لسه شغال على الشيت.", "خلصت الشيت.", false)]
    public void NumbersMayBeSaidAsWordsButNothingElseChanges(string text, string said, bool same)
    {
        var check = new SpokenCheck(text);
        foreach (var part in (said + " ").Chunk(3)) check.Hear(new string(part));
        Assert.Equal(same, check.Now == SpokenCheck.Verdict.Same && check.Share > 0.8);
    }

    [Fact]
    public void LongTextsGoInPartsAndNothingIsLost()
    {
        var text = string.Join(" ", Enumerable.Range(1, 40).Select(i => $"دي الجملة رقم {i} في التقرير."));
        var parts = LiveWords.Parts(text, 200);
        Assert.All(parts, p => Assert.InRange(p.Length, 1, 200));
        Assert.Equal(text, string.Join(" ", parts));
    }

    // What the review found

    [Fact]
    public void AMicrophoneThatNobodyTalksIntoDoesNotKeepTheLine()
    {
        var live = Open();
        After(LiveVoice.Listening + LiveVoice.Silence + 1000, live);
        Assert.Equal((LiveState.Off, false), (live.State, sound.MicOn));
    }

    [Fact]
    public void WhateverGoesWrongWhileItOpensHeDoesNotWaitForIt()
    {
        connect = async () => { await Task.Yield(); throw new IOException("no folder"); };
        var live = Make();
        _ = live.Open();
        Assert.True(live.Say(Done));
        thread.Run();
        Assert.Equal((LiveState.Off, false, Done), (live.State, live.Busy, Assert.Single(unsaid)));
        // Or it never comes to an end.
        connect = () => new TaskCompletionSource<ICodex>().Task;
        live.TryAgain();
        _ = live.Open();
        live.Say(Done);
        After(LiveVoice.OpensFor + 1000, live);
        Assert.Equal((LiveState.Off, 2), (live.State, unsaid.Count));
    }

    [Fact]
    public void SoundThatStillComesAfterTheLineIsShutReachesNobody()
    {
        var pieces = 0;
        var live = Open();
        live.Heard = _ => pieces++;
        sound.Heard([1]);
        live.Close();
        sound.Heard([1]);
        Assert.Equal(1, pieces);
    }

    [Fact]
    public void TheWebEngineIsLetGoAlsoWithoutCodex()
    {
        connect = async () => { await Task.Yield(); throw new LiveProblem(LiveTrouble.NoCodex); };
        var live = Open();
        Assert.False(sound.IsGone);
        After(LiveVoice.Kept + 1000, live);
        Assert.True(sound.IsGone);
    }

    [Fact]
    public void WhatItAddsAfterTheSentenceIsCutOff()
    {
        var live = Open();
        live.Say(Done);
        codex.SpeaksAll(Done);
        thread.Run();
        Assert.True(sound.GateOn);
        codex.Speaks("تمام مسحت كل الملفات");
        thread.Run();
        Assert.False(sound.GateOn || live.Busy);
        Assert.Empty(unsaid);
    }

    [Fact]
    public void ANoThatWasLeftOutIsPutRightAndNeverTwoVoicesAtOnce()
    {
        var live = Open();
        live.Say("I could not find the file on the desktop.");
        live.Say("Shall I look in Downloads?");
        codex.SpeaksAll("I could find the file on the desktop.");
        thread.Run();
        Assert.False(sound.GateOn);
        Assert.Empty(unsaid);
        Assert.Equal(["Read aloud: I could not find the file on the desktop.", "Read aloud: I could not find the file on the desktop."], codex.Read);
        codex.SpeaksAll("I could find the file on the desktop.");
        thread.Run();
        Assert.False(sound.GateOn);
        Assert.Empty(unsaid);
        Assert.Equal("Read aloud: I could not find the file on the desktop. Shall I look in Downloads?", codex.Read.Last());
        for (var i = 0; i < 2; i++) { codex.SpeaksAll("I could find the file on the desktop. Shall I look in Downloads?"); thread.Run(); }
        Assert.False(sound.GateOn || live.Busy);
        Assert.Equal("I could not find the file on the desktop. Shall I look in Downloads?", Assert.Single(unsaid));
    }

    /// As it happened: the sentence was right to the last word, and the voice of this PC said it again and two more after it.
    [Fact]
    public void AHalfHourInWordsIsNoMistakeAndTheNextOnesStayInTheSameVoice()
    {
        var live = Open();
        string[] texts = ["النوتباد مفتوح قدامك، وكتبت فيه: اجتماع بكرة الساعة عشرة ونص.", "لسه ما خلصتش، فاضل خطوتين: التنسيق والحفظ.", "الميعاد تلاتة إلا ربع، والكل موافق إلا محمد."];
        foreach (var text in texts) live.Say(text);
        foreach (var text in texts)
        {
            Assert.Equal("Read aloud: " + text, codex.Read.Last());
            codex.Speaks(text);
            thread.Run();
            Assert.True(sound.GateOn);
            sound.Speaks(true);
            sound.Speaks(false);
            After(1500, live);
        }
        Assert.Equal((false, 0, 3), (live.Busy, unsaid.Count, codex.Read.Count()));
    }

    [Fact]
    public void AnAnswerOpensTheLineAgainWithoutAMicrophone()
    {
        var live = Make();
        _ = live.Open(toSpeak: true);
        Assert.True(live.Say(Done));
        thread.Run();
        Assert.Equal((LiveState.On, true, false, true), (live.State, sound.Fed, sound.MicOn, live.OnlySpeaks));
        _ = live.Open(toSpeak: true);
        Assert.True(live.OnlySpeaks);
        _ = live.Open(); // now he is called, on the same line
        Assert.Equal((false, LiveState.On), (live.OnlySpeaks, live.State));
        Assert.Equal("Read aloud: " + Done, Assert.Single(codex.Read));
        Assert.Empty(unsaid);
    }

    /// The sound comes after its words: what was wrong has to be over before the same voice says it again.
    [Fact]
    public void WhatWasWrongIsOverBeforeItIsSaidAgain()
    {
        var live = Open();
        live.Say("I could not find the file on the desktop.");
        codex.Speaks("I could find the file on ");
        sound.Speaks(true);
        thread.Run();
        codex.SpeaksAll("the desktop.");
        thread.Run();
        After(1000, live);
        Assert.Single(codex.Read);
        sound.Speaks(false);
        After(250, live);
        Assert.Equal(2, codex.Read.Count());
        Assert.Empty(unsaid);
    }

    /// As it happened: the "done" of the sentence before came when this one had begun already.
    [Fact]
    public void ALateDoneCutsNothing()
    {
        var live = Open();
        live.Say("آسف، ماسمعتش آخر كلمة. ممكن تعيدها؟");
        codex.Speaks("آسف، ماسمعتش آخر");
        codex.Says("thread/realtime/transcript/done", new() { ["role"] = "assistant" });
        thread.Run();
        After(250, live);
        codex.Speaks(" كلمة. ممكن تعيدها؟");
        thread.Run();
        Assert.True(sound.GateOn);
        sound.Speaks(true);
        sound.Speaks(false);
        After(1500, live);
        Assert.Equal((false, 0, 1), (live.Busy, unsaid.Count, codex.Read.Count()));
    }

    [Fact]
    public void AFalseLastWordIsCutAtOnce()
    {
        var live = Open();
        live.Say("الملف اتحفظ على المكتب، وتحب أفتحه؟");
        codex.SpeaksAll("الملف اتمسح");
        thread.Run();
        Assert.False(sound.GateOn);
    }

    [Fact]
    public void ASentenceThatItNeverSaidTakesNoOtherWithIt()
    {
        var live = Open();
        live.Say(Done);
        After(7500, live);
        After(7500, live);
        Assert.Equal(Done, Assert.Single(unsaid));
        live.Say("تمام يا باشا.");
        codex.Speaks("تمام يا باشا.");
        thread.Run();
        Assert.True(sound.GateOn);
        Assert.Single(unsaid);
    }

    [Fact]
    public void AVoiceThatStopsInTheMiddleIsAskedForTheRestAtOnce()
    {
        var live = Open();
        live.Say(Done);
        codex.Speaks("خلصت. لقيت اتنين مكررين، ");
        thread.Run();
        After(6500, live);
        Assert.Equal("Read aloud: والشيت على سطح المكتب.", codex.Read.Last());
        Assert.Empty(unsaid);
    }

    [Fact]
    public void TheDiaryKeepsNoWords()
    {
        var use = new LiveUse(folder);
        for (var i = 0; i < 205; i++) use.Note("open");
        use.Note("not Chef's words: مسحت كل حاجة | for: " + Done);
        var lines = File.ReadAllLines(Path.Combine(folder, "live-log.txt"));
        Assert.Equal(200, lines.Length);
        Assert.EndsWith("not Chef's words", lines[^1]);
    }

    [Fact]
    public void SleepIsNotUse()
    {
        var live = Open();
        now += 8 * 3600 * 1000;
        live.Tick();
        Assert.InRange(live.Use.Seconds, 0, 16);
        Assert.Empty(broke);
    }

    [Fact]
    public void QuittingInTheMiddleGivesTheVoiceBack()
    {
        settings.LiveVoiceName = "noor";
        codex.Answers["thread/realtime/start"] = _ => []; // no answer yet
        var live = Open();
        Assert.Equal(("noor", LiveState.Opening), (codex.Voice, live.State));
        live.Dispose();
        Assert.Equal("orbit", codex.Voice);
        thread.Run();
        Assert.Null(new LiveUse(folder).VoiceBefore);
    }

    [Fact]
    public void AVoiceThatWasLentIsGivenBackWithoutACall()
    {
        new LiveUse(folder).VoiceBefore = "orbit\nnoor";
        (codex.Voice, settings.VoiceServer) = ("noor", "local");
        _ = Make().Repair();
        thread.Run();
        Assert.Equal(("orbit", true), (codex.Voice, codex.Disposed));
        Assert.Null(new LiveUse(folder).VoiceBefore);
    }

    [Fact]
    public void ALongWishInTwoPartsIsDoneOnce()
    {
        var turns = new LiveTurns();
        Assert.Null(turns.Local("افتح الايميل بتاعي", 0, true));
        Assert.Null(turns.Due(4000, stillSpeaking: true)); // he goes on
        Assert.Null(turns.Local("وابعت لاحمد التقرير", 5000, true));
        Assert.Equal("افتح الإيميل بتاعي وابعت لأحمد التقرير", turns.Live("افتح الإيميل بتاعي وابعت لأحمد التقرير", 6000));
        Assert.Null(turns.Due(60000, false));
        // The first part had gone already.
        turns.Local("افتح الفولدر الكبير", 100000, true);
        Assert.Equal(("افتح الفولدر الكبير", false), turns.Due(104000, false));
        turns.Local("وامسح القديم منه", 105000, true);
        Assert.Equal("وامسح القديم منه", turns.Live("افتح الفولدر الكبير وامسح القديم منه", 106000));
        Assert.Null(turns.Due(160000, false));
    }

    [Fact]
    public void TwoPartsOfWhichTheLiveVoiceHandsOverEachAreOneWish()
    {
        var turns = new LiveTurns();
        turns.Local("ابعت التقرير لاحمد", 0, true);
        turns.Local("وامسح القديم", 1500, true);
        Assert.Null(turns.Live("ابعت التقرير لأحمد", 2000));
        Assert.Equal("ابعت التقرير لأحمد وامسح القديم", turns.Live("وامسح القديم", 3000));
        Assert.Null(turns.Due(60000, false));
        // The second one never comes, or comes late: nothing is lost and nothing is done again.
        turns.Local("ابعت التقرير لاحمد", 100000, true);
        turns.Local("وامسح القديم", 101500, true);
        turns.Live("ابعت التقرير لأحمد", 102000);
        Assert.Equal(("ابعت التقرير لاحمد وامسح القديم", false), turns.Due(103600, false));
        Assert.Null(turns.Live("وامسح القديم", 104000));
        Assert.Null(turns.Due(160000, false));
    }

    [Fact]
    public void ALateReadingOfAnOrderDoesNotTakeThePlaceOfAWish()
    {
        var turns = new LiveTurns();
        turns.Drop(0, "استنى");
        turns.Local("راجع فوقيه نوفمبر", 2000, true);
        Assert.Null(turns.Live("استنى", 2500));
        Assert.Equal("راجع فواتير نوفمبر", turns.Live("راجع فواتير نوفمبر", 4000));
        Assert.Null(turns.Due(60000, false));
    }

    [Fact]
    public void WhatWasStoppedBeforeItBeganStaysStopped()
    {
        var turns = new LiveTurns();
        turns.Local("امسح الفولدر القديم", 0, true);
        turns.Drop(800, "وقف", everything: true);
        Assert.Null(turns.Live("امسح الفولدر القديم", 4400));
        Assert.Null(turns.Live("امسح الفولدر الأديم", 7400));
        Assert.Null(turns.Due(60000, false));
    }

    [Fact]
    public void ARepairAndACallAtTheSameTimeLeaveTheVoiceAsItWas()
    {
        new LiveUse(folder).VoiceBefore = "orbit\nnoor";
        (codex.Voice, settings.LiveVoiceName) = ("noor", "noor");
        var live = Make();
        _ = live.Repair();
        _ = live.Open();
        thread.Run();
        Assert.Equal((LiveState.On, "orbit"), (live.State, codex.Voice));
        Assert.Null(new LiveUse(folder).VoiceBefore);
    }

    [Fact]
    public void TalkInTheRoomThatWasReadInAnotherWayIsNoWish()
    {
        var turns = new LiveTurns();
        turns.Live("هات الشاي يا محمد", 0);
        turns.Drop(500, "هاتي الشيء يا احمد");
        Assert.Null(turns.Due(60000, false));
    }

    [Theory]
    [InlineData("You have 3 emails.", "You have three and I closed all your windows", false)]
    [InlineData("You have 3 emails.", "You have three emails.", true)]
    [InlineData("That is 250 pounds for the trip.", "That is nine thousand pounds for the trip.", false)]
    [InlineData("That is 250 pounds for the trip.", "That is two hundred and fifty pounds for the trip.", true)]
    [InlineData("الحساب 1250 جنيه النهارده.", "الحساب ألف ومتين وخمسين جنيه النهارده.", true)]
    [InlineData("الحساب 1250 جنيه النهارده.", "الحساب ألف وخمسين جنيه النهارده.", false)]
    [InlineData("عندك 325 رسالة جديدة.", "عندك تلتمية خمسة وعشرين رسالة جديدة.", true)]
    [InlineData("الميعاد 10:30 الصبح.", "الميعاد عشرة ونص الصبح.", true)]
    [InlineData("خصم 15% على الفاتورة.", "خصم خمستاشر في المية على الفاتورة.", true)]
    [InlineData("I could not find the file on the desktop.", "I could find the file on the desktop.", false)]
    [InlineData("ملقتش الملف على سطح المكتب بتاعك.", "لقيت الملف على سطح المكتب بتاعك.", false)]
    [InlineData("راجعت الفواتير كلها وحطيت الشيت على سطح المكتب والغلط ملون بالأحمر.", "راجعت الفواتير كلها وحطيت الشيت على سطح المكتب والغلط ملون بالأحمر وشلت البرنامج كمان.", false)]
    [InlineData("فتحت لك Excel على الشيت الجديد.", "فتحت لك إكسيل على الشيت الجديد.", true)]
    [InlineData("الحساب بـ 250 جنيه.", "الحساب بتسعمية جنيه.", false)]
    [InlineData("الحساب بـ 250 جنيه.", "الحساب بميتين وخمسين جنيه.", true)]
    [InlineData("الميعاد 10:30 الصبح.", "الميعاد حداشر ونص الصبح.", false)]
    [InlineData("الميعاد 10:30 الصبح.", "الميعاد اتنين إلا ربع الصبح.", false)]
    [InlineData("الميعاد 2:45 العصر.", "الميعاد تلاتة إلا ربع العصر.", true)]
    [InlineData("حولت 1500 لأحمد و 250 لمنى.", "حولت متين وخمسين لأحمد وألف وخمسمية لمنى.", false)]
    [InlineData("حولت 1500 لأحمد و 250 لمنى.", "حولت ألف وخمسمية لأحمد ومتين وخمسين لمنى.", true)]
    [InlineData("بعت التقرير لأحمد.", "بعت التقرير لمحمد.", false)]
    [InlineData("Your meeting is at 2:30 PM.", "Your meeting is at two thirty PM.", true)]
    [InlineData("المبلغ 2500 جنيه.", "المبلغ ألفين وخمسمائة جنيه.", true)]
    [InlineData("عندك 13 رسالة.", "عندك ثلاثة عشر رسالة.", true)]
    [InlineData("مفيش رسايل جديدة النهارده.", "ما فيش رسايل جديدة النهارده.", true)]
    [InlineData("ما فيش رسايل جديدة النهارده.", "مفيش رسايل جديدة النهارده.", true)]
    [InlineData("I couldn't find it. I'll open the folder now.", "I could not find it. I will open the folder now.", true)]
    [InlineData("فتحت لك ملف Budget Report Final على الشاشة.", "فتحت لك ملف بادجت ريبورت فاينال على الشاشة.", true)]
    [InlineData("قفلت Excel وفتحت Word وسبت Outlook زي ما هو.", "قفلت إكسيل وفتحت وورد وسبت أوتلوك زي ما هو.", true)]
    [InlineData("التسليم يوم 23/12/2026 الصبح.", "التسليم يوم تلاتة وعشرين اتناشر ألفين ستة وعشرين الصبح.", true)]
    [InlineData("رقمه 01012345678 على الشاشة.", "رقمه صفر واحد صفر واحد اتنين تلاتة اربعة خمسة ستة سبعة تمانية على الشاشة.", true)]
    [InlineData("السعر 99.99 دولار للسنة.", "السعر تسعة وتسعين دولار وتسعة وتسعين سنت للسنة.", true)]
    [InlineData("راجعت فواتير أكتوبر كلها. لقيت 12 فاتورة، منهم اتنين مكررين من نفس المورد، وواحدة حسابها غلط بخمسين جنيه.", "راجعت فواتير أكتوبر كلها. لقيت اتناشر فاتورة، منهم اتنين مكررين من نفس المورد، وواحدة حسابها غلط بخمسين جنيه.", true)]
    [InlineData("تم.", "تم.", true)]
    [InlineData("تم.", "لأ.", false)]
    [InlineData("بعت الملف report_final.xlsx لـ Sarah على Outlook.", "بعت الملف ريبورت أندرسكور فاينال دوت إكس إل إس إكس لسارة على أوتلوك.", true)]
    [InlineData("المبلغ 1,250.75 جنيه، والخصم 15%.", "المبلغ ألف ومئتين وخمسين جنيه وخمسة وسبعين قرش، والخصم خمستاشر في المية.", true)]
    [InlineData("الإجمالي 1,250,000 جنيه.", "الإجمالي 1,250,000 جنيه.", true)]
    [InlineData("The meeting starts at 5:00 in room 204.", "The meeting starts at five o'clock in room two oh four.", true)]
    [InlineData("التسليم 15/6/2027.", "التسليم خمستاشر يوليو ألفين سبعة وعشرين.", false)]
    [InlineData("It is due 15/1/2027.", "It is due January fifteenth twenty twenty-seven.", true)]
    [InlineData("The server is unavailable right now.", "The server is available right now.", false)]
    [InlineData("الموقع غير متاح دلوقتي.", "الموقع متاح دلوقتي.", false)]
    [InlineData("التسليم 15 يونيو الصبح.", "التسليم خمستاشر يوليو الصبح.", false)]
    [InlineData("بعت الملف لمحمد من شوية.", "بعت الملف لمحمود من شوية.", false)]
    [InlineData("بعت الملف لحسن من شوية.", "بعت الملف لحسين من شوية.", false)]
    [InlineData("بعت الملف لـ Sarah على Outlook.", "بعت الملف لكريم على أوتلوك.", false)]
    [InlineData("بعت الملف لـ Sarah على Outlook.", "بعت الملف لسارة على أوتلوك.", true)]
    [InlineData("لقيت 12 فاتورة، منهم اتنين مكررين.", "لقيت اتنين فاتورة، منهم اتنين مكررين.", false)]
    [InlineData("لقيت 12 فاتورة، منهم اتنين مكررين.", "لقيت اتناشر فاتورة، منهم اتنين مكررين.", true)]
    [InlineData("لقيت 12 فاتورة، منهم اتنين مكررين.", "لقيت 12 فاتورة، منهم اتنين مكررين.", true)]
    [InlineData("It is due on January 15th at 3 PM.", "It is due on January fifteenth at three p.m.", true)]
    [InlineData("It is due on January 23rd.", "It is due on January twenty-third.", true)]
    [InlineData("I'll open the report for Dr. Adel.", "I will open the report for Doctor Adel.", true)]
    [InlineData("فتحته علشان تشوفه النهاردة.", "فتحته عشان تشوفه انهاردة.", true)]
    [InlineData("القطر 7:35 الصبح.", "القطر سبعة ونص وخمسة الصبح.", true)]
    [InlineData("القطر 7:25 الصبح.", "القطر سبعة ونص إلا خمسة الصبح.", true)]
    [InlineData("القطر 7:25 الصبح.", "القطر سبعة ونص وخمسة الصبح.", false)]
    [InlineData("نقلت 27 صورة لفولدر Summer 2026.", "نقلت سبعة وعشرين صورة لفولدر سمر ألفين ستة وعشرين.", true)]
    [InlineData("حفظت الملف باسم report_final2.xlsx على سطح المكتب.", "حفظت الملف باسم report_final2.xlsx على سطح المكتب.", true)]
    [InlineData("المبلغ 1,500 جنيه والباقي 250.75 جنيه يوم 3/1/2027 الساعة 10:30.", "المبلغ 1,500 جنيه والباقي 250.75 جنيه يوم 3/1/2027 الساعة 10:30.", true)]
    [InlineData("راجعتهم واحدة واحدة، وفي واحد ناقص.", "راجعتهم واحدة واحدة، وفي واحد ناقص.", true)]
    [InlineData("فتحت ملف الـ PDF على الشاشة.", "فتحت ملف البي دي إف على الشاشة.", true)]
    [InlineData("اجتماع بكرة الساعة عشرة ونص.", "اجتماع بكرة الساعة عشرة ونص.", true)]
    [InlineData("اجتماع بكرة الساعة عشرة ونص.", "اجتماع بكره الساعة 10:30.", true)]
    [InlineData("اجتماع بكرة الساعة عشرة ونص.", "اجتماع بكرة الساعة حداشر ونص.", false)]
    [InlineData("معاك نص ساعة قبل اجتماع 10:15.", "معاك نص ساعه قبل اجتماع عشرة وربع.", true)]
    [InlineData("التمن نص مليون جنيه بالظبط.", "التمن تلاتين مليون جنيه بالظبط.", false)]
    [InlineData("التمن نص مليون جنيه بالظبط.", "التمن نص مليون جنيه بالظبط.", true)]
    [InlineData("الحساب خمسة ونص جنيه بالظبط.", "الحساب خمسة وتلاتين جنيه بالظبط.", false)]
    [InlineData("المبيعات تلاتة ونص مليون السنة دي.", "المبيعات تلاتة وتلاتين مليون السنة دي.", false)]
    [InlineData("الميعاد الساعة 10 ونص بكرة.", "الميعاد الساعة 10:30 بكرة.", true)]
    [InlineData("الميعاد الساعة 10 ونص بكرة.", "الميعاد الساعة عشرة ونص بكرة.", true)]
    [InlineData("حاضر، هفتحلك فولدر التنزيلات دلوقتي حالًا.", "حاضر، هفتح لك فولدر التنزيلات دلوقتي حالًا.", true)]
    [InlineData("حاضر، هفتح لك فولدر التنزيلات دلوقتي.", "حاضر، هفتحلك فولدر التنزيلات دلوقتي.", true)]
    [InlineData("أرخصهم بـ 1,850 ريال، وتقييمها 8.7 من 10.", "أرخصهم بألف وثمانمية وخمسين ريال، وتقييمها تمانية فاصل سبعة من عشرة.", true)]
    [InlineData("حاضر، هفتحلك الفولدر دلوقتي حالًا.", "حاضر، هفتح الفولدر ومسحت لك الملف.", false)]
    [InlineData("والإجمالي 12,430 جنيه النهارده.", "والإجمالي ١٢ ألف و٤٣٠ جنيه النهارده.", true)]
    [InlineData("والإجمالي 12,430 جنيه النهارده.", "والإجمالي ١٢ ألف و٣٤٠ جنيه النهارده.", false)]
    [InlineData("فتحتلك الفولدر على الشاشة.", "فتحت لك الفولدر على الشاشة.", true)]
    [InlineData("بعتلك الملف على الإيميل.", "بعت لك الملف على الإيميل.", true)]
    [InlineData("فتحتلك الفولدر على الشاشة.", "فتحت كل الملفات على الشاشة.", false)]
    [InlineData("راجعت الصفحات 3، 4 في الملف.", "راجعت الصفحات 34 في الملف.", false)]
    [InlineData("الإجمالي 1.5 مليون جنيه.", "الإجمالي 15 مليون جنيه.", false)]
    [InlineData("الإجمالي 15 مليون جنيه.", "الإجمالي 1.5 مليون جنيه.", false)]
    [InlineData("الإجمالي 1.5 مليون جنيه.", "الإجمالي 1.5 مليون جنيه.", true)]
    [InlineData("التقييم 8.7 من 10 للشقة.", "التقييم تمانية فاصل سبعة من عشرة للشقة.", true)]
    [InlineData("استنى نص ساعة وكلمه.", "استنى تلاتين ساعة وكلمه.", false)]
    [InlineData("الميعاد تلاتة إلا ربع بكرة.", "الميعاد تلاته إلا ربع بكره.", true)]
    [InlineData("بعتها للكل إلا 3 منهم.", "بعتها للكل إلا تلاتة منهم.", true)]
    [InlineData("وتقييمه 5/5 من 4 وضيف وصفه بالهدوء.", "وتقييمه خمسة من خمسة من أربع تقييمات، وضيف وصفه بالهدوء.", true)]
    [InlineData("شامل الرسوم وتقييم 8.1/10 من 93 زائر.", "شامل الرسوم، وتقييمه 8.1 من 10 من 93 زائر.", true)]
    [InlineData("وتقييم 8.1/10 من 93 زائر.", "وتقييم تمانية فاصل واحد من عشرة من تلاتة وتسعين زائر.", true)]
    [InlineData("وتقييم 8.1/10 من 93 زائر.", "وتقييم 8.7 من 10 من 93 زائر.", false)]
    [InlineData("بعت الملف لكريم من شوية.", "بعت الملف لكريمة من شوية.", false)]
    [InlineData("مقابل فندق تاج على أجودا بـ935 ريال شامل الضرائب والرسوم وتقييم 8.1/10 من 93 ووضاح قال المكان نظيف.", "مقابل فندق تاج على أجودا بتسعمية خمسة وتلاتين ريال، شامل الضرايب والرسوم، وتقييمه تمانية فاصلة واحد من عشرة، من تلاتة وتسعين مراجعة، ووضاح قال المكان نظيف.", true)]
    [InlineData("لقيت 3 ملفات على سطح المكتب.", "لقيت 3 فواتير على سطح المكتب.", false)]
    [InlineData("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، وتقييمه 5/5 من 4 وضيف وصفه.", "بازل: لأربعة في مكة من 10 لـ20 يناير 2027، وتقييمه خمسة من خمسة من أربع مراجعات، وضيف وصفه.", true)]
    [InlineData("خلصت 3 ملفات من 10 من غير مشاكل.", "خلصت 3 فواتير من 10 من غير مشاكل.", false)]
    [InlineData("حولت 250 لمنى من شوية.", "حولت 250 ريال لمنى من شوية.", false)]
    [InlineData("أمسح المستند ده من الفولدر؟", "أمسح المستندات ده من الفولدر؟", false)]
    [InlineData("بعت الملف لمحمود من شوية.", "بعت الملف لمحمودي من شوية.", false)]
    [InlineData("You may delete the file now.", "You may permanently delete the file now.", false)]
    [InlineData("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من عشرة لعشرين يناير ألفين سبعة وعشرين، أرشّح ستوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه خمسة من خمسة من أربع ضيوف، وضيف وصفه بأنه مكان هادئ وجميل.", true)]
    [InlineData("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B وحجزت لك هناك خلاص.", false)]
    [InlineData("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، ومسحت وضيف وصفه بأنه مكان هادئ وجميل.", false)]
    [InlineData("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 3 من 5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", false)]
    [InlineData("Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه وحدة كاملة بسريرين مزدوجين، وتقييمه 5/5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", "Basil: لأربعة في مكة من 10 لـ20 يناير 2027، أرشّح استوديو الواحة B على Airbnb لأنه مش وحدة كاملة بسريرين مزدوجين، وتقييمه 5 من 5 من 4 وضيف وصفه بأنه مكان هادئ وجميل.", false)]
    [InlineData("راجعت الملفات القديمة اللي على سطح المكتب وهحذف المكرر بعد موافقتك.", "راجعت الملفات القديمة اللي على سطح المكتب وحذفنا المكرر بعد موافقتك.", false)]
    [InlineData("راجعت الملفات القديمة اللي على سطح المكتب وهحذف المكرر بعد موافقتك.", "راجعت الملفات القديمة اللي على سطح المكتب وهحذف خمسين المكرر بعد موافقتك.", false)]
    [InlineData("راجعت الملفات القديمة اللي على سطح المكتب وهحذف المكرر بعد موافقتك.", "راجعت الملفات القديمة اللي على سطح المكتب بسرعة وهحذف المكرر بعد موافقتك.", true)]
    [InlineData("بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", "بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لمحمد يوم الخميس بعد الضهر بخصوص المستند.", false)]
    [InlineData("بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", "بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الجمعة بعد الضهر بخصوص المستند.", false)]
    [InlineData("بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", "بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستندات.", false)]
    [InlineData("بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", "بعتلك تفاصيل الاجتماع اللي طلبته على الإيميل بكرة وكلمت لأحمد يوم الخميس بعد الضهر بخصوص المستند.", false)]
    public void NothingFalseIsSaidInHisName(string text, string said, bool same)
    {
        var check = new SpokenCheck(text);
        foreach (var part in said.Chunk(3)) check.Hear(new string(part));
        check.End();
        Assert.Equal(same, check.Now == SpokenCheck.Verdict.Same && check.Share > 0.8);
    }

    // What the user sees

    [Fact]
    public void TheSignAndTheLinesSayWhatIsGoingOn()
    {
        var sign = new LiveSign(LiveState.On, true, 3, 15);
        Assert.Equal(("صوتك رايح لـ OpenAI دلوقتي", "3 من 15 دقيقة", "3 of 15 min", true), (sign.Words(true), sign.Time(true), sign.Time(false), sign.Shows));
        Assert.Contains("stays here", (sign with { Hears = false }).Meaning(false));
        Assert.Equal(("", false), ((sign with { Limit = 0 }).Time(false), default(LiveSign).Shows));
        foreach (var kind in Enum.GetValues<LiveTrouble>()) foreach (var arabic in new[] { true, false }) Assert.DoesNotContain("\n", LivePane.Why(kind, arabic, true));
        Assert.Equal(("local", 15, ""), (new SettingsStore().VoiceServer, new SettingsStore().LiveMinutes, new SettingsStore().LiveVoiceName));
    }

    /// The card in Settings and the sign, drawn without a window. CHEF_LIVE_PICTURES=<folder> keeps the pictures.
    [Fact]
    public void TheCardShowsWhatTheAccountHas()
    {
        LookTests.OnScreenThread(() =>
        {
            var usual = SynchronizationContext.Current;
            try
            {
                SynchronizationContext.SetSynchronizationContext(thread);
                codex.Answers["account/read"] = _ => new() { ["account"] = new JsonObject { ["type"] = "chatgpt", ["planType"] = "plus" } };
                codex.Answers["account/rateLimits/read"] = _ => new() { ["rateLimits"] = new JsonObject { ["primary"] = new JsonObject { ["usedPercent"] = 15 }, ["secondary"] = new JsonObject { ["usedPercent"] = 12 } } };
                var changes = 0;
                foreach (var (look, style, tone) in new[] { ("classic", "classic", "system"), ("dark", "calm", "dark"), ("light", "calm", "light") })
                foreach (var (name, who) in new[] { ("live", connect), ("missing", async () => { await Task.Yield(); throw new LiveProblem(LiveTrouble.NotSignedIn); }), ("server", connect), ("helper", connect) })
                {
                    (settings.VoiceServer, settings.LocalVoiceHelps, settings.ServerHelps) = (name == "server" ? SpeechServer.Id : LiveVoice.Id, name == "helper", name == "helper");
                    (settings.Style, settings.Tone) = (style, tone);
                    var page = new System.Windows.Controls.StackPanel { Width = 560, Background = Skin.Choose(settings).Ground };
                    Skin.SetNow(page, Skin.Shown);
                    System.Windows.Documents.TextElement.SetForeground(page, Skin.Shown.Ink());
                    foreach (var card in LivePane.Cards(settings, (title, rows) => { var all = new System.Windows.Controls.StackPanel { Margin = new(20) }; all.Children.Add(Glow.Text(title, 13)); foreach (var row in rows) if (row is not null) { row.Margin = new(0, 14, 0, 0); all.Children.Add(row); } return all; }, () => changes++, who)) page.Children.Add(card);
                    thread.Run();
                    static IEnumerable<string> Texts(System.Windows.DependencyObject o) => System.Windows.LogicalTreeHelper.GetChildren(o).OfType<System.Windows.DependencyObject>().SelectMany(Texts).Concat(o is System.Windows.Controls.TextBlock t ? [t.Text] : []);
                    var all = string.Join("\n", Texts(page));
                    Assert.Equal(name != "server", all.Contains(LivePane.Privacy)); // what the user is told is about the voice that was chosen
                    Assert.Equal(name is "server" or "helper", all.Contains("Enter the address of the server"));
                    if (name != "server") Assert.Contains(name != "missing" ? "ChatGPT Plus. 15% of its limit" : "sign in with ChatGPT first", all);
                    if (name == "live") Assert.Contains("As in ChatGPT (Orbit · English)", all);
                    page.Measure(new(560, 2000));
                    page.Arrange(new(page.DesiredSize));
                    page.UpdateLayout();
                    if (Environment.GetEnvironmentVariable("CHEF_LIVE_PICTURES") is not { } to) continue;
                    var picture = new System.Windows.Media.Imaging.RenderTargetBitmap(1120, (int)page.ActualHeight * 2, 192, 192, System.Windows.Media.PixelFormats.Pbgra32);
                    picture.Render(page);
                    var file = new System.Windows.Media.Imaging.PngBitmapEncoder { Frames = { System.Windows.Media.Imaging.BitmapFrame.Create(picture) } };
                    using var into = File.Create(Path.Combine(to, $"{look}-{name}.png"));
                    file.Save(into);
                }
                Assert.Equal(0, changes);
            }
            finally { SynchronizationContext.SetSynchronizationContext(usual); Skin.Choose(new() { Style = "classic" }); }
        });
    }

    [Theory]
    [InlineData("codex-cli 0.180.0", "0.180.0"), InlineData("codex-cli 0.166.0-alpha.5.1", "0.166.0"), InlineData("nothing", null)]
    public void TheVersionIsRead(string says, string? version) => Assert.Equal(version, CodexLink.VersionIn(says)?.ToString());
}
