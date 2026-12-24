using System.Diagnostics;
using System.Windows.Controls;

namespace ChefDriver;

/// One agent of a team, for the bar.
internal sealed record TeamRow(string Name, double Hue, string Job, string Doing, string? DoingArabic, bool Over, bool Failed);

/// Where he is in a longer task: its steps, and why he stopped when he did.
internal sealed record TaskSteps(IReadOnlyList<(string Text, bool Done)> Steps, int At, string Interrupted, bool GoesOn, string Task)
{
    public static TaskSteps? Read(System.Text.Json.Nodes.JsonObject p) => p["steps"] is not System.Text.Json.Nodes.JsonArray steps ? null
        : new([.. steps.Select(s => ((string?)s!["text"] ?? "", (bool?)s["done"] == true))], (int?)p["at"] ?? 0, (string?)p["interrupted"] ?? "", (bool?)p["goesOn"] == true, (string?)p["task"] ?? "");
}

/// Where Chef is on the screen and talks with the user. There are two looks, `Panel` (the icon and its bubble) and `CalmBar`; both
/// show the same `Moment`, so that one can take over from the other in the middle of anything, also of a question.
internal abstract class Front
{
    /// Everything there is to show, whatever it looks like.
    protected sealed class Moment
    {
        public readonly List<Line> Talk = [];
        public int TaskStart;
        public string LastAsked = "", Trouble = "", Status = "", Question = "", Preparing = "", Model = "", Words = "";
        public string? StatusArabic, QuestionArabic, Word, WordHint;
        public PanelState State = PanelState.Idle;
        public Hearing Hearing;
        public bool Busy;
        public readonly Stopwatch Working = new();
        public TaskCompletionSource<bool>? Pending;
        public IReadOnlyList<TeamRow> Crew = [];
        /// The team agrees on who does what; nobody works yet.
        public bool Planning;
        public TaskSteps? Steps;
        /// The plan was just told: it stays on the screen until then.
        public long PlanUntil;
        /// He asks for a value, and this is what it probably is; null when he asks for a yes.
        public string? Suggestion;
        public TaskCompletionSource<string?>? PendingValue;
        /// The task that just ended can be kept as a routine.
        public bool CanKeep;
        public LiveSign Live;
        public bool HandIsOn;
    }
    protected readonly record struct Line(string Text, bool Mine);

    public Action<string> Submit { get; set; } = _ => { };
    public Action Stop { get; set; } = () => { };
    public Action NewConversation { get; set; } = () => { };
    /// Takes the answer card and the drawings off the screen.
    public Action ClearScreen { get; set; } = () => { };
    public Action OpenSettings { get; set; } = () => { };
    public Action Quit { get; set; } = () => { };
    public Action Typing { get; set; } = () => { };
    public Func<IEnumerable<(string title, bool current, Action pick)>> ModelChoices { get; set; } = () => [];
    /// The interrupted task: on with it, or not any more.
    public Action GoOn { get; set; } = () => { };
    public Action LeaveIt { get; set; } = () => { };
    /// Puts the app the user was in back in front.
    public Action ReturnFocus { get; set; } = () => { };
    /// Starts or ends listening; null hides the microphone.
    public Action? Talk { get => talk; set { talk = value; Lay(); } }
    /// Switches working as a team; null hides the button.
    public Action<bool>? Team { get => team; set { team = value; Lay(); } }
    /// Switches the hand in front of the camera on or off; null hides the button.
    public Action? Hand { get => hand; set { hand = value; Lay(); } }
    /// A hand in the air pressed the button of a risky step.
    public Action RefusesHand { get; set; } = () => { };
    /// Whether the hand is on, which has to be seen all the time.
    public bool HandIsOn { get => now.HandIsOn; set { if (now.HandIsOn == value) return; now.HandIsOn = value; Lay(); } }

    protected readonly SettingsStore settings;
    protected readonly Moment now;
    protected Action? talk;
    protected Action<bool>? team;
    protected Action? hand;

    /// `before`: the look that was there until now. It has to be closed with `Leave`.
    protected Front(SettingsStore settings, Front? before)
    {
        this.settings = settings;
        now = before?.now ?? new();
        if (before is null) return;
        (Submit, Stop, NewConversation, ClearScreen, OpenSettings, Quit, Typing, ModelChoices, ReturnFocus) = (before.Submit, before.Stop, before.NewConversation, before.ClearScreen, before.OpenSettings, before.Quit, before.Typing, before.ModelChoices, before.ReturnFocus);
        (talk, team, hand, RefusesHand) = (before.talk, before.team, before.hand, before.RefusesHand);
        (GoOn, LeaveIt) = (before.GoOn, before.LeaveIt);
    }

