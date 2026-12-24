using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Boxes = System.Windows.Controls.Panel;
using Xunit;

namespace ChefDriver.Tests;

/// Setup and Settings in every look. The windows stand far outside every screen. With CHEF_RENDER=<folder> their pictures are saved there.
public class SetupLookTests
{
    private static readonly (string name, string style, string tone)[] looks = [("classic", "classic", "system"), ("calm-dark", "calm", "dark"), ("calm-light", "calm", "light")];
    private static readonly string[] steps = ["Hello", "Look", "Brain", "Voice", "Ready"], pages = ["General", "Look", "Behavior", "Hand", "Routines", "Agents", "Voice", "Connections", "Permissions"];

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
        using (var c = ground.RenderOpen())
        {
            var all = new Rect(0, 0, content.ActualWidth, content.ActualHeight);
            c.DrawRectangle(window.Background, null, all);
            c.DrawRectangle(new VisualBrush(content) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top, ViewboxUnits = BrushMappingMode.Absolute, Viewbox = all }, null, all);
        }
        picture.Render(ground);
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
            foreach (var form in style == "calm" ? new[] { "arrow", "chef" } : [])
            {
                var other = new SetupWindow(Host(style, tone, form), () => { }, "Look");
                Show(other.Window);
                LookTests.Pump(500);
                Save(other.Window, $"form-{name}-setup-{form}");
                other.Window.Close();
                var agents = new SettingsWindow(Host(style, tone, form), "Agents");
                Show(agents.Window);
                LookTests.Pump(500);
                Save(agents.Window, $"form-{name}-agents-{form}");
                agents.Window.Close();
            }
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
                if (page != "Routines") continue;
                Press(settings.Window, "Open");
                LookTests.Pump(300);
                settings.Window.Height = 1300;
                LookTests.Pump(300);
                Save(settings.Window, $"form-{name}-routine-open");
                settings.Window.Height = 720;
            }
            settings.Window.Close();
        });
    }

    private static IEnumerable<DependencyObject> All(DependencyObject o) => Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).Select(i => VisualTreeHelper.GetChild(o, i)).SelectMany(c => All(c).Prepend(c));
    private static T Find<T>(Window window, string name) where T : FrameworkElement => All(window).OfType<T>().First(e => System.Windows.Automation.AutomationProperties.GetName(e) == name);
    private static void Press(Window window, string name) => Find<Button>(window, name).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));

    private static string Told(Brush? brush) => brush switch
    {
        null => "none", SolidColorBrush b => b.Opacity == 0 || b.Color.A == 0 ? "clear" : $"{b.Color} {b.Opacity:0.##}", GradientBrush g => string.Join(",", g.GradientStops.Select(p => $"{p.Color}@{p.Offset:0.##}")), _ => brush.GetType().Name,
    };

    /// What every part of a window looks like, without what always moves.
    private static List<string> Looks(Window window)
    {
        List<string> looks = [$"window {Told(window.Background)} {window.FontFamily.Source}"];
        void Add(DependencyObject o)
        {
            if (o is ChefFigure or CalmFigure or Aurora or VoiceBars or VoiceLine) { if (((UIElement)o).Visibility == Visibility.Visible) looks.Add(o.GetType().Name + " " + ((FrameworkElement)o).ActualWidth); return; }
            if (o is FrameworkElement { Visibility: Visibility.Visible } e)
            {
                var place = e is Figure ? new() : e.TransformToAncestor(window).Transform(new()); // he floats
                looks.Add($"{e.GetType().Name} {place.X:0} {place.Y:0} {e.ActualWidth:0}×{e.ActualHeight:0} {e.Opacity:0.##} {(e.Effect as System.Windows.Media.Effects.DropShadowEffect)?.BlurRadius}" + e switch
                {
                    Border b => $" {Told(b.Background)} {Told(b.BorderBrush)} {b.CornerRadius} {b.BorderThickness}",
                    TextBlock t => $" “{t.Text}” {Told(t.Foreground)} {t.FontSize} {t.FontWeight} {t.FontFamily.Source}",
                    Control c => $" {Told(c.Foreground)} {Told((c as TextBox)?.CaretBrush)}",
                    System.Windows.Shapes.Shape h => $" {Told(h.Fill)} {Told(h.Stroke)}", _ => "",
                });
            }
            else if (o is UIElement) return;
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(o); i++) Add(VisualTreeHelper.GetChild(o, i));
        }
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(window); i++) Add(VisualTreeHelper.GetChild(window, i));
        return looks;
    }

    private static void Same(Window fresh, Window changed, string when)
    {
        var (a, b) = (Looks(fresh), Looks(changed));
        // Pages come in, and pills and knobs go to their places.
        for (var i = 0; i < 40 && !a.SequenceEqual(b); i++) { LookTests.Pump(50); (a, b) = (Looks(fresh), Looks(changed)); }
        var other = a.Except(b).Take(6).Select(l => "wanted " + l).Concat(b.Except(a).Take(6).Select(l => "is     " + l)).ToList();
        Assert.True(other.Count == 0 && a.Count == b.Count, $"{when}: {a.Count} and {b.Count} parts\n" + string.Join("\n", other));
    }

    private static readonly (string style, string tone, string form)[] changes =
        [("calm", "dark", "ring"), ("classic", "dark", "ring"), ("calm", "light", "arrow"), ("classic", "light", "arrow"), ("calm", "dark", "chef"), ("calm", "light", "chef"), ("calm", "dark", "ring"), ("classic", "dark", "ring"), ("calm", "light", "ring")];

    /// Every part of a window that changed its look, there and back and in both tones, is the same as in one that opened in it.
    /// Also with all movements on, which hold their last value.
    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void TheLookChangesWhereItIsChosen(bool still)
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            var told = 0;
            var host = Host("classic", "dark", still: still);
            var changing = new SettingsHost { Settings = host.Settings, Engine = host.Engine, Providers = host.Providers, Reconfigure = () => { }, UseLook = () => told++ };
            var setup = new SetupWindow(changing, () => { }, "Look");
            Show(setup.Window);
            LookTests.Pump(400);
            var card = Find<Button>(setup.Window, "Calm");
            Button Now(string name) => All(setup.Window).OfType<Button>().First(b => System.Windows.Automation.AutomationProperties.GetName(b).StartsWith(name, StringComparison.Ordinal));
            var clicks = 0;
            foreach (var (style, tone, form) in changes)
            {
                var click = style != host.Settings.Style;
                (host.Settings.Tone, host.Settings.AgentForm) = (tone, form);
                if (click) { clicks++; Now(style == "calm" ? "Calm" : "Playful").RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent)); } else setup.Dress(); // as Settings or Windows would
                Assert.Equal(style, host.Settings.Style);
                Assert.Same(card, Now("Calm")); // nothing was built again
                LookTests.Pump(still ? 60 : 300);
                var fresh = new SetupWindow(Host(style, tone, form, still: still), () => { }, "Look");
                Show(fresh.Window);
                LookTests.Pump(still ? 60 : 300);
                Same(fresh.Window, setup.Window, $"{style} {tone} {form}");
                fresh.Window.Close();
            }
            Assert.Equal(clicks, told);
            setup.Window.Close();
        });
    }

    /// One choice for when he speaks, and the card with the result, as the user sets them.
    [Fact]
    public void WhatHeSaysAloudAndTheResultCardAreSetInOnePlaceEach()
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            var host = Host("calm", "dark");
            var settings = new SettingsWindow(host, "Voice");
            settings.Window.Height = 1000;
            Show(settings.Window);
            LookTests.Pump(300);
            void To(string text, string picture)
            {
                All(settings.Window).OfType<TextBlock>().First(t => t.Text == text).BringIntoView(new Rect(0, 0, 10, 640));
                LookTests.Pump(300);
                Save(settings.Window, picture);
            }
            bool Sees(string text) => All(settings.Window).OfType<TextBlock>().Any(t => t.Text == text && t.IsVisible);
            Assert.True(Find<RadioButton>(settings.Window, "He answers aloud: Never").IsChecked);
            Assert.False(Sees("Tell me how far he is"));
            Find<RadioButton>(settings.Window, "He answers aloud: When I talk to him").IsChecked = true;
            LookTests.Pump(100);
            Assert.Equal(("spoken", true), (host.Settings.SpeaksWhen, Sees("Tell me how far he is")));
            Find<RadioButton>(settings.Window, "Of a long answer: Only the point").IsChecked = true;
            Assert.True(host.Settings.SaysShort);
            To("What he says aloud", "settings-voice-aloud");
            settings.Show("Behavior");
            LookTests.Pump(300);
            Assert.True(host.Settings.ShowsResults && Sees("Also after small tasks"));
            To("Cards and drawings on the screen", "settings-behavior-cards");
            host.Settings.ShowsResults = false;
            settings.Show("Voice");
            settings.Show("Behavior");
            LookTests.Pump(300);
            Assert.False(Sees("Also after small tasks"));
            settings.Window.Close();
        });
    }

    [Theory]
    [InlineData("General", true)]
    [InlineData("Look", true)]
    [InlineData("Behavior", true)]
    [InlineData("Agents", true)]
    [InlineData("Look", false)]
    [InlineData("General", false)]
    public void SettingsChangeTheLookToo(string page, bool still)
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            var host = Host("classic", "dark", still: still);
            var settings = new SettingsWindow(host, page);
            Show(settings.Window);
            LookTests.Pump(still ? 60 : 300);
            foreach (var (style, tone, form) in changes)
            {
                if (page == "Look")
                {
                    // As the user does it, so the choices show what is chosen.
                    void Choose(string name) => Find<RadioButton>(settings.Window, name).IsChecked = true;
                    if (style != host.Settings.Style) All(settings.Window).OfType<Button>().First(b => System.Windows.Automation.AutomationProperties.GetName(b).StartsWith(style == "calm" ? "Calm" : "Playful", StringComparison.Ordinal)).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
                    LookTests.Pump(60); // the card with the choices comes
                    if (style == "calm") { Choose(tone == "dark" ? "Light: Dark" : "Light: Light"); Choose("Agents on the screen: " + form switch { "ring" => "Ring", "arrow" => "Pointer", _ => "Chef" }); }
                    Assert.Equal(style, host.Settings.Style);
                    if (style == "calm") Assert.Equal((tone, form), (host.Settings.Tone, host.Settings.AgentForm));
                }
                else
                {
                    (host.Settings.Style, host.Settings.Tone, host.Settings.AgentForm) = (style, tone, form);
                    settings.Dress(); // as when it is chosen in Setup
                }
                LookTests.Pump(still ? 60 : 300);
                var fresh = new SettingsWindow(Host(style, tone, form, still: still), page);
                Show(fresh.Window);
                LookTests.Pump(still ? 60 : 300);
                Same(fresh.Window, settings.Window, $"{page} {style} {tone} {form}");
                fresh.Window.Close();
            }
            settings.Window.Close();
        });
    }

    /// The pill slides to "Light", although the choice paints the whole window at once.
    [Fact]
    public void ThePillStillSlides()
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            var settings = new SettingsWindow(Host("calm", "dark"), "Look");
            Show(settings.Window);
            LookTests.Pump(400);
            var slid = false;
            for (var i = 0; i < 6 && !slid; i++) // a busy PC may miss the moment once
            {
                var to = Find<RadioButton>(settings.Window, i % 2 == 0 ? "Light: Light" : "Light: Dark");
                var pill = (Border)((Grid)((StackPanel)VisualTreeHelper.GetParent(to)).Parent).Children[0];
                double X() => ((TranslateTransform)pill.RenderTransform).X;
                var from = X();
                to.IsChecked = true;
                var goal = to.TranslatePoint(new(), (UIElement)VisualTreeHelper.GetParent(to)).X;
                for (var n = 0; n < 40; n++) { LookTests.Pump(5); slid |= X() > Math.Min(from, goal) + 2 && X() < Math.Max(from, goal) - 2; }
                LookTests.Pump(700);
                Assert.Equal(goal, X(), 1.0);
            }
            Assert.True(slid);
            settings.Window.Close();
        });
    }

    /// His fur takes a lot of memory: one Chef is made for a place, however often the look changes, and none for a page that is left in the calm look.
    [Fact]
    public void ChefIsMadeOnce()
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            var host = Host("classic", "dark");
            var setup = new SetupWindow(host, () => { }, "Look");
            Show(setup.Window);
            LookTests.Pump(200);
            var figure = All(setup.Window).OfType<Figure>().Single();
            var chefs = All(setup.Window).OfType<ChefFigure>().ToHashSet();
            for (var i = 0; i < 20; i++)
            {
                (host.Settings.Style, host.Settings.AgentForm) = (i % 2 == 0 ? "calm" : "classic", i % 4 == 0 ? "chef" : "ring");
                setup.Dress();
                LookTests.Pump(20);
                Assert.True(All(setup.Window).OfType<ChefFigure>().All(chefs.Contains));
                Assert.Equal(host.Settings.Style == "classic" || host.Settings.AgentForm == "chef", figure.Children.OfType<ChefFigure>().Single().IsVisible);
                Assert.Equal(host.Settings.Style == "calm" && host.Settings.AgentForm == "ring" ? 1 : 0, figure.Children.OfType<CalmFigure>().Count());
            }
            setup.Window.Close();

            var settings = new SettingsWindow(Host("calm", "dark", still: false), "Agents");
            Show(settings.Window);
            LookTests.Pump(200);
            var left = All(settings.Window).OfType<Figure>().ToList();
            settings.Show("General");
            LookTests.Pump(100);
            var keys = All(settings.Window).OfType<Keycaps>().Single();
            settings.Show("Behavior");
            LookTests.Pump(100);
            Assert.Equal(4, left.Count);
            Assert.All(left, f => Assert.Empty(f.Children.OfType<ChefFigure>()));
            Assert.All(keys.Children.OfType<UIElement>(), k => Assert.IsType<Border>(k)); // still the quiet ones
            settings.Window.Close();
        });
    }

    /// The line around what the keyboard is on goes with the look, also when it is there already; the bar's buttons keep theirs.
    [Fact]
    public void TheKeyboardsLineGoesWithTheLook()
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            var host = Host("classic", "dark");
            var setup = new SetupWindow(host, () => { }, "Look");
            Show(setup.Window);
            LookTests.Pump(100);
            // As WPF does when the keyboard arrives.
            Color Line(Boxes into) { var ring = new Control { Style = Glow.Click(new Border(), "x", () => { }).FocusVisualStyle }; into.Children.Add(ring); LookTests.Pump(60); return Of(into); }
            Color Of(Boxes into) => ((SolidColorBrush)All(into.Children[^1]).OfType<System.Windows.Shapes.Rectangle>().Single().Stroke).Color;
            var root = (Boxes)setup.Window.Content;
            Assert.Equal(Glow.Lime, Line(root));
            (host.Settings.Style, host.Settings.Tone) = ("calm", "light");
            setup.Dress();
            Assert.Equal(CalmTone.Fixed(false).Accent.Color, Of(root));
            setup.Window.Close();
            var bar = new Window { Content = new Grid(), Width = 200, Height = 100 };
            Show(bar);
            Assert.Equal(Glow.Lime, Line((Boxes)bar.Content));
            bar.Close();
        });
    }

    [Fact]
    public void WhatIsTypedInTheInstructionsIsKept()
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            var host = Host("calm", "dark");
            var settings = new SettingsWindow(host);
            Show(settings.Window);
            LookTests.Pump(100);
            Find<TextBox>(settings.Window, "Custom instructions").Text = "Be short";
            settings.Show("Voice");
            Assert.Equal("Be short", host.Settings.CustomInstructions);
            settings.Show("General");
            LookTests.Pump(100);
            Find<TextBox>(settings.Window, "Custom instructions").Text = "Be very short ";
            settings.Window.Close();
            Assert.Equal("Be very short", host.Settings.CustomInstructions);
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
                for (DependencyObject? up = VisualTreeHelper.GetParent(e); up is not null; up = VisualTreeHelper.GetParent(up)) under.Add(up switch { Border b => b.Background, Boxes p => p.Background, Window w => w.Background, _ => null });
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
