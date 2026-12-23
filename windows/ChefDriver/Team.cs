using System.Text.Json.Nodes;
using System.Windows;

namespace ChefDriver;

/// Several agents on one task. The lead asks the model for a plan, starts an engine per agent, brings them together to
/// agree on screen, passes their questions to the person and collects the results.
internal sealed class Team
{
    /// Broken: something came in between, and the unfinished parts can go on later.
    public enum Outcome { Solo, Finished, Failed, Stopped, Broken }

    private sealed class Member
    {
        public required string Name, App, Job;
        public required Native.POINT Seat;
        public required EngineClient Engine;
        public required Desktop Desktop;
        public required Overlay Overlay;
        public string Said = "", Problem = "", Doing = "";
        public string? DoingArabic;
        public bool Busy, Worked, Over, Refused;
        /// It thought since it last said something: what comes now is a new answer.
        public bool Thought = true;
        /// Why its engine left its part unfinished ("connection", "limit"…). It kept its place.
        public string Left = "";
        /// Its window from before a break, and what it was told then.
        public nint Before;
        public JsonArray Told = [];
        /// Did something in its app since it last heard from a teammate.
        public bool Acted;
        /// From whom something came that its model hasn't waited for yet.
        public readonly List<string> Unheard = [];
        public readonly Dictionary<string, string> LastTold = [];
        public int Idle;
    }

    private readonly SettingsStore settings;
    private readonly EngineClient lead;
    private readonly Overlay chef;
    private readonly Action<bool> passThrough;
    private readonly Action<string> step;
    private readonly Func<string, string?, Task<bool>> confirm;
    /// Who works on it and what each one does; true while they still agree on it.
    public Action<IReadOnlyList<TeamRow>, bool> Rows { get; init; } = (_, _) => { };
    private bool planning = true;
    private readonly Action<string, string> log;
    private readonly List<Member> members = [];
    private readonly TaskCompletionSource<JsonObject> plan = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly CancellationTokenSource stop = new();
    private readonly SemaphoreSlim asking = new(1, 1);
    /// Parts that were finished before a break.
    private readonly List<(string Name, string Job, string Said)> finished = [];
    private string broken = "";
    /// Why the team stopped ("sleep"…), when the reason is known; "" when only the problem is.
    public string Why => broken.Length > 0 ? broken : members.Select(m => m.Left).FirstOrDefault(l => l.Length > 0) ?? "";

    /// Create and use on the UI thread.
    public Team(SettingsStore settings, EngineClient lead, Overlay chef, Action<bool> passThrough, Action<string> step, Func<string, string?, Task<bool>> confirm, Action<string, string> log) =>
        (this.settings, this.lead, this.chef, this.passThrough, this.step, this.confirm, this.log) = (settings, lead, chef, passThrough, step, confirm, log);