    /// The look the user chose. A running one hands over what is going on.
    public static Front Make(SettingsStore settings, Front? before = null)
    {
        Front face = settings.Style == "calm" ? new CalmBar(settings, before) : new Panel(settings, before);
        before?.Leave();
        return face;
    }

    // What a look does its own way

    /// Shows the moment as it is now.
    protected abstract void Lay();
    public abstract void Open(bool focus);
    public abstract void Toggle();
    /// While on, clicks go through to what is behind. Any thread.
    public abstract void PassThrough(bool on);
    public abstract void Feel(Mood mood);
    /// How loud the user speaks, 0 to 1.
    public abstract void Loudness(double level);
    /// Takes its windows away for good.
    public abstract void Leave();
    protected virtual bool HasKeyboard => false;
    protected virtual void HearingChanged() { }

    /// One of the app's own texts, in the language of the interface.
    protected static string T(string text) => BarWords.Of(text, IsArabic);
    internal static string HandName(bool isOn) => isOn ? L("Stop using my hand", "وقّف إشارات الإيد") : L("Use my hand as the mouse", "إيدي بدل الماوس");
    /// A switch that is also in the settings was changed there.
    public void Refresh() => Lay();
    /// Work as a team without asking: the same switch as in the settings.
    protected void SwitchTeam() { settings.SplitsAlone = !settings.SplitsAlone; settings.Save(); team?.Invoke(settings.SplitsAlone); Lay(); }
    /// What the button to agree does. A finger in the air may have meant something else: a risky step it can't approve.
    protected void Agree() { if (HandActs.IsHand && !AsksAboutPlan) RefusesHand(); else Answer(true); }

    /// The text in its own direction, but starting where the lines of the interface start.
    protected static void Turn(System.Windows.FrameworkElement e, string text)
    {
        var direction = text.Any(char.IsLetter) ? Look.Direction(text) : Side;
        e.FlowDirection = direction;
        var side = direction == Side ? System.Windows.TextAlignment.Left : System.Windows.TextAlignment.Right;
        if (e is TextBlock block) block.TextAlignment = side; else if (e is TextBox box) box.TextAlignment = side;
    }

    // The conversation

    protected IEnumerable<Line> Said => now.Talk.Skip(now.TaskStart).Where(l => !l.Mine);

    /// What the user asked, or added while Chef works.
    public void Asked(string text)
    {
        now.LastAsked = now.Busy ? now.LastAsked : text;
        if (Sides.Speaks(text, settings.WroteArabic) is { } mine && settings.WroteArabic != mine) { settings.WroteArabic = mine; settings.Save(); }
        if (!now.Busy) now.TaskStart = now.Talk.Count;
        now.Talk.Add(new(text, true));
        if (now.Talk.Count > 60) { now.Talk.RemoveRange(0, 20); now.TaskStart = Math.Max(0, now.TaskStart - 20); }
        Lay();
    }

    /// Takes the last request back out, to be asked again in another way.
    public void Unask() { if (now.Talk.Count > 0 && now.Talk[^1].Mine) now.Talk.RemoveAt(now.Talk.Count - 1); }

    /// Something Chef says.
    public void Say(string text)
    {
        if (text.Length == 0) return;
        now.Talk.Add(new(text, false));
        Lay();
        Open(focus: false);
    }

    public void Forget() { now.Talk.Clear(); now.TaskStart = 0; now.LastAsked = ""; if (!now.Busy) now.State = PanelState.Idle; Lay(); }

    /// The step he is at.
    public void Status(string text, string? arabic = null)
    {
        WasRealWork |= text is not ("Thinking…" or "Working…" or "Listening to you…" or "Look at the screen" or "Show the answer" or "") && !text.StartsWith("Paused", StringComparison.Ordinal) && !text.StartsWith("Wait", StringComparison.Ordinal);
        (now.Status, now.StatusArabic) = settings.ShowSteps || text is "Thinking…" or "Listening to you…" ? (text, arabic) : ("Working…", null);
        Lay();
    }

    /// Who works on a team's task and what each one does; empty when it is over.
    public void Crew(IReadOnlyList<TeamRow> rows, bool planning) { (now.Crew, now.Planning) = (rows, planning); Lay(); }

    public string ModelTitle { set { now.Model = value; Lay(); } }

