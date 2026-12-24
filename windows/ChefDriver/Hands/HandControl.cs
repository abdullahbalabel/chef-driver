using System.Diagnostics;
using System.IO;
using System.Text.Json.Nodes;
using System.Windows.Interop;
using System.Windows.Threading;

namespace ChefDriver;

/// Chef himself, as the hand needs him.
internal sealed class HandLink
{
    /// What he asks right now: `plan` can be answered with a gesture, `risk` only in words or with the button; anything else can't.
    public sealed record State(bool IsBusy = false, string Asks = "", string Id = "", string Doing = "", string Listens = "", bool Speaks = false) { public bool CanStop => IsBusy || Speaks || Asks.Length > 0; }
    public Func<State> Now { get; init; } = () => new();
    public Action Stop { get; init; } = () => { };
    /// A yes or no to the question with this number. False: it isn't there any more, or only the user himself may say this.
    public Func<bool, string, bool> Answer { get; init; } = (_, _) => false;
    public Func<string, bool> Submit { get; init; } = _ => false;
    /// Opens his microphone, as a click on it does.
    public Func<bool> Listen { get; init; } = () => false;
    public Func<bool> CloseCard { get; init; } = () => false;
    /// Opens the settings at the page of the hand.
    public Action ShowPage { get; init; } = () => { };
    /// The keyboard or the mouse was used a moment ago.
    public Func<bool> IsBusy { get; init; } = () => false;
}

/// The user's hand in front of the camera in place of the mouse: from what the camera saw to what is done with it. The camera is on only while this
/// is switched on, or while he practises on its page in the settings. On the thread of the windows.
internal sealed class HandControl : IDisposable
{
    private readonly SettingsStore settings;
    private readonly HandLink link;
    private readonly Dispatcher thread = Dispatcher.CurrentDispatcher;
    private readonly HandLine line;
    private readonly HandEyes eyes;
    private readonly HandEars ears;
    private readonly HandOverlay overlay = new();
    private readonly HandTargets targets = new();
    private readonly HandDiary diary = new();
    private readonly HwndSource? window;

    // What the page, the bar and the menu show

    /// Something of it changed. `Seen` comes with every picture, for the page alone.
    public event Action? Changed;
    public event Action<HandSight?>? Seen;
    public event Action<int, int, byte[]>? Pictured;
    /// In use on the whole PC; and only tried on the page, where nothing is pressed.
    public bool IsOn { get; private set; }
    public bool Practises { get; private set; }
    public string? Trouble { get; private set; }
    /// A page of Windows' settings that helps.
    public (string title, string page)? Help { get; private set; }
    public HashSet<string> Done { get; } = [];
    public IReadOnlyDictionary<string, int> Today => diary.Today;
    public bool HasKeys { get; private set; }
    /// Another app can't have the camera meanwhile, a call for example.
    public bool HasCameraAlone => WantsCamera && eyes.IsAlone;
    /// Kept together in a line of Arabic.
    public const string Keys = "\u2066Ctrl+Alt+H\u2069";
    internal string Said => overlay.Said;

    /// `reader`, `camera` and `microphone`: for tests. `isRehearsal`: no shortcut and nothing of Windows is watched.
    public HandControl(SettingsStore settings, HandLink link, string path, Func<IHandCamera>? camera = null, Func<float[], Task<string?>>? reader = null, bool isRehearsal = false)
    {
        (this.settings, this.link) = (settings, link);
        line = new(path);
        eyes = new(line) { Camera = camera ?? (() => new HandCamera()), IsBusy = link.IsBusy, Trace = HandTrace.IfWanted };
        ears = new(line, reader ?? (s => HandEars.Read(s, settings)));
        void Do(Action act) => thread.BeginInvoke(DispatcherPriority.Send, act);
        eyes.Saw = sight => Do(() => See(sight));
        eyes.Showed = (w, h, points) => Do(() => { if (WantsCamera) Pictured?.Invoke(w, h, points); });
        eyes.Ended = () => Do(() => { if (WantsCamera && (line.IsOver || !Again())) Failed(line.IsOver ? L("Chef's part for the hand (engine\\chef-hands.exe) keeps stopping. Quit and open Chef Driver again.", "الجزء بتاع الإيد في شيف بيقف كل شوية. اقفل شيف وافتحه تاني.") : L("The camera stopped. Try again.", "الكاميرا وقفت. جرّب تاني.")); });
        ears.Said = (text, from, to, meant) => Do(() => Heard(text, to, meant));
        ears.Voice = speaks => Do(() => overlay.Voice(speaks));
        ears.Fate = (what, loudest, room, seconds) => Do(() =>
        {
            HandDiary.Note("heard", what, ("loudest", $"{loudest:0.0000}"), ("room", $"{room:0.0000}"), ("seconds", $"{seconds:0.0}"));
            if (!IsOn || rests.Count > 0 || seconds <= 0.4 || loudest <= room * 6) return;
            if (what == "unsure") overlay.Say(L("I heard you, but not clearly. Say it again", "سمعتك بس الكلام مش واضح. قولها تاني"), "ear", 3);
            if (what is "noModel" or "late") overlay.Say(L("I was still getting ready to listen. Say it again", "السمع كان لسه بيجهز. قولها تاني"), "ear", 3);
        });
        frees = new(TimeSpan.FromSeconds(0.5), DispatcherPriority.Normal, (_, _) => LetGo(), thread) { IsEnabled = false };
        HandActs.Stuck += OnStuck;
        guards = new(TimeSpan.FromSeconds(0.5), DispatcherPriority.Normal, (_, _) => Guard(), thread) { IsEnabled = false };
        looks = new(TimeSpan.FromSeconds(0.25), DispatcherPriority.Normal, (_, _) => LookAtChef(), thread) { IsEnabled = false };
        Tune();
        LanguageChanged += Reworded;
        if (isRehearsal) return;
        window = new HwndSource(new HwndSourceParameters("Chef Driver hand") { ParentWindow = -3 });
        window.AddHook(Message);
        // Another program may have it already: then nothing is promised.
        HasKeys = Native.RegisterHotKey(window.Handle, 1, 0x4000 | 1 | 2, 0x48); // H, Alt, Ctrl, no repeat
        display = RegisterPowerSettingNotification(window.Handle, new Guid("6fe69556-704a-47a0-8f24-c28d936fda47"), 0);
        Microsoft.Win32.SystemEvents.SessionSwitch += OnSession;
        Microsoft.Win32.SystemEvents.PowerModeChanged += OnPower;
        if (Desktop.Locked()) rests.Add("lock");
    }

