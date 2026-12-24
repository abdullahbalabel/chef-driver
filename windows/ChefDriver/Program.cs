using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace ChefDriver;

/// Wires the engine, the desktop and the windows together.
internal sealed partial class ChefApp : Application
{
    private readonly string? task;
    private readonly TextWriter? log;
    private readonly SettingsStore settings = SettingsStore.Load();
    private EngineClient engine = null!;
    private Desktop desktop = null!;
    private Overlay overlay = null!;
    private Front panel = null!;
    private AnswerWindow? answer;
    private int routed;
    private readonly Dictionary<int, TaskCompletionSource<JsonObject>> routes = [];
    private InputWatcher watcher = null!;
    private Forms.NotifyIcon? tray;
    private Listener? listener;
    private IDisposable? microphone;
    /// `--ears <folder>` (tests): the sound of next.wav in it, instead of a microphone.
    private string? tape { get; init; }
    private readonly Lazy<Speaker> speaker = new();
    private bool Talking => speaker.IsValueCreated && speaker.Value.Speaking || LiveSpeaks || SpeechPane.Trial?.Speaking == true;
    private bool Speaking => speaker.IsValueCreated && speaker.Value.Busy || live?.Busy == true;
    private SettingsWindow? settingsWindow;
    private SetupWindow? setup;
    private readonly string? page, hear, bench;
    private HwndSource? keys;
    private List<JsonObject> providers = [];
    private bool busy, hotkeyWorks, taskRan, prewarmed;
    private string trouble = "";
    private int? firstAction;
    private bool greeted;
    private int engineFailures;
    private static string Title => SettingsStore.Trial ? L("Chef Driver trial", "شيف درايفر، نسخة التجربة") : L("Chef Driver", "شيف درايفر");

    [STAThread]
    private static int Main(string[] args)
    {
        string? Option(string name) => Array.IndexOf(args, name) is >= 0 and var i && i + 1 < args.Length ? args[i + 1] : null;
        if (args.Contains("--mcp-stdio")) return ConnectorMcp.Run().GetAwaiter().GetResult();
        var task = Option("--run-task");
        using var single = new Mutex(true, "Local\\ChefDriver", out var first);
        using var show = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\ChefDriver.Show");
        if (task is null && Option("--hear") is null && Option("--wake-bench") is null && Option("--ears") is null && !first)
        {
            // Already running: bring its bubble up. A trial copy says so when it is the installed app that runs.
            if (SettingsStore.Trial && Another()) { Words.Use(BarWords.Arabic(SettingsStore.Load())); MessageBox.Show(L("Chef Driver is already open. Quit it first: right-click Chef and choose “Quit Chef Driver”. Then open this trial copy again.", "شيف درايفر مفتوح بالفعل. اقفله الأول: كليك يمين على شيف واختار «اقفل شيف». وبعدها افتح نسخة التجربة تاني."), L("Chef Driver trial", "شيف درايفر، نسخة التجربة")); }
            else show.Set();
            return 0;
        }
        SettingsStore.BeginTrial();
        using var log = Option("--log") is { } path ? new StreamWriter(path) { AutoFlush = true } : null;
        var app = new ChefApp(task, log, Option("--page"), Option("--hear"), Option("--wake-bench")) { tape = Option("--ears") };
        if (task is null) ThreadPool.RegisterWaitForSingleObject(show, (_, _) => app.Dispatcher.BeginInvoke(() => app.panel.Open(focus: true)), null, -1, false);
        // With CHEF_CAPTURABLE=1 (tests and recordings) a task can come from ask.txt in the settings folder.
        using var ask = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\ChefDriver.Ask");
        if (Environment.GetEnvironmentVariable("CHEF_CAPTURABLE") == "1")
            ThreadPool.RegisterWaitForSingleObject(ask, (_, _) => app.Dispatcher.BeginInvoke(() => app.Submit(File.ReadAllText(Path.Combine(SettingsStore.Folder, "ask.txt")))), null, -1, false);
        return app.Run();
    }

