using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Xunit;

namespace ChefDriver.Tests;

/// The hand in front of the camera, without a camera: what is sent to Windows is caught, and pictures come from files.
public class HandTests
{
    private sealed class FakeCamera : IHandCamera
    {
        public Action<HandFrame, double> Took { get; set; } = (_, _) => { };
        public Action Ended { get; set; } = () => { };
        public CameraTrouble? Trouble;
        public bool IsOn;
        /// How long it takes to go off.
        public int Slow;
        public bool IsAlone { get; init; }
        public Room? Room;
        /// Another one was still on when this one began.
        public bool WasTwo;
        public Task Start() { if (Trouble is { } t) throw new CameraException(t); WasTwo = Room?.Cameras.Any(c => c != this && c.IsOn) == true; IsOn = true; return Task.CompletedTask; }
        public void Dispose() { Thread.Sleep(Slow); IsOn = false; }
    }

    private sealed class Room
    {
        public readonly List<FakeCamera> Cameras = [];
        public CameraTrouble? Trouble;
        public bool IsAlone;
        public HandLink.State Chef = new();
        public readonly List<string> Did = [];
        public bool Takes = true;
        public FakeCamera? On => Cameras.LastOrDefault(c => c.IsOn);
    }

    private static string Part => HandLine.Find() ?? throw new InvalidOperationException("chef-hands.exe isn't built: swift build --product chef-hands, and CHEF_HANDS says where it is");

    private static HandControl Rehearse(Room room, SettingsStore settings) => new(settings, new HandLink
    {
        Now = () => room.Chef, Stop = () => room.Did.Add("stop"), Answer = (yes, id) => { room.Did.Add($"{(yes ? "yes" : "no")} {id}"); return room.Takes; }, Submit = t => { room.Did.Add("task " + t); return room.Takes; },
        Listen = () => { room.Did.Add("listen"); return true; }, CloseCard = () => { room.Did.Add("card"); return true; }, ShowPage = () => room.Did.Add("page"),
    }, Part, () => { var one = new FakeCamera { Trouble = room.Trouble, IsAlone = room.IsAlone, Room = room }; room.Cameras.Add(one); return one; }, _ => Task.FromResult<string?>(""), isRehearsal: true);

    /// A camera waits for the models, and they take longer the first time on a PC that has other things to do.
    private static void Until(Func<bool> isSo) { for (var i = 0; i < 100 && !isSo(); i++) LookTests.Pump(50); }

    private static void Pressed(HashSet<int> down, Native.INPUT i)
    {
        if (i.type == 1) { if ((i.u.ki.dwFlags & 2) == 0) down.Add(i.u.ki.wVk); else down.Remove(i.u.ki.wVk); }
        foreach (var (key, on, off) in new[] { (1, 2u, 4u), (2, 8u, 16u) }) if (i.type == 0) { if ((i.u.mi.dwFlags & on) != 0) down.Add(key); if ((i.u.mi.dwFlags & off) != 0) down.Remove(key); }
    }

    internal static HandControl Rehearsal(out List<string> did, SettingsStore settings) { var room = new Room(); did = room.Did; return Rehearse(room, settings); }

