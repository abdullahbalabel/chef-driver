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
            context.DrawRectangle(new VisualBrush(visual) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top }, null, new Rect(new Point(visual.Margin.Left, visual.Margin.Top), new Size(visual.ActualWidth, visual.ActualHeight)));
        }
        var picture = new RenderTargetBitmap((int)(size.Width * 1.5), (int)(size.Height * 1.5), 144, 144, PixelFormats.Pbgra32);
        picture.Render(backdrop);
        var png = new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } };
        using var file = File.Create(Path.Combine(folder, name + ".png"));
        png.Save(file);
    }

    [Fact]
    public void PanelAsksAndOnlyAClickSaysYes()
    {
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try
            {
                SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext()); // as in the running app
                var app = Application.Current ?? new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                
                var panel = new Panel(new SettingsStore { IconX = 900, IconY = 500 }) { ModelTitle = "Claude Code · haiku" };
                Pump(60);
                panel.Reply("تمام، فتحت الآلة الحاسبة وكتبت الرقم.");
                panel.Status("Working…");
                panel.Busy(true);
                var answer = panel.Ask("Send the email to Sam?");
                Pump(110);
                if (Environment.GetEnvironmentVariable("CHEF_RENDER") is { Length: > 0 }) Save(app.Windows.Cast<Window>().ToList()[1], "unfold");
                Pump(700);
                foreach (Window window in app.Windows) Save(window, "panel" + app.Windows.Cast<Window>().ToList().IndexOf(window));
                Assert.False(answer.IsCompleted);
                panel.Answer(false);
                Assert.False(answer.Result);

                var overlay = new Overlay();
                _ = overlay.MoveTo(500, 300);
                Pump(500);
                overlay.Draw("arrow", null, [[200, 200], [420, 330]], "Click here", null);
                overlay.Draw("circle", [500, 300, 160, 60], [], "الوضع الداكن", "orange");
                Pump(100);
                var windows = app.Windows.Cast<Window>().ToList();
                Save(windows[2], "cursor");
                Save(windows[3], "drawings");

                var providers = new List<JsonObject>
                {
                    (JsonObject)JsonNode.Parse("""{"id":"claude","title":"Claude Code (your Claude subscription)","defaultModel":"haiku","models":["haiku","sonnet"],"needsKey":false,"customURL":false,"note":"Install Claude Code, run claude once in a terminal and sign in."}""")!,
                    (JsonObject)JsonNode.Parse("""{"id":"deepseek","title":"DeepSeek API","defaultModel":"m","models":["m"],"needsKey":true,"customURL":false,"keyURL":"https://example.com","note":"Pay as you go."}""")!,
                };
                var settings = new SettingsWindow(new SettingsStore { Provider = "deepseek" }, new EngineClient { Handler = (_, _) => throw new NotSupportedException(), Event = (_, _) => { } }, providers, true, () => { }) { ShowActivated = false };
                settings.Show();
                Pump(200);
                Save(settings, "settings");
            }
            catch (Exception e) { failure = e; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        Assert.True(thread.Join(TimeSpan.FromSeconds(20)));
        Assert.True(failure is null, failure?.ToString());
    }
}