    public void Dispose()
    {
        LanguageChanged -= Reworded;
        (IsOn, Practises) = (false, false);
        turns++; // a camera that is still waited for isn't wanted any more
        PutAway();
        Settled();
        guards.Stop(); looks.Stop(); frees.Stop();
        HandActs.Stuck -= OnStuck;
        if (HandActs.HoldsSomething) HandActs.Release();
        eyes.End();
        ears.Dispose(); targets.Dispose(); overlay.Close(); line.Dispose();
        if (window is null) return;
        Microsoft.Win32.SystemEvents.SessionSwitch -= OnSession;
        Microsoft.Win32.SystemEvents.PowerModeChanged -= OnPower;
        if (display != 0) UnregisterPowerSettingNotification(display);
        Native.UnregisterHotKey(window.Handle, 1);
        window.Dispose();
    }

    private void Reworded() { (Trouble, Help) = (null, null); Changed?.Invoke(); } // what was wrong was said in the other language
    private static double Now => HandEars.Now;

    // The camera is on only while it is needed: in use, or while he practises on the page

    /// Why it rests: each reason ends by itself.
    private readonly HashSet<string> rests = [];
    private bool WantsCamera => rests.Count == 0 && (IsOn || Practises);
    /// Until he switches it on nothing on the PC is touched.
    private bool OnlyTries => !IsOn;
    private readonly DispatcherTimer guards, looks, frees;
    private double? beganAt;
    private double seenAt, againAt = -100;
    private bool greeted;
    private nint display;
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern nint RegisterPowerSettingNotification(nint window, in Guid what, int flags);
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool UnregisterPowerSettingNotification(nint what);

    private nint Message(nint h, int message, nint w, nint l, ref bool handled)
    {
        if (message == 0x312) { Toggle(); handled = true; }
        // The display goes dark (0), or is there again (1), or is dimmed (2).
        if (message == 0x218 && w == 0x8013) Rest("screen", System.Runtime.InteropServices.Marshal.ReadInt32(l, 20) == 0);
        return 0;
    }
    private void OnSession(object sender, Microsoft.Win32.SessionSwitchEventArgs e)
    {
        switch (e.Reason)
        {
            case Microsoft.Win32.SessionSwitchReason.SessionLock: thread.BeginInvoke(() => Rest("lock", true)); break;
            case Microsoft.Win32.SessionSwitchReason.SessionUnlock: thread.BeginInvoke(() => Rest("lock", false)); break;
            case Microsoft.Win32.SessionSwitchReason.ConsoleDisconnect or Microsoft.Win32.SessionSwitchReason.RemoteDisconnect: thread.BeginInvoke(() => Rest("user", true)); break;
            case Microsoft.Win32.SessionSwitchReason.ConsoleConnect or Microsoft.Win32.SessionSwitchReason.RemoteConnect: thread.BeginInvoke(() => Rest("user", false)); break;
        }
    }
    private void OnPower(object sender, Microsoft.Win32.PowerModeChangedEventArgs e)
    {
        if (e.Mode == Microsoft.Win32.PowerModes.Suspend) thread.BeginInvoke(DispatcherPriority.Send, () => Rest("sleep", true));
        if (e.Mode == Microsoft.Win32.PowerModes.Resume) thread.BeginInvoke(() => Rest("sleep", false));
    }
    internal void Rest(string why, bool begins)
    {
        if (begins ? !rests.Add(why) : !rests.Remove(why)) return;
        if (begins) targets.CallOff();
        _ = Look(again: !begins);
        if (!begins && rests.Count == 0) LetGo();
    }

    // Windows may refuse what lets go of a button: on the lock screen, or while it asks for permission. It is tried until it is taken.
    private void OnStuck() => thread.BeginInvoke(frees.Start);
    private void LetGo()
    {
        if (!HandActs.HoldsSomething) { frees.Stop(); return; }
        if (carried is not { IsDown: true }) Do(HandActs.Release);
    }

    /// The camera went away by itself, which the ones on a cable do after sleep: once more from the beginning, before he is bothered.
    private bool Again()
    {
        if (Now - againAt <= 60) return false;
        againAt = Now;
        _ = Look(again: true);
        return true;
    }

    public void Toggle() => Turn(!IsOn);

    public void Turn(bool on)
    {
        (IsOn, Practises, Trouble, Help, greeted, lowered) = (on, false, null, null, false, null);
        if (on && settings.HandVoice) Prepare();
        if (!on) { targets.CallOff(); ReleaseVoice(); }
        _ = Look();
        if (!on) overlay.Say(HasKeys ? L($"Gestures are off. {Keys} turns them on again", $"الإشارات وقفت. {Keys} يشغّلها تاني") : L("Gestures are off", "الإشارات وقفت"), "palm", 3);
        Changed?.Invoke();
    }

    /// The camera for the page alone: nothing is pressed.
    public void Practise(bool on)
    {
        if (Practises == on) return;
        (Practises, Trouble, Help) = (on && !IsOn, null, null);
        if (!IsOn) _ = Look();
        Changed?.Invoke();
    }

    /// Whether somebody looks at the page of the hand. Left, he practises no more.
    public void PageIsSeen(bool seen, bool isThere)
    {
        eyes.IsWatched = seen;
        if (!isThere) Practise(false);
    }

