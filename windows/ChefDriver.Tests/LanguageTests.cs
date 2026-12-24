using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Text.RegularExpressions;
using Xunit;
using static ChefDriver.Words;

namespace ChefDriver.Tests;

/// Two whole interfaces, one in Arabic and one in English: a page never shows both. Names (Claude, Excel, a file) stay as they are.
public partial class LanguageTests
{
    private static readonly string[] steps = ["Hello", "Look", "Brain", "Voice", "Ready"], pages = ["General", "Look", "Behavior", "Hand", "Routines", "Agents", "Voice", "Connections", "Permissions"];

    private static IEnumerable<DependencyObject> All(DependencyObject o) => Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).Select(i => VisualTreeHelper.GetChild(o, i)).SelectMany(c => All(c).Prepend(c));

    /// Every text that can be seen, pointed at or read aloud.
    private static IEnumerable<string> Texts(Window window) => All(window).OfType<FrameworkElement>().SelectMany(e => new[]
    {
        e is TextBlock t ? t.Text : e is TextBox { IsReadOnly: false, Text: var typed } ? typed : "", AutomationProperties.GetName(e) ?? "", AutomationProperties.GetHelpText(e) ?? "", e.ToolTip as string ?? "",
    }).Append(window.Title).Where(t => t.Length > 0).Distinct();

    [GeneratedRegex(@"[A-Za-z][A-Za-z'’\-]*")] private static partial Regex Latin();
    [GeneratedRegex(@"[\u0600-\u06FF]")] private static partial Regex ArabicLetter();
    [GeneratedRegex(@"https?://\S+|[A-Za-z]:\\\S*|\S+@\S+|/v1/\S*|irm .*|\S+\.\w{2,4}\b|\u2066[^\u2069]*\u2069")] private static partial Regex Place();

    /// Names that are the same in both.
    private static readonly HashSet<string> names = new(StringComparer.OrdinalIgnoreCase)
    {
        "Chef", "Claude", "Code", "ChatGPT", "Codex", "OpenAI", "OpenBot", "OpenCode", "OpenRouter", "Ollama", "Studio", "LM", "Anthropic", "DeepSeek", "Kimi", "MiniMax", "Gemini", "Groq", "Google", "AI", "Moonshot", "Excel", "Edge", "PowerShell", "Windows", "Terra", "Luna", "Astra",
        "MCP", "GET", "POST", "Opus", "Sonnet", "Haiku", "Fable", "Ctrl", "Alt", "Shift", "Space", "Esc", "Win", "run_task", "auth", "login", "max", "pro", "plus", "Flash", "Chat", "Test", "h", "px", "s", "GB", "SAR", "EGP", "USD", "EUR", "AED", "GBP", "V", "K", "x", "Key", "Free", "z", "GLM", "api", "sk", "D", "m", "Fastest",
    };

    /// What is in the other language on this page: in Arabic a word that is no name, in English any Arabic letter.
    internal static List<string> Foreign(IEnumerable<string> texts, bool arabic) => [.. texts.Where(text =>
    {
        if (!arabic) return ArabicLetter().IsMatch(text);
        var bare = Place().Replace(text, " ");
        if (text == "Pay as you go.") return false; // the pretend provider of these tests
        return Latin().Matches(bare).Select(m => m.Value).Count(w => !names.Contains(w)) > 0;
    })];

    /// Long enough for a picture, when pictures are wanted: what comes in is there by then.
    private static int Moment => Environment.GetEnvironmentVariable("CHEF_RENDER") is { Length: > 0 } ? 600 : 60;

    private static void Prepare()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-language-tests-" + Environment.ProcessId));
        Directory.CreateDirectory(SettingsStore.Folder);
        File.Delete(MemoryFile.FilePath);
        BrainPane.Claude = (JsonObject)JsonNode.Parse("""{"installed":true,"signedIn":true,"path":"C:\\claude.exe","version":"2.1.355"}""")!;
    }

    private static void Show(Window window)
    {
        (window.WindowStartupLocation, window.Left, window.Top, window.ShowInTaskbar, window.ShowActivated) = (WindowStartupLocation.Manual, -20000, -20000, false, false);
        window.Show();
    }

    private static void Save(Window window, string name)
    {
        if (Environment.GetEnvironmentVariable("CHEF_RENDER") is not { Length: > 0 } folder) return;
        var content = (FrameworkElement)window.Content;
        content.UpdateLayout();
        var ground = new DrawingVisual();
        var all = new Rect(0, 0, content.ActualWidth, content.ActualHeight);
        using (var c = ground.RenderOpen())
        {
            c.DrawRectangle(window.Background, null, all);
            c.DrawRectangle(new VisualBrush(content) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top, ViewboxUnits = BrushMappingMode.Absolute, Viewbox = all }, null, all);
        }
        var picture = new RenderTargetBitmap((int)content.ActualWidth, (int)content.ActualHeight, 96, 96, PixelFormats.Pbgra32);
        picture.Render(ground);
        using var file = File.Create(Path.Combine(folder, name + ".png"));
        new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } }.Save(file);
    }

    private static SettingsHost Host(string style, string provider = "claude")
    {
        var host = LookTests.Host(provider);
        (host.Settings.Style, host.Settings.Tone, host.Settings.ReduceMotion, host.Settings.Connector, host.Settings.AlwaysListen, host.Settings.Speaks) = (style, "dark", true, true, style == "calm", "always");
        return host;
    }

    private const string Routines = """
        {"routines":[{"id":"a","name":"NAME","task":"TASK","steps":["STEP"],"asks":[{"name":"month","question":"ASK","last":"2026"}],
          "schedule":{"every":"month","hour":9,"minute":0,"weekday":1,"day":1},"isOn":true,"approval":"limits","recipients":["accounts@firm.example"],"maxAmount":500,"currency":"SAR","next":"2027-01-01T06:00:00Z"}],
         "runs":[{"id":"1","routine":"a","started":"2026-12-01T06:00:00Z","ended":"2026-12-01T06:04:00Z","end":"done","result":"6","values":{},"steps":[],"approved":[],"bySchedule":true},
                 {"id":"2","routine":"a","started":"2026-11-01T06:00:00Z","ended":"2026-11-01T06:04:00Z","end":"missed","result":"","values":{},"steps":[],"approved":[],"bySchedule":true}]}
        """;
    /// Every week, on Sunday or Saturday: days that are easy to forget.
    private static JsonObject Weekly(bool arabic, int day) { var book = Book(arabic); (book["routines"]![0]!["schedule"]!["every"], book["routines"]![0]!["schedule"]!["weekday"]) = ("week", day); return book; }
    private static JsonObject Book(bool arabic) => (JsonObject)JsonNode.Parse(arabic ? Routines.Replace("NAME", "فواتير الشهر").Replace("TASK", "هات الفواتير").Replace("STEP", "أفتح الإيميل").Replace("ASK", "أنهي شهر؟") : Routines.Replace("NAME", "Invoices").Replace("TASK", "Get them").Replace("STEP", "Open the mail").Replace("ASK", "Which month?"))!;

    [Theory]
    [InlineData(true, "calm")]
    [InlineData(false, "calm")]
    [InlineData(true, "classic")]
    [InlineData(false, "classic")]
    public void NoPageShowsBoth(bool arabic, string style)
    {
        Prepare();
        List<string> faults = [];
        LookTests.OnScreenThread(() =>
        {
            RenderOptions.ProcessRenderMode = System.Windows.Interop.RenderMode.SoftwareOnly;
            Words.Use(arabic);
            void Check(Window window, string page)
            {
                foreach (var text in Foreign(Texts(window), arabic)) faults.Add($"{page}: “{text}”");
                Save(window, $"{(arabic ? "ar" : "en")}-{style}-{page}".ToLowerInvariant().Replace(' ', '-'));
            }
            foreach (var step in steps)
            {
                var setup = new SetupWindow(Host(style, step == "Brain" ? "deepseek-test" : "claude"), () => { }, step);
                Show(setup.Window);
                LookTests.Pump(120);
                Check(setup.Window, "setup " + step);
                setup.Window.Close();
            }
            foreach (var claude in new[] { """{"installed":false}""", """{"installed":true,"signedIn":false,"path":"C:\\claude.exe"}""" })
            {
                BrainPane.Claude = (JsonObject)JsonNode.Parse(claude)!;
                var setup = new SetupWindow(Host(style), () => { }, "Brain");
                Show(setup.Window);
                LookTests.Pump(120);
                Check(setup.Window, "setup Claude " + claude.Length);
                setup.Window.Close();
            }
            BrainPane.Claude = null;
            foreach (var (provider, voice) in new[] { ("claude", "local"), ("deepseek-test", SpeechServer.Id) })
            {
                var host = Host(style, provider);
                host.Settings.VoiceServer = voice;
                var settings = new SettingsWindow(host);
                settings.Window.Height = 1500;
                Show(settings.Window);
                foreach (var page in pages)
                {
                    settings.Show(page);
                    if (page == "Routines") { Check(settings.Window, "no routines"); settings.Hear("routines", Book(arabic)); LookTests.Pump(50); All(settings.Window).OfType<Button>().First(b => AutomationProperties.GetName(b) == L("Open", "افتح")).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent)); }
                    LookTests.Pump(120);
                    if (page == "Routines")
                    {
                        // Kept as SAR in both languages: the engine compares it with the screen.
                        var money = All(settings.Window).OfType<Glow.Menu>().Single(m => AutomationProperties.GetName(m).StartsWith(L("Currency", "العملة")));
                        Assert.Equal("SAR", money.Chosen);
                        foreach (var day in new[] { 1, 7 })
                        {
                            settings.Hear("routines", Weekly(arabic, day));
                            LookTests.Pump(60);
                            Assert.Contains(All(settings.Window).OfType<Glow.Menu>(), m => m.Chosen == $"{day}" && AutomationProperties.GetName(m).StartsWith(L("Day", "اليوم")));
                            Check(settings.Window, "week " + day);
                        }
                        settings.Hear("routines", Book(arabic));
                        LookTests.Pump(60);
                    }
                    Check(settings.Window, provider == "claude" ? page : page + " 2");
                }
                settings.Window.Close();
            }
            // The page of the hand, with everything it can say, and its films.
            var hand = HandTests.Rehearsal(out _, new SettingsStore { ReduceMotion = true, Style = style, Tone = "dark" });
            var one = Host(style);
            var withHand = new SettingsWindow(new SettingsHost { Settings = one.Settings, Engine = one.Engine, Providers = one.Providers, Reconfigure = () => { }, Hand = hand }, "Hand");
            withHand.Window.Height = 2300;
            Show(withHand.Window);
            LookTests.Pump(200);
            Check(withHand.Window, "hand");
            foreach (var part in new[] { 1, 2 })
            {
                All(withHand.Window).OfType<ScrollViewer>().First(s => s.ScrollableHeight > 0).ScrollToVerticalOffset(part * 800);
                LookTests.Pump(Moment);
                Check(withHand.Window, "hand " + (part + 2));
            }
            All(withHand.Window).OfType<ScrollViewer>().First(s => s.ScrollableHeight > 0).ScrollToTop();
            withHand.Window.Height = 900;
            foreach (var id in HandLesson.Ids)
            {
                All(withHand.Window).OfType<Button>().First(b => AutomationProperties.GetName(b) is { } n && n.EndsWith(": " + HandLesson.All(false).First(l => l.Id == id).Title)).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
                LookTests.Pump(Moment);
                Check(withHand.Window, "film " + id);
                var film = Assert.Single(All(withHand.Window).OfType<HandTutorial>());
                Assert.Equal((HandLesson.All(false).First(l => l.Id == id).Title, true), (film.Title, film.IsVisible));
                All(film).OfType<Button>().Single(b => AutomationProperties.GetName(b) == L("Close", "اقفل")).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
                Assert.True(withHand.Window.IsVisible);
                Assert.DoesNotContain(All(withHand.Window), o => o is HandTutorial);
            }
            withHand.Window.Close();
            hand.Dispose();
        });
        Assert.True(faults.Count == 0, string.Join("\n", faults.Distinct()));
    }

    /// Every moment of both looks, with what comes from the engine beside its Arabic.
    [Theory]
    [InlineData(true, "calm")]
    [InlineData(false, "calm")]
    [InlineData(true, "classic")]
    [InlineData(false, "classic")]
    public void NoMomentOfTheBarShowsBoth(bool arabic, string style)
    {
        Prepare();
        List<string> faults = [];
        LookTests.OnScreenThread(() =>
        {
            RenderOptions.ProcessRenderMode = System.Windows.Interop.RenderMode.SoftwareOnly;
            Words.Use(arabic);
            var before = Application.Current.Windows.Count;
            var settings = new SettingsStore { Style = style, Tone = "dark", ReduceMotion = true, WroteArabic = arabic };
            var bar = Front.Make(settings);
            (bar.Talk, bar.Team, bar.ModelTitle, bar.Hand) = (() => { }, _ => { }, "Claude Opus", () => { });
            void Look(string name)
            {
                LookTests.Pump(Moment);
                foreach (var window in Application.Current.Windows.Cast<Window>().Skip(before).ToList())
                {
                    // What was there a moment ago fades away.
                    foreach (var text in Foreign(All(window).OfType<FrameworkElement>().Where(e => e.IsVisible).SelectMany(e => new[] { e is TextBlock t ? t.Text : e is TextBox x ? x.Text : "", AutomationProperties.GetName(e) ?? "", e.ToolTip as string ?? "" }).Where(t => t.Length > 0), arabic)) faults.Add($"{name}: “{text}”");
                    if (Environment.GetEnvironmentVariable("CHEF_RENDER") is { Length: > 0 } && window.Content is FrameworkElement { ActualWidth: > 200 } && All(window).OfType<TextBlock>().Any()) Save(window, $"bar-{(arabic ? "ar" : "en")}-{style}-{name}".Replace(' ', '-'));
                }
            }
            bar.Open(focus: false);
            Look("rest");
            bar.HandIsOn = true;
            Look("rest with the hand");
            bar.Ears(Hearing.Waiting);
            Look("waits for his name");
            bar.Ears(Hearing.Listening);
            Look("listens");
            bar.Asked(arabic ? "هات الفواتير" : "Get the invoices");
            bar.Busy(true);
            foreach (var (text, told) in new[] { ("Thinking…", null), ("Working…", null), ("Paused while you use the PC", null), ("Putting a team together", null), ("Read “costs.xlsx” in Excel", "بقرا “costs.xlsx” في الإكسيل"), ("Something the app has no Arabic for", null), ("Listening to you…", (string?)null) }) { bar.Status(text, told); Look(text[..7]); }
            bar.Crew([new("Basil", 212, arabic ? "يجمع" : "Collect", "Thinking…", null, false, false), new("Pepper", 30, arabic ? "يكتب" : "Write", "", null, true, true)], false);
            Look("team");
            bar.Crew([], false);
            bar.Steps(new([(arabic ? "أفتح" : "Open", false), (arabic ? "أجمع" : "Collect", false)], 0, "", false, ""));
            _ = bar.Ask(Front.PlanQuestion, "أبدأ بالخطة دي؟");
            Look("plan");
            bar.Unclear();
            Look("plan unclear");
            bar.Answer(false);
            _ = bar.Ask("Delete “old.zip”?", "أحذف “old.zip”؟");
            bar.Word("برتقال", "orange");
            Look("risk");
            bar.WrongWord(false);
            Look("wrong word");
            bar.Unclear();
            Look("unclear");
            bar.WrongWord(true);
            Look("click only");
            bar.Word(null, null);
            Look("yes or no");
            bar.Answer(false);
            _ = bar.AskValue(arabic ? "أنهي شهر؟" : "Which month?", "2026");
            Look("value");
            bar.GiveValue(null);
            bar.Busy(false);
            foreach (var trouble in new[] { "This PC is locked. Unlock it, then ask me again.", "I'm still busy with another task.", "The task stopped.", "Chef's engine keeps stopping. Please quit and open Chef Driver again." }) { bar.Finish(PanelState.Trouble, "Something needs attention", trouble); Look("trouble"); }
            BarWords.Learn("Claude isn't signed in. Run claude.", "Claude مش مسجل دخول.");
            bar.Finish(PanelState.Trouble, "Couldn't finish", "Claude isn't signed in. Run claude.");
            Look("engine trouble");
            bar.Steps(new([(arabic ? "أفتح" : "Open", true), (arabic ? "أجمع" : "Collect", false)], 1, "connection", true, ""));
            bar.Finish(PanelState.Idle, "");
            bar.ShowBreak();
            Look("break");
            bar.Steps(null);
            bar.OfferToKeep(true);
            bar.Finish(PanelState.Done, "Done");
            Look("done");
            bar.Preparing("Downloading… 42%");
            Look("downloading");
            bar.Leave();
        });
        Assert.True(faults.Count == 0, string.Join("\n", faults.Distinct()));
    }

    /// The other language is there at once, in the same window and on the same page, and what was typed is kept.
    [Fact]
    public void AnotherLanguageCountsAtOnce()
    {
        Prepare();
        LookTests.OnScreenThread(() =>
        {
            var host = Host("calm");
            var settings = new SettingsWindow(host, "Behavior");
            var setup = new SetupWindow(Host("calm"), () => { }, "Look");
            void Again() { settings.Reword(); setup.Reword(); }
            LanguageChanged += Again;
            Show(settings.Window);
            Show(setup.Window);
            LookTests.Pump(60);
            bool Sees(Window w, string text) => All(w).OfType<TextBlock>().Any(t => t.Text == text && t.IsVisible);
            Assert.True(Sees(settings.Window, "Longer tasks") && Sees(setup.Window, "Pick my look."));
            // As the user chooses it, in Setup.
            All(setup.Window).OfType<RadioButton>().First(b => AutomationProperties.GetName(b) == "Language of the app: Arabic").IsChecked = true;
            LookTests.Pump(150);
            Assert.True(IsArabic);
            Assert.True(Sees(settings.Window, "المهام الطويلة") && Sees(settings.Window, "طريقة الشغل") && Sees(setup.Window, "اختار شكلي."));
            Assert.Equal("إعدادات شيف درايفر", settings.Window.Title);
            Assert.Equal(FlowDirection.RightToLeft, ((FrameworkElement)settings.Window.Content).FlowDirection);
            settings.Show("General");
            LookTests.Pump(60);
            All(settings.Window).OfType<TextBox>().First(b => AutomationProperties.GetName(b) == "تعليماتك").Text = "اختصر";
            Words.Use(false);
            LookTests.Pump(60);
            Assert.Equal("اختصر", host.Settings.CustomInstructions);
            Assert.True(Sees(settings.Window, "General") && Sees(setup.Window, "Pick my look."));
            LanguageChanged -= Again;
            settings.Window.Close();
            setup.Window.Close();
        });
    }

    [Fact]
    public void TheLanguageIsSettledOnce()
    {
        Prepare();
        var settings = new SettingsStore { WroteArabic = true };
        try
        {
            Words.Settle(settings);
            Assert.Equal(("ar", true), (settings.BarLanguage, IsArabic));
            settings.WroteArabic = false; // he writes English for once: the interface stays
            Words.Settle(settings);
            Assert.True(IsArabic);
            Choose(settings, "en");
            Assert.False(IsArabic);
            Assert.Equal("en", SettingsStore.Load().BarLanguage);
        }
        finally { Words.Use(false); }
    }

    /// For a while the currency was kept in the language of the interface.
    [Theory]
    [InlineData("SAR", "SAR")]
    [InlineData("ريال سعودي", "SAR")]
    [InlineData("جنيه مصري", "EGP")]
    [InlineData("جنيه إسترليني", "GBP")]
    [InlineData("درهم إماراتي", "AED")]
    [InlineData(null, "SAR")]
    [InlineData("KWD", "KWD")]
    public void TheCurrencyIsKeptByItsCode(string? kept, string code) => Assert.Equal(code, RoutinesPage.Currency(kept));

    /// The count of things has its own words in Arabic.
    [Theory]
    [InlineData(1, "مهمة")]
    [InlineData(2, "مهمتين")]
    [InlineData(5, "5 مهام")]
    [InlineData(11, "11 مهمة")]
    public void ThingsAreCounted(int n, string told)
    {
        try { Words.Use(true); Assert.Equal(told, Counted(n, "tasks", "مهمة", "مهمتين", "مهام", "مهمة")); }
        finally { Words.Use(false); }
        Assert.Equal($"{n} tasks", Counted(n, "tasks", "مهمة", "مهمتين", "مهام", "مهمة"));
    }
}