    public void Busy(bool on)
    {
        if (now.Busy == on) return;
        now.Busy = on;
        if (on) { now.Working.Restart(); now.State = PanelState.Working; now.Trouble = ""; now.CanKeep = false; WasRealWork = false; }
        else { now.Working.Stop(); now.Crew = []; if (now.Steps?.Interrupted.Length == 0) now.Steps = null; }
        Lay();
        if (on) Open(focus: false);
    }

    /// How a task ended.
    public virtual void Finish(PanelState how, string title, string details = "")
    {
        (now.State, now.Status, now.StatusArabic, now.Trouble) = (how, title, null, details);
        Lay();
        if (how != PanelState.Idle) Open(focus: false);
    }

    // A longer task

    public const string PlanQuestion = "Start with this plan?";
    public bool PlanIsArabic => now.Steps is { Steps: [var first, ..] } && Speaker.LanguageOf(first.Text) == "ar";
    /// He asks whether his plan is right.
    public bool AsksAboutPlan => IsAsking && now.Question == PlanQuestion && now.Steps is not null;
    /// He told the plan and goes on by himself; it can be read for a moment.
    protected bool ShowsPlan => now.Busy && !IsAsking && now.Steps is { Steps.Count: > 0, At: 0 } && Environment.TickCount64 < now.PlanUntil;
    protected bool HasSteps => now.Steps is { Steps.Count: > 1 };

    /// After a task ended: whether it can go on, which is what the user has to see then.
    /// The bar or bubble has shown what it had to: an interrupted task that still waits comes back.
    protected bool Rested()
    {
        (now.State, now.Trouble) = (PanelState.Idle, "");
        if (now.Steps is not { Interrupted: { Length: > 0 } why } || why == "stopped") return false;
        (now.State, now.Trouble) = (PanelState.Interrupted, why);
        return true;
    }

    public void ShowBreak() { if (now.Steps is { Interrupted: { Length: > 0 } why } && why != "stopped" && !now.Busy) Finish(PanelState.Interrupted, "", why); }

    /// Where he is now. `isNew`: the plan was just made.
    public void Steps(TaskSteps? steps, bool isNew = false)
    {
        now.Steps = steps;
        if (isNew) now.PlanUntil = Environment.TickCount64 + 5000;
        if (now.State == PanelState.Interrupted) (now.State, now.Trouble) = (PanelState.Idle, "");
        Lay();
        // The answer to a small task in between is read first (`Rested`).
        if (now.State != PanelState.Done) ShowBreak();
    }

    /// He clicked, typed or changed something in this task, rather than only answering.
    public bool WasRealWork { get; private set; }

    /// Whether the last task can be kept as a routine.
    public void OfferToKeep(bool can) { now.CanKeep = can; Lay(); }

    /// Asks for a value ("Which month?"). What the user writes or says is the answer; null when they don't want to.
    public Task<string?> AskValue(string question, string suggestion)
    {
        Answer(false);
        now.PendingValue = new(TaskCreationOptions.RunContinuationsAsynchronously);
        (now.Question, now.QuestionArabic, now.Word, now.WordHint, now.Suggestion) = (question, null, null, null, suggestion);
        (now.State, now.Status, now.StatusArabic) = (PanelState.Asking, "One question", null);
        Lay();
        Open(focus: false);
        Chime();
        return now.PendingValue.Task;
    }

    /// With spoken replies off he makes no sound at all.
    private void Chime() { if (settings.SpeaksWhen == "always") System.Media.SystemSounds.Asterisk.Play(); }

    public bool AsksValue => now.PendingValue is not null;
    /// What the answer probably is.
    public string Guess => now.Suggestion ?? "";
    /// The question takes a word, not just a yes.
    public bool NeedsWord => now.Word is not null;
    public bool IsInterrupted => now.State == PanelState.Interrupted;

    public void GiveValue(string? text)
    {
        var pending = now.PendingValue;
        (now.PendingValue, now.Suggestion) = (null, null);
        if (pending is null) return;
        now.State = now.Busy ? PanelState.Working : PanelState.Idle;
        (now.Status, now.StatusArabic) = ("", null);
        Lay();
        if (HasKeyboard) ReturnFocus();
        pending.TrySetResult(text);
    }

    // His questions

    /// Shows a question. Only a click, or the right answer by voice, counts as yes: no key press can answer it by accident.
    public Task<bool> Ask(string text, string? arabic = null)
    {
        Answer(false);
        GiveValue(null);
        now.Pending = new(TaskCreationOptions.RunContinuationsAsynchronously);
        (now.Question, now.QuestionArabic, now.Word, now.WordHint) = (text, arabic, null, null);
        (now.State, now.Status, now.StatusArabic) = (PanelState.Asking, "Needs your OK", null);
        Lay();
        Open(focus: false);
        Chime();
        return now.Pending.Task;
    }