    /// Whether a Chef Driver from another folder runs.
    private static bool Another() => System.Diagnostics.Process.GetProcessesByName("ChefDriver").Any(p =>
    {
        try { return !string.Equals(p.MainModule?.FileName, Environment.ProcessPath, StringComparison.OrdinalIgnoreCase); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { return false; }
    });

    private ChefApp(string? task, TextWriter? log, string? page, string? hear, string? bench)
    {
        (this.task, this.log, this.page, this.hear, this.bench) = (task, log, page, hear, bench);
        ShutdownMode = ShutdownMode.OnExplicitShutdown;
        DispatcherUnhandledException += (_, e) => { Log("crash", e.Exception.ToString()); e.Handled = true; panel?.Finish(PanelState.Trouble, "Something went wrong", e.Exception.Message); };
    }

    private void Log(string kind, string text) { if (log is not null) lock (log) log.WriteLine($"{DateTime.Now:HH:mm:ss.fff} {kind}: {text}"); }

    protected override void OnStartup(StartupEventArgs e)
    {
        Words.Settle(settings);
        LanguageChanged += Reworded;
        SpeechPane.Quiet = Hush;
        FurRenderer.Prewarm();
        desktop = new Desktop();
        overlay = new Overlay(settings.CalmMotion) { Pace = Overlay.PaceOf(settings.MouseSpeed) };
        overlay.Dress(settings);
        panel = Front.Make(settings);
        (panel.Submit, panel.Stop, panel.NewConversation, panel.ClearScreen, panel.OpenSettings, panel.Quit, panel.ModelChoices) = (Submit, () => StopWork(), () => engine.Send("newConversation"), ClearScreen, () => OpenSettings(), () => Quit(0), ModelChoices);
        if (task is null && hear is null && bench is null) MakeHand();
        (panel.Talk, panel.Team, panel.ReturnFocus, panel.Typing) = (ToggleTalk, _ => settingsWindow?.TeamChanged(), () => desktop.FocusTarget(), () => { WarmBrain(); if (busy && (!panel.IsAsking || team is not null) && !panel.AsksValue) Hold(20); });
        (panel.GoOn, panel.LeaveIt) = (GoOn, () => { engine.Send("forgetPlace"); panel.Steps(null); });
        desktop.AskValue = (question, guess) => { Log("value", question); return Dispatcher.InvokeAsync(() => AskValue(question, guess)).Task.Unwrap(); };
        Microsoft.Win32.SystemEvents.PowerModeChanged += OnPower;
        Microsoft.Win32.SystemEvents.SessionSwitch += OnSession;
        desktop.ShowCursor = (x, y) => Dispatcher.InvokeAsync(() => overlay.MoveTo(x, y)).Task.Unwrap();
        desktop.ShowClick = (_, _) => Dispatcher.BeginInvoke(overlay.Click);
        desktop.PassThrough = on => panel.PassThrough(on);
        desktop.Working = window => Dispatcher.BeginInvoke(() => { if (settings.WindowGlow || window == 0) overlay.Frame(window); });
        desktop.Confirm = (text, arabic) => { Log("confirm", text); return Dispatcher.InvokeAsync(() => AskUser(text, arabic)).Task.Unwrap(); };
        watcher = new InputWatcher
        {
            TookOver = () => Dispatcher.BeginInvoke(DispatcherPriority.Send, () => Hands(true)), Idle = () => Dispatcher.BeginInvoke(DispatcherPriority.Send, () => Hands(false)),
            DoubleEscape = () => Dispatcher.BeginInvoke(() => { hand?.CallOff(); if (busy || team is not null || sending || Speaking || panel.IsAsking) StopWork(); }),
        };
        Stage.Untouched = () => watcher.Untouched;
        Stage.Unpressed = () => watcher.Unpressed;
        Stage.Log = text => Log("stage", text);
        keys = new HwndSource(new HwndSourceParameters("Chef Driver keys") { ParentWindow = -3 });
        keys.AddHook((nint h, int message, nint w, nint l, ref bool handled) => { if (message == 0x312) { panel.Toggle(); handled = true; } return 0; });
        UseShortcut();
        if (hear is not null) { StartEngine(); _ = HearFile(hear).ContinueWith(t => { if (t.Exception is { } x) Log("failed", x.ToString()); }); return; }
        if (bench is not null) { StartEngine(); _ = WakeBench(bench).ContinueWith(t => { if (t.Exception is { } x) { Log("failed", x.ToString()); Dispatcher.BeginInvoke(() => Quit(1)); } }); return; }
        if (task is null) MakeTray();
        Apps.Prewarm();
        StartEngine();
        if (task is null) UseConnector();
        RepairLive();
        if (task is null && settings.AlwaysListen) StartTalk();
        if (task is null) earsWatch.Tick += (_, _) => { if (settings.AlwaysListen && listener is null && setup is null && Environment.TickCount64 > earsAgain && !Desktop.Locked()) StartTalk(); };
        // Somebody spoke up, or began to write to him, and nothing more came.
        if (task is null) earsWatch.Tick += (_, _) => { if (held != 0 && Environment.TickCount64 > held && listener is null) LetGo(); };
        if (task is null) earsWatch.Start();
    }

    /// While he is to listen for his name, he does: whatever turned the microphone off, it comes back.
    private readonly DispatcherTimer earsWatch = new() { Interval = TimeSpan.FromSeconds(1.5) };
    private long earsAgain;
    private int earsFailed;

    // Other apps send tasks

    private Connector? connector;
    private int sentTasks;
    private string? sentTask, sentReply, sentError;
    private string phaseNow = "idle";
    private bool sending, outside; // outside: what runs now came through the connector
    private long idleSince;

    private string? UseConnector()
    {
        connector ??= new Connector
        {
            Submit = text => Dispatcher.InvokeAsync(() =>
            {
                if (Working) return (0, "the agent is busy with another task");
                if (Desktop.Locked()) return (0, (string?)"this PC is locked");
                (sentTask, sentReply, sentError, sending) = (text, null, null, true);
                Log("connector", "a task from another app");
                Submit(text);
                return (++sentTasks, null);
            }).Task,
            Answer = (yes, id) => Dispatcher.InvokeAsync(() => AnswerFromOutside(yes, id)).Task,
            Listen = () => Dispatcher.InvokeAsync(ListenForAWhile).Task,
            CloseCard = () => Dispatcher.InvokeAsync(CloseCard).Task,
            Stop = () => Dispatcher.BeginInvoke(() => StopWork()),
            Status = () => Dispatcher.InvokeAsync(() =>
            {
                var status = new JsonObject { ["state"] = team is not null ? "acting" : sending ? "starting" : phaseNow, ["busy"] = Working, ["task_id"] = sentTasks };
                if (sentTask is not null) status["task"] = sentTask;
                if (sentReply is not null) status["reply"] = sentReply;
                if (sentError is not null) status["error"] = sentError;
                var now = ChefNow();
                if (now.Doing.Length > 0) status["now"] = now.Doing;
                if (now.Listens.Length > 0) status["listens"] = now.Listens;
                if (now.Asks.Length > 0) (status["asks"], status["ask_id"]) = (now.Asks, now.Id);
                return status;
            }).Task,
        };
        connector.Use(settings.Connector ? settings.ConnectorPort : null);
        return connector.Problem;
    }

    // The hand in front of the camera, and other apps, see and do the same things of his

    private HandControl? hand;
    private string doing = "";

    private void MakeHand()
    {
        if (HandLine.Find() is not { } path) return; // an old or broken copy: then there is no hand anywhere
        hand = new HandControl(settings, new HandLink
        {
            Now = ChefNow, Stop = () => StopWork(), Answer = AnswerFromOutside, Listen = ListenForAWhile, CloseCard = CloseCard, ShowPage = () => OpenSettings("Hand"),
            Submit = text => { if (Working || Desktop.Locked()) return false; Submit(text); return true; },
            IsBusy = () => watcher.Untouched < 700,
        }, path);
        (panel.Hand, panel.RefusesHand) = (hand.Toggle, hand.RefuseRisk);
        hand.Changed += ShowHand;
        Microsoft.Win32.SystemEvents.DisplaySettingsChanged += OnDisplay;
    }

    private void OnDisplay(object? sender, EventArgs e) => Dispatcher.BeginInvoke(() => hand?.Tune());

    /// While it is on, that shows in the bar and on the icon beside the clock, and the keyboard and mouse are watched so that they come first.
    private void ShowHand()
    {
        var isOn = hand?.IsOn == true;
        panel.HandIsOn = isOn;
        watcher.Active = busy || isOn;
        ShowTray();
    }

    private HandLink.State ChefNow() => new(busy || team is not null || sending, panel.IsAsking ? panel.AsksAboutPlan ? "plan" : "risk" : panel.AsksValue ? "value" : "",
        panel.IsAsking ? askings.ToString(System.Globalization.CultureInfo.InvariantCulture) : "", busy || team is not null ? doing : "", listener is null ? "" : awake ? "awake" : "name", Speaking);

    /// A yes or no that didn't come from the user's mouse or voice: to the plan, or a no to a risky step. `id` is the question that was seen, so that an
    /// answer never lands on the next one.
    private bool AnswerFromOutside(bool yes, string id)
    {
        if (!panel.IsAsking || id != askings.ToString(System.Globalization.CultureInfo.InvariantCulture) || yes && !panel.AsksAboutPlan) return false;
        Hush();
        panel.Answer(yes);
        team?.Release();
        return true;
    }

    /// Asked for with a hand at the ear, or by another app. Nobody clicked, so nobody would think of closing it again: it closes by itself (`WatchTalk`).
    private bool ListenForAWhile()
    {
        if (Desktop.Locked()) return false;
        lastWords = Environment.TickCount64;
        if (listener is null || settings.AlwaysListen && !awake) ToggleTalk();
        return listener is not null;
    }

    private bool CloseCard() { if (answer is not { IsOpen: true }) return false; answer.Close(); return true; }

    /// Another language was chosen: what is open is written again.
    private void Reworded()
    {
        if (panel is CalmBar bar) bar.ShowTone(); else panel = Front.Make(settings, panel);
        ShowModel();
        ShowTray();
        settingsWindow?.Reword();
        setup?.Reword();
    }

    /// Between two turns the engine is idle for a moment, which is not the end.
    private bool Working => busy || team is not null || sending || Environment.TickCount64 - idleSince < 1400;

    /// Asks Windows for the chosen shortcut; false when another app has it.
    private bool UseShortcut()
    {
        Native.UnregisterHotKey(keys!.Handle, 1);
        return hotkeyWorks = Native.RegisterHotKey(keys.Handle, 1, 0x4000 | Shortcuts.Modifiers(settings.Shortcut), 0x20); // Space, no repeat
    }

    private void MakeTray()
    {
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Ask Chef", null, (_, _) => panel.Open(focus: true));
        menu.Items.Add("New conversation", null, (_, _) => { panel.Forget(); engine.Send("newConversation"); });
        var ears = new Forms.ToolStripMenuItem("Listen for “Hey Chef”", null, (_, _) => { settings.AlwaysListen = !settings.AlwaysListen; settings.Save(); UseListening(); });
        menu.Items.Add(ears);
        Forms.ToolStripMenuItem? hands = hand is null ? null : new("", null, (_, _) => hand.Toggle()) { Tag = "" };
        if (hands is not null) menu.Items.Add(hands);
        menu.Opening += (_, _) =>
        {
            ears.Checked = settings.AlwaysListen;
            menu.RightToLeft = IsArabic ? Forms.RightToLeft.Yes : Forms.RightToLeft.No;
            foreach (var item in menu.Items.OfType<Forms.ToolStripMenuItem>()) item.Text = BarWords.Of((string)(item.Tag ??= item.Text!), IsArabic);
            if (hands is not null) (hands.Text, hands.Checked) = (Front.HandName(hand!.IsOn), hand.IsOn);
        };
        menu.Items.Add("Clear the card and drawings", null, (_, _) => ClearScreen());
        menu.Items.Add("Settings…", null, (_, _) => OpenSettings());
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("Quit Chef Driver", null, (_, _) => Quit(0));
        tray = new Forms.NotifyIcon { ContextMenuStrip = menu };
        ShowTray();
        tray.Visible = true;
        tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) panel.Open(focus: true); };
    }

    private readonly Dictionary<bool, System.Drawing.Icon> icons = [];
    /// With a green point while the camera follows the hand.
    private System.Drawing.Icon TrayIcon(bool withHand)
    {
        if (icons.TryGetValue(withHand, out var known)) return known;
        using var picture = new System.Drawing.Bitmap(GetResourceStream(new Uri("pack://application:,,,/ChefDriver;component/Assets/chef.png")).Stream);
        using var small = new System.Drawing.Bitmap(picture, 32, 32);
        if (withHand)
        {
            using var draw = System.Drawing.Graphics.FromImage(small);
            draw.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            using System.Drawing.SolidBrush edge = new(System.Drawing.Color.FromArgb(26, 26, 26)), green = new(System.Drawing.Color.FromArgb(70, 210, 100));
            draw.FillEllipse(edge, 16, 16, 16, 16);
            draw.FillEllipse(green, 18, 18, 12, 12);
        }
        return icons[withHand] = System.Drawing.Icon.FromHandle(small.GetHicon());
    }

    private void ShowTray()
    {
        if (tray is null) return;
        var withHand = hand?.IsOn == true;
        tray.Icon = TrayIcon(withHand);
        var text = listener is null ? Title : awake ? L($"{Title}: listening to you", $"{Title}: سامعك") : L($"{Title}: the microphone waits for “Hey Chef”", $"{Title}: الميكروفون مستني «يا شيف»");
        if (withHand) text = L($"{Title}: the camera follows your hand", $"{Title}: الكاميرا متابعة إيدك");
        tray.Text = text;
    }

    private void StartEngine()
    {
        engine = new EngineClient
        {
            Handler = async (method, p) =>
            {
                var clock = System.Diagnostics.Stopwatch.StartNew();
                try
                {
                    var answer = await desktop.Handle(method, p);
                    // What is typed stays out of the log.
                    Log("call", $"{method} {(method is "type" or "writeCells" ? "…" : p.ToJsonString())} -> {Brief(method, answer)} {clock.ElapsedMilliseconds} ms");
                    return answer;
                }
                catch (Exception e) { Log("call", $"{method} failed: {e.Message}"); throw; }
            },
            Event = (name, p) => Dispatcher.BeginInvoke(() => OnEvent(name, p)),
            Exited = tail => Dispatcher.BeginInvoke(() => EngineEnded(tail)),
        };
        var path = EngineClient.FindEngine();
        if (path is null)
        {
            panel.Finish(PanelState.Trouble, "Something needs attention", "Chef's engine (engine\\chef-engine.exe) is missing. Please download Chef Driver again.");
            if (task is not null) Quit(2);
            return;
        }
        engine.Start(path);
        engine.Send("configure", settings.ForEngine());
        engine.Send("providers");
        prewarmed = false;
        WarmBrain();
        Tell("mode", new() { ["always"] = settings.AlwaysListen });
        if (listener is not null) Tell("ears", new() { ["on"] = true });
    }

    /// The model is ready before the first task, whether that is typed or spoken: as soon as Chef is open.
    private void WarmBrain()
    {
        if (prewarmed || !settings.Welcomed || task is not null) return;
        prewarmed = true;
        engine.Send("prewarm");
    }

    private static string Brief(string method, JsonObject answer) => method == "observe"
        ? $"{(string?)answer["app"]}, {answer["elements"]?.AsArray().Count ?? 0} elements, picture {((string?)answer["jpeg"])?.Length / 1365 ?? 0} KB" : method is "documentText" or "readCells" ? $"{((string?)answer["text"])?.Length} characters" : answer.ToJsonString();

    private void EngineEnded(string tail)
    {
        Log("engine", "ended: " + tail);
        chefWorked = false;
        weighed.Clear();
        if (team is not null) { team.Stop(); team = null; } // nobody would hear about them any more
        SetBusy(false);
        held = 0;
        foreach (var (_, wait) in names) wait.TrySetResult((false, false, null));
        names.Clear();
        Feel(Mood.Sorry);
        panel.Answer(false);
        if (task is not null) { Quit(3); return; }
        if (++engineFailures > 3) { panel.Finish(PanelState.Trouble, "Something needs attention", "Chef's engine keeps stopping. Please quit and open Chef Driver again."); return; }
        panel.Finish(PanelState.Trouble, "Couldn't finish", "Chef's engine stopped and was started again. Please ask once more.");
        StartEngine();
    }

    private void OnEvent(string name, JsonObject p)
    {
        var text = (string?)p["text"] ?? "";
        if (name is not "approval" && p["arabic"] is JsonValue both && both.TryGetValue<string>(out var told)) BarWords.Learn(text, told);
        if (name is not ("providers" or "models" or "routines" or "routed" or "named" or "order" or "approval" or "hints")) Log(name, p.ToJsonString());
        switch (name)
        {
            case "providers":
                providers = p["providers"]!.AsArray().Select(v => (JsonObject)v!).ToList();
                ShowModel();
                setup?.Hear(name, p);
                settingsWindow?.Hear(name, p);
                if (task is not null && !taskRan) { taskRan = true; Submit(task); }
                else if (task is null && bench is null && setup is null && !greeted) { greeted = true; WarmUp(); if (page is not null) OpenPage(page); else if (!settings.Welcomed) OpenSetup(); else if (!hotkeyWorks) panel.Finish(PanelState.Trouble, "Something needs attention", $"The shortcut {settings.Shortcut} is used by another app. Pick another one in Settings, or click me."); }
                break;
            case "phase":
            {
                var phase = (string?)p["phase"];
                (phaseNow, sending) = (phase ?? "idle", false);
                if (phase == "error" && outside) sentError = text.Length > 0 ? text : "The task stopped.";
                var isBusy = (bool?)p["busy"] == true;
                if (phase == "error") trouble = text.Length > 0 ? text : "The task stopped.";
                SetBusy(isBusy);
                if (isBusy && phase is not "confirming" && !(held != 0 && phase == "paused")) panel.Status(phase switch { "starting" or "thinking" => "Thinking…", "acting" => "Working…", "paused" => "Paused while you use the PC", _ => "" });
                if (phase == "error" && !isBusy) { panel.Finish(PanelState.Trouble, "Couldn't finish", trouble); trouble = ""; }
                if (ChefLife.For(phase) is { } mood) Feel(mood);
                if (task is not null && taskRan && phase is "idle" or "error") _ = FinishTask(phase == "idle" ? 0 : 1);
                break;
            }
            case "place":
            {
                var steps = TaskSteps.Read(p);
                var isNew = steps is { Interrupted: "" } && steps.Steps.Count > 0 && steps.Steps.All(s => !s.Done) && (string?)p["aloud"] is { Length: > 0 };
                panel.Steps(steps, isNew);
                if ((string?)p["aloud"] is { Length: > 0 } aloud && settings.TellsSteps) Speak(aloud);
                break;
            }
            case "panel":
                if (p["panel"] is JsonObject shown) { answer ??= new AnswerWindow(settings) { Closed = () => engine.Send("panelClosed"), Kept = () => engine.Send("panelKept") }; answer.Show(shown); }
                else if ((bool?)p["keep"] == true) answer?.Keep();
                else answer?.Close();
                break;
            case "routines": settingsWindow?.Hear(name, p); break;
            case "progress": panel.Say(text); Speak(text); if (outside) sentReply = text; break;
            case "routed": if (routes.Remove((int)p["id"]!, out var route)) route.TrySetResult(p); break;
            case "routineDue": StartDueRoutine((string)p["routine"]!, (string?)p["name"] ?? ""); break;
            case "notStarted": preparing = false; if (!busy) { desktop.End(); panel.OfferToKeep(false); } break;
            case "activity": if (text.Length > 0 && held == 0) panel.Status(text, (string?)p["arabic"]); break;
            case "taskStarted": doing = text; chefWorked = true; firstAction = null; panel.Steps(null); break;
            case "plan": team?.Planned(p); break;
            case "teamGoesOn": if (team is null) StartTeam(text, false, goesOn: true); break;
            case "metrics": firstAction ??= (int?)p["firstActionMs"]; break;
            case "said": if (outside) sentReply = text; panel.Say(text); SpeakAnswer(text); break;
            case "error": if (outside) sentError = text; if (busy) panel.Say(text); else panel.Finish(PanelState.Trouble, "Couldn't finish", text); break;
            case "testResult" or "models" or "claudeStatus": setup?.Hear(name, p); settingsWindow?.Hear(name, p); break;
            case "annotate" when !settings.ShowDrawings: break;
            case "annotate":
                overlay.Draw((string?)p["kind"] ?? "box", p["rect"]?.AsArray().Select(v => (double)v!).ToArray(),
                    p["points"]?.AsArray().Select(v => v!.AsArray().Select(n => (double)n!).ToArray()).ToList() ?? [], (string?)p["label"], (string?)p["color"]);
                break;
            case "clearAnnotations": overlay.ClearDrawings(); break;
            case "named" or "order" or "approval" or "hints": OnTalk(name, p); break;
            case "cancelInput": desktop.CancelInput(); panel.Answer(false); break;
        }
    }

    private int finishing;
    /// `--run-task`: the phase can return to idle between two turns, so only a lasting idle ends the run.
    private async Task FinishTask(int code)
    {
        var mine = ++finishing;
        // CHEF_STAYS: seconds, for looking at the card and hearing the voice that come after the end.
        await Task.Delay(double.TryParse(Environment.GetEnvironmentVariable("CHEF_STAYS"), out var stays) ? (int)(stays * 1000) : 1500);
        if (mine == finishing && !busy) Quit(code);
    }

    private int feeling;
    private bool stopped, chefWorked;

    /// Shows a mood; a proud or sorry face goes back to a happy one by itself.
    private async void Feel(Mood mood)
    {
        var mine = ++feeling;
        overlay.Feel(mood);
        panel.Feel(mood);
        if (mood is not (Mood.Proud or Mood.Sorry)) return;
        await Task.Delay(mood == Mood.Proud ? 2600 : 4500);
        if (mine == feeling) Feel(Mood.Happy);
    }

    private void SetBusy(bool now)
    {
        if (now) finishing++;
        if (busy == now) return;
        busy = now;
        preparing = false;
        if (!now) idleSince = Environment.TickCount64;
        if (now) watcher.Renew();
        watcher.Active = now || hand?.IsOn == true;
        Tell("busy", new() { ["busy"] = now });
        if (!now) { held = 0; _ = AnswerIsNext(); }
        if (!now) desktop.End();
        panel.Busy(now);
        if (now) stopped = false;
        else
        {
            if (stopped) panel.Finish(PanelState.Stopped, "Stopped");
            else if (trouble.Length == 0) panel.Finish(PanelState.Done, firstAction is { } ms ? $"Done  ·  first action {ms / 1000.0:0.0} s" : "Done");
            var chefDone = chefWorked && !stopped && trouble.Length == 0;
            panel.OfferToKeep(chefWorked && !stopped && trouble.Length == 0 && panel.WasRealWork);
            if (chefWorked && !stopped) Feel(Mood.Proud); else Feel(Mood.Happy);
            chefWorked = false;
            if (!chefDone) panel.ShowBreak();
            _ = HideSoon();
        }
    }

    private int drawn;
    private void ClearScreen() { overlay.ClearDrawings(); answer?.Close(); }

    private async Task HideSoon()
    {
        await Task.Delay(1900); // long enough to see how he feels about it
        if (busy) return;
        overlay.Hide();
        if (settings.DrawingsStay == 0) return;
        var mine = ++drawn;
        await Task.Delay(settings.DrawingsStay * 1000);
        if (!busy && mine == drawn && settings.DrawingsStay != 0) overlay.ClearDrawings();
    }

    private Team? team;
    private (string text, long at) teamWords;

    /// Splits the task between several agents; when one is enough, it goes the usual way.
    private async void StartTeam(string text, bool spoken, bool goesOn = false, bool asked = false)
    {
        if (EngineClient.FindEngine() is null) return;
        doing = text;
        teamWords = (text, spoken ? Environment.TickCount64 : -60000);
        var mine = team = new Team(settings, engine, overlay, on => panel.PassThrough(on), step => { if (team is not null) panel.Status(step); },
            async (question, arabic) => { Feel(Mood.Asking); try { return await AskUser(question, arabic); } finally { Feel(Mood.Focused); } }, (who, what) => Log(who, what)) { Rows = (rows, planning) => { if (team is not null) panel.Crew(rows, planning); } };
        panel.Asked(text);
        sending = false;
        SetBusy(true);
        panel.Status(goesOn ? "Getting the team back together" : "Putting a team together");
        panel.Feel(Mood.Thinking);
        var (outcome, result) = (ChefDriver.Team.Outcome.Failed, "");
        try { (outcome, result) = await mine.Run(text, goesOn, asked); }
        catch (Exception e) { Log("team", e.ToString()); result = "The team stopped: " + e.Message; }
        if (team != mine) return;
        team = null;
        Log("team", $"{outcome}: {result}");
        // Some parts aren't finished, but they can go on: for the user that is a break, not only a failure.
        var broken = outcome == ChefDriver.Team.Outcome.Broken;
        if (broken) outcome = ChefDriver.Team.Outcome.Failed;
        if (!outside) { } else if (outcome == ChefDriver.Team.Outcome.Failed) sentError = result; else if (result.Length > 0) sentReply = result;
        if (outcome != ChefDriver.Team.Outcome.Solo) engine.Send("teamFinished", new() { ["ok"] = outcome == ChefDriver.Team.Outcome.Finished, ["text"] = text, ["result"] = outcome == ChefDriver.Team.Outcome.Stopped ? "stopped by the user" : result.Length > 0 ? result : "interrupted" });
        if (outcome == ChefDriver.Team.Outcome.Solo) { held = 0; panel.Unask(); busy = false; panel.Busy(false); SubmitToOne(text, spoken); return; }
        chefWorked = outcome == ChefDriver.Team.Outcome.Finished;
        if (outcome == ChefDriver.Team.Outcome.Stopped) stopped = true;
        if (result.Length > 0 && outcome == ChefDriver.Team.Outcome.Finished) { panel.Say(result); SpeakAnswer(result); }
        if (outcome == ChefDriver.Team.Outcome.Failed) trouble = result;
        SetBusy(false);
        if (outcome == ChefDriver.Team.Outcome.Failed) { Feel(Mood.Sorry); panel.Finish(PanelState.Trouble, "Couldn't finish", result); trouble = ""; }
        if (broken) engine.Send("teamLeft", new() { ["why"] = mine.Why.Length > 0 ? mine.Why : null, ["problem"] = result });
        if (task is not null) _ = FinishTask(outcome == ChefDriver.Team.Outcome.Finished ? 0 : 1);
    }

    private void Submit(string text) { spokenTask = false; Submit(text, false); }

    private async void Submit(string text, bool spoken)
    {
        // He asked for one value: this is it.
        var waits = thenWaits;
        thenWaits = false;
        if (panel.AsksValue) { panel.GiveValue(text); return; }
        answer?.Stay();
        if (!busy && team is null && task is null && !Desktop.Locked())
        {
            // A routine by its name, "save it as…", "go on", the open panel: the engine knows.
            var route = await Route(text);
            switch ((string?)route?["kind"])
            {
                case "handled": sending = false; panel.Asked(text); return;
                case "goOn": panel.Asked(text); GoOn(); return;
                case "routine": RunRoutine((string)route!["routine"]!, text, (string?)route["rest"] ?? ""); return;
            }
        }
        // "How far are you?" is answered from what he knows; the work isn't disturbed, not even a team's.
        else if (task is null) switch ((string?)(await Route(text))?["kind"])
        {
            case "progress" or "handled": held = 0; if (waits) HoldOn(); else team?.Release(); return; // also "save it as…" for when he is done
            case "stop": StopWork(); return;
            case "wait": if (!panel.IsAsking || team is not null) Hold(30); return;
            case "onWithIt": if (panel.AsksAboutPlan) panel.Answer(true); else LetGo(); return;
        }
        Start(text, spoken);
        if (waits) HoldOn();
    }

    private async Task<JsonObject?> Route(string text)
    {
        var id = ++routed;
        var wait = routes[id] = new(TaskCreationOptions.RunContinuationsAsynchronously);
        engine.Send("route", new() { ["id"] = id, ["text"] = text, ["busy"] = busy || team is not null });
        try { return await wait.Task.WaitAsync(TimeSpan.FromSeconds(2)); }
        catch (TimeoutException) { routes.Remove(id); return null; }
    }

    /// On with the interrupted task.
    private void GoOn()
    {
        if (busy) return;
        desktop.Background = settings.Background;
        desktop.Begin();
        engine.Send("goOn");
    }

    private bool preparing;

    private void RunRoutine(string id, string words, string rest = "", bool bySchedule = false)
    {
        if (busy || team is not null) { panel.Finish(PanelState.Trouble, "Something needs attention", "I'm still busy with another task."); return; }
        outside = sending;
        if (bySchedule) spokenTask = false;
        (preparing, stopped) = (true, false);
        overlay.ClearDrawings();
        overlay.Pace = Overlay.PaceOf(settings.MouseSpeed);
        desktop.Background = settings.Background;
        desktop.Begin();
        panel.Asked(words);
        engine.Send("runRoutine", new() { ["routine"] = id, ["rest"] = rest, ["bySchedule"] = bySchedule });
    }

    /// A routine's time has come. The engine says so again until it really starts.
    private void StartDueRoutine(string id, string name)
    {
        if (busy || team is not null || preparing || sending || panel.IsAsking || panel.AsksValue || setup is not null || Desktop.Locked()) return;
        Log("routine", "due");
        RunRoutine(id, name, bySchedule: true);
    }

    /// Sleep ends the work in a clean way; awake and unlocked again, he goes on or asks.
    private void OnPower(object sender, Microsoft.Win32.PowerModeChangedEventArgs e)
    {
        if (e.Mode == Microsoft.Win32.PowerModes.Suspend) Dispatcher.BeginInvoke(() => live?.Close());
        if (e.Mode == Microsoft.Win32.PowerModes.Suspend) { team?.Break("sleep"); engine.Send("sleep"); }
        else if (e.Mode == Microsoft.Win32.PowerModes.Resume) _ = Dispatcher.InvokeAsync(async () =>
        {
            await Task.Delay(6000); // the network comes back later than the screen
            while (Desktop.Locked()) await Task.Delay(1000);
            engine.Send("woke");
        });
    }

    /// The password screen, or somebody else's turn at this PC: nothing leaves it then.
    private void OnSession(object sender, Microsoft.Win32.SessionSwitchEventArgs e)
    {
        switch (e.Reason)
        {
            case Microsoft.Win32.SessionSwitchReason.SessionLock: isLocked = true; break;
            case Microsoft.Win32.SessionSwitchReason.SessionUnlock: isLocked = false; break;
            case Microsoft.Win32.SessionSwitchReason.ConsoleDisconnect or Microsoft.Win32.SessionSwitchReason.RemoteDisconnect: isAway = true; break;
            case Microsoft.Win32.SessionSwitchReason.ConsoleConnect or Microsoft.Win32.SessionSwitchReason.RemoteConnect: isAway = false; break;
        }
        if (sessionLocked) Dispatcher.BeginInvoke(() => live?.Close());
    }

    private async Task<string?> AskValue(string question, string guess)
    {
        WishFirst();
        Feel(Mood.Asking);
        var given = panel.AskValue(question, guess);
        LiveMayHear();
        if (listener is not null) { Tell("called"); OnCalled(byUser: false); awakeTo = Environment.TickCount64 + 30000; }
        Tell("value", new() { ["asks"] = true });
        Speak(guess.Length > 0 ? $"{question} {guess}؟" : question);
        // Nobody there: a routine that started by itself doesn't wait for ever.
        if (await Task.WhenAny(given, Task.Delay(TimeSpan.FromMinutes(10))) != given) panel.GiveValue(null);
        Feel(Mood.Happy);
        Tell("value", new() { ["asks"] = panel.AsksValue });
        return await given;
    }

    private void Start(string text, bool spoken)
    {
        if (Desktop.Locked()) { panel.Finish(PanelState.Trouble, "Something needs attention", "This PC is locked. Unlock it, then ask me again."); if (task is not null) Quit(4); return; }
        outside = sending;
        held = 0; // whatever he waited for is here
        var asTeam = false;
        if (team is not null)
        {
            // A new wish while a team works: start over with it. In the same breath it belongs to the team's task.
            team.Stop();
            team = null;
            busy = false;
            panel.Busy(false);
            if (spoken && Environment.TickCount64 - teamWords.at < 15000) (text, asTeam) = ($"{teamWords.text} {text}", true);
            // "No, for Jeddah" means nothing without what they were at.
            else engine.Send("teamFinished", new() { ["ok"] = false, ["text"] = teamWords.text, ["result"] = "not finished: the user stopped it to say what comes next" });
        }
        overlay.ClearDrawings();
        overlay.Pace = Overlay.PaceOf(settings.MouseSpeed);
        // One agent, unless a team was asked for: in words, or with the one switch for it in the bar and in Settings.
        var asked = asTeam || ChefDriver.Team.IsWanted(text);
        if (!busy && (asked || settings.SplitsAlone)) StartTeam(text, spoken, asked: asked); else SubmitToOne(text, spoken);
    }

    private void SubmitToOne(string text, bool spoken)
    {
        if (!busy) { desktop.Background = settings.Background; desktop.Begin(); }
        panel.Asked(text);
        engine.Send("submit", new() { ["text"] = text, ["voice"] = spoken, ["frontBundle"] = Apps.Of(desktop.Target()).Bundle });
        // A change to the plan instead of a yes: the engine has the words by now, so this no counts for nothing.
        if (panel.IsAsking) panel.Answer(false);
    }

    /// The user took the mouse or keyboard, or let go of them. Working in the background makes no difference: whoever wants to go on
    /// meanwhile turns this off.
    private void Hands(bool on)
    {
        if (!busy || on && !settings.PauseOnUserInput) return;
        Log("user", on ? "took over" : "idle");
        if (team is not null) team.Hands(on); else { engine.Send(on ? "userTookOver" : "userResumed"); if (on && !panel.IsAsking) desktop.CancelInput(); }
        if (team is not null && held == 0 && !panel.IsAsking) panel.Status(on ? "Paused while you use the PC" : "Working…");
    }

    /// `saidAt`: when it was said aloud. What was said after that is a new wish.
    private void StopWork(long? saidAt = null)
    {
        Hush();
        turns.Drop(Environment.TickCount64, everything: true);
        stoppedAt = saidAt ?? Environment.TickCount64;
        thenWaits = false;
        stopped = true;
        sending = false;
        team?.Stop();
        engine.Send("stop", new() { ["said"] = saidAt is not null });
        desktop.CancelInput();
        panel.Answer(false);
        panel.GiveValue(null);
        overlay.ClearDrawings();
    }

    // Voice

    /// Tells the brain about the conversation; it decides what words mean.
    private void Tell(string what, JsonObject? more = null) { more ??= []; more["what"] = what; engine?.Send("talk", more); }

    /// The microphone button. When he always listens for his name, a click calls him, or lets him go again.
    private void ToggleTalk()
    {
        WarmBrain();
        if (listener is null) { StartTalk(); if (listener is not null) OpenLive(); if (listener is not null && busy && !panel.IsAsking) Hold(8); return; }
        if (!settings.AlwaysListen) { EndTalk(); return; }
        if (awake) { Tell("sleep"); LetGo(); Wake(false); } else { Tell("called"); OnCalled(); }
    }

    /// Settings or the menu turned listening for his name on or off.
    private void UseListening()
    {
        if (listener is not null) EndTalk();
        Tell("mode", new() { ["always"] = settings.AlwaysListen });
        (earsAgain, earsFailed) = (0, 0);
        if (settings.AlwaysListen) StartTalk();
    }

    /// Another language, model or pause was chosen: it counts at once, also while the microphone is on.
    private void UseVoice()
    {
        live?.TryAgain();
        if (!LiveChosen) { live?.Close(); RepairLive(); }
        if (listener is null) return;
        EndTalk();
        StartTalk();
    }

    private void StartTalk()
    {
        if (speaker.IsValueCreated && !settings.AlwaysListen) speaker.Value.Stop();
        void Do(Action act) => Dispatcher.BeginInvoke(act);
        Listener ears = null!;
        listener = ears = new Listener(settings.VoiceModel, settings.VoiceLanguage, settings.VoicePause)
        {
            Heard = text => Do(() =>
            {
                if (listener != ears) return;
                // Words long ago that came to nothing don't belong to these.
                if (!wasInWords || Environment.TickCount64 - heardAt > 6000) (wasInWords, heardLive, saidBefore) = (true, live?.Hears == true, JustSaid);
                lastWords = heardAt = Environment.TickCount64;
                HearsOn(12);
                panel.Heard(text);
                // Somebody speaks up while he works, or goes on with the task he has just begun: nothing happens until they are done.
                // With "start while I'm still talking" the rest of the same wish doesn't stop him: it is added while he works.
                if (!busy || panel.IsAsking) return;
                // However long the rest takes: he doesn't stop in the middle of it.
                if (settings.StartEarly && TellsMore) begunTo = Math.Max(begunTo, Environment.TickCount64 + 5000); else Hold(20);
            }),
            Finished = (text, byName, over, gap) => Do(() =>
            {
                if (listener != ears) return;
                // While it is decided what they are for, the words stay on the screen and he stands still (`OnTalk`).
                if (!awake) panel.Heard("");
                if (tape is not null) Log("tape", text);
                lastHeard = text;
                var whileLive = wasInWords ? heardLive : live?.Hears == true;
                var before = wasInWords ? saidBefore : null;
                (wasInWords, heardLive, saidBefore) = (false, false, null);
                if (over && !byName && !panel.AsksAboutPlan && ObeyOver(text)) return;
                Tell("heard", new() { ["id"] = Weigh(text, whileLive), ["text"] = text, ["called"] = byName, ["open"] = awake, ["chefSays"] = over ? ChefWords : null, ["justSaid"] = over ? null : before, ["gap"] = gap });
            }),
            Loudness = level => Do(() => panel.Loudness(level)),
            Failed = text => Do(() => { Log("ears failed", text); if (listener != ears) return; EndTalk(); earsAgain = Environment.TickCount64 + 20000; panel.Finish(PanelState.Trouble, "I can't hear you", text); }),
            Asleep = () => settings.AlwaysListen && !awake,
            IsName = IsName,
            NameHint = () => Hint("name"),
            // A question is open, or he works: then a single word is likely.
            ShortHint = () => panel.AsksAboutPlan ? Hint("start") : panel.AsksValue ? ($"كمل. أيوه. موافق. {panel.Guess}. لا.", $"Go on. Yes. {panel.Guess}. No.") : panel.IsAsking && panel.NeedsWord ? Hint("words") : panel.IsInterrupted ? Hint("break") : panel.IsAsking || busy ? Hint("orders") : answer is { IsOpen: true, IsResult: false } ? ("خليها جدول. اقفلها. يا شيف.", "Make it a table. Close it. Hey Chef.") : ("", ""),
            ShortFor = () => panel.AsksValue || panel.AsksAboutPlan || panel.IsInterrupted ? 4 : 2.5,
            WantsWord = () => panel.IsAsking && panel.NeedsWord,
            Awaits = () => panel.IsAsking || panel.AsksValue || panel.AsksAboutPlan || panel.IsInterrupted,
            Enough = Pause, Took = tape is null ? null : t => Log("took", t),
            Called = () => Do(() => { if (listener == ears) OnCalled(byUser: !orderOnly); }),
            Speaking = () => Talking,
        };
        speaker.Value.Wait = () => listener?.InSpeech == true && awake;
        Wake(!settings.AlwaysListen);
        if (!OpenMicrophone()) return;
        Tell("ears", new() { ["on"] = true });
        lastWords = Environment.TickCount64;
        ShowVoiceState();
        VoiceModel.Changed += ShowVoiceState;
        _ = WatchTalk(ears);
    }

    private bool OpenMicrophone()
    {
        var ears = listener!;
        try { microphone = tape is null ? new MicrophoneInput(piece => { if (listener == ears) TakeIn(piece); }) : new TapeInput(tape, piece => { if (listener == ears) TakeIn(piece); }); earsFailed = 0; return true; }
        catch (InvalidOperationException e)
        {
            EndTalk();
            // Closed a moment ago, or another app has it for now: he tries again by himself before he says so.
            earsAgain = Environment.TickCount64 + (++earsFailed < 4 ? 1000 : 30000);
            if (settings.AlwaysListen && earsFailed != 4) return false;
            panel.Finish(PanelState.Trouble, "I can't hear you", Microphone.Allowed ? e.Message : "The microphone is turned off for desktop apps. Turn it on in Windows Settings > Privacy & security > Microphone.");
            return false;
        }
    }

    private long lastWords;
    /// Words count without his name now.
    private volatile bool awake;
    private int nameAsked, askings;
    private readonly System.Collections.Concurrent.ConcurrentDictionary<int, TaskCompletionSource<(bool called, bool near, string? answer)>> names = new();
    /// Until when he stands still for somebody who spoke up; 0 when he doesn't.
    private long held;
    /// What was said and waits for the brain to know what it is for. A clear order is answered before what was said earlier, so each
    /// has a number. `live`: only the live voice heard it; `whileLive`: the live voice heard it, too.
    private readonly Dictionary<int, (bool live, string text, bool whileLive, long at)> weighed = [];
    private int weighedLast;
    /// When he was stopped, and when he was last told something over his own words.
    private long stoppedAt, obeyedAt;
    /// The next wish is followed by a wait.
    private bool thenWaits;
    /// What still waited for better words goes with it, or it would end the wait that comes after both.
    private void WishThenWait(string text)
    {
        var before = turns.Alone(Environment.TickCount64);
        thenWaits = true;
        Wish(before is null ? text : $"{before} {text}");
    }
    private void HoldOn() { if (listener is not null && (busy || team is not null)) { held = 0; Hold(30); } }

    private int Weigh(string text, bool whileLive = false, bool live = false) { weighed[++weighedLast] = (live, text, whileLive, Environment.TickCount64); return weighedLast; }

    private bool TellsMore => busy && held == 0 && Environment.TickCount64 < begunTo;
    private async Task<double?> Pause(string text, double spokenFor) =>
        double.TryParse((await Named("pause", new() { ["text"] = text, ["spokenFor"] = spokenFor, ["setting"] = settings.VoicePause, ["early"] = settings.StartEarly, ["goesOn"] = TellsMore })).answer, System.Globalization.CultureInfo.InvariantCulture, out var seconds) ? seconds : null;

    private Task<(bool called, bool near, string? answer)> IsName(string words, bool own)
    {
        var question = new JsonObject { ["text"] = words };
        if (own && LiveSpeaks && !panel.AsksAboutPlan && LiveWords.Order(words, ChefWords) is not null) return Task.FromResult((false, false, (string?)"order"));
        if (own && ChefWords is { Length: > 0 } says) question["chefSays"] = says;
        return Named("head", question);
    }

    private async Task<(bool called, bool near, string? answer)> Named(string what, JsonObject question)
    {
        var id = Interlocked.Increment(ref nameAsked);
        var answer = names[id] = new(TaskCreationOptions.RunContinuationsAsynchronously);
        question["id"] = id;
        Tell(what, question);
        try { return await answer.Task.WaitAsync(TimeSpan.FromSeconds(2)); }
        catch (TimeoutException) { return (false, false, null); }
        finally { names.TryRemove(id, out _); }
    }

    private volatile JsonObject? hints;
    private (string, string) Hint(string kind) => hints?[kind] is JsonArray both ? ((string)both[0]!, (string)both[1]!) : ("", "");

    private void Wake(bool on)
    {
        awake = on;
        panel.Ears(listener is null ? Hearing.Off : on ? Hearing.Listening : Hearing.Waiting);
        LiveMayHear();
        ShowTray();
    }

    /// `byUser`: with his name or a click. A "wait" to nobody by name, or a question of his own, wakes him too, but opens no line to anywhere.
    private void OnCalled(bool byUser = true)
    {
        WarmBrain();
        Log("called", "");
        if (!byUser) invited = false;
        lastWords = Environment.TickCount64;
        Hush();
        awakeTo = lastWords + 8000;
        Wake(true);
        if (byUser) OpenLive();
        if (busy && !panel.IsAsking) Hold(8);
        else if (!busy) Feel(Mood.Asking);
    }

    /// He stands still and listens; when nothing comes he goes on from the same place.
    private void Hold(int seconds)
    {
        if (held == 0) { Log("hold", ""); if (team is not null) team.Hold(); else { Tell("hold"); desktop.CancelInput(); } }
        held = Math.Max(held, Environment.TickCount64 + seconds * 1000);
        panel.Status("Listening to you…");
    }

    /// Until when more words belong to the wish he has just begun with.
    private long begunTo;
    private string lastHeard = "", aloud = "";
    private bool inArabic => BarWords.Speaks(settings);

    /// A word has to be read on the screen, and is said the moment it is seen: while he read a whole question out, he wouldn't hear it.
    private void AskAloud(string? arabic, string? english)
    {
        panel.Word(arabic, english);
        if (listener is not null) Speak(arabic is null ? aloud : inArabic ? "بص على الشاشة." : "Look at the screen.");
    }

    private void LetGo() { if (held == 0) return; held = 0; if (team is not null) { team.Release(); panel.Status("Working…"); } else Tell("goOn"); }

    /// What the brain makes of what was heard.
    private void OnTalk(string name, JsonObject p)
    {
        if (name == "named") { if ((bool?)p["called"] == true) orderOnly = (bool?)p["onlyOrder"] == true; if (names.TryGetValue((int)p["id"]!, out var wait)) wait.TrySetResult(((bool?)p["called"] == true, (bool?)p["near"] == true, (bool?)p["last"] == true ? "last" : p["pause"] is { } pause ? ((double)pause).ToString(System.Globalization.CultureInfo.InvariantCulture) : (string?)p["answer"])); return; }
        if (name == "hints") { hints = p; return; }
        if (name == "approval") { if (tape is not null) Log("approval", p.ToJsonString()); if ((int?)p["id"] == askings && panel.IsAsking) AskAloud((string?)p["arabic"], (string?)p["english"]); return; }
        var order = (string?)p["order"];
        var text = (string?)p["text"] ?? "";
        if ((int?)p["id"] is not { } id || !weighed.Remove(id, out var heard)) return;
        if (listener?.InSpeech != true) panel.Heard("");
        // The answer may have taken a moment. What was said before he was stopped counts no more, and what was for somebody else
        // doesn't end a "wait" that came after it.
        if (heard.at < stoppedAt || heard.at < obeyedAt && order is not ("ask" or "decline" or "stop")) return;
        // From the live voice only a wish counts: orders and approvals are heard here.
        var waits = (bool?)p["wait"] == true;
        if (heard.live) { if (order == "ask" && !panel.AsksValue) { if (waits) WishThenWait(text); else Wish(text); } return; }
        // Only his name: the live voice may have what came with it.
        if (order is not "ask" && !(order is "listen" && (bool?)p["wait"] != true)) turns.Drop(Environment.TickCount64, heard.text);
        // What isn't for him is not kept, not even in a log.
        if (order is not ("ignore" or "unclear")) Log("heard", $"{order} {text}");
        if (order is not ("ignore" or "listen" or "tryAgain" or "unclear")) held = order == "goOn" ? held : 0;
        // A clear wish may still wait for its better words.
        if (turns.Waits && order is "ignore" or "listen" && ((string?)p["told"] is "stop" or "no" or "wait" || order == "listen" && waits))
        {
            if (busy || team is not null) thenWaits = waits; else turns.Drop(Environment.TickCount64, heard.text, everything: true);
        }
        else if (order is "goOn" or "approve") thenWaits = false;
        switch (order)
        {
            case "listen": if (listener is not null && busy && (!panel.IsAsking || team is not null)) Hold(waits ? (int)((double?)p["waitFor"] ?? 30) : 8); break;
            // He was told to wait after these words, while they were still being weighed: they count, and he waits.
            case "ask": if (waits) WishThenWait(text); else { thenWaits = false; OnWish(text, heard.whileLive); } break;
            case "stop": StopWork(heard.at); break;
            case "goOn": LetGo(); break;
            case "approve": Hush(); panel.Answer(true); team?.Release(); break;
            case "decline": Hush(); panel.Answer(false); team?.Release(); if (waits) HoldOn(); break;
            case "unclear": panel.Unclear(); break;
            case "tryAgain": panel.WrongWord((bool?)p["clickOnly"] == true, heard.text); break;
            // Somebody may be saying more by now, or what they said is still being weighed.
            default: if (listener?.InSpeech != true && weighed.Count == 0) LetGo(); break;
        }
        awakeTo = Environment.TickCount64 + (long)((double?)p["awakeFor"] * 1000 ?? 0);
        if (listener is not null) Wake((bool?)p["awake"] == true);
    }

    /// The only way he says anything aloud: with spoken replies off he is silent, also when he was spoken to.
    private void Speak(string text)
    {
        if (settings.SpeaksWhen is var when && when != "always" && !(when == "spoken" && spokenTask)) return;
        text = LiveWords.Aloud(text, BarWords.Speaks(settings));
        if (text.Length == 0) return;
        Remember(text);
        // The line may have been closed meanwhile (a long task), or he was asked in writing: it opens again for the answer. The user's
        // voice still goes nowhere before he is called.
        if (LiveChosen && task is null && !sessionLocked && !Desktop.Locked())
        {
            if (Live().State == LiveState.Off) invited = false; // the call of before is over with its line
            _ = Live().Open(toSpeak: true);
        }
        SpeechPane.Trial?.Stop();
        if (!LiveChosen) SayHere(text);
        else if (live?.Say(text) != true) Unsaid(text);
        else EndSilence();
    }

    /// Of a long answer only its point, when the user wants that. All of it is on the screen.
    private void SpeakAnswer(string text) => Speak(settings.SaysShort ? LiveWords.Short(LiveWords.Aloud(text, Speaker.LanguageOf(text) == "ar"), Speaker.LanguageOf(text) == "ar") : text);

    /// He was answered while he still spoke.
    private void Hush() { SpeechPane.Trial?.Stop(); if (speaker.IsValueCreated) speaker.Value.Stop(); live?.Quiet(); }

    /// His question, on the screen and for the conversation. Deleting and paying get a word that has to be said.
    private async Task<bool> AskUser(string text, string? arabic = null)
    {
        WishFirst();
        var mine = ++askings;
        var answer = panel.Ask(text, arabic);
        LiveMayHear(); // cut before the word is on the screen
        Tell("asks", new() { ["id"] = mine, ["text"] = text });
        if (listener is not null) Wake(true);
        // The plan was in Arabic: so is the question. As he says it, it has no word in it that could be taken for an answer.
        aloud = text != Front.PlanQuestion ? inArabic ? arabic ?? text : text : panel.PlanIsArabic ? "تحب أمشي كده؟" : "Is that all right?";
        try { return await answer; }
        finally { if (mine == askings) Tell("answered"); }
    }

    /// Once he is done, and quiet, the user can go on without his name.
    private async Task AnswerIsNext()
    {
        await Task.Delay(300);
        while (Speaking) await Task.Delay(100);
        if (busy || listener is null) return;
        Tell("quiet");
        // The line is still open from when he was called: the conversation goes on.
        // One that was only opened to answer hears nobody before he is called.
        if (live is { IsOn: true, OnlySpeaks: false }) { invited = true; HearsOn(12); }
        (awakeTo, lastWords) = (Environment.TickCount64 + 8000, Environment.TickCount64);
        Wake(true);
    }

    /// Until when he is awake, unless somebody is still speaking.
    private long awakeTo;
    private void ShowVoiceState() => Dispatcher.BeginInvoke(() => panel.Preparing(listener is not null && VoiceModel.Busy ? VoiceModel.State : ""));

    /// The speech models are ready before the microphone is needed the first time.
    private async void WarmUp()
    {
        if (!settings.Welcomed || !EgyptianEars.IsHere || !VoiceModel.IsHere(settings.VoiceModel)) return;
        try { await VoiceModel.Get(settings.VoiceModel); } catch (Exception e) { Log("failed", e.Message); }
        if (listener is null) VoiceModel.ReleaseLater();
    }

    /// Goes back to waiting for his name after a silence, or turns the microphone off when the user had turned it on. While
    /// the PC is locked he hears nothing.
    private async Task WatchTalk(Listener mine)
    {
        while (listener == mine)
        {
            await Task.Delay(300);
            if (listener != mine) return;
            var now = Environment.TickCount64;
            if (held != 0 && now > held && !mine.InSpeech && weighed.Count == 0) LetGo();
            var locked = Desktop.Locked();
            if (locked && microphone is not null) { microphone.Dispose(); microphone = null; Wake(false); panel.Ears(Hearing.Off); }
            else if (!locked && microphone is null) { if (!OpenMicrophone()) return; Wake(!settings.AlwaysListen); }
            if (settings.AlwaysListen)
            {
                if (awake && !panel.IsAsking && !mine.InSpeech && !Speaking && held == 0 && weighed.Count == 0 && now > awakeTo + (LiveOpens ? 10000 : 0)) Wake(false);
                continue;
            }
            if (busy || Speaking || VoiceModel.Busy) lastWords = now;
            if (now - lastWords > 25000) EndTalk();
        }
    }

    private void EndTalk()
    {
        VoiceModel.Changed -= ShowVoiceState;
        microphone?.Dispose();
        listener?.Dispose();
        (microphone, listener) = (null, null);
        WishFirst();
        Tell("ears", new() { ["on"] = false });
        LetGo();
        VoiceModel.ReleaseLater();
        panel.Preparing("");
        panel.Heard("");
        Wake(false);
    }

    /// `--hear <file.wav>`: listens to a recording (16 kHz, one channel) as if it was the microphone. For tests.
    private async Task HearFile(string path)
    {
        var bytes = await File.ReadAllBytesAsync(path);
        var ended = new TaskCompletionSource();
        var clock = System.Diagnostics.Stopwatch.StartNew();
        await VoiceModel.Get(settings.VoiceModel);
        Log("voice", $"model ready after {clock.ElapsedMilliseconds} ms");
        using var ears = new Listener(settings.VoiceModel, settings.VoiceLanguage, settings.VoicePause)
        { Enough = Pause, Took = t => Log("took", t), Heard = t => Log("words", $"{clock.ElapsedMilliseconds} ms {t}"), Finished = (t, _, _, _) => Log("heard", $"{clock.ElapsedMilliseconds} ms {t}"), Failed = t => { Log("failed", t); ended.TrySetResult(); } };
        clock.Restart();
        var sound = new float[(bytes.Length - 44) / 2 + Listener.Rate * 5 / 2];
        for (var i = 0; i < (bytes.Length - 44) / 2; i++) sound[i] = BitConverter.ToInt16(bytes, 44 + i * 2) / 32768f;
        for (var at = 0; at + 800 <= sound.Length; at += 800)
        {
            ears.Feed(sound.AsSpan(at, 800));
            var wait = at / 16 - clock.ElapsedMilliseconds;
            if (wait > 0) await Task.Delay((int)wait);
        }
        await Task.Delay(4000);
        Quit(0);
    }

    /// `--wake-bench <folder>`: every recording in it goes through the same ears as the microphone's sound, as fast as they can
    /// follow, waiting for his name. Prints a line per recording. For measuring missed and false calls; nothing is kept.
    private async Task WakeBench(string folder)
    {
        await VoiceModel.Get(settings.VoiceModel);
        Tell("mode", new() { ["always"] = true });
        var calls = 0;
        foreach (var file in Directory.GetFiles(folder, "*.wav").Order())
        {
            calls = 0;
            string first = "", said = "";
            using (var ears = new Listener(settings.VoiceModel, settings.VoiceLanguage, settings.VoicePause)
            {
                Asleep = () => true, IsName = async (words, own) => { first += (first.Length > 0 ? " | " : "") + words; return await IsName(words, own); }, NameHint = () => Hint("name"), Called = () => calls++, Finished = (text, _, _, _) => said += text + " ", Failed = text => Log("failed", text),
            })
            {
                var bytes = await File.ReadAllBytesAsync(file);
                var at = 12;
                while (System.Text.Encoding.ASCII.GetString(bytes, at, 4) != "data") at += 8 + BitConverter.ToInt32(bytes, at + 4);
                at += 8;
                var sound = new float[8000 + (bytes.Length - at) / 2 + Listener.Rate * 3 / 2];
                for (var i = 0; i < (bytes.Length - at) / 2; i++) sound[8000 + i] = BitConverter.ToInt16(bytes, at + i * 2) / 32768f;
                for (var i = 0; i + 800 <= sound.Length; i += 800)
                {
                    while (!ears.CaughtUp) await Task.Delay(1);
                    ears.Feed(sound.AsSpan(i, 800));
                }
                while (!ears.CaughtUp) await Task.Delay(1);
            }
            Log("wake", $"{Path.GetFileName(file)}\t{calls}\t{first}\t{said.Trim()}");
        }
        Quit(0);
    }

    // Models

    private JsonObject? Provider(string id) => providers.FirstOrDefault(p => (string?)p["id"] == id);
    private static string ShortTitle(JsonObject p) => ProviderWords.Short(p);
    private string ModelOf(string id) => settings.Models.GetValueOrDefault(id) is { Length: > 0 } m ? m : (string?)Provider(id)?["defaultModel"] ?? "";

    /// "Claude Opus 5.6" for "opus"; other providers' models go by their id.
    private static string TitleOf(JsonObject p, string model) => (string?)p["titles"]?[model] ?? model;

    private void ShowModel() { if (Provider(settings.Provider) is { } p) panel.ModelTitle = TitleOf(p, ModelOf(settings.Provider)) is var name && name.Contains('/') ? name.Split('/')[^1] : name; }

    private IEnumerable<(string, bool, Action)> ModelChoices()
    {
        foreach (var p in providers)
        {
            var id = (string)p["id"]!;
            var ready = id == "claude" || id == settings.Provider || settings.Models.ContainsKey(id) && ((bool?)p["needsKey"] != true || KeyStore.Read(id) is not null);
            if (!ready) continue;
            foreach (var name in p["models"]!.AsArray().Select(m => (string)m!).Append(ModelOf(id)).Distinct())
                yield return ($"{ShortTitle(p)} · {TitleOf(p, name)}", id == settings.Provider && name == ModelOf(id), () =>
                {
                    settings.Provider = id;
                    settings.Models[id] = name;
                    settings.Save();
                    Reconfigure();
                });
        }
    }

    private void Reconfigure()
    {
        engine.Send("configure", settings.ForEngine());
        prewarmed = false;
        ShowModel();
    }

    private SettingsHost Host => new() { Settings = settings, Engine = engine, Providers = () => providers, Reconfigure = Reconfigure, UseShortcut = UseShortcut, UseConnector = UseConnector, UseListening = UseListening, UseVoice = UseVoice, UseLook = UseLook, UseCard = () => { answer?.Dress(); if (!settings.ShowDrawings) overlay.ClearDrawings(); }, RunRoutine = (id, name) => RunRoutine(id, name), Hand = hand, ShowTeam = () => panel.Refresh() };

    /// The user chose another look, or how the calm one looks. Whatever is going on goes on in it.
    private void UseLook()
    {
        if (panel is CalmBar bar && settings.Style == "calm") bar.ShowTone(); else if (panel is CalmBar != (settings.Style == "calm")) panel = Front.Make(settings, panel);
        overlay.Dress(settings);
        answer?.Dress();
        team?.Dress();
        settingsWindow?.Dress();
        setup?.Dress();
    }

    private void OpenSettings(string? page = null)
    {
        if (providers.Count == 0) return;
        if (settingsWindow is null)
        {
            settingsWindow = new SettingsWindow(Host, page ?? "General");
            settingsWindow.Window.Closed += (_, _) => settingsWindow = null;
            settingsWindow.Window.Show();
        }
        else if (page is not null) settingsWindow.Show(page);
        settingsWindow.Window.Activate();
    }

    private void OpenSetup(string start = "Hello")
    {
        setup = new SetupWindow(Host, () => panel.Open(focus: true), start);
        setup.Window.Closed += (_, _) => setup = null;
        setup.Window.Show();
        setup.Window.Activate();
    }

    /// `--page setup:Brain` or `--page settings:Behavior`: opens there, for a look.
    private void OpenPage(string page)
    {
        var parts = page.Split(':');
        if (parts[0] == "talk") { ToggleTalk(); return; }
        if (parts[0] == "setup") OpenSetup(parts.ElementAtOrDefault(1) ?? "Hello"); else OpenSettings(parts.ElementAtOrDefault(1));
    }

    private void Quit(int code)
    {
        watcher.Active = false;
        Microsoft.Win32.SystemEvents.DisplaySettingsChanged -= OnDisplay;
        LanguageChanged -= Reworded;
        hand?.Dispose();
        microphone?.Dispose();
        live?.Dispose();
        if (tray is not null) tray.Visible = false;
        Microsoft.Win32.SystemEvents.PowerModeChanged -= OnPower;
        Microsoft.Win32.SystemEvents.SessionSwitch -= OnSession;
        connector?.Dispose();
        ClaudeSignIn.Stop();
        engine?.Dispose();
        Shutdown(code);
    }
}
