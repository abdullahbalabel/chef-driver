using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using Xunit;

namespace ChefDriver.Tests;

/// A window on its own thread, read through UI Automation like any other app's.
internal sealed class Stage : IDisposable
{
    private readonly Dispatcher dispatcher;
    public nint Handle { get; private set; }
    public Stage(Func<Window> make)
    {
        var ready = new TaskCompletionSource<Dispatcher>();
        var thread = new Thread(() =>
        {
            var window = make();
            window.ShowActivated = false;
            window.Show();
            Handle = new WindowInteropHelper(window).Handle;
            Dispatcher.CurrentDispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, () => ready.SetResult(Dispatcher.CurrentDispatcher));
            Dispatcher.Run();
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.IsBackground = true;
        thread.Start();
        dispatcher = ready.Task.Result;
    }
    public T Do<T>(Func<T> work) => dispatcher.Invoke(work);
    public void Dispose() => dispatcher.InvokeShutdown();
}

public class DesktopTests
{
    [Fact]
    public async Task ReadsControlsButNeverAPassword()
    {
        var pressed = 0;
        Button button = null!;
        CheckBox check = null!;
        using var stage = new Stage(() =>
        {
            button = new Button { Content = "Go on" };
            button.Click += (_, _) => pressed++;
            check = new CheckBox { Content = "Remember me", IsChecked = true };
            var user = new TextBox { Text = "sam" };
            var secret = new PasswordBox { Password = "hunter2" };
            AutomationProperties.SetName(user, "User");
            AutomationProperties.SetName(secret, "Password");
            return new Window { Title = "Sign in", Width = 420, Height = 320, Left = 60, Top = 60, Content = new StackPanel { Children = { new TextBlock { Text = "Welcome" }, user, secret, check, button } } };
        });
        var reader = new ScreenReader();
        var display = Native.MonitorRect(Native.MonitorFromWindow(stage.Handle, 2));
        var (elements, truncated, accessible) = await reader.Read(stage.Handle, display);
        JsonObject Find(string label) => elements.Select(e => e!.AsObject()).First(e => (string?)e["label"] == label);

        Assert.False(truncated);
        Assert.True(accessible);
        Assert.DoesNotContain("hunter2", elements.ToJsonString());
        Assert.Equal("AXSecureTextField", (string?)Find("Password")["subrole"]);
        Assert.Null(Find("Password")["value"]);
        Assert.Equal("sam", (string?)Find("User")["value"]);
        Assert.Equal("AXStaticText", (string?)Find("Welcome")["role"]);
        Assert.Equal(("AXCheckBox", "1"), ((string?)Find("Remember me")["role"], (string?)Find("Remember me")["value"]));
        Assert.Equal("AXButton", (string?)Find("Go on")["role"]);
        Assert.Single(elements, e => (string?)e!["label"] == "Go on"); // the caption inside isn't listed again

        // Ids stay the same from one look to the next, and pressing works without the mouse.
        var id = (int)Find("Go on")["id"]!;
        (elements, _, _) = await reader.Read(stage.Handle, display);
        Assert.Equal(id, (int)Find("Go on")["id"]!);
        Assert.True(await reader.Invoke(id));
        Assert.Equal(1, stage.Do(() => pressed));
        Assert.True(await reader.Invoke((int)Find("Remember me")["id"]!));
        Assert.False(stage.Do(() => check.IsChecked));

        stage.Do(() => button.IsEnabled = false);
        var live = await reader.Resolve(id, _ => display);
        Assert.False((bool)live["enabled"]!);
        stage.Do(() => { ((StackPanel)button.Parent).Children.Remove(button); return 0; });
        Assert.False((bool)(await reader.Resolve(id, _ => display))["found"]!);
    }

    [Fact]
    public void MatchesAppNames()
    {
        string[] apps = ["Uninstall Word Helper", "Word", "WordPad", "Google Chrome", "Visual Studio Code", "Notepad++"];
        string? Pick(string name) => Apps.Match(name, apps) is >= 0 and var i ? apps[i] : null;
        Assert.Equal("Word", Pick("word"));
        Assert.Equal("Word", Pick("Word.exe"));
        Assert.Equal("Google Chrome", Pick("chrome"));
        Assert.Equal("Visual Studio Code", Pick("visual studio"));
        Assert.Null(Pick("Photoshop"));
    }

    [Theory]
    [InlineData(1920, 1080, 1280, 720)]
    [InlineData(2560, 1600, 1280, 800)]
    [InlineData(1366, 768, 1280, 720)]
    [InlineData(1024, 768, 1024, 768)]
    [InlineData(1080, 1920, 720, 1280)]
    public void PictureSizeMatchesTheEngine(int w, int h, int cw, int ch) => Assert.Equal((cw, ch), ScreenCapture.CanvasSize(w, h, 1280));

    [Fact]
    public void KnowsEveryKeyTheEngineSends()
    {
        foreach (var key in "a z 0 9 - = [ ] ; ' , . / ` return tab space delete forwarddelete escape home end pageup pagedown left right up down f1 f12 f20".Split(' '))
            Assert.NotNull(InputSender.KeyCode(key));
    }

    /// Keys a person presses are told apart from Chef's own by the "injected" mark, so the test hands them to the hook itself.
    [Fact]
    public async Task TwoEscapesFromAPersonStopAndChefsOwnDoNot()
    {
        var stops = 0;
        var watcher = new InputWatcher { TookOver = () => { }, Idle = () => { }, DoubleEscape = () => Interlocked.Increment(ref stops) };
        var hook = typeof(InputWatcher).GetMethod("Key", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance)!;
        async Task<int> Press(int flags)
        {
            var info = System.Runtime.InteropServices.Marshal.AllocHGlobal(32);
            foreach (var (at, value) in new[] { (0, 0x1B), (4, 1), (8, flags), (12, 0) }) System.Runtime.InteropServices.Marshal.WriteInt32(info, at, value);
            System.Runtime.InteropServices.Marshal.WriteInt64(info, 16, 0);
            for (var i = 0; i < 2; i++) hook.Invoke(watcher, [0, (nint)0x100, info]);
            await Task.Delay(200);
            System.Runtime.InteropServices.Marshal.FreeHGlobal(info);
            return stops;
        }
        Assert.Equal(0, await Press(0x10));
        Assert.Equal(1, await Press(0));
    }
}
