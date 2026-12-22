using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Xunit;

namespace ChefDriver.Tests;

/// Pictures for the README: Chef on a transparent ground, frame by frame, and the real bubbles and windows. Only with CHEF_ART=<folder>.
public class ArtTests
{
    private static readonly string? folder = Environment.GetEnvironmentVariable("CHEF_ART");

    private static void Save(Visual e, double width, double height, string name, double scale = 1)
    {
        var picture = new RenderTargetBitmap((int)Math.Round(width * scale), (int)Math.Round(height * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        picture.Render(e);
        var path = Path.Combine(folder!, name + ".png");
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        using var file = File.Create(path);
        new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } }.Save(file);
    }

    private static void Pump(int milliseconds)
    {
        var frame = new DispatcherFrame();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(milliseconds) };
        timer.Tick += (_, _) => { timer.Stop(); frame.Continue = false; };
        timer.Start();
        Dispatcher.PushFrame(frame);
    }

    private static void OnScreenThread(Action work)
    {
        Exception? failure = null;
        var thread = new Thread(() => { try { SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext()); work(); } catch (Exception e) { failure = e; } });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        Assert.True(failure is null, failure?.ToString());
    }

    /// One loop: `mood` and `pose` by the moment (0 to 1). It runs twice, so that the fur's swing at the end meets the start.
    private static void Loop(string name, double side, double hue, int frames, Func<double, Mood> mood, Func<double, Pose> pose)
    {
        var chef = new Chef3D(side, hue, 1);
        for (var i = 0; i < frames * 2; i++)
        {
            var t = i % frames / (double)frames;
            chef.Life.Feel(mood(t));
            var p = pose(t);
            for (var n = 0; n < 2; n++) chef.Life.Advance(1 / 40.0, p);
            chef.Show(p);
            if (i < frames) continue;
            chef.Measure(new Size(side, side));
            chef.Arrange(new Rect(0, 0, side, side));
            Save(chef, side, side, $"{name}/{i - frames:000}");
        }
    }

    private static double Wave(double t, double times = 1, double shift = 0) => Math.Sin((t * times + shift) * 2 * Math.PI);
    private static double Hop(double t, double from, double length) { var k = (t - from) / length; return k is < 0 or > 1 ? 0 : 4 * k * (1 - k); }

    [Fact]
    public void Characters()
    {
        if (folder is null) return;
        OnScreenThread(() =>
        {
            // 100 frames at 20 a second.
            Loop("hero", 560, 97, 100, t => t switch { < 0.22 => Mood.Happy, < 0.40 => Mood.Thinking, < 0.74 => Mood.Focused, _ => Mood.Proud },
                t => new(-14 + 16 * Wave(t) + 6 * Wave(t, 3), 6 + 4 * Wave(t, 2), 3 * Wave(t, 2, 0.2), Hop(t, 0.76, 0.09) * 0.8 + Hop(t, 0.87, 0.08) * 0.5, -0.05 * Hop(t, 0.72, 0.05) + 0.02 * Wave(t, 4), 0.7 * Wave(t), 0.3 * Wave(t, 2)));
            Loop("purple", 300, 272, 100, t => t is > 0.3 and < 0.6 ? Mood.Talking : Mood.Happy, t => new(18 + 14 * Wave(t, 2), 5, 4 * Wave(t, 1, 0.3), 0.3 * Hop(t, 0.65, 0.08), 0.02 * Wave(t, 3), 0.6 * Wave(t, 2), 0));
            Loop("coral", 300, 8, 100, t => t is > 0.55 and < 0.9 ? Mood.Talking : Mood.Focused, t => new(-26 + 14 * Wave(t, 2, 0.4), 7, 4 * Wave(t, 1, 0.6), 0.3 * Hop(t, 0.2, 0.08), 0.02 * Wave(t, 3, 0.2), 0.6 * Wave(t, 2, 0.4), 0));
            Loop("blue", 300, 212, 100, t => t < 0.5 ? Mood.Thinking : Mood.Proud, t => new(10 + 18 * Wave(t, 1, 0.5), 7, 5 * Wave(t, 2, 0.1), 0.45 * Hop(t, 0.55, 0.09), 0.02 * Wave(t, 3, 0.5), 0.5 * Wave(t, 1), 0.2));
            foreach (var m in Enum.GetValues<Mood>()) Loop("mood-" + m.ToString().ToLowerInvariant(), 260, 97, 40, _ => m, t => new(-14 + 8 * Wave(t), 6 + 2 * Wave(t, 2), 2 * Wave(t, 1, 0.25), m == Mood.Proud ? 0.35 * Hop(t, 0.1, 0.22) : 0, 0.015 * Wave(t, 2), 0.35 * Wave(t), 0));
        });
    }

    [Fact]
    public void Windows()
    {
        if (folder is null) return;
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-art-tests"));
        Directory.CreateDirectory(SettingsStore.Folder);
        File.WriteAllText(MemoryFile.FilePath, """{"notes":[{"text":"My reports go in Excel, with bold titles"},{"text":"Keep replies to Sam short and friendly"},{"text":"رد عليا بالعربي دايما"}],"tasks":[{"text":"a","result":"b"},{"text":"c","result":""},{"text":"d","result":""}]}""");
        OnScreenThread(() =>
        {
            var app = Application.Current ?? new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            void Shoot(Window w, string name)
            {
                var content = (FrameworkElement)w.Content;
                var m = content.Margin;
                Save(new Holder(content), content.ActualWidth + m.Left + m.Right, content.ActualHeight + m.Top + m.Bottom, name, 2);
            }
            var panel = new Panel(new SettingsStore { IconX = 900, IconY = 500 }) { ModelTitle = "Smartest", Talk = () => { }, Team = _ => { } };
            Window Bubble() => app.Windows.Cast<Window>().ElementAt(1);
            void Look(string name) { Pump(560); Shoot(Bubble(), "bubble-" + name); }
            Pump(60);
            panel.Open(focus: false);
            Look("idle");
            panel.Asked("Reply to Alex");
            panel.Busy(true);
            panel.Status("Type “See you at 6”");
            panel.Say("I found the chat with Alex and I'm typing your reply. I'll ask before sending it.");
            Look("working");
            _ = panel.Ask("Send “See you at 6” to Alex?");
            Look("asking");
            panel.Answer(false);
            panel.Busy(false);
            panel.Forget();
            panel.Finish(PanelState.Idle, "");
            panel.Ears(Hearing.Listening);
            foreach (var (words, name) in new[] { ("open Excel and make me a budget for", "listening"), ("افتح إكسل واعمللي ميزانية لشهر", "listening-ar") })
            {
                for (var i = 0; i < 12; i++) { panel.Loudness(0.35 + 0.6 * Math.Abs(Math.Sin(i * 1.7))); Pump(40); }
                panel.Heard(words);
                Look(name);
            }
            panel.Ears(Hearing.Off);
            panel.Close(force: true);

            BrainPane.Claude = (System.Text.Json.Nodes.JsonObject)System.Text.Json.Nodes.JsonNode.Parse("""{"installed":true,"signedIn":true,"path":"C:\\Users\\you\\.local\\bin\\claude.exe","version":"2.1.355"}""")!;
            foreach (var page in new[] { "General", "Behavior", "Agents", "Voice", "Connections" })
            {
                var settings = new SettingsWindow(Host(), page);
                settings.Window.ShowActivated = false;
                settings.Window.Show();
                Pump(1100);
                if (page == "Behavior") { ((ScrollViewer)settings.GetType().GetField("scroll", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance)!.GetValue(settings)!).ScrollToVerticalOffset(545); Pump(300); }
                foreach (var t in Texts(settings.Window)) if (t.Text.Contains("testhost")) t.Text = System.Text.RegularExpressions.Regex.Replace(t.Text, "\"C:.*?exe\"", "\"C:\\\\Program Files\\\\Chef Driver\\\\ChefDriver.exe\"");
                Pump(60);
                Shoot(settings.Window, "settings-" + page.ToLowerInvariant());
                settings.Window.Close();
            }
            foreach (var step in new[] { "Hello", "Brain", "Voice", "Ready" })
            {
                var setup = new SetupWindow(LookTests.Host("claude"), () => { }, step);
                setup.Window.ShowActivated = false;
                setup.Window.Show();
                Pump(step == "Ready" ? 700 : 1100);
                Shoot(setup.Window, "setup-" + step.ToLowerInvariant());
                setup.Window.Close();
            }
        });
    }

    private static SettingsHost Host() { var host = LookTests.Host("claude"); host.Settings.Connector = true; return host; }

    private static IEnumerable<TextBlock> Texts(DependencyObject o)
    {
        if (o is TextBlock t) yield return t;
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(o); i++) foreach (var x in Texts(VisualTreeHelper.GetChild(o, i))) yield return x;
    }

    /// Draws a window's content at its place, on nothing.
    private sealed class Holder : DrawingVisual
    {
        public Holder(FrameworkElement e)
        {
            using var context = RenderOpen();
            context.DrawRectangle(new VisualBrush(e) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top }, null, new Rect(new Point(e.Margin.Left, e.Margin.Top), new Size(e.ActualWidth, e.ActualHeight)));
        }
    }
}