    /// How people ask for several agents, and texts that only tell about a team. The same lists as `TeamPlan.asks` and
    /// `tells`; both are tested with `Tests/team-words.txt`.
    private static readonly System.Text.RegularExpressions.Regex[] asks = Words(
        @"^\s*(team|فريق)\s*[:،,]",
        @"^\s*as a team\b",
        @"\bas a team\W*$",
        @"\b(do|make|handle|split|solve|finish|work on) (it|this|that|them) (as|with) (a|your|the) team\b",
        @"\bwork as a team\b",
        @"\b(use|start|run) (a team of|several|multiple|two|three|a few|more) agents\b",
        @"\b(let|have|get) (a team of|several|multiple|two|three|a few) agents (work|do|split|handle)\b",
        @"\bagents (work )?(together|in parallel)\b",
        @"(?<!\p{L})(اشتغلوا|اشتغل|اعملوها|اعملها|اعملوا|خلصوها|خلصها|نفذوها|نفذها|خليكم|خلوها)( (كلها|كله|ده|دي|سوا|مع بعض))? (ك|ب|بال)?فريق(?!\p{L})",
        @"(?<!\p{L})كفريق(?!\p{L})",
        @"^\s*بالفريق(?!\p{L})",
        @"(?<!\p{L})بالفريق\W*$",
        @"(?<!\p{L})(شغل|استخدم|هات) (الفريق|فريق (من )?(ال)?وكلاء)(?!\p{L})",
        @"(?<!\p{L})(ب|شغل |استخدم |خلي |هات )(كذا|اكتر من) وكيل(?!\p{L})",
        @"(?<!\p{L})الوكلاء( يشتغلوا)? مع بعض(?!\p{L})",
        @"\b(use|work with) (a|your|the) team\b(?=\W*$|\s*[,:]| (to|for|on|and)\b)",
        @"(?<!\p{L})(استخدم|استخدموا|شغل) (ال)?فريق(?!\p{L})(?! ال)",
        @"(?<!\p{L})(عايز|محتاج) (كذا|اكتر من) وكيل(?= (علي|في|ل|عشان|يشتغل|يعمل)|\W*$)");
    private static readonly System.Text.RegularExpressions.Regex[] tells = Words(
        @"\b(not as|without|no need for) a team\b",
        @"(?<!\p{L})(من غير|بدون|بلاش|مش|مش عايز) (ك|ال)?فريق",
        @"\b(we|they|us|our|their|he|she|how)\b.*\bas a team\b",
        @"(?<!\p{L})(احنا|اننا|انهم|كنا|كانوا|بنشتغل|بيشتغلوا|اشتغلنا|لعبنا|لعبوا)(?!\p{L}).*كفريق",
        @"(?<!\p{L})(اتصل|رحب|رحبوا|اهتم|اجتمع|التقي|عرف|عرفه|عرفهم|عرفني|خاص|الخاص|خاصه|الخاصه|يتعلق|تتعلق|علاقه|صوره) بالفريق");
    private static System.Text.RegularExpressions.Regex[] Words(params string[] patterns) => [.. patterns.Select(p => new System.Text.RegularExpressions.Regex(p, System.Text.RegularExpressions.RegexOptions.CultureInvariant))];