    private int turns;
    /// How long is waited for a camera that isn't there yet, or that another app still holds.
    internal static TimeSpan Patience { get; set; } = TimeSpan.FromSeconds(2.5);
    /// `again`: it was on before, and comes back by itself.
    private async Task Look(bool again = false)
    {
        var mine = ++turns;
        (eyes.Practises, eyes.StopsFirst, beganAt) = (OnlyTries, false, null);
        PutAway();
        eyes.AsksHead = (OnlyTries || question.Length > 0) && !settings.HandOff.Contains("nod");
        eyes.LooksWhoIsThere = IsOn && !settings.HandOff.Contains("away");
        guards.IsEnabled = looks.IsEnabled = IsOn || Practises;
        LookAtChef();
        if (!WantsCamera)
        {
            Seen?.Invoke(null);
            eyes.Stop();
            // The models stay a moment, for whoever turns it on again.
            await Task.Delay(TimeSpan.FromMinutes(2));
            if (mine == turns) await Task.Run(() => { eyes.Release(); line.Sleep(); });
            return;
        }
        try
        {
            if (!HandModels.AreHere) throw new FileNotFoundException();
            for (var tries = again ? 2 : 0; ; tries--)
                try { await eyes.Start(); break; }
                catch (Exception e) when (tries > 0 && mine == turns && e is not CameraException { Why: CameraTrouble.NotAllowed })
                {
                    await Task.Delay(Patience);
                    if (mine != turns || !WantsCamera) return;
                }
            if (mine != turns) return;
            if (!WantsCamera) { eyes.Stop(); return; }
            beganAt = Now;
            (Trouble, Help) = (null, null);
            if (IsOn && !greeted) { greeted = true; overlay.Say(L($"Your hand is on. To turn it off: {(HasKeys ? Keys : "the hand in Chef's bar")}", $"إيدك شغّالة. عشان توقفها: {(HasKeys ? Keys : "علامة الإيد في شريط شيف")}"), "point", 4); }
            Changed?.Invoke();
        }
        catch (CameraException e) when (mine == turns)
        {
            if (e.Why == CameraTrouble.NotAllowed) Failed(L("Chef may not use the camera.\nTurn it on in Windows Settings: Privacy & security, then Camera, also for desktop apps.", "الكاميرا مقفولة على شيف.\nافتحها من إعدادات ويندوز: الخصوصية والأمان، ثم الكاميرا، وكمان لبرامج سطح المكتب."), (L("Open the page", "افتح الصفحة"), "ms-settings:privacy-webcam"));
            else if (e.Why == CameraTrouble.Taken) Failed(L("Another app holds the camera. Close it there and try again.", "فيه برنامج تاني ماسك الكاميرا. اقفلها منه وجرّب تاني."));
            else Failed(L("I find no camera. If the laptop is closed, open it and try again.", "مش لاقي كاميرا. لو الجهاز مقفول، افتحه وجرّب تاني."));
        }
        catch (FileNotFoundException) when (mine == turns) { Failed(L("The part of Chef that sees the hand is missing. Please download Chef Driver again.", "الجزء اللي بيشوف الإيد ناقص. نزّل شيف درايفر تاني.")); }
        catch (Exception e) when (mine == turns) { HandDiary.Note("camera", e.GetType().Name); Failed(L("The camera stopped. Try again.", "الكاميرا وقفت. جرّب تاني.")); }
        catch (Exception) { } // somebody turned it off meanwhile
    }

    /// Nothing that was begun goes on: no pointer, no microphone, no sentence on its way.
    private void PutAway()
    {
        LetFall();
        overlay.Away(); ears.Drop(); line.Tell("free");
        pinches++;
        (current, scrolls, isHeld, held, holding, armed) = (null, false, false, null, null, false);
    }

    /// Esc twice: whatever the hand is doing ends, as if it had gone away.
    public void CallOff() { targets.CallOff(); PutAway(); line.Tell("reset"); }

    private void Guard()
    {
        if ((armed || carried is not null) && Now - seenAt > 1) { PutAway(); line.Tell("reset"); }
        // A camera that sends nothing more says no goodbye.
        if (!WantsCamera || beganAt is not { } began || Now - Math.Max(began, seenAt) <= 3) return;
        // Once more from the beginning, before he is bothered with it.
        if (Again()) return;
        Failed(L("The camera sends no picture. See that nothing covers it and no other app holds it, and try again.", "الكاميرا مش بتبعت صورة. اتأكد إن مفيش حاجة مغطياها أو برنامج تاني ماسكها، وجرّب تاني."));
    }

    /// It doesn't look as if it worked when it doesn't.
    private void Failed(string why, (string, string)? help = null)
    {
        targets.CallOff();
        turns++;
        (IsOn, Practises, Trouble, Help) = (false, false, why, help);
        PutAway();
        guards.Stop(); looks.Stop();
        LookAtChef();
        eyes.Stop();
        ReleaseVoice();
        Seen?.Invoke(null);
        // It worked until now, and he is busy with something else: a word on the screen, and no window that takes his keys.
        if (!eyes.IsWatched) { if (greeted) overlay.Say(why.Split('\n')[0], "warning", 8); else link.ShowPage(); }
        Changed?.Invoke();
    }

    // What was chosen

    /// Something on the page was changed.
    public void Tune()
    {
        var screen = Native.MonitorRect(Native.MonitorFromPoint(default, 1));
        line.Tell("rules", new()
        {
            ["off"] = new JsonArray([.. settings.HandOff.Select(o => (JsonNode)o)]), ["screen"] = new JsonArray(screen.Width / Scale, screen.Height / Scale),
            // Quicker is less way for the hand.
            ["reach"] = 3.4 / Math.Max(0.4, settings.HandSpeed), ["calm"] = settings.HandCalm,
        });
        eyes.LooksWhoIsThere = IsOn && !settings.HandOff.Contains("away");
    }
    private static double Scale => Native.GetDpiForSystem() / 96.0;

    private async void Prepare() { try { await ChefDriver.VoiceModel.Get(settings.VoiceModel); } catch (Exception) { } }
    /// The speech model goes after a while, unless Chef listens with it himself.
    private void ReleaseVoice() { if (settings.HandVoice && link.Now().Listens.Length == 0) ChefDriver.VoiceModel.ReleaseLater(); }

    public void UseVoice(bool on)
    {
        settings.HandVoice = false;
        if (!on) { ears.Drop(); ReleaseVoice(); }
        else if (!HandEars.IsReady(settings)) Trouble = L("The voice model isn't on this PC yet.\nDownload it under Voice here in Settings.", "موديل السمع لسه مش على الجهاز.\nنزّله من صفحة الصوت هنا في الإعدادات.");
        else if (!Microphone.Allowed) (Trouble, Help) = (L("Chef may not use the microphone.\nTurn it on in Windows Settings: Privacy & security, then Microphone.", "الميكروفون مقفول على شيف.\nافتحه من إعدادات ويندوز: الخصوصية والأمان، ثم الميكروفون."), (L("Open the page", "افتح الصفحة"), "ms-settings:privacy-microphone"));
        else { settings.HandVoice = true; if (IsOn) Prepare(); }
        settings.Save();
        Changed?.Invoke();
    }

    // Chef's questions, and what he did meanwhile

    private string question = "", answered = "";
    private HandLink.State chef = new();
    private (string what, double at)? busy;

    /// While it is on: is there something a palm would stop, and does he ask something that a thumb or a nod can answer?
    private void LookAtChef()
    {
        if (!IsOn) { (question, chef, eyes.StopsFirst) = ("", new(), false); return; }
        chef = link.Now();
        eyes.StopsFirst = chef.CanStop;
        if (chef.Id.Length > 0 && chef.Id == answered) chef = chef with { Asks = "" };
        if (chef.IsBusy) busy = (chef.Doing, Now);
        if (chef.Asks == question) return;
        question = chef.Asks;
        var (thumb, nod) = (!settings.HandOff.Contains("thumb"), !settings.HandOff.Contains("nod"));
        eyes.AsksHead = question.Length > 0 && nod;
        if (question == "plan" && (thumb || nod)) overlay.Say(L("Is the plan right? Thumb up, or nod", "موافق على الخطة؟ إبهام لفوق أو هزّ راسك"), "yes", 4.5);
        if (question == "risk" && thumb) overlay.Say(L("Chef asks you. Approve by voice or mouse; a thumb down refuses", "شيف بيسألك. الموافقة بصوتك أو بالماوس، وإبهام لتحت يلغيها"), "no", 4.5);
    }

    private void Answer(bool yes, bool withHead)
    {
        if (OnlyTries) { overlay.Say(yes ? withHead ? L("Yes: this approves", "أيوه: كده توافق") : L("Thumb up: this approves", "إبهام لفوق: كده توافق") : withHead ? L("No: this refuses", "لأ: كده ترفض") : L("Thumb down: this refuses", "إبهام لتحت: كده ترفض"), yes ? "yes" : "no"); return; }
        // The question he saw, by its number: another one may have come since.
        if (!IsOn || chef.Asks.Length == 0) return;
        // What can't be undone is never agreed to with a gesture. Called off, it can be.
        if (!(chef.Asks == "plan" || chef.Asks == "risk" && !yes)) { RefuseRisk(); return; }
        var id = chef.Id;
        (answered, question, eyes.AsksHead) = (id, "", false);
        chef = chef with { Asks = "" };
        if (!link.Answer(yes, id)) { answered = ""; overlay.Say(L("Chef didn't get the answer. Say it, or use the button", "شيف ما استلمش الرد. قوله بصوتك أو من الزرار"), "warning", 3); return; }
        overlay.Say(yes ? L("Good, Chef has started", "تمام، شيف بدأ") : L("Good, Chef won't do it", "تمام، شيف مش هيعملها"), yes ? "yes" : "no");
        HandDiary.Note("answer", yes ? "yes" : "no", ("with", withHead ? "head" : "thumb"));
    }

    /// A pinch on the button of a risky step: that button is for the mouse. A finger in the air may have meant something else.
    public void RefuseRisk() => overlay.Say(L("This step is a risky one: approve it by voice or mouse", "دي خطوة مهمة: وافق عليها بصوتك أو بالماوس"), "warning", 3.5);

    private void Returned(double after)
    {
        if (!IsOn || settings.HandOff.Contains("away")) return;
        // Something that ran when he left, or after it.
        if (busy is not { } ran || ran.at <= Now - after - 3) return;
        busy = null;
        var state = link.Now();
        static string Short(string text) => text.Length > 60 ? text[..60] : text;
        if (state.Asks.Length > 0) overlay.Say(L("Welcome back. Chef waits for your answer", "أهلًا. شيف مستني ردك"), "ask", 6);
        else if (state.IsBusy) overlay.Say(state.Doing.Length == 0 ? L("Welcome back. Chef is still working", "أهلًا. شيف لسه شغال") : L($"Welcome back. Chef is still at: {Short(state.Doing)}", $"أهلًا. شيف لسه شغال على: {Short(state.Doing)}"), "clock", 6);
        else overlay.Say(ran.what.Length == 0 ? L("Welcome back. Chef is done", "أهلًا. شيف خلّص") : L($"Welcome back. Chef is done: {Short(ran.what)}", $"أهلًا. شيف خلّص: {Short(ran.what)}"), "done", 7);
    }

    // What is done, one after the other and never on the thread of the windows

    private Task acting = Task.CompletedTask;
    private void Do(Action act) => acting = acting.ContinueWith(_ => { try { act(); } catch (Exception) { } }, TaskScheduler.Default);
    /// Tests, and the end of the app: everything that was begun is through.
    internal void Settled() => acting.Wait(2000);

    /// A push through the air: the next slide while something is shown on the whole screen, or else Chef's card goes.
    private void Pushed(int way)
    {
        if (OnlyTries) { overlay.Say(way > 0 ? L("Push to the right", "زقة لليمين") : L("Push to the left", "زقة للشمال"), way > 0 ? "right" : "left"); return; }
        if (Shows()) { Do(() => HandActs.Press((ushort)(way < 0 ? 0x27 : 0x25))); overlay.Say(way < 0 ? L("Next", "اللي بعدها") : L("Previous", "اللي قبلها"), way < 0 ? "left" : "right", 1); return; }
        link.CloseCard();
    }

    /// Slides on the whole screen: only programs that show slides, so that a film or a game gets no keys.
    private static bool Shows() => Native.GetForegroundWindow() is var front && front != 0 && Apps.Of(front).Bundle is "win.powerpnt" or "win.soffice.bin" or "win.acrobat" or "win.acrord32" or "win.sumatrapdf" && HandTargets.IsBare(front);

    /// The page goes with the hand, as on a phone: pushed up it goes on, and the other way around for whoever likes that.
    private void TurnPage(int way)
    {
        var isDown = way > 0 != settings.HandScrollsBack;
        overlay.Say(isDown ? L("Down", "لتحت") : L("Up", "لفوق"), isDown ? "down" : "up", 0.8);
        if (OnlyTries || rests.Count > 0 || Shows()) return;
        // Where the mouse is, when that is on the window in front, or else its middle.
        Native.GetCursorPos(out var at);
        var front = Native.GetForegroundWindow();
        if (front != 0 && !Apps.IsShell(front) && Native.GetWindowRect(front, out var r) && !(at.X >= r.Left && at.X < r.Right && at.Y >= r.Top && at.Y < r.Bottom)) at = new() { X = (r.Left + r.Right) / 2, Y = (r.Top + r.Bottom) / 2 };
        var height = Native.MonitorRect(Native.MonitorFromPoint(at, 2)).Height / Scale;
        Do(() => HandActs.Page(isDown ? 1 : -1, at, height));
    }

    /// The window that a hand put down last: the opposite brings it back.
    private (nint window, double at)? lowered;
    private void MoveWindow(bool grows)
    {
        if (OnlyTries) { overlay.Say(grows ? L("A fist that opened: this fills the screen with the window", "قبضة واتفتحت: كده الشباك يملا الشاشة") : L("A palm that closed: this puts the window away", "كف واتقفل: كده الشباك ينزل تحت"), grows ? "grow" : "lower"); return; }
        if (rests.Count > 0 || link.Now().CanStop) return;
        var last = lowered is { } l && Now - l.at < 20 ? l.window : 0;
        lowered = null;
        targets.Move(() =>
        {
            var (how, isBack, down) = (WindowMoved.None, false, (nint)0);
            if (grows && last != 0 && HandTargets.BringBack(last)) isBack = true;
            else if (grows) how = HandTargets.Fill();
            else (how, down) = HandTargets.Lower();
            thread.BeginInvoke(() =>
            {
                if (down != 0) lowered = (down, Now);
                if (isBack) { overlay.Say(L("The window is back", "رجّعت الشباك"), "up", 1.4); return; }
                switch (how)
                {
                    case WindowMoved.Done: overlay.Say(grows ? L("The window fills the screen", "الشباك ملا الشاشة") : L("The window is down. Open your fist to bring it back", "نزّلت الشباك. افتح قبضتك يرجع"), grows ? "grow" : "lower", grows ? 1.4 : 2.2); break;
                    case WindowMoved.Already: overlay.Say(L("The window fills the screen already", "الشباك مالي الشاشة أصلًا"), "grow", 1.8); break;
                    case WindowMoved.Fixed: overlay.Say(grows ? L("This window has a fixed size", "الشباك ده مقاسه ثابت") : L("This window can't be put away", "الشباك ده ما بينزلش"), "warning", 2.4); break;
                    default: overlay.Say(L("No window is in front. Click one first", "مفيش شباك قدامي. دوس على واحد الأول"), "ask", 2.4); break;
                }
            });
        });
    }

    // Taking something along

    /// A thing that is taken along: where it was taken hold of, and where it is now. `finger`: where the finger was then.
    private sealed class Load { public Native.POINT From, Last, Finger; public bool IsFile, IsDown, IsReady; }
    private Load? carried;

    private void Grab(Native.POINT point)
    {
        if (!armed) return;
        // Not known yet what it is: once that is seen, and only if the hand still holds.
        if (!OnlyTries && !isHeld) { holding = () => Grab(point); return; }
        var thing = held;
        // Down and up again on a button is a click, and nobody can take a button along.
        if (thing?.Target.Kind is "button" or HandTargets.WindowButton or "link" or "menu item" or "menu" or "menu button" or "checkbox" or "tab or choice" or "taskbar icon") { overlay.Say(L("That is a button, it can't be moved", "ده زرار، ما بيتنقلش"), "warning"); return; }
        overlay.Say(L("I have it. Move your hand and open your fingers where you want it", "ماسكها. حرّك إيدك وافتح صوابعك مكان ما تحب"), "hand", 2);
        if (OnlyTries || rests.Count > 0) return;
        // A file by its middle; a window or a slider exactly where the finger is.
        var isFile = thing?.Bundle == "win.explorer" && thing.Frame is not null || thing?.Target.Kind is "row" or "item" or "picture";
        var mine = carried = new() { From = point, Last = point, Finger = point, IsFile = isFile, IsReady = !isFile };
        overlay.Glow(null, "");
        if (!isFile) return;
        // Which place of it: the program is asked, and not from here.
        targets.Move(() => { var at = targets.Handle(thing!) ?? (thing!.Frame is { } f ? HandTargets.Press(f, point) : point); thread.BeginInvoke(DispatcherPriority.Send, () => { mine.From = at; mine.IsReady = true; }); });
    }

    private bool Carry(Native.POINT to, bool drops = false)
    {
        if (carried is not { } load) return false;
        // The button goes down only once it really moves: held and let go again in the same place is nothing.
        if (!load.IsDown)
        {
            if (!load.IsReady || Math.Abs(to.X - load.Finger.X) + Math.Abs(to.Y - load.Finger.Y) <= 14 * Scale) { if (drops) carried = null; return false; }
            load.IsDown = true;
            var from = load.From;
            Do(() => HandActs.Take(from));
        }
        load.Last = to;
        Do(() => HandActs.Carry(to));
        if (drops) { Do(() => HandActs.Drop(to)); carried = null; }
        return true;
    }

    /// It never lands somewhere by accident.
    private void LetFall()
    {
        if (carried is not { } load) return;
        carried = null;
        if (load.IsDown) Do(() => HandActs.LetFall(load.Last, load.From, load.IsFile));
    }

    // What the hand says

    /// What was under the finger when it closed, and a click that waits until that is known.
    private HandFound? held, current;
    private bool isHeld, armed, scrolls, zooms;
    private Action? holding;
    private int pinches;
    private double lookedAt, currentAt, grown, stoppedAt = -9;
    private Native.POINT pointer;

    private static Native.POINT Place(double x, double y) { var s = Native.MonitorRect(Native.MonitorFromPoint(default, 1)); return new() { X = s.Left + (int)Math.Round(x * (s.Width - 1)), Y = s.Top + (int)Math.Round(y * (s.Height - 1)) }; }
    /// Drawn to the thing it holds on to.
    private static Native.POINT Pulled((double x, double y) ring) => new() { X = (int)Math.Round(ring.x * Scale), Y = (int)Math.Round(ring.y * Scale) };

    internal void See(HandSight sight)
    {
        if (!WantsCamera) return;
        seenAt = Now;
        if (eyes.IsWatched) Seen?.Invoke(sight);
        // A thumb or a hand at the ear is often nothing: no sign of it while there is no question.
        var isShown = sight.Holding switch { "thumbUp" or "thumbDown" => OnlyTries || question.Length > 0, "palm" => OnlyTries || chef.CanStop, _ => true };
        overlay.Hold(isShown ? sight.Progress : 0, sight.Holding switch { "maximize" => "grow", "minimize" => "lower", _ => null });
        if (sight.Nod is { } yes && (OnlyTries || question.Length > 0)) { Learnt("nod"); Answer(yes, withHead: true); }
        if (sight.Back is { } after) Returned(after);
        foreach (var e in sight.Events) Act(e, sight.Ring);
        // A picture from before a new beginning: nobody would end what it began.
        if (armed && !sight.IsArmed) PutAway();
    }

    private void Learnt(string lesson) { if (Done.Add(lesson)) Changed?.Invoke(); }
    private void Note(string what, string lesson) { Learnt(lesson); if (!OnlyTries) { diary.Add(what); Changed?.Invoke(); } }

    internal void Act(HandEvent e, (double x, double y)? ring = null)
    {
        var at = Place(e.A, e.B);
        switch (e.Name)
        {
            case "armed":
                Learnt("point");
                armed = true;
                overlay.Point(at, holds: false);
                if (IsOn && settings.HandVoice) { Prepare(); ears.Begin(); }
                break;
            case "moved":
                pointer = at;
                overlay.Point(ring is { } r ? Pulled(r) : at, holds: false);
                if (holding is null) (isHeld, held) = (false, null);
                if (OnlyTries || Now - lookedAt <= 0.07) break;
                lookedAt = Now;
                targets.Look(at, found => thread.BeginInvoke(DispatcherPriority.Input, () =>
                {
                    if (!armed || holding is not null || isHeld) return;
                    var box = found?.Frame is { } f ? new JsonArray(f.Left / Scale, f.Top / Scale, f.Width / Scale, f.Height / Scale) : null;
                    if ((bool?)line.Ask("look", new() { ["box"] = box, ["x"] = pointer.X / Scale, ["y"] = pointer.Y / Scale, ["at"] = Now })?["takes"] == true) current = found;
                    currentAt = Now;
                    if (current is { } on) { var mark = on.Target.Json(); (mark["key"], mark["at"]) = (targets.Mark(on), Now); line.Tell("mark", mark); }
                    overlay.Glow(current?.Frame, current?.Target.Name ?? "");
                }));
                break;
            case "pinched":
                overlay.Point(at, holds: true);
                (isHeld, held, holding) = (false, null, null);
                var mine = ++pinches;
                if (OnlyTries) break;
                // What glows is what he means. Without that it is looked at once more, exactly there.
                if (current is { Frame: { } seen } && Now - currentAt < 0.4 && HandTargets.Away(seen, at) <= 22 * Scale) { (isHeld, held) = (true, current); break; }
                targets.Look(at, found => thread.BeginInvoke(DispatcherPriority.Input, () =>
                {
                    if (!armed || mine != pinches) return;
                    (isHeld, held) = (true, found);
                    overlay.Glow(found?.Frame, found?.Target.Name ?? "");
                    var waits = holding;
                    holding = null;
                    waits?.Invoke();
                }), matters: true);
                break;
            case "click":
                Note("click", "click");
                overlay.Point(at, holds: false);
                if (OnlyTries) break;
                void Press()
                {
                    if (!IsOn || rests.Count > 0) return;
                    var to = held?.Frame is { } f ? HandTargets.Press(f, at) : at;
                    (isHeld, held) = (false, null);
                    Do(() => HandActs.Click(to));
                }
                if (isHeld) { Press(); break; }
                holding = Press;
                // A program that answers late has changed by then: better no click.
                var waited = pinches;
                _ = Task.Delay(500).ContinueWith(_ => thread.BeginInvoke(() => { if (waited == pinches && holding is not null) { holding = null; pinches++; } }), TaskScheduler.Default);
                break;
            case "grabbed": Note("drag", "drag"); Grab(at); break;
            case "dragged": overlay.Point(at, holds: true); Carry(at); break;
            case "dropped":
                var landed = Carry(at, drops: true);
                (isHeld, held, holding, current) = (false, null, null, null);
                line.Tell("free");
                overlay.Point(at, holds: false);
                if (landed || OnlyTries) overlay.Say(L("Left here", "سيبتها هنا"), "palm", 1.4);
                break;
            case "dragLost":
                holding = null;
                if (carried is { } load) { LetFall(); if (load.IsDown) overlay.Say(L("Your hand was gone, so I put it back", "إيدك اختفت، فرجّعتها مكانها"), "back", 3); }
                break;
            case "menu":
                if (!armed) break;
                Note("menu", "menu");
                if (OnlyTries) { overlay.Say(L("Two fingers: this opens the menu of choices", "صباعين: كده تفتح قايمة الاختيارات"), "menu"); break; }
                var spot = current?.Frame is { } around && HandTargets.Away(around, at) <= 22 * Scale ? HandTargets.Press(around, at) : at;
                Do(() => HandActs.Click(spot, right: true));
                break;
            case "zoom":
                // Only where these keys make things larger.
                if (!OnlyTries && !grows.Contains(Apps.Of(Native.GetForegroundWindow()).Bundle)) { if (!zooms) { zooms = true; overlay.Say(L("This app can't be zoomed by hand", "البرنامج ده ما بيكبرش بالإيد"), "larger"); } break; }
                if (!zooms) { zooms = true; Note("zoom", "zoom"); }
                grown += Math.Log(Math.Max(0.01, e.A));
                for (var step = Math.Log(1.16); Math.Abs(grown) >= step;)
                {
                    var isLarger = grown > 0;
                    grown -= isLarger ? step : -step;
                    overlay.Say(isLarger ? L("Zooming in", "بكبّر") : L("Zooming out", "بصغّر"), isLarger ? "larger" : "smaller", 1);
                    if (!OnlyTries) Do(() => HandActs.Press((ushort)(isLarger ? 0xBB : 0xBD), control: true));
                }
                break;
            case "zoomEnded": (grown, zooms) = (0, false); break;
            case "yes" or "no":
                if (!OnlyTries && question.Length == 0) break;
                Note("thumb", "thumb");
                Answer(e.Name == "yes", withHead: false);
                break;
            case "swipe":
                // The hand that stopped him goes away: it closes no card and turns no slide. HandCore can't always know that it did.
                if (Now - stoppedAt < 3) break;
                Learnt("swipe"); Pushed((int)e.A);
                break;
            case "flick": Note("flick", "flick"); TurnPage((int)e.A); break;
            case "maximize" or "minimize": Note(e.Name, e.Name); MoveWindow(e.Name == "maximize"); break;
            case "listen":
                Note("listen", "ear");
                if (OnlyTries) { overlay.Say(L("Hand beside your ear: this makes Chef listen", "إيد جنب الودن: كده شيف يسمعك"), "ear"); break; }
                if (link.Listen()) overlay.Say(L("Chef opens the microphone. Tell him", "شيف بيفتح المايك. قول له"), "ear", 3);
                break;
            case "scroll":
                var over = Place(e.C, e.D);
                if (!scrolls) { scrolls = true; Note("scroll", "scroll"); overlay.Glow(null, ""); if (!OnlyTries) Do(() => { HandActs.Move(over); HandActs.ScrollBegins(); }); }
                if (!OnlyTries) Do(() => HandActs.Scroll(e.A, e.B));
                break;
            case "scrollEnded": (scrolls, isHeld, held) = (false, false, null); break;
            case "disarmed":
                overlay.Away(); line.Tell("free");
                pinches++;
                (current, armed, isHeld, held, holding) = (null, false, false, null, null);
                ears.Close();
                break;
            case "stop":
                Learnt("palm");
                targets.CallOff();
                ears.Drop(); // also what he was just saying
                if (OnlyTries) { overlay.Say(L("Palm: this stops Chef", "كف: كده شيف يقف"), "palm"); break; }
                // An open hand with nothing to stop is only an open hand.
                if (!link.Now().CanStop) break;
                Note("stop", "palm");
                link.Stop();
                stoppedAt = Now;
                overlay.Say(L("Chef is stopped", "وقّفت شيف"), "palm");
                break;
            case "hush":
                Note("hush", "lips");
                if (OnlyTries) { overlay.Say(L("Shh: this turns the sound off", "ششش: كده الصوت يتقفل"), "mute"); break; }
                Do(() =>
                {
                    var isQuiet = HandActs.Hush();
                    thread.BeginInvoke(() => overlay.Say(isQuiet switch
                    {
                        true => L("The sound is off. Repeat it to turn it on", "الصوت مقفول. كرّرها يرجع"), false => L("The sound is on again", "الصوت رجع"),
                        _ => L("This speaker can't be turned off from here", "السماعة دي ما بتتقفلش من هنا"),
                    }, isQuiet switch { true => "mute", false => "sound", _ => "warning" }));
                });
                break;
        }
    }

    private static readonly HashSet<string> grows = ["win.msedge", "win.chrome", "win.firefox", "win.brave", "win.opera", "win.vivaldi", "win.arc", "win.chatgpt atlas", "win.photos", "win.microsoft.photos", "win.maps", "win.code", "win.slack", "win.ms-teams", "win.claude", "win.acrobat", "win.acrord32", "win.sumatrapdf"];
    /// Ctrl+W closes a page there, and not all of them.
    private static readonly HashSet<string> tabbed = ["win.msedge", "win.chrome", "win.firefox", "win.brave", "win.opera", "win.vivaldi", "win.arc", "win.chatgpt atlas", Terminal, "win.explorer", "win.notepad"];
    private const string Terminal = "win.windowsterminal"; // there Ctrl+W is the shell's, and deletes a word

    public void Wrong()
    {
        if (diary.Last is not { } last) { overlay.Say(L("No gesture yet", "لسه مفيش إشارة"), "palm"); return; }
        diary.Add("wrong");
        var name = last switch
        {
            "click" => L("a click", "ضغطة"), "scroll" => L("scrolling", "تمرير"), "stop" => L("the palm", "كف"), "hush" => L("the sound", "سكوت"), "said" => L("words", "كلام"), "drag" => L("carrying", "مسك ونقل"), "menu" => L("two fingers", "صباعين"),
            "zoom" => L("zoom", "تكبير"), "thumb" => L("a thumb", "إبهام"), "listen" => L("the hand beside your ear", "إيد جنب الودن"), "flick" => L("a push", "زقة لفوق أو لتحت"), "maximize" => L("the larger window", "تكبير الشباك"), "minimize" => L("the window put away", "تنزيل الشباك"), _ => last,
        };
        overlay.Say(L($"Noted as wrong: {name}", $"اتسجلت غلط: {name}"), "wrong");
        Changed?.Invoke();
    }

    // What is said while pointing

    /// Only words that point ("ده", "هنا") make it a task: other talk in the room is none.
    internal void Heard(string text, double to, JsonObject meant)
    {
        if (!IsOn || !settings.HandVoice || rests.Count > 0 || to <= ears.DroppedAt) return;
        var quick = (string?)meant["quick"];
        var words = meant["words"]?.AsArray().Select(w => (word: (string)w!["word"]!, found: (int?)w["key"] is { } key ? targets.Of(key) : null)).ToList() ?? [];
        // For this app alone, also while Chef listens.
        if (quick == "handsOff") { diary.Add("said"); Turn(false); return; }
        chef = link.Now();
        // He listens himself: then the same words would be done twice.
        if (chef.Listens == "awake" || chef.Listens == "name" && (text.Contains("شيف") || text.Contains("chef", StringComparison.OrdinalIgnoreCase))) { HandDiary.Note("said", "Chef hears it himself"); return; }
        if (quick == "scroll" && Quickly(quick, (int?)meant["way"] ?? 1, text, null)) return;
        if (words.Count == 0)
        {
            HandDiary.Note("said", "no word that points");
            // What was heard is shown, so that he knows what is missing. A longer talk in the room is none of his business.
            if (text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length <= 5) overlay.Say(L($"I heard “{text}”. Say “this” or “here” while you point", $"سمعت «{text}». قول «ده» أو «هنا» وإنت بتشاور"), "ear", 3.5);
            return;
        }
        if (words.Any(w => w.found is null))
        {
            HandDiary.Note("said", "nothing under the finger");
            var some = text.Length > 40 ? text[..40] : text;
            overlay.Say(L($"I heard “{some}”, but find nothing under your finger", $"سمعت «{some}»، بس مش لاقي حاجة تحت صباعك"), "ask", 3.5);
            return;
        }
        if (quick is not null && words.Count == 1 && Quickly(quick, 0, text, words[0].found, words[0].word)) return;
        // "This" is never one of the three small buttons of a window, but the window.
        GiveChef(text, [.. words.Select(w => (w.word, w.found!.Target.Kind == HandTargets.WindowButton ? w.found.Target with { Kind = "place", Name = "", Y = w.found.Target.Y + 60 } : w.found.Target))]);
    }

    /// Returns whether it was a quick command and is dealt with here.
    private bool Quickly(string quick, int way, string text, HandFound? found, string word = "ده")
    {
        var clock = Stopwatch.StartNew();
        void Say(string what, string sign = "done") { overlay.Say(what, sign, 1.8); diary.Add("said"); Changed?.Invoke(); HandDiary.Note("said", "done at once", ("ms", $"{clock.ElapsedMilliseconds}")); }
        if (carried is not null) { overlay.Say(L("Let go of what you hold first", "سيب اللي في إيدك الأول"), "hand"); return true; }
        if (quick == "scroll")
        {
            if (!armed) return false;
            var (at, height) = (pointer, Native.MonitorRect(Native.MonitorFromPoint(pointer, 2)).Height / Scale);
            Do(() => HandActs.Page(way, at, height));
            Say(way > 0 ? L("Scrolled down", "نزلت") : L("Scrolled up", "طلعت"), way > 0 ? "down" : "up");
            return true;
        }
        if (found is null || Native.Pid(found.Window) == Environment.ProcessId) return false;
        var target = found.Target;
        var name = target.Name.Length == 0 ? target.App : target.Name.Length > 36 ? target.Name[..36] : target.Name;
        void OrChef() => GiveChef(text, [(word, target)]);
        void Then(Action act) => thread.BeginInvoke(act);
        switch (quick)
        {
            case "open" or "press":
                var isFile = found.Bundle == "win.explorer" && target.Kind is "item" or "row" or "picture";
                if (found.Element is null || target.Kind == HandTargets.WindowButton || found.HasNoName || !isFile && (bool?)line.Ask("risky", new() { ["name"] = target.Name })?["risky"] != false) return false;
                if (quick == "open" && found.Bundle != "win.explorer" && target.Kind is "text" or "field" or "place" or "checkbox") return false;
                targets.Act(_ => targets.Press(found, opens: quick == "open"), ok => Then(() => { if (ok) Say(quick == "open" ? L($"Opened {name}", $"فتحت {name}") : L($"Clicked {name}", $"دوست على {name}")); else OrChef(); }));
                return true;
            case "closeWindow" or "minimize":
                if (target.Kind is "taskbar icon" or "menu item" or "menu" or "menu button" or "button" or "checkbox" or "tab or choice") return false;
                var (asks, isSure) = (false, true);
                targets.Act(isWanted =>
                {
                    var window = HandTargets.WindowOf(found);
                    if (window == 0 || Apps.IsShell(window)) return false;
                    if (quick == "minimize") return HandTargets.Minimize(window);
                    // A browser: the page, not all of them. Whether it went shows in the title. A page or a program that runs may ask first.
                    if (tabbed.Contains(found.Bundle))
                    {
                        var before = Native.Text(window);
                        Apps.Activate(window);
                        Thread.Sleep(200);
                        if (!isWanted() || Native.GetForegroundWindow() != window) return false;
                        HandActs.Press(0x57, control: true, shift: found.Bundle == Terminal);
                        var how = HandTargets.IsGone(window, 700, () => Native.Text(window) != before);
                        (asks, isSure) = (how == WindowClosed.Asks, how != WindowClosed.No);
                        return true;
                    }
                    Native.PostMessage(window, 0x10, 0, 0);
                    var gone = HandTargets.IsGone(window, 1400);
                    asks = gone == WindowClosed.Asks;
                    return gone != WindowClosed.No;
                }, ok => Then(() =>
                {
                    if (!ok) { OrChef(); return; }
                    Say(quick == "minimize" ? L("The window is down", "نزّلت الشباك") : asks ? L("The app asks you before it closes", "البرنامج بيسألك الأول قبل ما يقفل") : isSure ? L("Closed", "قفلتها") : L("I asked it to close. Have a look", "طلبت قفلها. بص عليها"));
                }));
                return true;
            default: return false;
        }
    }

    private void GiveChef(string text, List<(string word, HandTarget target)> found)
    {
        diary.Add("said");
        var name = found[0].target.Name.Length == 0 ? found[0].target.App : found[0].target.Name;
        if (name.Length > 40) name = name[..40];
        overlay.Say(L($"“{text}”, that is {name}", $"«{text}»، يعني {name}"), "voice", 3.5);
        var task = (string?)line.Ask("task", new() { ["text"] = text, ["words"] = new JsonArray([.. found.Select(f => (JsonNode)f.target.Json(f.word))]) })?["text"] ?? text;
        var isTaken = link.Submit(task);
        HandDiary.Note("said", "to Chef: " + (isTaken ? "done" : "busy"));
        if (!isTaken) overlay.Say(L("Chef is still busy with something else", "شيف لسه شغال على حاجة تانية"), "clock", 3);
        Changed?.Invoke();
    }
}
