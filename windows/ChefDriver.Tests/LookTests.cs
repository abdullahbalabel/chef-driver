using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Xunit;

namespace ChefDriver.Tests;

/// Builds the real windows. With CHEF_RENDER=<folder> their pictures are saved there for a look.
public class LookTests
{
    private static void Pump(int milliseconds)
    {
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(milliseconds) };
        timer.Tick += (_, _) => { timer.Stop(); frame.Continue = false; };
        timer.Start();
        Dispatcher.PushFrame(frame);
    }

    private static void Save(Window window, string name)
    {
        if (Environment.GetEnvironmentVariable("CHEF_RENDER") is not { Length: > 0 } folder) return;
        var visual = (FrameworkElement)window.Content;
        var size = new Size(visual.ActualWidth + visual.Margin.Left + visual.Margin.Right, visual.ActualHeight + visual.Margin.Top + visual.Margin.Bottom);
        var backdrop = new DrawingVisual();
        using (var context = backdrop.RenderOpen())
        {
            context.DrawRectangle(new SolidColorBrush(Color.FromRgb(0x5A, 0x66, 0x78)), null, new Rect(size));
            context.DrawRectangle(new VisualBrush(visual) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top, ViewboxUnits = BrushMappingMode.Absolute, Viewbox = new Rect(0, 0, visual.ActualWidth, visual.ActualHeight) }, null, new Rect(new Point(visual.Margin.Left, visual.Margin.Top), new Size(visual.ActualWidth, visual.ActualHeight)));
        }
        var picture = new RenderTargetBitmap((int)(size.Width * 1.5), (int)(size.Height * 1.5), 144, 144, PixelFormats.Pbgra32);
        picture.Render(backdrop);
        var png = new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } };
        using var file = File.Create(Path.Combine(folder, name + ".png"));
        png.Save(file);
    }

    private static void OnScreenThread(Action work)
    {
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try
            {
                SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext()); // as in the running app
                work();
            }
            catch (Exception e) { failure = e; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        Assert.True(thread.Join(TimeSpan.FromSeconds(60)));
        Assert.True(failure is null, failure?.ToString());
    }

    private static readonly List<JsonObject> providers =
    [
        (JsonObject)JsonNode.Parse("""{"id":"claude","title":"Claude Code (your Claude subscription)","defaultModel":"haiku","models":["haiku","sonnet","opus"],"titles":{"haiku":"Fastest","sonnet":"Balanced","opus":"Smartest"},"needsKey":false,"customURL":false,"note":"Install Claude Code, run claude once in a terminal and sign in."}""")!,
        (JsonObject)JsonNode.Parse("""{"id":"deepseek-test","title":"DeepSeek API","defaultModel":"m","models":["m"],"needsKey":true,"customURL":false,"keyURL":"https://example.com","note":"Pay as you go."}""")!,
    ];

    internal static SettingsHost Host(string provider) => new()
    {
        Settings = new SettingsStore { Provider = provider }, Providers = () => providers, Reconfigure = () => { },
        Engine = new EngineClient { Handler = (_, _) => throw new NotSupportedException(), Event = (_, _) => { } },
    };

    [Fact]
    public void WindowsShowEveryPageAndTheBubbleAsks()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-look-tests"));
        Directory.CreateDirectory(SettingsStore.Folder);
        File.WriteAllText(MemoryFile.FilePath, """{"notes":[{"text":"My reports go in Excel, with bold titles"},{"text":"رد عليا بالعربي دايما"}],"tasks":[{"text":"a","result":"b"},{"text":"c","result":""}]}""");
        OnScreenThread(() =>
        {
            var app = Application.Current ?? new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            var panel = new Panel(new SettingsStore { IconX = 900, IconY = 500 }) { ModelTitle = "Fastest", Talk = () => { }, Team = _ => { } };
            Window Bubble() => app.Windows.Cast<Window>().ElementAt(1);
            void Look(string name) { Pump(520); Save(Bubble(), "bubble-" + name); }
            Pump(60);
            Save(app.Windows.Cast<Window>().First(), "icon");
            panel.Open(focus: false);
            Look("idle");
            panel.Asked("Open Calculator and add 12 and 30");
            panel.Busy(true);
            panel.Status("Thinking…");
            Look("thinking");
            panel.Status("Click “Equals”");
            panel.Say("تمام، فتحت الآلة الحاسبة وكتبت الرقم.");
            Look("working");
            var answer = panel.Ask("Send “See you at 6” to Alex?");
            Look("asking");
            Assert.False(answer.IsCompleted);
            panel.Answer(false);
            Assert.False(answer.Result);
            panel.Ears(Hearing.Waiting);
            Pump(60);
            Save(app.Windows.Cast<Window>().First(), "icon-waiting");
            panel.Ears(Hearing.Listening);
            Pump(60);
            Save(app.Windows.Cast<Window>().First(), "icon-listening");
            answer = panel.Ask("Delete “old.zip” from Downloads? It goes to the Recycle Bin.");
            panel.Word("برتقال", "orange");
            Look("asking-word");
            panel.WrongWord(false);
            Look("asking-wrong");
            panel.Answer(true);
            Assert.True(answer.Result);
            panel.Ears(Hearing.Off);
            panel.Say("The calculator shows 42.");
            panel.Busy(false);
            panel.Finish(PanelState.Done, "Done  ·  first action 1.2 s");
            Look("done");
            panel.Finish(PanelState.Trouble, "Couldn't finish", "The free usage limit is reached for now. Try again later, or pick another provider in Settings.");
            Look("trouble");
            panel.Finish(PanelState.Idle, "");
            panel.Ears(Hearing.Listening);
            panel.Loudness(0.7);
            panel.Heard("open my calendar and");
            Look("listening");
            panel.Ears(Hearing.Off);
            panel.Close(force: true);

            var overlay = new Overlay();
            _ = overlay.MoveTo(500, 300);
            Pump(500);
            overlay.Draw("arrow", null, [[200, 200], [420, 330]], "Click here", null);
            overlay.Draw("circle", [500, 300, 160, 60], [], "الوضع الداكن", "orange");
            Pump(100);
            var windows = app.Windows.Cast<Window>().ToList();
            Save(windows[2], "cursor");
            Save(windows[3], "drawings");

            BrainPane.Claude = (JsonObject)JsonNode.Parse("""{"installed":true,"signedIn":true,"path":"C:\\Users\\you\\.local\\bin\\claude.exe","version":"2.1.355"}""")!;
            foreach (var provider in new[] { "claude", "deepseek-test" })
            {
                var settings = new SettingsWindow(Host(provider));
                settings.Window.ShowActivated = false;
                settings.Window.Show();
                foreach (var page in provider == "claude" ? new[] { "General", "Behavior", "Agents", "Voice", "Connections", "Permissions" } : ["General"])
                {
                    settings.Show(page);
                    Pump(1100);
                    Save(settings.Window, $"settings-{provider}-{page}".ToLowerInvariant());
                }
                settings.Window.Close();
                var setup = new SetupWindow(Host(provider), () => { }, provider == "claude" ? "Hello" : "Brain");
                setup.Window.ShowActivated = false;
                setup.Window.Show();
                Pump(1200);
                Save(setup.Window, "setup-" + provider);
                setup.Window.Close();
            }
            foreach (var step in new[] { "Brain", "Voice", "Ready" })
            {
                var setup = new SetupWindow(Host("claude"), () => { }, step);
                setup.Window.ShowActivated = false;
                setup.Window.Show();
                Pump(1000);
                Save(setup.Window, "setup-" + step.ToLowerInvariant());
                setup.Window.Close();
            }
        });
    }
}