    /// Small letters, no vowel signs, one shape for each Arabic letter.
    private static string PlainWords(string text) => string.Join(' ', string.Concat(text.ToLowerInvariant().Where(c => c is not (>= '\u064B' and <= '\u0652' or '\u0640' or '\u0670'))
        .Select(c => c switch { 'آ' or 'أ' or 'إ' => 'ا', 'ة' => 'ه', 'ى' => 'ي', _ => c })).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));

    /// Whether the person asked for several agents. The same words as `TeamPlan.isWanted`.
    public static bool IsWanted(string text)
    {
        var plain = PlainWords(text);
        return asks.Any(p => p.IsMatch(plain)) && !tells.Any(p => p.IsMatch(plain));
    }

    public void Planned(JsonObject answer) => plan.TrySetResult(answer);

    /// By the user. With a part finished, the rest can still go on when they say so.
    public void Stop()
    {
        if (stop.IsCancellationRequested) return;
        lead.Send("teamLeft", new() { ["why"] = "stopped" });
        if (finished.Count > 0 || members.Any(m => m.Over && m.Problem.Length == 0)) { Leave("stopped"); return; }
        stop.Cancel();
        plan.TrySetCanceled();
        lead.Send("stopPlanning");
        foreach (var m in members) { m.Engine.Send("stop"); m.Desktop.CancelInput(); }
    }

    // Everybody stands still while the user speaks up, or uses the mouse or keyboard

    private bool held, hands;
    private bool Paused => held || hands;

    /// The user spoke up.
    public void Hold() { held = true; Pass("talk", new() { ["what"] = "hold" }); }
    /// Nothing more came: on with it.
    public void Release() { if (!held) return; held = false; Pass("talk", new() { ["what"] = "goOn" }); }
    /// The user took the mouse or keyboard, or let go of them.
    public void Hands(bool on) { if (hands == on) return; hands = on; Pass(on ? "userTookOver" : "userResumed"); }

    private void Pass(string what, JsonObject? fields = null)
    {
        foreach (var m in members.Where(m => !m.Over))
        {
            m.Engine.Send(what, (JsonObject?)fields?.DeepClone());
            if (Paused) m.Desktop.CancelInput();
        }
    }

    private async Task WhilePaused() { while (Paused && !stop.IsCancellationRequested) await Task.Delay(50); }

    /// The computer goes to sleep: every agent keeps its place, and so does the lead. Later they go on from there.
    public void Break(string why)
    {
        if (stop.IsCancellationRequested) return;
        broken = why;
        lead.Send("teamLeft", new() { ["why"] = why });
        Leave(why);
    }

    /// Stops the work. The agents keep their places.
    private void Leave(string why)
    {
        stop.Cancel();
        plan.TrySetCanceled();
        lead.Send("stopPlanning");
        foreach (var m in members) { m.Engine.Send("sleep", new() { ["why"] = why }); m.Desktop.CancelInput(); }
    }

    /// `goesOn`: the parts that weren't finished before a break.
    /// `asked`: the user wants a team for this very task.
    public async Task<(Outcome, string)> Run(string task, bool goesOn = false, bool asked = false)
    {
        Native.GetCursorPos(out var mouse);
        var area = Native.WorkArea(Native.MonitorFromPoint(mouse, 2));
        chef.Feel(Mood.Thinking);
        _ = chef.MoveTo((area.Left + area.Right) / 2 - 40, (area.Top + area.Bottom) / 2 - 220);
        // The script's distances are for a Mac's points; a dense screen needs them larger.
        var scale = Native.GetDpiForSystem() / 96.0;
        lead.Send("plan", new() { ["text"] = task, ["goesOn"] = goesOn, ["asked"] = asked, ["split"] = settings.SplitScreen, ["browser"] = Apps.UsualBrowser(), ["screen"] = new JsonArray(area.Left / scale, area.Top / scale, area.Width / scale, area.Height / scale) });
        JsonObject answer;
        try { answer = await plan.Task.WaitAsync(TimeSpan.FromSeconds(135)); }
        catch (OperationCanceledException) { return (broken.Length > 0 ? Outcome.Broken : Outcome.Stopped, ""); }
        catch (TimeoutException) { return (Outcome.Failed, "I couldn't plan this: the model didn't answer."); }
        if ((string?)answer["error"] is { } problem) return (Outcome.Failed, "I couldn't plan this: " + problem);
        // Told to wait while the plan was made: nobody begins.
        await WhilePaused();
        if (stop.IsCancellationRequested) return (broken.Length > 0 ? Outcome.Broken : Outcome.Stopped, "");
        if ((bool?)answer["solo"] == true) return (Outcome.Solo, "");
        try
        {
            Native.POINT Seat(JsonNode? p) => new() { X = (int)((double)p![0]! * scale), Y = (int)((double)p[1]! * scale) };
            var list = answer["members"]!.AsArray();
            // The engine divides the screen (`TeamGrid`), the same way as on the Mac.
            Native.RECT Part(JsonNode? p)
            {
                double At(int i) => (double)p![i]! * scale;
                return new() { Left = (int)Math.Round(At(0)), Top = (int)Math.Round(At(1)), Right = (int)Math.Round(At(0) + At(2)), Bottom = (int)Math.Round(At(1) + At(3)) };
            }
            if (settings.SplitScreen) Stage.Share([.. list.Select(m => Part(m!["place"]))]);
            foreach (var one in list) members.Add(Start((JsonObject)one!, Part(one!["place"]), Seat(one["seat"])));
            foreach (var part in answer["finished"] as JsonArray ?? []) finished.Add(((string)part!["name"]!, (string)part["job"]!, (string?)part["said"] ?? ""));
            ShowRows();
            foreach (var m in members) m.Desktop.Begin();
            _ = KeepPlaces();
            // Windows from before a break first, so that nobody else takes them.
            var back = members.Where(m => m.Desktop.TakeBack(m.Before)).ToHashSet();
            foreach (var m in back) log(m.Name, "goes on in its window");
            foreach (var m in members) if (!back.Contains(m)) m.Desktop.Choose();
            var ready = members.Where(m => !back.Contains(m)).Select(m => Task.Run(() => OpenApp(m))).ToList(); // while they talk, so that everybody can start at once
            await Agree(answer, Seat(answer["lead"]));
            await Task.WhenAll(ready);
            await WhilePaused();
            if (stop.IsCancellationRequested) return (broken.Length > 0 ? Outcome.Broken : Outcome.Stopped, "");
            chef.Hide();
            planning = false;
            ShowRows();
            foreach (var m in members)
            {
                m.Overlay.Feel(Mood.Focused);
                m.Engine.Send("submit", new() { ["text"] = m.Job });
                // What it was told before the break; it hasn't heard it in this conversation.
                foreach (var note in m.Told) Hand(m, (string)note!["from"]!, (string)note["text"]!);
            }
            var clock = System.Diagnostics.Stopwatch.StartNew();
            while (members.Any(m => !m.Over) && !stop.IsCancellationRequested)
            {
                await Task.Delay(100);
                if (Paused) clock.Stop(); else clock.Start(); // the user's time isn't theirs
                // The phase can return to idle between two turns: only a lasting idle is the end.
                foreach (var m in members.Where(m => !m.Over && m.Worked)) { m.Idle = m.Busy ? 0 : m.Idle + 1; if (m.Idle >= 14) End(m); }
                if (clock.Elapsed < TimeSpan.FromMinutes(7)) continue;
                foreach (var m in members.Where(m => !m.Over)) { m.Problem = "ran out of time"; m.Left = "limit"; m.Engine.Send("sleep", new() { ["why"] = "limit" }); End(m); }
            }
            if (stop.IsCancellationRequested) return (broken.Length > 0 ? Outcome.Broken : Outcome.Stopped, "");
            var inArabic = BarWords.Speaks(settings);
            string Own(string words) => inArabic ? own.GetValueOrDefault(words, words) : words;
            var lines = finished.Where(f => f.Said.Length > 0).Select(f => $"{f.Name}: {f.Said}").ToList();
            lines.AddRange(members.Where(m => m.Said.Length > 0 || m.Refused).Select(m => $"{m.Name}: {(m.Refused ? Own("stopped, because you didn't approve that step") : m.Said)}"));
            var missing = members.Where(m => m.Problem.Length > 0).ToList();
            if (missing.Count == 0) return (Outcome.Finished, string.Join("\n", lines));
            lines.AddRange(missing.Select(m => inArabic ? $"{m.Name}: ما خلّصش. {Own(m.Problem)}" : $"{m.Name} didn't finish: {m.Problem}"));
            return (Outcome.Broken, string.Join("\n", lines));
        }
        finally
        {
            await Task.Delay(stop.IsCancellationRequested ? 0 : 1600); // long enough to see how they feel about it
            over = true;
            Stage.Share([]);
            foreach (var m in members)
            {
                try { if (m.Desktop.CloseEmpty() is > 0 and var closed) log(m.Name, $"closed {closed} empty window(s) it had opened"); }
                catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { log(m.Name, "not closed: " + e.Message); }
                m.Desktop.End();
                m.Desktop.Dispose();
                m.Overlay.Close();
                _ = Task.Run(m.Engine.Dispose);
            }
            chef.Hide();
        }
    }

    private Member Start(JsonObject p, Native.RECT area, Native.POINT seat)
    {
        string name = (string)p["name"]!, app = (string)p["app"]!;
        var hue = Chef3D.Palette[(int)(Hash(name) % (ulong)Chef3D.Palette.Length)];
        // Two names can point at the same colour: the later one takes the next.
        while (members.Any(m => m.Overlay.Hue == hue)) hue = Chef3D.Palette[(Array.IndexOf(Chef3D.Palette, hue) + 1) % Chef3D.Palette.Length];
        var overlay = new Overlay(settings.CalmMotion, hue, name) { Pace = Overlay.PaceOf(settings.MouseSpeed) };
        overlay.Dress(settings);
        var desktop = new Desktop { App = app, Background = true, Area = settings.SplitScreen ? area : null };
        Member me = null!;
        var engine = new EngineClient
        {
            Handler = async (method, fields) => { var result = await desktop.Handle(method, fields); if (method is "click" or "type" or "press" or "drag") me.Acted = true; else if (method == "hear") me.Acted = false; log(name, method + (method == "type" ? "" : " " + fields.ToJsonString())); return result; },
            Event = (what, fields) => Application.Current.Dispatcher.BeginInvoke(() => Happened(me, what, fields)),
            Exited = _ => Application.Current.Dispatcher.BeginInvoke(() => { if (me.Over) return; (me.Problem, me.Left) = ("its engine stopped", "failed"); End(me); }),
        };
        me = new Member { Name = name, App = app, Job = (string)p["job"]!, Seat = seat, Engine = engine, Desktop = desktop, Overlay = overlay, Before = (nint)((long?)p["window"] ?? 0), Told = p["told"] as JsonArray ?? [] };
        desktop.ShowCursor = (x, y) => Application.Current.Dispatcher.InvokeAsync(() => overlay.MoveTo(x, y)).Task.Unwrap();
        desktop.ShowClick = (_, _) => Application.Current.Dispatcher.BeginInvoke(overlay.Click);
        desktop.PassThrough = passThrough;
        desktop.Working = window => Application.Current.Dispatcher.BeginInvoke(() =>
        {
            if (settings.WindowGlow || window == 0) overlay.Frame(window);
            if (window != 0) lead.Send("teamWindow", new() { ["name"] = name, ["window"] = (long)window });
        });
        desktop.Confirm = (question, arabic) => Application.Current.Dispatcher.InvokeAsync(() => Ask(me, question, arabic)).Task.Unwrap();
        desktop.Tell = (to, text) => Application.Current.Dispatcher.InvokeAsync(() => Tell(me, to, text)).Task;
        desktop.Hear = (from, cancel) => Application.Current.Dispatcher.InvokeAsync(() => Hear(me, from, cancel)).Task.Unwrap();
        step($"{name} · {app}");
        log(name, $"{app}: {me.Job}");
        engine.Start(EngineClient.FindEngine()!);
        var configuration = settings.ForEngine();
        (configuration["teamRules"], configuration["teamName"], configuration["splitScreen"]) = ((string?)p["rules"], name, settings.SplitScreen);
        engine.Send("configure", configuration);
        engine.Send("prewarm");
        return me;
    }

    private bool over;
    /// A window that opens maximized, or that a step maximized, would lie over all the others.
    private async Task KeepPlaces()
    {
        for (; !over && !stop.IsCancellationRequested; await Task.Delay(250))
            foreach (var m in members) m.Desktop.KeepPlace();
    }

    /// The agent's own window. When it can't be opened here, its first command tries again and hears why.
    private async Task OpenApp(Member m)
    {
        try { log(m.Name, "opened: " + (await m.Desktop.Handle("open", new() { ["kind"] = "app", ["target"] = m.App })).ToJsonString()); }
        catch (Exception e) when (e is InvalidOperationException or OperationCanceledException or System.ComponentModel.Win32Exception) { log(m.Name, "not opened: " + e.Message); }
    }

    private static ulong Hash(string text)
    {
        var hash = 1_469_598_103_934_665_603UL;
        foreach (var b in System.Text.Encoding.UTF8.GetBytes(text.ToLowerInvariant())) { hash ^= b; hash *= 1_099_511_628_211; }
        return hash;
    }

    // On screen

    /// Everyone stands together, listens to whoever speaks, nods, and flies to his own part of the screen.
    private async Task Agree(JsonObject script, Native.POINT leadSeat)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        async Task Until(double seconds) { var wait = seconds - clock.Elapsed.TotalSeconds; if (wait > 0 && !stop.IsCancellationRequested) await Task.Delay((int)(wait * 1000)); }
        chef.Feel(Mood.Happy);
        _ = chef.MoveTo(leadSeat.X, leadSeat.Y);
        for (var i = 0; i < members.Count; i++) { await Until(0.09 * i); _ = members[i].Overlay.MoveTo(members[i].Seat.X, members[i].Seat.Y); }
        foreach (var turn in script["turns"]!.AsArray())
        {
            double start = (double)turn!["start"]! + 0.35, length = (double)turn["length"]!;
            var speaker = (int)turn["speaker"]!;
            await Until(start);
            if (stop.IsCancellationRequested) return;
            var voice = speaker < 0 ? chef : members[speaker].Overlay;
            foreach (var other in members.Select(m => m.Overlay).Append(chef).Where(o => o != voice)) other.LookAt(voice.At, length);
            voice.LookAt(speaker < 0 ? new() { X = leadSeat.X, Y = leadSeat.Y + 300 } : chef.At, length);
            voice.Speak((string)turn["text"]!, length - 0.1);
            if (speaker >= 0) continue;
            await Until(start + length - 0.45);
            foreach (var m in members) m.Overlay.Nod();
        }
        await Until((double)script["length"]! + 0.35);
        chef.Nod();
    }

    private void ShowRows() => Rows([.. finished.Select(f => new TeamRow(f.Name, Chef3D.Palette[(int)(Hash(f.Name) % (ulong)Chef3D.Palette.Length)], f.Job, "", null, true, false)), .. members.Select(m => new TeamRow(m.Name, m.Overlay.Hue, m.Job, m.Doing, m.DoingArabic, m.Over, m.Problem.Length > 0 || m.Refused))], planning);

    /// The user chose another look while they work.
    public void Dress() { foreach (var m in members) m.Overlay.Dress(settings); }

    // Messages

    private Member? Find(string? raw, Member me)
    {
        var key = (raw ?? "").Trim('@', ':', ',', '"', '\'', ' ');
        return members.FirstOrDefault(m => m != me && m.Name.Equals(key, StringComparison.OrdinalIgnoreCase));
    }

    private string? Tell(Member me, string to, string text)
    {
        var all = to.Trim('@', ':', ' ').ToLowerInvariant() is "all" or "everyone" or "team";
        var others = all ? members.Where(m => m != me).ToList() : Find(to, me) is { } one ? [one] : [];
        if (!all && Done(to) is { Name: not null } done) return $"{done.Name} has finished and doesn't need it";
        if (others.Count == 0) return $"there is no teammate called {to}. Yours: {string.Join(", ", members.Where(m => m != me).Select(m => m.Name))}";
        log("team", $"{me.Name} → {to}: {text}");
        step($"{me.Name} → {(all ? "all" : others[0].Name)}: {text}");
        me.Overlay.LookAt(others[0].Overlay.At, 1.6);
        me.Overlay.Speak((all ? "" : $"@{others[0].Name}  ") + text, Math.Clamp(1.6 + text.Length / 22.0, 2.6, 5));
        if (me.Said.Length == 0) me.Said = text; // its result, when it says nothing else at the end
        lead.Send("teamTold", new() { ["from"] = me.Name, ["to"] = all ? null : others[0].Name, ["text"] = text });
        foreach (var other in others)
        {
            Hand(other, me.Name, text);
            me.Overlay.SendNote(other.Overlay.At);
            _ = Thank(me, other, text);
        }
        return null;
    }

    private static void Hand(Member to, string from, string text)
    {
        to.Engine.Send("told", new() { ["from"] = from, ["text"] = text });
        to.Unheard.Add(from);
        to.LastTold[from] = text;
    }

    /// Someone who had finished before the break.
    private (string Name, string Job, string Said) Done(string? raw)
    {
        var key = (raw ?? "").Trim('@', ':', ',', '"', '\'', ' ');
        return finished.FirstOrDefault(f => f.Name.Equals(key, StringComparison.OrdinalIgnoreCase));
    }

    private static async Task Thank(Member from, Member to, string text)
    {
        await Task.Delay((int)(Overlay.NoteFlight * 1000));
        to.Overlay.LookAt(from.Overlay.At, 1.6);
        to.Overlay.Nod();
        to.Overlay.Speak(Speaker.LanguageOf(text) == "ar" ? $"وصلت يا {from.Name}" : $"Got it, {from.Name}!", 1.5);
    }

    /// Waits until a teammate told it something it hasn't waited for yet. Null when it did, else why not.
    private async Task<string?> Hear(Member me, string? raw, CancellationToken cancel)
    {
        if (Done(raw) is { Name: not null } done) { me.Unheard.RemoveAll(n => n == done.Name); return $"{done.Name} has finished. " + (me.LastTold.TryGetValue(done.Name, out var words) ? $"It told you: “{words}”" : $"Its result: “{done.Said}”"); }
        var from = Find(raw, me);
        if (from is not null) me.Overlay.LookAt(from.Overlay.At, 60);
        try
        {
            for (var i = 0; i < 900; i++)
            {
                if (from is null ? me.Unheard.Count > 0 : me.Unheard.Contains(from.Name))
                {
                    if (from is null) me.Unheard.Clear(); else me.Unheard.RemoveAll(n => n == from.Name);
                    return null;
                }
                // It was interrupted, so what is waited for comes after the break. Without it the rest would only be guessed.
                if (from is { Over: true, Problem.Length: > 0 } || from is null && members.All(m => m == me || m.Over) && members.Any(m => m != me && m.Problem.Length > 0))
                {
                    var late = from ?? members.First(m => m != me && m.Problem.Length > 0);
                    me.Problem = $"it waits for {late.Name}";
                    me.Engine.Send("sleep", new() { ["why"] = late.Left.Length > 0 ? late.Left : "failed" });
                    End(me);
                    return "the team was interrupted";
                }
                if (from is { Over: true }) return $"{from.Name} has finished and won't say more. " + (me.LastTold.TryGetValue(from.Name, out var told) ? $"It told you: “{told}”" : $"Its result: “{from.Said}”");
                if (members.All(m => m == me || m.Over)) return "your teammates have all finished; nobody will say more";
                await Task.Delay(80, cancel);
            }
        }
        finally { me.Overlay.LookAt(null, 0); }
        return $"{from?.Name ?? "nobody"} said nothing for a long time; ask, or go on without it";
    }

    /// One question at a time, with the agent's name.
    private async Task<bool> Ask(Member me, string question, string? arabic)
    {
        me.Overlay.Feel(Mood.Asking);
        me.Overlay.Speak(question, 6);
        await asking.WaitAsync();
        try
        {
            var yes = !stop.IsCancellationRequested && await confirm($"{me.Name}: {question}", arabic is null ? null : $"{me.Name}: {arabic}");
            if (!yes) me.Refused = true;
            return yes;
        }
        finally { asking.Release(); me.Overlay.Feel(Mood.Focused); }
    }

    // What the engines report

    private void Happened(Member me, string what, JsonObject p)
    {
        if (what is not ("providers" or "models" or "metrics")) log(me.Name, what + " " + p.ToJsonString());
        switch (what)
        {
            case "phase":
                me.Busy = (bool?)p["busy"] == true;
                if (me.Busy) me.Worked = true;
                if ((string?)p["phase"] == "thinking") me.Thought = true;
                if (!me.Over && ChefLife.For((string?)p["phase"]) is { } mood && mood != Mood.Happy) me.Overlay.Feel(mood);
                if ((string?)p["phase"] == "error") { me.Problem = (string?)p["text"] ?? "it stopped"; me.Worked = true; }
                break;
            case "cancelInput": me.Desktop.CancelInput(); break;
            case "place": if ((string?)p["interrupted"] is { Length: > 0 } why) { me.Left = why; if (me.Problem.Length == 0) me.Problem = "it isn't finished yet"; } break;
            case "activity": if ((string?)p["text"] is { Length: > 0 } text) { (me.Doing, me.DoingArabic) = (text, (string?)p["arabic"]); step($"{me.Name}: {text}"); ShowRows(); } break;
            case "said":
                var words = (string?)p["text"] ?? "";
                // An answer can be several sentences in a row: all of them are its result, not only the last.
                (me.Said, me.Thought) = (me.Thought || me.Said.Length == 0 ? words : me.Said + " " + words, false);
                if (settings.SpeechBubbles) me.Overlay.Speak(words, Math.Clamp(1.6 + words.Length / 20.0, 2.6, 6));
                break;
        }
    }

    private static readonly Dictionary<string, string> own = new()
    {
        ["stopped, because you didn't approve that step"] = "وقفت، عشان ما وافقتش على الخطوة دي", ["ran out of time"] = "الوقت خلص.", ["it isn't finished yet"] = "لسه ما كملش.",
        ["it stopped"] = "وقف.", ["it ended without a result"] = "وقف من غير نتيجة.",
    };

    private void End(Member me)
    {
        if (me.Over) return;
        me.Over = true;
        ShowRows();
        if (me.Said.Length == 0 && me.Problem.Length == 0 && !me.Refused) { if (me.Acted) me.Said = BarWords.Speaks(settings) ? $"خلصت في {me.App}" : $"finished in {me.App}"; else me.Problem = "it ended without a result"; }
        if (me.Problem.Length == 0) lead.Send("teamDone", new() { ["name"] = me.Name, ["said"] = me.Refused ? "stopped, because you didn't approve that step" : me.Said });
        me.Desktop.End();
        me.Overlay.Frame(0);
        me.Overlay.Feel(me.Problem.Length > 0 ? Mood.Sorry : me.Refused ? Mood.Happy : Mood.Proud);
        log("team", $"{me.Name} is done: {me.Said} {me.Problem}");
        step($"{me.Name} {(me.Problem.Length > 0 ? "stopped" : "is done")}");
        _ = HideSoon(me);
    }

    private static async Task HideSoon(Member me) { await Task.Delay(2600); me.Overlay.Hide(); }
}