    /// On the thread of the windows, with everything caught that would go to Windows.
    private static void With(Action<Room, HandControl, SettingsStore, List<Native.INPUT>> test)
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-hand-tests-" + Environment.ProcessId));
        if (Directory.Exists(HandDiary.Folder)) Directory.Delete(HandDiary.Folder, true);
        LookTests.OnScreenThread(() =>
        {
            var sent = new List<Native.INPUT>();
            HandControl.Patience = TimeSpan.FromMilliseconds(150);
            // The buttons and keys as Windows would have them.
            var down = new HashSet<int>();
            HandActs.IsDown = key => { lock (sent) return down.Contains(key); };
            HandActs.Instead = all => { lock (sent) { sent.AddRange(all); foreach (var i in all) Pressed(down, i); } };
            var (room, settings) = (new Room(), new SettingsStore { ReduceMotion = true });
            var hand = Rehearse(room, settings);
            try { test(room, hand, settings, sent); }
            finally { hand.Dispose(); (HandActs.Instead, HandActs.IsDown) = (null, HandActs.Really); }
        });
    }

    private static HandSight Sight(params HandEvent[] events) => new() { Hand = new (double, double)?[21], Shape = "palm", Width = 16 / 9.0, Events = [.. events], IsArmed = events.Any(e => e.Name is "armed" or "moved" or "pinched" or "click" or "grabbed" or "dragged" or "menu") };

    // The camera

    [Fact]
    public void TheCameraIsOnOnlyWhileItIsUsed() => With((room, hand, _, sent) =>
    {
        LookTests.Pump(50);
        Assert.Empty(room.Cameras); // switched off until somebody switches it on
        hand.Turn(true);
        Until(() => room.On is not null);
        Assert.True(hand.IsOn && room.On is not null);
        hand.Rest("lock", true); // the password screen, sleep, a dark display
        LookTests.Pump(50);
        Assert.Null(room.On);
        hand.Rest("screen", true);
        hand.Rest("lock", false);
        LookTests.Pump(50);
        Assert.Null(room.On); // each reason ends by itself
        hand.Rest("screen", false);
        Until(() => room.On is not null);
        Assert.True(hand.IsOn && room.On is not null);
        hand.Turn(false);
        LookTests.Pump(50);
        Assert.Null(room.On);
        // The page: only while it is tried, and off as soon as the page goes.
        hand.PageIsSeen(true, isThere: true);
        Assert.Null(room.On);
        hand.Practise(true);
        Until(() => room.On is not null);
        Assert.True(hand.Practises && !hand.IsOn && room.On is not null);
        hand.PageIsSeen(false, isThere: false);
        LookTests.Pump(50);
        Assert.Null(room.On);
        Assert.Empty(sent);
    });

    [Fact]
    public void WhatIsWrongWithTheCameraIsSaid() => With((room, hand, _, _) =>
    {
        foreach (var (trouble, words, helps) in new[] { (CameraTrouble.NotAllowed, "may not use the camera", true), (CameraTrouble.None, "find no camera", false), (CameraTrouble.Taken, "Another app holds the camera", false) })
        {
            room.Trouble = trouble;
            hand.Turn(true);
            LookTests.Pump(200);
            Assert.False(hand.IsOn); // it doesn't look as if it worked
            Assert.Contains(words, hand.Trouble);
            Assert.Equal(helps, hand.Help is not null);
        }
        Assert.Contains("page", room.Did); // the page of the hand opens, where it stands
        room.Trouble = null;
        hand.Turn(true);
        LookTests.Pump(200);
        Assert.True(hand.IsOn && hand.Trouble is null);
        // It ends by itself: a cable, or another program. Once it comes back alone.
        room.Did.Clear();
        room.On!.Ended();
        Until(() => room.On is not null);
        Assert.True(hand.IsOn && room.On is not null);
        room.On!.Ended();
        LookTests.Pump(100);
        Assert.False(hand.IsOn);
        Assert.Contains("camera stopped", hand.Trouble);
        Assert.Contains("camera stopped", hand.Said);
        Assert.Empty(room.Did); // he works in another program by now: no window comes up over it
    });

    /// After sleep a camera on a cable is there a few seconds later than the rest.
    [Theory]
    [InlineData(CameraTrouble.None)]
    [InlineData(CameraTrouble.Taken)]
    public void AfterSleepTheCameraMayBeLate(object trouble) => With((room, hand, _, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(200);
        hand.Rest("sleep", true);
        LookTests.Pump(50);
        room.Trouble = (CameraTrouble)trouble;
        hand.Rest("sleep", false);
        LookTests.Pump(100);
        Assert.True(hand.IsOn && hand.Trouble is null);
        room.Trouble = null;
        Until(() => room.On is not null);
        Assert.True(hand.IsOn && room.On is not null);
        // One that never comes: three times, and then it is off and says so, without a window of its own.
        hand.Rest("sleep", true);
        room.Trouble = (CameraTrouble)trouble;
        var before = room.Cameras.Count;
        hand.Rest("sleep", false);
        LookTests.Pump(900);
        Assert.Equal(before + 3, room.Cameras.Count);
        Assert.False(hand.IsOn);
        Assert.NotEmpty(hand.Said);
        Assert.Empty(room.Did);
    });

    /// A camera takes a moment to go off, and what was said to `chef-hands` too: the windows wait for neither.
    [Fact]
    public void TheWindowsWaitForNoCamera() => With((room, hand, _, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(200);
        room.On!.Slow = 900;
        var clock = Stopwatch.StartNew();
        hand.Turn(false);
        hand.Turn(true);
        Assert.True(clock.ElapsedMilliseconds < 400, $"{clock.ElapsedMilliseconds} ms");
        Until(() => room.Cameras[^1].IsOn);
        Assert.True(room.Cameras[^1].IsOn && !room.Cameras[^2].IsOn && !room.Cameras[^1].WasTwo); // the next one waits until the first has let go
    });

    /// The first line may take long, the others may not.
    [Fact]
    public void TheFirstAnswerMayTakeLonger()
    {
        var script = Path.Combine(Path.GetTempPath(), $"chef-slow-{Environment.ProcessId}.cmd");
        File.WriteAllText(script, "@ping -n 5 127.0.0.1 >nul\r\n@echo {\"id\":1,\"risky\":true}\r\n@ping -n 4 127.0.0.1 >nul\r\n");
        try
        {
            using var line = new HandLine(script);
            Assert.True((bool?)line.Ask("risky")?["risky"]);
            Assert.Null(line.Ask("risky"));
        }
        finally { try { File.Delete(script); } catch (IOException) { } }
    }

    /// The page is looked at no more once its window is put down.
    [Fact]
    public void NothingIsTriedBehindAMinimizedWindow() => With((room, hand, settings, _) =>
    {
        var page = new HandPage(hand, settings, (_, rows) => { var all = new StackPanel(); foreach (var row in rows.OfType<FrameworkElement>()) all.Children.Add(row); return all; }, _ => { });
        var window = new Window { Content = page, Left = -20000, Width = 700, Height = 600, ShowInTaskbar = false, ShowActivated = false, WindowStartupLocation = WindowStartupLocation.Manual };
        window.Show();
        room.IsAlone = true;
        hand.Practise(true);
        LookTests.Pump(300);
        Assert.NotNull(room.On);
        Assert.True(hand.HasCameraAlone);
        window.WindowState = WindowState.Minimized;
        LookTests.Pump(200);
        Assert.True(!hand.Practises && room.On is null);
        window.WindowState = WindowState.Normal;
        LookTests.Pump(100);
        Assert.Null(room.On); // it doesn't go on by itself
        page.Leave();
        window.Close();
    });

    [Theory]
    [InlineData(1280, 720, 30, true)]
    [InlineData(640, 480, 30, true)]
    [InlineData(1920, 1080, 25, true)]
    [InlineData(320, 240, 30, false)]
    [InlineData(1920, 1080, 5, false)]
    [InlineData(640, 480, 0, false)]
    public void ASharedCameraHasToBeGoodEnough(uint width, uint height, double rate, bool isEnough) => Assert.Equal(isEnough, HandCamera.IsEnough(width, height, rate));

    // Whose mouse it is

    private static InputWatcher Watcher(List<string> did) => new() { TookOver = () => { lock (did) did.Add("took"); }, Idle = () => { lock (did) did.Add("idle"); }, DoubleEscape = () => { lock (did) did.Add("escape"); } };

    /// The hand is the user's own mouse: Chef waits for it. But it doesn't stop itself, and its Escape isn't his.
    [Fact]
    public void ChefWaitsForTheHandToo()
    {
        List<string> did = [];
        var watcher = Watcher(did);
        watcher.Moused(0x201, 10, 10, isInjected: true, HandActs.Mark);
        for (var i = 0; i < 2; i++) watcher.Keyed(0x1B, isInjected: true, HandActs.Mark);
        Thread.Sleep(100);
        lock (did) Assert.Equal(["took"], did);
        Assert.False(watcher.InUse);
        Assert.True(watcher.Untouched < 5000 && watcher.Unpressed < 5000); // in the background he leaves the pointer alone meanwhile
        Thread.Sleep(1700);
        lock (did) Assert.Equal(["took", "idle"], did);
    }

    /// While Chef himself clicks, a hand in the air would only come in between. Other programs that send keys are nobody.
    [Fact]
    public void TheHandWaitsForChefsMouse()
    {
        List<string> did = [];
        var watcher = Watcher(did);
        watcher.Moused(0x201, 10, 10, isInjected: true, 0);
        Assert.False(watcher.InUse);
        watcher.Moused(0x201, 10, 10, isInjected: true, Native.InputTag);
        Assert.True(watcher.InUse);
        Thread.Sleep(800);
        Assert.False(watcher.InUse);
        watcher.Moused(0x201, 10, 10, isInjected: false, 0);
        Assert.True(watcher.InUse);
        Thread.Sleep(100);
        lock (did) Assert.Equal(["took"], did);
    }

    /// Whatever goes wrong while other programs are asked, the app goes on. And nothing is asked before the hand is used.
    [Fact]
    public void AProgramThatAnswersNonsenseEndsNothing()
    {
        using var targets = new HandTargets();
        Assert.False(targets.IsAsked);
        foreach (var e in new Exception[] { new NotImplementedException(), new ArgumentException(), new ArithmeticException(), new NullReferenceException(), new InvalidCastException(), new System.ComponentModel.Win32Exception() }) targets.Move(() => throw e);
        using var done = new ManualResetEventSlim();
        targets.Move(done.Set);
        Assert.True(done.Wait(5000));
        Assert.True(targets.IsAsked);
    }

    /// The PC is locked in the middle of a drag, or Windows asks for permission: it takes nothing then, and the button would stay down.
    [Fact]
    public void NoButtonStaysDown() => With((_, hand, _, sent) =>
    {
        hand.Turn(true);
        LookTests.Pump(200);
        HandActs.Take(new() { X = 5, Y = 5 });
        Assert.True(HandActs.HoldsSomething);
        HandActs.Refused = true;
        try
        {
            HandActs.Drop(new() { X = 9, Y = 9 });
            LookTests.Pump(700);
            Assert.True(HandActs.HoldsSomething);
        }
        finally { HandActs.Refused = false; }
        lock (sent) sent.Clear();
        LookTests.Pump(900);
        Assert.False(HandActs.HoldsSomething);
        lock (sent)
        {
            // Escape first, so that nothing lands where the pointer is by now.
            Assert.Equal(0x1B, sent[0].u.ki.wVk);
            Assert.Equal(1, sent.Count(s => s.type == 0 && s.u.mi.dwFlags == 0x0004));
        }
        LookTests.Pump(700);
        lock (sent) Assert.Equal(3, sent.Count);
    });

    /// The user pressed and let go of the button himself meanwhile: it is up, and nothing is sent.
    [Fact]
    public void AButtonThatIsUpIsLeftAlone() => With((_, hand, _, sent) =>
    {
        HandActs.Take(new() { X = 5, Y = 5 });
        HandActs.Refused = true;
        try { HandActs.Drop(new() { X = 9, Y = 9 }); } finally { HandActs.Refused = false; }
        lock (sent) sent.Clear();
        // The lock screen: nobody can tell, so it is remembered.
        HandActs.IsDown = _ => null;
        HandActs.Release();
        Assert.True(HandActs.HoldsSomething);
        HandActs.IsDown = _ => false;
        HandActs.Release();
        Assert.False(HandActs.HoldsSomething);
        LookTests.Pump(700);
        lock (sent) Assert.Empty(sent);
    });

    /// Windows says that it took it, and the button is down all the same.
    [Fact]
    public void AButtonIsLetGoOfUntilItIsUp() => With((_, hand, _, sent) =>
    {
        HandActs.Take(new() { X = 5, Y = 5 });
        HandActs.IsDown = _ => true;
        HandActs.Release();
        Assert.True(HandActs.HoldsSomething);
        var asked = 0;
        HandActs.IsDown = _ => ++asked == 1;
        lock (sent) sent.Clear();
        HandActs.Release();
        Assert.False(HandActs.HoldsSomething);
        lock (sent) Assert.Equal(1, sent.Count(s => s.type == 0 && s.u.mi.dwFlags == 0x0004));
    });

    /// A task that begins while the user still has the mouse: whoever was told to wait is told to go on.
    [Fact]
    public void ANewTaskDoesntWaitForGood()
    {
        List<string> did = [];
        var watcher = Watcher(did);
        watcher.Renew();
        Thread.Sleep(150);
        lock (did) Assert.Empty(did);
        watcher.Moused(0x201, 10, 10, isInjected: false, 0);
        watcher.Renew();
        Thread.Sleep(250);
        lock (did) Assert.Equal(["idle", "took"], did.Order());
        Thread.Sleep(1600);
        lock (did) Assert.Equal(2, did.Count); // and only once
    }

    /// The hand that stopped Chef goes away sideways: that is no push.
    [Fact]
    public void TheHandThatStoppedChefClosesNoCard() => With((room, hand, _, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(200);
        room.Chef = new(IsBusy: true);
        hand.See(Sight(new HandEvent("stop")));
        room.Chef = new();
        hand.See(Sight(new HandEvent("swipe", 1)));
        Assert.Equal(["stop"], room.Did);
        LookTests.Pump(3100);
        hand.See(Sight(new HandEvent("swipe", 1)));
        Assert.Equal(["stop", "card"], room.Did);
    });

    /// Chef Driver is closed while a camera is still waited for: it is asked for no more.
    [Fact]
    public void NoCameraComesAfterTheEnd() => With((room, hand, _, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(200);
        hand.Rest("sleep", true);
        room.Trouble = CameraTrouble.None;
        hand.Rest("sleep", false);
        LookTests.Pump(60);
        var before = room.Cameras.Count;
        room.Trouble = null;
        hand.Dispose();
        LookTests.Pump(500);
        Assert.Equal(before, room.Cameras.Count);
    });

    /// In a terminal Ctrl+W belongs to the shell: a tab is closed with Shift as well.
    [Fact]
    public void KeysGoDownAndUpAgain() => With((_, _, _, sent) =>
    {
        HandActs.Press(0x57, control: true, shift: true);
        lock (sent) Assert.Equal([(0x11, false), (0x10, false), (0x57, false), (0x57, true), (0x10, true), (0x11, true)], sent.Select(s => ((int)s.u.ki.wVk, (s.u.ki.dwFlags & 2) != 0)));
        Assert.False(HandActs.HoldsSomething);
    });

    /// The finger was down again before the microphone was open: then it stays closed.
    [Fact]
    public async Task TheMicrophoneIsNotLeftOpen()
    {
        using var line = new HandLine(Part);
        var opened = 0;
        using var ears = new HandEars(line, _ => Task.FromResult<string?>("")) { Microphone = _ => { opened++; return new FakeCamera(); } };
        ears.Close();
        ears.Open();
        Assert.Equal(0, opened);
        await ears.Begin();
        Assert.Equal(1, opened);
        ears.Drop();
        ears.Open();
        Assert.Equal(1, opened);
    }

    [Fact]
    public void TheDiaryStaysSmall()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-hand-tests-" + Environment.ProcessId));
        Directory.CreateDirectory(HandDiary.Folder);
        var file = Path.Combine(HandDiary.Folder, "diary.jsonl");
        File.WriteAllLines(file, Enumerable.Repeat("{'at':'2020-01-01 10:00:00','what':'click','of':''}", 30_000).Append($"{{'at':'{DateTime.Now:yyyy-MM-dd} 00:00:01','what':'flick','of':''}}").Select(l => l.Replace((char)39, (char)34)));
        Assert.True(new FileInfo(file).Length > HandDiary.Most);
        Assert.Equal(1, new HandDiary().Today["flick"]);
        Assert.True(new FileInfo(file).Length < HandDiary.Most);
        File.Delete(file);
    }

    /// A camera that sends nothing more says no goodbye.
    [Fact]
    public void ACameraWithoutPicturesIsNoticed() => With((room, hand, _, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(4200);
        Assert.Equal(2, room.Cameras.Count); // once more from the beginning, before he is bothered
        LookTests.Pump(3600);
        Assert.False(hand.IsOn);
        Assert.Contains("sends no picture", hand.Trouble);
    });

    // What a gesture does

    [Fact]
    public void NothingIsPressedWhileItIsOnlyTried() => With((room, hand, _, sent) =>
    {
        room.Chef = new(IsBusy: true, Asks: "plan", Id: "1");
        hand.Practise(true);
        LookTests.Pump(300);
        hand.See(Sight(new("armed", 0.5, 0.5), new("moved", 0.5, 0.5), new("pinched", 0.5, 0.5), new("click", 0.5, 0.5)));
        hand.See(Sight(new("grabbed", 0.5, 0.5), new("dragged", 0.6, 0.5), new("dropped", 0.7, 0.5)));
        foreach (var name in new[] { "menu", "stop", "hush", "yes", "no", "listen", "maximize", "minimize" }) hand.See(Sight(new HandEvent(name, 0.5, 0.5)));
        foreach (var way in new[] { 1, -1 }) { hand.See(Sight(new HandEvent("flick", way))); hand.See(Sight(new HandEvent("swipe", way))); }
        hand.See(Sight(new HandEvent("scroll", 0, 0.2, 0.5, 0.5), new HandEvent("scrollEnded")));
        hand.See(Sight(new HandEvent("zoom", 1.5), new HandEvent("zoomEnded")));
        LookTests.Pump(100);
        hand.Settled();
        Assert.Empty(sent);
        Assert.Empty(room.Did);
        Assert.Empty(hand.Today); // and nothing of it is counted
        Assert.Superset(new HashSet<string> { "point", "click", "drag", "menu", "palm", "lips", "thumb", "ear", "maximize", "minimize", "flick", "swipe", "scroll", "zoom" }, hand.Done);
    });

    [Fact]
    public void APalmStopsChefAndNothingElse() => With((room, hand, _, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(300);
        hand.See(Sight(new HandEvent("stop")));
        Assert.Empty(room.Did); // an open hand with nothing to stop is only an open hand
        room.Chef = new(IsBusy: true);
        hand.See(Sight(new HandEvent("stop")));
        room.Chef = new(Speaks: true);
        hand.See(Sight(new HandEvent("stop")));
        Assert.Equal(["stop", "stop"], room.Did);
        Assert.Equal("Chef is stopped", hand.Said);
        Assert.Equal(2, hand.Today["stop"]);
    });

    [Fact]
    public void AGestureNeverApprovesARiskyStep() => With((room, hand, settings, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(300);
        void Yes() => hand.See(Sight(new HandEvent("yes")));
        void No() => hand.See(Sight(new HandEvent("no")));
        Yes(); No();
        hand.See(new HandSight { Nod = true, Width = 1.78 });
        Assert.Empty(room.Did); // nobody asked
        room.Chef = new(IsBusy: true, Asks: "risk", Id: "7");
        LookTests.Pump(400); // it looks at Chef a few times a second
        Yes();
        hand.See(new HandSight { Nod = true, Width = 1.78 });
        Assert.Empty(room.Did);
        Assert.Contains("risky", hand.Said);
        No();
        Assert.Equal(["no 7"], room.Did);
        No(); // the same question isn't answered twice
        Assert.Equal(["no 7"], room.Did);
        room.Chef = new(IsBusy: true, Asks: "value");
        LookTests.Pump(400);
        Yes(); No();
        Assert.Equal(["no 7"], room.Did);
        room.Chef = new(IsBusy: true, Asks: "plan", Id: "8");
        LookTests.Pump(400);
        Yes();
        Assert.Equal(["no 7", "yes 8"], room.Did);
        room.Chef = new(IsBusy: true, Asks: "plan", Id: "9");
        LookTests.Pump(400);
        hand.See(new HandSight { Nod = false, Width = 1.78 }); // a shake of the head
        Assert.Equal("no 9", room.Did[^1]);
        // Not taken: he says so, and the next one counts again.
        (room.Takes, room.Chef) = (false, new(IsBusy: true, Asks: "plan", Id: "10"));
        LookTests.Pump(400);
        Yes();
        Assert.Contains("didn't get the answer", hand.Said);
    });

    [Fact]
    public void AClickCarriesTheMarkOfTheHand() => With((_, hand, _, sent) =>
    {
        hand.Turn(true);
        LookTests.Pump(300);
        hand.See(Sight(new("armed", 0.5, 0.5), new("moved", 0.5, 0.5)));
        hand.See(Sight(new HandEvent("pinched", 0.5, 0.5)));
        LookTests.Pump(400); // what is there is found out first
        hand.See(Sight(new HandEvent("click", 0.5, 0.5)));
        LookTests.Pump(700);
        hand.Settled();
        Assert.Equal([0x8000u | 0x4000 | 1, 2u, 4u], sent.Select(i => i.u.mi.dwFlags));
        Assert.All(sent, i => Assert.Equal(HandActs.Mark, i.u.mi.dwExtraInfo));
        Assert.Equal(1, hand.Today["click"]);
    });

    /// Held and let go in the same place is nothing; a hand that is gone drops nothing by accident.
    [Fact]
    public void AThingThatIsCarriedNeverLandsByAccident() => With((_, hand, _, sent) =>
    {
        hand.Turn(true);
        LookTests.Pump(300);
        void Hold() { hand.See(Sight(new("armed", 0.5, 0.5), new("moved", 0.5, 0.5), new("pinched", 0.5, 0.5))); LookTests.Pump(400); hand.See(Sight(new HandEvent("grabbed", 0.5, 0.5))); LookTests.Pump(100); }
        uint[] Buttons() { hand.Settled(); lock (sent) return [.. sent.Select(i => i.u.mi.dwFlags).Where(f => f is 2 or 4)]; }
        Hold();
        hand.See(Sight(new HandEvent("dropped", 0.5, 0.5)));
        LookTests.Pump(100);
        Assert.Empty(Buttons());
        Hold();
        hand.See(Sight(new HandEvent("dragged", 0.6, 0.6)));
        hand.See(Sight(new HandEvent("dropped", 0.7, 0.6)));
        LookTests.Pump(200);
        Assert.Equal([2u, 4u], Buttons());
        var last = sent.Last(i => i.u.mi.dwFlags == (0x8000 | 0x4000 | 1));
        var screen = Native.MonitorRect(Native.MonitorFromPoint(default, 1));
        sent.Clear();
        Hold();
        hand.See(Sight(new HandEvent("dragged", 0.6, 0.6)));
        LookTests.Pump(100);
        hand.CallOff(); // Esc twice
        LookTests.Pump(300);
        Assert.Equal([2u, 4u], Buttons());
        // It went back to where it was before the button came up.
        var back = sent.Last(i => i.u.mi.dwFlags == (0x8000 | 0x4000 | 1)).u.mi;
        var from = sent.First(i => i.u.mi.dwFlags == (0x8000 | 0x4000 | 1)).u.mi;
        Assert.Equal((from.dx, from.dy), (back.dx, back.dy));
        Assert.True(screen.Width > 0 && last.u.mi.dx != from.dx);
    });

    [Fact]
    public void APushTurnsThePageTheWayItWasChosen() => With((_, hand, settings, sent) =>
    {
        hand.Turn(true);
        LookTests.Pump(300);
        int Wheel() { LookTests.Pump(100); hand.Settled(); lock (sent) { var all = sent.Where(i => i.u.mi.dwFlags == 0x800).Sum(i => unchecked((int)i.u.mi.mouseData)); sent.Clear(); return all; } }
        hand.See(Sight(new HandEvent("flick", 1)));
        Assert.InRange(Wheel(), -1600, -300); // up: the page goes on, most of a view
        hand.See(Sight(new HandEvent("flick", -1)));
        Assert.InRange(Wheel(), 300, 1600);
        settings.HandScrollsBack = true;
        hand.See(Sight(new HandEvent("flick", 1)));
        Assert.InRange(Wheel(), 300, 1600);
    });

    [Fact]
    public void WhoComesBackHearsHowFarChefIs() => With((room, hand, _, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(300);
        hand.See(new HandSight { Back = 20, Width = 1.78 });
        Assert.DoesNotContain("Welcome", hand.Said); // nothing ran
        room.Chef = new(IsBusy: true, Doing: "Get the invoices");
        LookTests.Pump(400);
        hand.See(new HandSight { Back = 20, Width = 1.78 });
        Assert.Equal("Welcome back. Chef is still at: Get the invoices", hand.Said);
        LookTests.Pump(400);
        room.Chef = new();
        LookTests.Pump(400);
        hand.See(new HandSight { Back = 20, Width = 1.78 });
        Assert.Equal("Welcome back. Chef is done: Get the invoices", hand.Said);
    });

    [Fact]
    public void ALateSentenceCountsNoMore() => With((room, hand, settings, _) =>
    {
        settings.HandVoice = true;
        hand.Turn(true);
        LookTests.Pump(300);
        var meant = new JsonObject { ["words"] = new JsonArray(new JsonObject { ["word"] = "ده" }) };
        hand.Heard("افتح ده", HandEars.Now - 5, meant); // from before it was switched on
        Assert.DoesNotContain(room.Did, d => d.StartsWith("task"));
        hand.Heard("لو سمحت يا محمد هات الملف ده بكرة الصبح", HandEars.Now + 1, new JsonObject { ["words"] = new JsonArray() });
        Assert.DoesNotContain(room.Did, d => d.StartsWith("task")); // a longer talk in the room is none of his business
        hand.Heard("this", HandEars.Now + 1, meant);
        Assert.Contains("find nothing under your finger", hand.Said);
        room.Chef = new(Listens: "awake");
        hand.Heard("open this", HandEars.Now + 1, meant);
        Assert.DoesNotContain(room.Did, d => d.StartsWith("task")); // he hears it himself
        room.Chef = new();
        hand.Heard("وقف إشارات الإيد", HandEars.Now + 1, new JsonObject { ["quick"] = "handsOff", ["words"] = new JsonArray() });
        Assert.False(hand.IsOn);
    });

    // What is sent to Windows

    private static List<Native.INPUT> Sent(Action act)
    {
        var sent = new List<Native.INPUT>();
        HandActs.Instead = sent.AddRange;
        try { act(); } finally { HandActs.Instead = null; }
        return sent;
    }

    [Fact]
    public void SmallScrollsAddUpAndKeysComeInPairs()
    {
        var slow = Sent(() => { HandActs.ScrollBegins(); for (var i = 0; i < 100; i++) HandActs.Scroll(0, 0.005); });
        Assert.All(slow, i => Assert.True(Math.Abs(unchecked((int)i.u.mi.mouseData)) >= 12));
        Assert.InRange(slow.Sum(i => unchecked((int)i.u.mi.mouseData)), 240, 252); // 0.5 of a hand, and nothing lost on the way
        var close = Sent(() => HandActs.Press(0x57, control: true));
        Assert.Equal([(0x11, 0u), (0x57, 0u), (0x57, 2u), (0x11, 2u)], close.Select(i => ((int)i.u.ki.wVk, i.u.ki.dwFlags)));
        Assert.All(close, i => Assert.Equal(HandActs.Mark, i.u.ki.dwExtraInfo));
        // A file: Escape first, so that it lands nowhere.
        var file = Sent(() => HandActs.LetFall(new() { X = 500, Y = 500 }, new() { X = 100, Y = 100 }, isFile: true));
        Assert.Equal([1u, 1u, 0u], file.Select(i => i.type));
        Assert.Equal((0x1B, 4u), ((int)file[0].u.ki.wVk, file[2].u.mi.dwFlags));
    }

    [DllImport("user32.dll")] private static extern nint SetMessageExtraInfo(nint info);

    /// The button to go on with a risky step takes the mouse, and no finger in the air; the plan takes both.
    [Theory]
    [InlineData("calm")]
    [InlineData("classic")]
    public void APinchOnARiskyButtonDoesNothing(string style)
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-hand-tests-" + Environment.ProcessId));
        LookTests.OnScreenThread(() =>
        {
            static IEnumerable<DependencyObject> All(DependencyObject o) => Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).Select(i => VisualTreeHelper.GetChild(o, i)).SelectMany(c => All(c).Prepend(c));
            var before = Application.Current.Windows.Count;
            var refused = 0;
            var bar = Front.Make(new SettingsStore { Style = style, ReduceMotion = true });
            bar.RefusesHand = () => refused++;
            void Press(string name, bool byHand)
            {
                LookTests.Pump(100);
                var button = Application.Current.Windows.Cast<Window>().Skip(before).SelectMany(All).OfType<Button>().Last(b => b.IsVisible && AutomationProperties.GetName(b) == name);
                SetMessageExtraInfo(byHand ? HandActs.Mark : 0); // as with the message that a click comes in
                button.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
                SetMessageExtraInfo(0);
            }
            var risky = bar.Ask("Delete “old.zip”?");
            Press("Continue", byHand: true);
            Assert.True(refused == 1 && !risky.IsCompleted);
            Press("Continue", byHand: false);
            Assert.True(risky.Result && refused == 1);
            bar.Busy(true);
            bar.Steps(new([("Open", false), ("Collect", false)], 0, "", false, ""));
            var plan = bar.Ask(Front.PlanQuestion);
            Press("Start", byHand: true);
            Assert.True(plan.Result);
            bar.Leave();
        });
    }

    /// The three-people button and the switch in the settings are one.
    [Theory]
    [InlineData("calm")]
    [InlineData("classic")]
    public void TheTeamHasOneSwitch(string style)
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-hand-tests-" + Environment.ProcessId));
        LookTests.OnScreenThread(() =>
        {
            static IEnumerable<DependencyObject> All(DependencyObject o) => Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).Select(i => VisualTreeHelper.GetChild(o, i)).SelectMany(c => All(c).Prepend(c));
            var before = Application.Current.Windows.Count;
            var host = LookTests.Host("claude");
            (host.Settings.Style, host.Settings.ReduceMotion) = (style, true);
            var bar = Front.Make(host.Settings);
            var window = new SettingsWindow(new SettingsHost { Settings = host.Settings, Engine = host.Engine, Providers = host.Providers, Reconfigure = () => { }, ShowTeam = bar.Refresh }, "Agents");
            (window.Window.WindowStartupLocation, window.Window.Left, window.Window.ShowActivated) = (WindowStartupLocation.Manual, -20000, false);
            window.Window.Show();
            bar.Team = _ => window.TeamChanged();
            // As after a click, but without taking the keyboard.
            if (style == "calm") { typeof(CalmBar).GetField("typing", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!.SetValue(bar, true); bar.Refresh(); }
            LookTests.Pump(150);
            Button InBar() => Application.Current.Windows.Cast<Window>().Skip(before).Where(w => w != window.Window).SelectMany(All).OfType<Button>().First(b => AutomationProperties.GetName(b) == "Work as a team");
            System.Windows.Controls.Primitives.ToggleButton InSettings() => All(window.Window).OfType<System.Windows.Controls.Primitives.ToggleButton>().First(b => AutomationProperties.GetName(b) == "Work as a team");
            Assert.False(InSettings().IsChecked);
            Assert.Equal("Work as a team: off", InBar().ToolTip);
            InBar().RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
            LookTests.Pump(50);
            Assert.True(host.Settings.SplitsAlone && InSettings().IsChecked == true && SettingsStore.Load().SplitsAlone);
            InSettings().IsChecked = false;
            LookTests.Pump(50);
            Assert.False(host.Settings.SplitsAlone);
            Assert.Equal("Work as a team: off", InBar().ToolTip);
            bar.Leave();
            window.Window.Close();
        });
    }

    // Places

    [Fact]
    public void TheMiddleOfAThingIsPressedUnlessItIsLong()
    {
        Native.RECT button = new() { Left = 100, Top = 100, Right = 180, Bottom = 130 }, line = new() { Left = 100, Top = 200, Right = 900, Bottom = 230 };
        Assert.Equal((140, 115), (HandTargets.Press(button, new() { X = 102, Y = 129 }).X, HandTargets.Press(button, new() { X = 102, Y = 129 }).Y));
        Assert.Equal((700, 215), (HandTargets.Press(line, new() { X = 700, Y = 229 }).X, HandTargets.Press(line, new() { X = 700, Y = 229 }).Y));
        Assert.Equal(112, HandTargets.Press(line, new() { X = 20, Y = 229 }).X);
        Assert.Equal(0, HandTargets.Away(button, new() { X = 120, Y = 110 }));
        Assert.Equal(5, HandTargets.Away(button, new() { X = 97, Y = 96 }));
        // The three small buttons of a window, on either side of it.
        Native.RECT window = new() { Left = 0, Top = 0, Right = 1000, Bottom = 800 };
        Assert.True(HandTargets.IsCorner(new() { Left = 950, Top = 0, Right = 996, Bottom = 32 }, window));
        Assert.False(HandTargets.IsCorner(new() { Left = 500, Top = 0, Right = 546, Bottom = 32 }, window));
        Assert.False(HandTargets.IsCorner(new() { Left = 950, Top = 400, Right = 996, Bottom = 432 }, window));
    }

    // The process that decides

    [Fact]
    public void TheDecidingPartComesBackAndKnowsWhatWasChosen()
    {
        using var line = new HandLine(Part);
        Assert.Null(line.Ask("rules", new() { ["off"] = new JsonArray("flick") })); // nothing runs before it is needed
        Assert.Equal(true, (bool?)line.Ask("risky", new() { ["name"] = "Delete all" })?["risky"]);
        var before = Children();
        Assert.NotEmpty(before);
        foreach (var one in before) Process.GetProcessById(one).Kill();
        Thread.Sleep(200);
        Assert.Null(line.Ask("risky", new() { ["name"] = "Open" })); // this question is lost
        Assert.Equal(false, (bool?)line.Ask("risky", new() { ["name"] = "Open" })?["risky"]); // and the next one is answered
        Assert.False(line.IsOver);
        for (var i = 0; i < 6; i++) { foreach (var one in Children()) try { Process.GetProcessById(one).Kill(); } catch (Exception e) when (e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception) { } Thread.Sleep(100); line.Ask("risky", new() { ["name"] = "Open" }); }
        Assert.True(line.IsOver); // it isn't started for ever
        line.Dispose();
        Assert.Empty(Children());
    }

    /// Only those that this test started.
    private static List<int> Children()
    {
        var mine = Environment.ProcessId;
        return [.. Process.GetProcessesByName("chef-hands").Where(p => { try { return Parent(p) == mine; } catch (Exception) { return false; } }).Select(p => p.Id)];
    }
    [StructLayout(LayoutKind.Sequential)] private struct Basic { public nint a, b, c, d, id, parent; }
    [DllImport("ntdll.dll")] private static extern int NtQueryInformationProcess(nint process, int what, ref Basic info, int size, out int needed);
    private static int Parent(Process p) { var info = new Basic(); return NtQueryInformationProcess(p.Handle, 0, ref info, Marshal.SizeOf<Basic>(), out _) == 0 ? (int)info.parent : 0; }

    // The eyes

    /// A hand that rests shakes less, and one that moves goes at once.
    [Fact]
    public void AHandThatRestsShakesLess()
    {
        var calm = new HandLooker.Calm();
        var random = new Random(3);
        (double x, double y)[] Hand(double x, double noise) => [.. Enumerable.Range(0, 21).Select(i => (x + i * 0.004 + (random.NextDouble() - 0.5) * noise, 0.5 + i * 0.01 + (random.NextDouble() - 0.5) * noise))];
        double Shakes(IReadOnlyList<double> all) => all.Max() - all.Min();
        List<double> raw = [], held = [];
        for (var i = 0; i < 90; i++) { var one = Hand(0.8, 0.004); var made = calm.Take(one, 0.2, 1 + i / 30.0); if (i > 20) { raw.Add(one[8].x); held.Add(made[8].x); } }
        Assert.True(Shakes(held) < Shakes(raw) * 0.8, $"{Shakes(held)} of {Shakes(raw)}");
        var last = 0.0;
        for (var i = 0; i < 10; i++) last = calm.Take(Hand(0.8 + i * 0.03, 0), 0.2, 4 + i / 30.0)[8].x;
        Assert.InRange(last, 0.8 + 9 * 0.03 + 0.032 - 0.02, 0.8 + 9 * 0.03 + 0.032 + 0.001); // half a finger behind at most
    }

    private static HandFrame Frame(string name, bool turned = false)
    {
        static string Here([System.Runtime.CompilerServices.CallerFilePath] string path = "") => Path.GetDirectoryName(path)!;
        var folder = Path.Combine(Here(), "..", "..", "Tests", "ChefHandsTests", "Pictures");
        using var file = File.OpenRead(Path.Combine(folder, name + ".jpg"));
        BitmapSource picture = new FormatConvertedBitmap(BitmapDecoder.Create(file, BitmapCreateOptions.None, BitmapCacheOption.OnLoad).Frames[0], PixelFormats.Bgr32, null, 0);
        if (turned) picture = new FormatConvertedBitmap(new TransformedBitmap(picture, new ScaleTransform(-1, 1)), PixelFormats.Bgr32, null, 0);
        var points = new byte[picture.PixelWidth * picture.PixelHeight * 4];
        picture.CopyPixels(points, picture.PixelWidth * 4, 0);
        return new(picture.PixelWidth, picture.PixelHeight, points);
    }

    /// Real pictures through the real models, and what HandCore makes of them; the same as in a mirror.
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void HandsInPicturesAreSeen(bool turned)
    {
        using var models = new HandModels();
        foreach (var (name, shape) in new[] { ("palm", "palm"), ("point", "point"), ("pinch", "pinch"), ("thumbup", "thumbUp"), ("thumbdown", "thumbDown"), ("nobody", "other") })
        {
            using var line = new HandLine(Part);
            var looker = new HandLooker(models);
            var frame = Frame(name, turned);
            JsonObject? said = null;
            var hands = 0;
            for (var i = 0; i < 4; i++) { var seen = looker.Look(frame, 1 + i / 30.0, false, false); hands = seen.Hands.Count; said = line.See(seen, frame.Width / (double)frame.Height, false, false, 1 + i / 30.0, 1); }
            Assert.Equal(name == "nobody" ? 0 : 1, hands);
            Assert.True(shape == (string?)said!["shape"], $"{name}: {said["shape"]}");
        }
    }

    /// A finger that points out of a fist is one in every picture. Read once, this one was taken for a closed hand in every other picture.
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void AFingerThatPointsStaysOne(bool turned)
    {
        using var models = new HandModels();
        using var line = new HandLine(Part);
        var looker = new HandLooker(models);
        var frame = Frame("pointing", turned);
        List<string> shapes = [];
        for (var i = 0; i < 40; i++) shapes.Add((string)line.See(looker.Look(frame, 1 + i / 30.0, false, false), frame.Width / (double)frame.Height, false, false, 1 + i / 30.0, 1)!["shape"]!);
        Assert.True(shapes.Skip(4).All(s => s == "point"), string.Join(" ", shapes));
    }

    /// From the pictures of a camera to a click in Windows, with everything between them real.
    [Fact]
    public void AFilmOfAPinchIsAClick() => With((room, hand, _, sent) =>
    {
        hand.Turn(true);
        LookTests.Pump(400);
        var now = 1.0;
        void Play(string name, int count)
        {
            var frame = Frame(name);
            var camera = room.On!;
            for (var i = 0; i < count; i++) { now += 1 / 30.0; var at = now; Task.Run(() => camera.Took(frame, at)).Wait(); LookTests.Pump(15); }
        }
        LookTests.Pump(1500); // the models are read
        Play("point", 24);
        Assert.Contains("point", hand.Done);
        Play("pinch", 5);
        Play("point", 8);
        LookTests.Pump(700);
        hand.Settled();
        Assert.Equal(1, hand.Today.GetValueOrDefault("click"));
        Assert.Equal([2u, 4u], sent.Select(i => i.u.mi.dwFlags).Where(f => f is 2 or 4));
        // And a palm does nothing while Chef does nothing, and stops him while he works.
        Play("nobody", 40);
        Play("palm", 30);
        Assert.Empty(room.Did);
        room.Chef = new(IsBusy: true);
        LookTests.Pump(400);
        Play("nobody", 40);
        Play("palm", 30);
        Assert.Equal(["stop"], room.Did);
    });

    /// What is kept of it: times and names. Where the fingers were only when that was asked for, and never a picture.
    [Fact]
    public void NothingOfThePicturesIsKept() => With((room, hand, _, _) =>
    {
        hand.Turn(true);
        LookTests.Pump(300);
        var frame = Frame("palm");
        for (var i = 0; i < 10; i++) { var at = 1 + i / 30.0; Task.Run(() => room.On!.Took(frame, at)).Wait(); }
        hand.See(Sight(new HandEvent("flick", 1)));
        hand.Turn(false);
        Assert.Equal(["diary.jsonl"], Directory.GetFiles(HandDiary.Folder).Select(Path.GetFileName));
        Assert.Contains("\"flick\"", File.ReadAllText(Path.Combine(HandDiary.Folder, "diary.jsonl")));
    });
}
