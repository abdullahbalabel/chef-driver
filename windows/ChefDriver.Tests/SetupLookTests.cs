using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Xunit;

namespace ChefDriver.Tests;

/// Setup and Settings in every look. The windows stand far outside every screen. With CHEF_RENDER=<folder> their pictures are saved there.
public class SetupLookTests
{
    private static readonly (string name, string style, string tone)[] looks = [("classic", "classic", "system"), ("calm-dark", "calm", "dark"), ("calm-light", "calm", "light")];
    private static readonly string[] steps = ["Hello", "Look", "Brain", "Voice", "Ready"], pages = ["General", "Look", "Behavior", "Routines", "Agents", "Voice", "Connections", "Permissions"];

    private static SettingsHost Host(string style, string tone, string form = "ring", string provider = "claude", bool still = true)
    {
        var host = LookTests.Host(provider);
        (host.Settings.Style, host.Settings.Tone, host.Settings.AgentForm, host.Settings.ReduceMotion, host.Settings.Connector) = (style, tone, form, still, true);
        return host;
    }

    private static void Show(Window window)
    {
        (window.WindowStartupLocation, window.Left, window.Top, window.ShowInTaskbar, window.ShowActivated) = (WindowStartupLocation.Manual, -20000, -20000, false, false);
        window.Show();
    }

    private static RenderTargetBitmap Picture(Window window)
    {
        var content = (FrameworkElement)window.Content;
        content.UpdateLayout();
        var picture = new RenderTargetBitmap((int)(content.ActualWidth * 1.25), (int)(content.ActualHeight * 1.25), 120, 120, PixelFormats.Pbgra32);
        var ground = new DrawingVisual();
        using (var c = ground.RenderOpen()) c.DrawRectangle(window.Background, null, new(0, 0, content.ActualWidth, content.ActualHeight));
        picture.Render(ground);
        picture.Render(content);
        return picture;
    }

    private static void Save(Window window, string name)
    {
        if (Environment.GetEnvironmentVariable("CHEF_RENDER") is not { Length: > 0 } folder) return;
        using var file = File.Create(Path.Combine(folder, name + ".png"));
        new PngBitmapEncoder { Frames = { BitmapFrame.Create(Picture(window)) } }.Save(file);
    }

