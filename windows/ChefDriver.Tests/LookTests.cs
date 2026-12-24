using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Xunit;

// Tests open windows, engines and browsers on somebody's desktop: one after another.
[assembly: CollectionBehavior(DisableTestParallelization = true)]

namespace ChefDriver.Tests;

/// Builds the real windows. With CHEF_RENDER=<folder> their pictures are saved there for a look.
public class LookTests
{
    internal static void Pump(int milliseconds)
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
            context.DrawRectangle(new VisualBrush(visual) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top, ViewboxUnits = BrushMappingMode.Absolute, Viewbox = new Rect(visual.Margin.Left, visual.Margin.Top, visual.ActualWidth, visual.ActualHeight) }, null, new Rect(new Point(visual.Margin.Left, visual.Margin.Top), new Size(visual.ActualWidth, visual.ActualHeight)));
        }
        var picture = new RenderTargetBitmap((int)(size.Width * 1.5), (int)(size.Height * 1.5), 144, 144, PixelFormats.Pbgra32);
        picture.Render(backdrop);
        var png = new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } };
        using var file = File.Create(Path.Combine(folder, name + ".png"));
        png.Save(file);
    }

    /// An app has one `Application` and it belongs to one thread, so all tests with windows share that thread.
    private static readonly Lazy<Dispatcher> screen = new(() =>
    {
        var ready = new TaskCompletionSource<Dispatcher>();
        var thread = new Thread(() =>
        {
            _ = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            ready.SetResult(Dispatcher.CurrentDispatcher);
            Dispatcher.Run();
        }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        return ready.Task.Result;
    });

    internal static void OnScreenThread(Action work)
    {
        var done = screen.Value.InvokeAsync(() =>
        {
            try { work(); }
            finally { foreach (var left in Application.Current.Windows.Cast<Window>().ToList()) left.Close(); Words.Use(false); }
        });
        Assert.True(((IAsyncResult)done.Task).AsyncWaitHandle.WaitOne(TimeSpan.FromSeconds(60)), "the windows took too long");
        done.Task.GetAwaiter().GetResult();
    }

    private static void Glow_Click(DependencyObject root, string name)
    {
        IEnumerable<DependencyObject> All(DependencyObject o) => Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).Select(i => VisualTreeHelper.GetChild(o, i)).SelectMany(c => All(c).Prepend(c));
        ((FrameworkElement)root).UpdateLayout();
        All(root).OfType<System.Windows.Controls.Button>().First(b => System.Windows.Automation.AutomationProperties.GetName(b) == name).RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
    }

    /// Every kind of part an answer can have, in both directions, and that it goes away and is kept as asked.
    [Fact]
    public void AnAnswerShowsEveryPart()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-look-tests"));
        OnScreenThread(() =>
        {
            var closed = 0;
            foreach (var (tone, name, json) in new[]
            {
                ("dark", "chart-ar", """{"title":"المصاريف زادت في ديسمبر","parts":[{"kind":"bars","unit":"ر.س","labels":["سبتمبر","أكتوبر","نوفمبر","ديسمبر"],"series":[{"name":"المصاريف","values":[12400,15100,14820,18220]}]},{"kind":"cards","unit":"ر.س","cards":[{"label":"إجمالي ديسمبر","value":"18,220","note":"6 فواتير"},{"label":"الزيادة عن نوفمبر","value":"3,400"}]}],"sources":[{"text":"costs.xlsx"},{"text":"booking.com","url":"https://booking.com/x"}],"computed":true}"""),
                ("light", "table-en", """{"title":"Three hotels in Madinah","parts":[{"kind":"table","columns":["Hotel","Rating","Price a week"],"rows":[["Diwan Rose","8.6","5,216 SAR"],["Ruh Almadinah","8.2","4,050 SAR"],["Al Ritz","8.4","5,689 SAR"]]},{"kind":"line","title":"Price by week","labels":["1 Jan","8 Jan","15 Jan","22 Jan","29 Jan"],"series":[{"name":"Diwan","values":[5216,5400,4900,null,5100]},{"name":"Ruh","values":[4050,4200,4100,3990,4010]}]}],"sources":[{"text":"booking.com","url":"https://booking.com"}],"fromPicture":true}"""),
                ("dark", "steps-ar", """{"title":"توصيل السماعة","parts":[{"kind":"steps","steps":["افتح الإعدادات","ادخل على Bluetooth","اختار اسم السماعة"],"at":2},{"kind":"drawing","shapes":[{"kind":"box","x":6,"y":18,"w":28,"h":18,"text":"الجهاز","color":0},{"kind":"circle","x":68,"y":16,"w":24,"h":22,"text":"السماعة","color":1},{"kind":"arrow","x":36,"y":27,"w":66,"h":27,"text":"Bluetooth","color":2}]}],"sources":[]}"""),
                ("dark", "result-ar", """{"title":"النتيجة","isResult":true,"about":"عايزك تدورلي على شقة في المدينة لأربع أفراد من يوم عشرين يناير ليوم ثلاثين يناير","parts":[{"kind":"text","title":"Basil","lines":["أفضل ٣ شقق: القبلتين بـ ١٥٨٠ ريال للعشر ليالي وتقييمها ٥ من ٥ (airbnb.com)، والتانية airbnb.com 2.","شمول الضرائب مش مؤكّد."]},{"kind":"text","title":"Pepper","lines":["بعتّ لباسل النتايج، ورشّحت شقة القبلتين."]}],"sources":[{"text":"airbnb.com","url":"https://airbnb.com/rooms/1"},{"text":"airbnb.com 2","url":"https://airbnb.com/rooms/2"}]}"""),
                ("dark", "designed-ar", """{"title":"القبلتين أفضل 3 شقق","isResult":true,"about":"عايزك تدورلي على شقة في المدينة لأربع أفراد","parts":[{"kind":"note","tone":"good","lines":["القبلتين هي الترشيح: الأرخص والأعلى تقييم."]},{"kind":"list","items":[{"title":"القبلتين","detail":"1,580 ريال لعشر ليالي، شارع هادي","tag":"5/5","url":"https://www.airbnb.com/rooms/123","isBest":true},{"title":"العزيزية","detail":"1,740 ريال لعشر ليالي","tag":"4.8","url":"https://www.airbnb.com/rooms/456","isBest":false},{"title":"Quba House","detail":"2,100 ريال لعشر ليالي","isBest":false}]},{"kind":"note","tone":"warn","lines":["شمول الضرائب في الأسعار مش مؤكد."]}],"sources":[{"text":"airbnb.com","url":"https://www.airbnb.com/rooms/123"}]}"""),
                ("light", "designed-en", """{"title":"Pixel 12 is cheaper than iPhone 18","isResult":true,"about":"compare the prices","parts":[{"kind":"note","tone":"info","lines":["Both ship in 2 days."]},{"kind":"table","columns":["Phone","Jarir","Noon"],"rows":[["iPhone 18","3,999 SAR","3,899 SAR"],["Pixel 12","Not sold","3,199 SAR"],["Pixel 11","2,100 SAR","2,000 SAR"]]},{"kind":"cards","cards":[{"label":"Difference","value":"700 SAR"},{"label":"Shops","value":"2"}]}],"sources":[]}"""),
                ("light", "pie-ar", """{"title":"المصاريف بالنوع","parts":[{"kind":"pie","unit":"ر.س","labels":["سكن","أكل","مواصلات"],"series":[{"name":"","values":[5200,2100,900]}]}],"sources":[{"text":"costs.xlsx"}]}"""),
            })
            {
                var answer = new AnswerWindow(new SettingsStore { Tone = tone }) { Closed = () => closed++ };
                answer.Show((JsonObject)JsonNode.Parse(json)!);
                Pump(1100);
                var window = (Window)typeof(AnswerWindow).GetField("window", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!.GetValue(answer)!;
                Assert.True(window.ActualHeight > 150);
                Save(window, "answer-" + name);
                if (name == "pie-ar")
                {
                    var folder = Path.Combine(SettingsStore.Folder, "Chef");
                    if (Directory.Exists(folder)) Directory.Delete(folder, true);
                    answer.Keep();
                    Assert.Single(Directory.GetFiles(folder, "*.png"));
                    // The user's own folder, made when it isn't there; and the usual one when it can't be.
                    var chosen = (SettingsStore)typeof(AnswerWindow).GetField("settings", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!.GetValue(answer)!;
                    chosen.CardFolder = Path.Combine(SettingsStore.Folder, "My cards");
                    if (Directory.Exists(chosen.CardFolder)) Directory.Delete(chosen.CardFolder, true);
                    answer.Keep();
                    Assert.Single(Directory.GetFiles(chosen.CardFolder, "*.png"));
                    Pump(1100);
                    chosen.CardFolder = @"?:\nowhere";
                    answer.Keep();
                    Assert.Equal(2, Directory.GetFiles(folder, "*.png").Length);
                    // It is there, but he may not write into it.
                    Pump(1100);
                    var closedFolder = Directory.CreateDirectory(Path.Combine(SettingsStore.Folder, "Closed"));
                    var rule = new System.Security.AccessControl.FileSystemAccessRule(Environment.UserName, System.Security.AccessControl.FileSystemRights.CreateFiles, System.Security.AccessControl.AccessControlType.Deny);
                    void Lock(Action<System.Security.AccessControl.DirectorySecurity> change) { var rules = closedFolder.GetAccessControl(); change(rules); closedFolder.SetAccessControl(rules); }
                    Lock(r => r.AddAccessRule(rule));
                    try { chosen.CardFolder = closedFolder.FullName; answer.Keep(); }
                    finally { Lock(r => r.RemoveAccessRule(rule)); }
                    Assert.Empty(closedFolder.GetFiles());
                    Assert.Equal(3, Directory.GetFiles(folder, "*.png").Length);
                }
                answer.Close();
                Assert.False(answer.IsOpen);
                window.Close();
            }
            Assert.Equal(7, closed);
        });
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
            var app = Application.Current;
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
            panel.Unclear();
            Assert.True(panel.NeedsWord); // the word stays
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
            panel.Steps(new([("Get the invoices from the mail", true), ("Put them in one table", false), ("Write the mail", false)], 1, "sleep", false, ""));
            Look("interrupted");
            panel.Busy(true);
            panel.Steps(new([("Get the invoices from the mail", true), ("Put them in one table", false), ("Write the mail", false)], 1, "", false, ""));
            panel.Status("Fill in “costs.xlsx” in Excel");
            Look("step");
            _ = panel.Ask(Front.PlanQuestion);
            Look("plan");
            panel.Answer(true);
            panel.Busy(false);
            var month = panel.AskValue("Which month?", "November 2026");
            Look("value");
            panel.GiveValue(null);
            Assert.Null(month.Result);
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
                foreach (var page in provider == "claude" ? new[] { "General", "Look", "Behavior", "Routines", "Agents", "Voice", "Connections", "Permissions" } : ["General"])
                {
                    settings.Show(page);
                    if (page == "Routines")
                    {
                        Save(settings.Window, "settings-routines-none");
                        settings.Hear("routines", (JsonObject)JsonNode.Parse("""
                            {"routines":[{"id":"a","name":"فواتير الشهر","task":"هات فواتير {month} من الإيميل واجمعها في جدول وابعتها للحسابات","steps":["أفتح الإيميل وأنزّل فواتير {month}","أجمعها في جدول واحد","أكتب الرسالة"],"asks":[{"name":"month","question":"أنهي شهر؟","last":"نوفمبر 2026"}],
                              "schedule":{"every":"month","hour":9,"minute":0,"weekday":1,"day":1},"isOn":true,"approval":"limits","recipients":["accounts@firm.example"],"maxAmount":500,"currency":"SAR","next":"2027-01-01T06:00:00Z"},
                              {"id":"b","name":"Morning start","task":"Open the calendar and the mail","steps":[],"asks":[],"isOn":true,"approval":"ask","recipients":[]}],
                             "runs":[{"id":"1","routine":"a","started":"2026-12-01T06:00:00Z","ended":"2026-12-01T06:04:00Z","end":"done","result":"الرسالة اتبعتت ومعاها 6 فواتير.","values":{"month":"نوفمبر 2026"},"steps":["أفتح الإيميل: 6 فواتير","أجمعها في جدول: الإجمالي 18,220"],"approved":[{"question":"Send the email to accounts@firm.example?","inAdvance":true}],"bySchedule":true}]}
                            """)!);
                        Glow_Click(settings.Window, "Open");
                    }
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
            foreach (var step in new[] { "Look", "Brain", "Voice", "Ready" })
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

    /// The live voice is a line in the bar itself, in both looks: no window of its own that covers something.
    [Fact]
    public void TheLiveVoiceIsALineInTheBar()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-look-tests"));
        OnScreenThread(() =>
        {
            foreach (var (style, tone, arabic) in new[] { ("calm", "light", false), ("calm", "dark", true), ("classic", "system", false), ("classic", "system", true) })
            {
                var before = Application.Current.Windows.Count;
                Words.Use(arabic);
                var bar = Front.Make(new SettingsStore { Style = style, Tone = tone });
                (bar.Talk, bar.Team, bar.ModelTitle) = (() => { }, _ => { }, "Fastest");
                var count = Application.Current.Windows.Count;
                Window Holder() => Application.Current.Windows.Cast<Window>().Skip(before).MaxBy(w => Says(w).Count())!;
                static IEnumerable<string> Says(DependencyObject o) => o is UIElement { Visibility: not Visibility.Visible } and not Window ? [] : Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).SelectMany(i => Says(VisualTreeHelper.GetChild(o, i))).Concat(o is System.Windows.Controls.TextBlock { Text.Length: > 0 } t ? [t.Text] : []);
                void Check(string name, LiveSign sign)
                {
                    bar.Live(sign);
                    Pump(700);
                    var all = string.Join("\n", Says(Holder()));
                    var words = sign.Words(arabic);
                    if (sign.Shows) Assert.Contains(words, all); else Assert.DoesNotContain(new LiveSign(LiveState.On, false, 3, 60).Words(arabic), all);
                    Assert.Equal(count, Application.Current.Windows.Count);
                    Save(Holder(), $"live-{style}-{tone}-{(arabic ? "ar" : "en")}-{name}");
                }
                LiveSign quiet = new(LiveState.On, false, 3, 60), hears = quiet with { Hears = true }, opening = quiet with { State = LiveState.Opening };
                if (style == "calm") Check("rest", quiet); // the other look has only Chef then
                bar.Ears(Hearing.Listening);
                Check("opening", opening);
                Check("hears", hears);
                bar.Ears(Hearing.Off);
                bar.Asked(arabic ? "هات فواتير ديسمبر" : "Get the December invoices");
                bar.Busy(true);
                bar.Status("Read “costs.xlsx” in Excel", "بقرا “costs.xlsx” في الإكسيل");
                bar.Steps(new([("a", true), ("b", true), (arabic ? "أراجع الإجمالي" : "Check the total", false)], 2, "", false, ""));
                bar.Open(focus: false);
                Check("working", quiet);
                Check("silent", new(LiveState.Off, false, 0, 0, new(LiveTrouble.PlanLimit, DateTimeOffset.Now.AddHours(1))));
                Check("closed", default);
                bar.Leave();
                Pump(200);
            }
        });
    }

    /// Arabic lines with English names in them, also at their beginning: each runs from the right, on the bar and in the bubbles.
    [Fact]
    public void MixedLinesRunFromTheRight()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-look-tests"));
        OnScreenThread(() =>
        {
            var app = Application.Current;
            var settings = new SettingsStore { Style = "calm", Tone = "light", AgentForm = "arrow" };
            Words.Use(true);
            var bar = Front.Make(settings);
            Window Holder() => app.Windows.Cast<Window>().First(w => w.Height == 620);
            static IEnumerable<FrameworkElement> Texts(DependencyObject o) => o is UIElement { Visibility: not Visibility.Visible } and not Window ? [] : Enumerable.Range(0, VisualTreeHelper.GetChildrenCount(o)).SelectMany(i => Texts(VisualTreeHelper.GetChild(o, i))).Concat(o is System.Windows.Controls.TextBlock { Text.Length: > 0 } or System.Windows.Controls.TextBox { Text.Length: > 0 } ? [(FrameworkElement)o] : []);
            static string Of(FrameworkElement e) => e is System.Windows.Controls.TextBlock b ? b.Text : ((System.Windows.Controls.TextBox)e).Text;
            void Look(string name, string words)
            {
                Pump(780);
                Save(Holder(), "mixed-" + name);
                var line = Texts(Holder()).First(t => Of(t).Contains(words));
                Assert.Equal(FlowDirection.RightToLeft, line.FlowDirection);
            }
            bar.Asked("Excel افتحه وحط فيه فواتير ديسمبر");
            Assert.True(settings.WroteArabic);
            bar.Busy(true);
            bar.Steps(new([("Excel أفتحه وأعمل ملف invoices.xlsx", false), ("Gmail أجيب منه الفواتير من accounts@company.com", false), ("C++ مش محتاجينه في الخطوة دي", false)], 0, "", false, ""), isNew: true);
            Look("steps", "أفتحه");
            var asked = bar.Ask("Click “Send” in Microsoft Outlook?", "أدوس على “Send” في Microsoft Outlook؟");
            bar.Ears(Hearing.Listening);
            bar.Word("برتقال", "orange");
            Look("question", "أدوس");
            Assert.DoesNotContain(Texts(Holder()), t => Of(t).Contains("orange"));
            bar.Answer(false);
            bar.Ears(Hearing.Off);
            bar.Say("Excel اتفتح وحطيت فيه 6 فواتير، والملف اسمه invoices.xlsx على الـ Desktop. Microsoft Edge لسه مفتوح لو عايز تراجع الأسعار (SAR).");
            bar.Steps(null);
            bar.Busy(false);
            bar.Finish(PanelState.Done, "Done");
            Look("answer", "اتفتح");
            bar.Finish(PanelState.Trouble, "Couldn't finish", "This PC is locked. Unlock it, then ask me again.");
            Look("trouble", "الجهاز مقفول");
            bar.Leave();

            var overlay = new Overlay(hue: 212, name: "Basil");
            overlay.Dress(settings);
            _ = overlay.MoveTo(500, 300);
            Pump(500);
            var before = app.Windows.Count;
            overlay.Speak("@Pepper  Google Sheets جاهزة، ابعت الرسالة من Outlook بعد ما تراجع C++ والملف report (final).xlsx", 4);
            Pump(900);
            var bubble = app.Windows.Cast<Window>().First(w => w != Holder0() && Texts(w).Any(t => Of(t).Contains("جاهزة")));
            Save(bubble, "mixed-bubble");
            Assert.Equal(FlowDirection.RightToLeft, Texts(bubble).First(t => Of(t).Contains("جاهزة")).FlowDirection);
            overlay.Close();
            Window? Holder0() => app.Windows.Cast<Window>().FirstOrDefault(w => w.Height == 620);
        });
    }

    /// Every state of the calm bar, dark and light, in Arabic and in English; and one look taking over from the other.
    [Fact]
    public void TheCalmBarShowsEveryMoment()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-look-tests"));
        OnScreenThread(() =>
        {
            var app = Application.Current;
            foreach (var tone in new[] { "dark", "light" })
            {
                var arabic = tone == "dark";
                Words.Use(arabic);
                var settings = new SettingsStore { Style = "calm", Tone = tone, AlwaysListen = arabic };
                var bar = Front.Make(settings);
                (bar.Talk, bar.Team, bar.ModelTitle) = (() => { }, _ => { }, "Fastest");
                Assert.IsType<CalmBar>(bar);
                void Look(string name) { Pump(780); Save(app.Windows.Cast<Window>().First(w => w.Height == 620), $"calm-{tone}-{name}"); }
                if (arabic) bar.Ears(Hearing.Waiting);
                Look("idle");
                bar.Ears(Hearing.Listening);
                bar.Loudness(0.6);
                Look("listening");
                bar.Heard(arabic ? "هات فواتير ديسمبر من الإيميل، اجمعها في جدول" : "get the December invoices from my mail and put them in a table");
                bar.Loudness(0.6);
                Look("words");
                bar.Heard("");
                if (!arabic) bar.Ears(Hearing.Off);
                bar.Asked(arabic ? "هات فواتير ديسمبر" : "Get the December invoices");
                bar.Busy(true);
                bar.Status("Thinking…");
                Look("thinking");
                bar.Status("Read “costs.xlsx” in Excel", "بقرا “costs.xlsx” في الإكسيل");
                Look("working");
                bar.Status("Listening to you…");
                bar.Heard(arabic ? "رتّبهم من الكبير للصغير" : "largest first");
                Look("interrupted");
                bar.Heard("");
                TeamRow[] crew = [new("Basil", 212, arabic ? "يجمع الفواتير في جدول" : "Put the invoices in a table", "", null, false, false), new("Pepper", 30, arabic ? "يكتب الرسالة للحسابات" : "Write the mail to accounting", "", null, false, false)];
                bar.Crew(crew, true);
                bar.Status("Putting a team together");
                Look("plan");
                bar.Crew([crew[0] with { Doing = "Fill in “costs.xlsx” in Excel", DoingArabic = "بملا “costs.xlsx” في الإكسيل" }, crew[1] with { Over = true }], false);
                Look("team");
                bar.Crew([], false);
                string[] texts = arabic ? ["أفتح الإيميل وأنزّل الفواتير", "أجمعها في جدول واحد", "أراجع الإجمالي", "أكتب الرسالة وأستنى موافقتك"] : ["Get the invoices from the mail", "Put them in one table", "Check the total", "Write the mail and wait for your OK"];
                TaskSteps Place(int at, string why = "", bool alone = false) => new([.. texts.Select((t, i) => (t, i < at))], at, why, alone, "");
                bar.Steps(Place(0), isNew: true);
                Look("told");
                var start = bar.Ask(Front.PlanQuestion, "أبدأ بالخطة دي؟");
                bar.Ears(Hearing.Listening);
                Look("told-asks");
                bar.Answer(true);
                Assert.True(start.Result);
                bar.Steps(Place(2));
                bar.Status("Read “costs.xlsx” in Excel", "بقرا “costs.xlsx” في الإكسيل");
                Look("step");
                bar.Steps(null);
                var answer = bar.Ask("Send “See you at 6” to Alex?", "أبعت “See you at 6” لـ Alex؟");
                bar.Ears(Hearing.Listening);
                bar.Word(null, null);
                Look("asking");
                bar.Answer(true);
                Assert.True(answer.Result);
                answer = bar.Ask("Delete “old.zip” from Downloads? It goes to the Recycle Bin.", "أحذف “old.zip” من Downloads؟ هيروح سلة المهملات.");
                bar.Word("برتقال", "orange");
                Look("asking-word");
                bar.WrongWord(false);
                Look("asking-wrong");

                // In the middle of a question the other look takes over, and back.
                settings.Style = "classic";
                bar = Front.Make(settings, bar);
                Assert.IsType<Panel>(bar);
                Assert.True(bar.IsAsking);
                Assert.False(answer.IsCompleted);
                Pump(300);
                settings.Style = "calm";
                bar = Front.Make(settings, bar);
                Look("asking-after-switch");
                bar.Answer(false);
                Assert.False(answer.Result);
                bar.Ears(Hearing.Off);
                bar.Say(arabic ? "جمعت 6 فواتير في الجدول، والإجمالي 18,220." : "Six invoices are in the table. The total is 18,220.");
                bar.Busy(false);
                bar.Finish(PanelState.Done, "Done  ·  first action 1.2 s");
                Look("done");
                bar.Finish(PanelState.Trouble, "Couldn't finish", "The free usage limit is reached for now. Try again later, or pick another provider in Settings.");
                Look("trouble");
                bar.OfferToKeep(true);
                bar.Say(arabic ? "الرسالة اتبعتت ومعاها 6 فواتير." : "The mail is sent, with 6 invoices.");
                bar.Finish(PanelState.Done, "Done");
                Look("done-keep");
                bar.Steps(Place(2, "connection", !arabic));
                Assert.False(bar.IsInterrupted, "the answer on the screen is read first");
                bar.Finish(PanelState.Idle, "");
                bar.ShowBreak();
                Assert.True(bar.IsInterrupted);
                Look("interrupted-task");
                bar.Steps(null);
                var month = bar.AskValue(arabic ? "أنهي شهر؟" : "Which month?", arabic ? "نوفمبر 2026" : "November 2026");
                if (arabic) bar.Ears(Hearing.Listening);
                Look("value");
                bar.GiveValue("x");
                Assert.Equal("x", month.Result);
                bar.Ears(Hearing.Off);
                bar.Finish(PanelState.Idle, "");
                // As after a click, but without taking the keyboard from whoever uses this PC.
                typeof(CalmBar).GetField("typing", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!.SetValue(bar, true);
                bar.ModelTitle = "Balanced";
                Look("typing");
                bar.Leave();
            }
            Assert.DoesNotContain(app.Windows.Cast<Window>(), w => w.Height == 620);

            // Every shape of an agent, changed while it stands there.
            var overlay = new Overlay(hue: 212, name: "Basil");
            _ = overlay.MoveTo(500, 300);
            Pump(400);
            foreach (var form in new[] { "ring", "arrow", "chef" })
            {
                overlay.Dress(new SettingsStore { Style = "calm", Tone = "dark", AgentForm = form });
                var arrived = overlay.MoveTo(700, 420);
                Pump(900);
                Assert.True(arrived.IsCompleted);
                Assert.Equal((700, 420), (overlay.At.X, overlay.At.Y));
                Save(app.Windows.Cast<Window>().Last(), "agent-" + form);
                overlay.Click();
                _ = overlay.MoveTo(500, 300);
                Pump(700);
            }
            overlay.Dress(new SettingsStore());
            overlay.Close();
        });
    }
}