    public void Answer(bool approved)
    {
        var pending = now.Pending;
        now.Pending = null;
        if (pending is null) return;
        now.State = now.Busy ? PanelState.Working : PanelState.Idle;
        (now.Status, now.StatusArabic) = ("", null);
        Lay();
        if (HasKeyboard) ReturnFocus();
        pending.TrySetResult(approved);
    }

    public bool IsAsking => now.Pending is not null;

    /// How the question can be answered by voice: with this word, or with a plain yes. The word is only ever shown, never said.
    public void Word(string? arabic, string? english)
    {
        now.Word = arabic is null ? null : IsArabic || BarWords.Speaks(settings) ? arabic : english ?? arabic;
        now.WordHint = arabic is null ? "Say yes or no." : "To approve by voice, say this word:";
        Lay();
    }

    /// Something else was said. He shows what he heard, so it is clear whether it was the word or his ears.
    public void WrongWord(bool clickOnly, string heard = "")
    {
        if (!IsAsking) return;
        if (clickOnly) now.Word = null;
        var words = heard.Trim() is { Length: > 40 } longer ? longer[..40] + "…" : heard.Trim();
        now.WordHint = clickOnly ? "That wasn't the word. Click Continue or Cancel." : words.Length > 0 ? BarWords.HeardInstead + words + BarWords.SayThis : "That wasn't the word. Say:";
        Lay();
    }

    /// Something was said that is no answer: he shows that he heard it, and the question stays.
    public void Unclear()
    {
        if (!IsAsking && !AsksValue) return;
        now.WordHint = AsksValue ? "I heard you, but that isn't what I asked for. Say just that, or “yes” or “no”." : now.Word is not null ? "I heard you, but that wasn't the word. Say:" : AsksAboutPlan ? "I heard you, but I'm not sure what you mean. Say “start”, or what to change." : "I heard you, but I'm not sure what you mean. Say yes or no.";
        Lay();
    }

    // Voice

    /// What the microphone does.
    public void Ears(Hearing hearing)
    {
        if (now.Hearing == hearing) return;
        now.Hearing = hearing;
        HearingChanged();
        Lay();
        if (hearing == Hearing.Listening) Open(focus: false);
    }

    /// Why he can't listen yet ("Downloading… 42%").
    public void Preparing(string text) { if (now.Preparing == text) return; now.Preparing = text; Lay(); }

    /// The live voice: open or not, and whether the user's voice leaves this PC.
    public void Live(LiveSign sign) { if (now.Live == sign) return; now.Live = sign; Lay(); }

    /// The words so far.
    public virtual void Heard(string text) { now.Words = text; Lay(); }

    // Menus

    protected static ContextMenu MakeMenu(System.Windows.UIElement target, System.Windows.Controls.Primitives.PlacementMode place) => new()
    { PlacementTarget = target, Placement = place, FontFamily = Glow.Display, FontSize = 13, FlowDirection = Side };

    protected static void Item(ContextMenu menu, string title, Action act, bool isChecked = false)
    {
        var item = new MenuItem { Header = title.Replace("_", "__"), IsChecked = isChecked };
        item.Click += (_, _) => act();
        menu.Items.Add(item);
    }

    protected void ShowMenu(System.Windows.UIElement at)
    {
        var menu = MakeMenu(at, System.Windows.Controls.Primitives.PlacementMode.MousePoint);
        Item(menu, T("New conversation"), () => { Forget(); NewConversation(); });
        Item(menu, T("Clear the card and drawings"), () => ClearScreen());
        if (hand is not null) Item(menu, HandName(now.HandIsOn), () => hand());
        Item(menu, T("Settings…"), () => OpenSettings());
        menu.Items.Add(new Separator());
        Item(menu, T("Quit Chef Driver"), () => Quit());
        menu.IsOpen = true;
    }

    protected void ShowModels(System.Windows.UIElement at, System.Windows.Controls.Primitives.PlacementMode place = System.Windows.Controls.Primitives.PlacementMode.Bottom)
    {
        var menu = MakeMenu(at, place);
        foreach (var (title, current, pick) in ModelChoices()) Item(menu, title, pick, current);
        menu.Items.Add(new Separator());
        Item(menu, T("Other models…"), () => OpenSettings());
        menu.IsOpen = true;
    }
}