    private static void Prepare()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-setup-look-tests-" + Environment.ProcessId));
        Directory.CreateDirectory(SettingsStore.Folder);
        File.WriteAllText(MemoryFile.FilePath, """{"notes":[{"text":"My reports go in Excel, with bold titles"}],"tasks":[{"text":"a","result":"b"}]}""");
        BrainPane.Claude = (JsonObject)JsonNode.Parse("""{"installed":true,"signedIn":true,"path":"C:\\Users\\you\\.local\\bin\\claude.exe","version":"2.1.355"}""")!;
    }

    [Theory]
    [InlineData("classic")]
    [InlineData("calm-dark")]
    [InlineData("calm-light")]
    public void PicturesOfEveryStepAndPage(string name)
    {
        if (Environment.GetEnvironmentVariable("CHEF_RENDER") is not { Length: > 0 }) return;
        Prepare();
        var (_, style, tone) = looks.First(l => l.name == name);
        LookTests.OnScreenThread(() =>
        {
            RenderOptions.ProcessRenderMode = System.Windows.Interop.RenderMode.SoftwareOnly;
            foreach (var step in steps)
            {
                var setup = new SetupWindow(Host(style, tone), () => { }, step);
                Show(setup.Window);
                LookTests.Pump(500);
                Save(setup.Window, $"setup-{name}-{step}".ToLowerInvariant());
                setup.Window.Close();
            }
            var own = new SetupWindow(Host(style, tone, provider: "deepseek-test"), () => { }, "Brain");
            Show(own.Window);
            LookTests.Pump(500);
            Save(own.Window, $"setup-{name}-brain-key");
            own.Window.Close();
            var settings = new SettingsWindow(Host(style, tone));
            Show(settings.Window);
            foreach (var page in pages)
            {
                settings.Show(page);
                if (page == "Routines") settings.Hear("routines", (JsonObject)JsonNode.Parse("""
                    {"routines":[{"id":"a","name":"Monthly invoices","task":"Get the invoices of {month} from the mail and put them in a table","steps":["Open the mail","Put them in one table"],"asks":[{"name":"month","question":"Which month?","last":"November 2026"}],
                      "schedule":{"every":"month","hour":9,"minute":0,"weekday":1,"day":1},"isOn":true,"approval":"limits","recipients":["accounts@firm.example"],"maxAmount":500,"currency":"SAR","next":"2027-01-01T06:00:00Z"}],
                     "runs":[{"id":"1","routine":"a","started":"2026-12-01T06:00:00Z","ended":"2026-12-01T06:04:00Z","end":"done","result":"Sent, with 6 invoices.","values":{},"steps":[],"approved":[],"bySchedule":true}]}
                    """)!);
                LookTests.Pump(450);
                Save(settings.Window, $"settings-{name}-{page}".ToLowerInvariant());
            }
            settings.Window.Close();
        });
    }

    private static IEnumerable<DependencyObject> All(DependencyObject o) => Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).Select(i => VisualTreeHelper.GetChild(o, i)).SelectMany(c => All(c).Prepend(c));
    private static T Find<T>(Window window, string name) where T : FrameworkElement => All(window).OfType<T>().First(e => System.Windows.Automation.AutomationProperties.GetName(e) == name);
    private static void Press(Window window, string name) => Find<Button>(window, name).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
    private static Color Ground(Window window) => ((SolidColorBrush)window.Background).Color;

    /// How much of the right side, where no figure moves, is different.
    private static double Difference(RenderTargetBitmap a, RenderTargetBitmap b)
    {
        Assert.Equal((a.PixelWidth, a.PixelHeight), (b.PixelWidth, b.PixelHeight));
        int left = a.PixelWidth * 45 / 100, wide = a.PixelWidth - left, high = a.PixelHeight, count = 0;
        byte[] Of(RenderTargetBitmap p) { var bytes = new byte[wide * 4 * high]; p.CopyPixels(new(left, 0, wide, high), bytes, wide * 4, 0); return bytes; }
        var (x, y) = (Of(a), Of(b));
        for (var i = 0; i < x.Length; i += 4) if (Math.Abs(x[i] - y[i]) > 6 || Math.Abs(x[i + 1] - y[i + 1]) > 6 || Math.Abs(x[i + 2] - y[i + 2]) > 6) count++;
        return count / (double)(wide * high);
    }

    /// A window that changed its look, there and back and in both tones, is the same as one that opened in it.
    [Fact]
    public void TheLookChangesWhereItIsChosen()
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            RenderTargetBitmap Fresh(string style, string tone, string form) { var w = new SetupWindow(Host(style, tone, form), () => { }, "Look"); Show(w.Window); LookTests.Pump(300); var p = Picture(w.Window); w.Window.Close(); return p; }
            var told = 0;
            var host = Host("classic", "dark");
            var changing = new SettingsHost { Settings = host.Settings, Engine = host.Engine, Providers = host.Providers, Reconfigure = () => { }, UseLook = () => told++ };
            var setup = new SetupWindow(changing, () => { }, "Look");
            Show(setup.Window);
            LookTests.Pump(300);
            var cards = Find<Button>(setup.Window, "Calm");
            foreach (var (press, style, tone, form) in new[] { ("Calm", "calm", "dark", "ring"), ("Playful", "classic", "dark", "ring"), ("Calm", "calm", "light", "arrow"), ("Playful", "classic", "light", "arrow"), ("Calm", "calm", "dark", "chef") })
            {
                (host.Settings.Tone, host.Settings.AgentForm) = (tone, form);
                Press(setup.Window, press);
                Assert.Equal(style, host.Settings.Style);
                Assert.Equal(style == "classic" ? Glow.Night : tone == "dark" ? Color.FromRgb(0x10, 0x12, 0x14) : Color.FromRgb(0xF2, 0xF3, 0xF1), Ground(setup.Window));
                Assert.Same(cards, All(setup.Window).OfType<Button>().First(b => System.Windows.Automation.AutomationProperties.GetName(b).StartsWith("Calm", StringComparison.Ordinal))); // nothing was built again
                LookTests.Pump(400);
                Assert.InRange(Difference(Picture(setup.Window), Fresh(style, tone, form)), 0, 0.02);
                Skin.Choose(host.Settings);
                Assert.Equal(style != "calm" || form == "chef", All(setup.Window).OfType<Figure>().Single().Children[0] is ChefFigure);
            }
            Assert.Equal(5, told);
            // Another tone while it is open, as Settings or Windows would change it.
            foreach (var tone in new[] { "light", "dark", "light" })
            {
                host.Settings.Tone = tone;
                setup.Dress();
                LookTests.Pump(150);
                Assert.InRange(Difference(Picture(setup.Window), Fresh("calm", tone, "chef")), 0, 0.02);
            }
            Assert.NotEmpty(All(setup.Window).OfType<TextBlock>().Where(t => t.Text == "Pick my look."));
            setup.Window.Close();
            // What is outside these windows keeps its own look.
            Assert.Same(Skin.Classic.Ring, Glow.Click(new Border(), "x", () => { }).FocusVisualStyle);
        });
    }

    [Fact]
    public void WhatWasTypedStays()
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            void Change(SettingsStore s, Action dress) { foreach (var (style, tone) in new[] { ("calm", "dark"), ("classic", "dark"), ("calm", "light"), ("calm", "dark"), ("classic", "light"), ("calm", "light") }) { (s.Style, s.Tone) = (style, tone); dress(); LookTests.Pump(60); } }
            var host = Host("classic", "dark", provider: "deepseek-test");
            var setup = new SetupWindow(host, () => { }, "Brain");
            Show(setup.Window);
            LookTests.Pump(300);
            var key = Find<PasswordBox>(setup.Window, "API key");
            key.Password = "half a k";
            Change(host.Settings, setup.Dress);
            Assert.Same(key, Find<PasswordBox>(setup.Window, "API key"));
            Assert.Equal("half a k", key.Password);
            Assert.Equal(CalmTone.Fixed(false).Ink.Color, ((SolidColorBrush)key.Foreground).Color);
            Assert.NotEmpty(All(setup.Window).OfType<TextBlock>().Where(t => t.Text == "Pick my brain."));
            key.Clear();
            setup.Window.Close();

            host = Host("classic", "dark");
            var settings = new SettingsWindow(host);
            Show(settings.Window);
            LookTests.Pump(300);
            var (model, words) = (Find<TextBox>(settings.Window, "Custom model"), Find<TextBox>(settings.Window, "Custom instructions"));
            (model.Text, words.Text) = ("claude-", "Be short");
            var menu = All(settings.Window).OfType<Glow.Menu>().First();
            var scroll = All(settings.Window).OfType<ScrollViewer>().First(v => v.ScrollableHeight > 0);
            scroll.ScrollToVerticalOffset(60);
            Change(host.Settings, settings.Dress);
            Assert.Same(model, Find<TextBox>(settings.Window, "Custom model"));
            Assert.Equal(("claude-", "Be short", 60.0), (model.Text, words.Text, scroll.VerticalOffset));
            // The list of a menu is a window of its own; it goes with the look as well.
            Assert.Equal(CalmTone.Fixed(false).Bar.Color, ((SolidColorBrush)((Border)menu.Pane).Background).Color);
            settings.Window.Close();
        });
    }

    /// Every word on every page of the calm look can be read, dark and light: also what the first look writes in white.
    [Theory]
    [InlineData("dark")]
    [InlineData("light")]
    public void EveryWordCanBeRead(string tone)
    {
        Prepare();
        static double Light(Color c) { static double One(byte v) { var s = v / 255.0; return s <= 0.04045 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4); } return 0.2126 * One(c.R) + 0.7152 * One(c.G) + 0.0722 * One(c.B); }
        static Color Over(Color below, SolidColorBrush b) { var a = b.Color.A / 255.0 * b.Opacity; byte Mix(byte x, byte y) => (byte)(x * (1 - a) + y * a); return Color.FromRgb(Mix(below.R, b.Color.R), Mix(below.G, b.Color.G), Mix(below.B, b.Color.B)); }
        List<string> faults = [];
        void Check(Window window, string page)
        {
            foreach (var e in All(window).OfType<FrameworkElement>())
            {
                if (!e.IsVisible) continue;
                var (text, brush, font) = e switch { TextBlock t => (t.Text, t.Foreground, t.FontFamily), TextBox t => (t.Text, t.Foreground, t.FontFamily), _ => ("", null, null) };
                if (text.Length == 0) continue;
                List<Brush?> under = [];
                for (DependencyObject? up = VisualTreeHelper.GetParent(e); up is not null; up = VisualTreeHelper.GetParent(up)) under.Add(up switch { Border b => b.Background, System.Windows.Controls.Panel p => p.Background, Window w => w.Background, _ => null });
                under.Reverse();
                Assert.All(under.Where(b => b is not null), b => Assert.IsType<SolidColorBrush>(b));
                var ground = under.OfType<SolidColorBrush>().Aggregate(Colors.Gray, Over);
                double a = Light(Over(ground, (SolidColorBrush)brush!)), b2 = Light(ground), contrast = (Math.Max(a, b2) + 0.05) / (Math.Min(a, b2) + 0.05);
                if (contrast < (font!.Source == Glow.Icons.Source ? 3 : 4.5)) faults.Add($"{page}: “{text}” {contrast:0.0}");
            }
        }
        LookTests.OnScreenThread(() =>
        {
            foreach (var step in steps)
            {
                var setup = new SetupWindow(Host("calm", tone, provider: step == "Brain" ? "deepseek-test" : "claude"), () => { }, step);
                Show(setup.Window);
                LookTests.Pump(250);
                Check(setup.Window, "setup " + step);
                setup.Window.Close();
            }
            var settings = new SettingsWindow(Host("calm", tone));
            Show(settings.Window);
            foreach (var page in pages) { settings.Show(page); LookTests.Pump(250); Check(settings.Window, page); }
            settings.Window.Close();
        });
        Assert.True(faults.Count == 0, string.Join("\n", faults.Distinct()));
    }
}
