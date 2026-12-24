using System.Diagnostics;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;

namespace ChefDriver;

/// What the settings pages need from the app.
internal sealed class SettingsHost
{
    public required SettingsStore Settings { get; init; }
    public required EngineClient Engine { get; init; }
    public required Func<IReadOnlyList<JsonObject>> Providers { get; init; }
    /// The brain or how it works changed: the engine has to know.
    public required Action Reconfigure { get; init; }
    /// Tries the chosen shortcut; false when another app has it.
    public Func<bool> UseShortcut { get; init; } = () => true;
    /// Opens, moves or closes the connector's door; what is wrong with it, or null.
    public Func<string?> UseConnector { get; init; } = () => null;
    /// Starts or ends listening for his name.
    public Action UseListening { get; init; } = () => { };
    /// How he listens, as it was just chosen.
    public Action UseVoice { get; init; } = () => { };
    /// Shows the chosen look at once.
    public Action UseLook { get; init; } = () => { };
    /// The answer card and the drawings, as they were just chosen.
    public Action UseCard { get; init; } = () => { };
    public Action<string, string> RunRoutine { get; init; } = (_, _) => { };
    /// The hand in front of the camera; null where its part is missing.
    public HandControl? Hand { get; init; }
    /// The switch for the team was used here: the bar shows the same.
    public Action ShowTeam { get; init; } = () => { };
}

/// Settings: Chef and the pages on the left, the cards of a page on the right. Saved as you go.
internal sealed class SettingsWindow
{
    private enum Page { General, Look, Behavior, Hand, Routines, Agents, Voice, Connections, Permissions }

    private static string TitleOf(Page page) => page switch
    {
        Page.General => L("General", "عام"), Page.Look => L("Look & language", "الشكل واللغة"), Page.Behavior => L("Behavior", "طريقة الشغل"), Page.Hand => L("Hand", "الإيد"), Page.Routines => L("Routines", "الروتين"),
        Page.Agents => L("Agents", "الوكلاء"), Page.Voice => L("Voice", "الصوت"), Page.Connections => L("Connections", "الربط"), _ => L("Permissions", "الأذونات"),
    };

    private static (Page page, string glyph, string tagline, Mood mood)[] pages =>
    [
        (Page.General, "\uE9E9", L("Which brain to use, and how to wake it up", "يفكّر بإيه، وتنادي عليه إزاي"), Mood.Happy), (Page.Look, "\uE790", L("Two looks, one Chef", "شكلين، وشيف واحد"), Mood.Proud),
        (Page.Behavior, "\uE8B0", L("How fast, how careful and how polite", "سرعته وحرصه وذوقه"), Mood.Focused),
        (Page.Hand, "", L("Your hand in front of the camera, in place of the mouse", "إيدك قدام الكاميرا بدل الماوس"), Mood.Happy),
        (Page.Routines, "\uE8EE", L("What he does again for you, by name or by the clock", "اللي بيكرره لك، بالاسم أو في معاده"), Mood.Focused),
        (Page.Agents, "\uE716", L("How your agents look and work together", "شكل الوكلاء، وشغلهم مع بعض"), Mood.Proud), (Page.Voice, "\uE720", L("Talk to it, and let it talk back", "كلّمه، وخلّيه يرد عليك"), Mood.Talking),
        (Page.Connections, "\uE71B", L("Let other apps send it work", "خلّي برامج تانية تبعت له شغل"), Mood.Thinking), (Page.Permissions, "\uEA18", L("What Windows lets it see and touch", "اللي ويندوز بيسمح له يشوفه ويلمسه"), Mood.Asking),
    ];

    public Window Window { get; }
    private readonly SettingsHost host;
    private readonly SettingsStore settings;
    private readonly Grid root = new();
    private Backdrop backdrop = null!;
    private Figure chef = null!;
    private readonly List<Action> tabs = [];
    private ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Focusable = false };
    private BrainPane? brain;
    private StackPanel? claude;
    private RoutinesPage? routines;
    private HandPage? hand;
    private Page page = (Page)(-1);
    /// Saves the custom instructions as they are on the page now.
    private Action? keepWords;

    public SettingsWindow(SettingsHost host, string start = "General")
    {
        (this.host, settings) = (host, host.Settings);
        Skin.Choose(settings);
        Build();
        Window = Glow.Window(L("Chef Driver Settings", "إعدادات شيف درايفر"), 980, Math.Min(720, SystemParameters.WorkArea.Height), true, root, settings);
        (Window.MinWidth, Window.MinHeight) = (860, 520);
        Window.PreviewKeyDown += (_, e) => { if (e.Key != System.Windows.Input.Key.Escape) return; if (covered is null) Window.Close(); else { Cover(null); e.Handled = true; } };
        Window.Closing += (_, _) => keepWords?.Invoke();
        Window.Closed += (_, _) => hand?.Leave();
        Show(Enum.Parse<Page>(start));
    }

    /// Everything around the page, in the language of now.
    private void Build()
    {
        backdrop = new Backdrop(0.85, settings.CalmMotion);
        chef = new Figure(50, still: settings.CalmMotion);
        var side = new DockPanel { Margin = new(14, 30, 14, 16) };
        var name = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new(14, 0, 0, 0), Children = { Glow.Text(L("Chef Driver", "شيف درايفر"), 17, FontWeights.Bold), Glow.Text(L("Settings", "الإعدادات"), 12.5, FontWeights.Medium, 0.6) } };
        var head = new StackPanel { Orientation = Orientation.Horizontal, Margin = new(12, 10, 0, 24), Children = { chef, name } };
        DockPanel.SetDock(head, Dock.Top);
        side.Children.Add(head);
        var foot = new DockPanel { Margin = new(6, 0, 6, 0) };
        var done = Glow.Button(L("Done", "تمام"), () => Window!.Close());
        DockPanel.SetDock(done, Dock.Right);
        foot.Children.Add(done);
        var note = Glow.Text(L("Saved as you go", "بيتحفظ لوحده"), 11.5, FontWeights.Medium, 0.4);
        note.VerticalAlignment = VerticalAlignment.Center;
        foot.Children.Add(note);
        DockPanel.SetDock(foot, Dock.Bottom);
        side.Children.Add(foot);
        var list = new StackPanel();
        foreach (var (p, glyph, _, _) in pages) list.Children.Add(Tab(p, glyph));
        side.Children.Add(list);

        var both = new Grid { ColumnDefinitions = { new() { Width = new(236) }, new() } };
        var left = new Border { BorderThickness = new(0, 0, 1, 0), Child = side };
        both.Children.Add(left.Wear(s => (left.Background, left.BorderBrush) = (s.Tone?.Bar ?? Look.Brush(Colors.Black, 0.26), s.Line(0.07))));
        Grid.SetColumn(scroll, 1);
        both.Children.Add(scroll);
        root.FlowDirection = Side;
        root.Children.Clear();
        root.Children.Add(backdrop);
        root.Children.Add(both);
    }

    private Grid? covered;
    /// Puts something over the whole window, on a darker ground, or takes it away again.
    private void Cover(FrameworkElement? what)
    {
        if (covered is not null) { root.Children.Remove(covered); covered.Children.Clear(); }
        covered = null;
        if (what is null) return;
        covered = new Grid { Background = Look.Brush(Colors.Black, 0.6), Children = { new ScrollViewer { Content = what, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Focusable = false } } };
        System.Windows.Shell.WindowChrome.SetIsHitTestVisibleInChrome(covered, true);
        root.Children.Add(covered);
    }

    /// Another language was chosen: the same window and page, written again.
    public void Reword()
    {
        var now = page;
        keepWords?.Invoke();
        keepWords = null;
        tabs.Clear();
        page = (Page)(-1);
        scroll.Content = null;
        scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Focusable = false };
        Build();
        Window.Title = L("Chef Driver Settings", "إعدادات شيف درايفر");
        Show(now);
    }

    /// The switch for the team was used in the bar.
    public void TeamChanged() { if (page != Page.Agents) return; page = (Page)(-1); Show(Page.Agents); }

    private Button Tab(Page p, string glyph)
    {
        var hand = p == Page.Hand ? HandSigns.Make("palm", 16) : null;
        var glyphs = Glow.Icon(glyph, 14, Brushes.White);
        FrameworkElement sign = hand is null ? glyphs : hand;
        var tile = new Border { Width = 30, Height = 30, CornerRadius = new(9), Child = sign };
        var title = Glow.Text(TitleOf(p), 14, FontWeights.Medium, 0.65);
        title.Margin = new(12, 0, 0, 0);
        title.VerticalAlignment = VerticalAlignment.Center;
        var row = new Border { Padding = new(7), BorderThickness = new(1), Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { tile, title } } };
        var tab = Glow.Click(row, TitleOf(p), () => Show(p));
        tab.Margin = new(0, 0, 0, 4);
        var isOver = false;
        void Paint()
        {
            var (isOn, s) = (page == p, Skin.Now(row));
            if (isOn) isOver = false;
            row.CornerRadius = new(s.IsCalm ? 10 : 14);
            row.Background = isOn ? s.Fill(0.075) : isOver ? s.Fill(0.05) : Brushes.Transparent;
            row.BorderBrush = isOn && !s.IsCalm ? new LinearGradientBrush(Color.FromArgb(62, 255, 255, 255), Color.FromArgb(10, 255, 255, 255), 90) : Brushes.Transparent;
            tile.Background = s.IsCalm ? Brushes.Transparent : isOn ? s.Accent() : s.Fill(0.07);
            tile.Effect = isOn ? s.Shine(14, 0.5) : null;
            var ink = !isOn ? s.Ink(0.65) : s.IsCalm ? s.AccentWords : s.OnAccent(0.8);
            if (hand is null) glyphs.Foreground = ink; else hand.Fill = ink;
            (title.Foreground, title.FontWeight) = (s.Ink(isOn ? 1 : 0.65), isOn ? FontWeights.SemiBold : FontWeights.Medium);
        }
        tab.MouseEnter += (_, _) => { isOver = true; Paint(); };
        tab.MouseLeave += (_, _) => { isOver = false; Paint(); };
        tabs.Add(Paint);
        title.Wear(_ => Paint()); // the last of the row to be painted, so nothing in it is painted over
        return tab;
    }

    /// The user chose another look. The page and what is typed in it stay.
    public void Dress() => Skin.SetNow(Window, Skin.Choose(settings));

    private void UseLook() { host.UseLook(); Dress(); }

    public void Show(string name) => Show(Enum.Parse<Page>(name));

    private void Show(Page next)
    {
        if (page == next) return;
        keepWords?.Invoke();
        keepWords = null;
        page = next;
        foreach (var paint in tabs) paint();
        var (_, glyphs, tagline, mood) = pages[(int)next];
        chef.Mood = mood;
        backdrop.Phase((int)next / 9.0);
        (brain, claude, routines) = (null, null, null);
        hand?.Leave();
        hand = null;
        var stack = new StackPanel { Margin = new(34, 34, 34, 28), MaxWidth = 752 };
        var title = Glow.Title(TitleOf(next), 38);
        var tag = Glow.Text(tagline, 14.5, FontWeights.Medium, 0.62);
        tag.Margin = new(1, 2, 0, 0);
        var scene = Scene(next, glyphs);
        DockPanel.SetDock(scene, Dock.Right);
        stack.Children.Add(new DockPanel { MinHeight = 100, Margin = new(0, 0, 0, 14), Children = { scene, new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { title, tag } } } });
        foreach (var card in next switch { Page.General => General(), Page.Look => Looks(), Page.Behavior => Behavior(), Page.Hand => [hand = new HandPage(host.Hand, settings, Card, Cover)], Page.Routines => [routines = new RoutinesPage(host)], Page.Agents => Agents(), Page.Voice => Voice(), Page.Connections => Connections(), _ => Permissions() }) stack.Children.Add(card);
        // Cards come in one after another.
        var delay = 0;
        var isCalm = Skin.Now(Window).IsCalm;
        foreach (UIElement card in stack.Children)
        {
            if (settings.CalmMotion) break;
            var move = new TranslateTransform(0, isCalm ? 8 : 34);
            card.RenderTransform = move;
            card.Opacity = 0;
            Glow.Fade(card, 1, 260, delay);
            move.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(0, TimeSpan.FromMilliseconds(480)) { BeginTime = TimeSpan.FromMilliseconds(delay), EasingFunction = isCalm ? new Settle() : new BackEase { Amplitude = 0.35, EasingMode = EasingMode.EaseOut } });
            delay += isCalm ? 30 : 60;
        }
        scroll.Content = stack;
        scroll.ScrollToTop();
        if (next == Page.General) brain?.AskClaude();
    }

    private static System.Windows.Shapes.Path Sign(string name, double size)
    {
        var sign = HandSigns.Make(name, size);
        return sign.Wear(s => sign.Fill = s.Accent(90));
    }

    /// A small living scene about the page.
    private FrameworkElement Scene(Page p, string glyph)
    {
        FrameworkElement scene = p switch
        {
            Page.General => new Keycaps(settings.Shortcut, 40, settings.CalmMotion),
            Page.Agents => new AgentsTalking(settings.CalmMotion),
            Page.Look => new Figure(92, still: settings.CalmMotion),
            Page.Voice => new Speaking(21, 54, settings.CalmMotion),
            Page.Hand => Glow.Glass(new Border { Width = 84, Height = 84, Child = Sign("palm", 40) }, 26),
            _ => Glow.Glass(new Border { Width = 84, Height = 84, Child = Glow.Icon(glyph, 34, s => s.Accent(90)) }, 26),
        };
        scene.VerticalAlignment = VerticalAlignment.Center;
        return scene;
    }

    // Building blocks

    private static StackPanel Card(string title, params FrameworkElement?[] rows)
    {
        var inside = new StackPanel();
        foreach (var row in rows.OfType<FrameworkElement>())
        {
            if (inside.Children.Count > 0) row.Margin = new(row.Margin.Left, row.Margin.Top + 17, row.Margin.Right, row.Margin.Bottom);
            inside.Children.Add(row);
        }
        var name = Glow.Text(title, 13, FontWeights.SemiBold, 0.6);
        name.Margin = new(6, 0, 0, 10);
        var pane = Glow.Glass(inside);
        pane.Padding = new(20);
        return new StackPanel { Margin = new(0, 0, 0, 24), Children = { name, pane } };
    }

    private static TextBlock Small(string text) => Glow.Text(text, 12, opacity: 0.6);

    private void Keep() => settings.Save();
    private void KeepAndTell() { settings.Save(); host.Reconfigure(); }

    // Pages

    private IEnumerable<FrameworkElement> General()
    {
        brain = new BrainPane(settings, host.Engine, host.Providers, () => { host.Reconfigure(); Later(); });
        yield return Card(L("AI provider", "الذكاء الاصطناعي"), brain);
        if (settings.Provider == "claude")
        {
            claude = new StackPanel();
            FillClaude();
            yield return Card("Claude Code", claude);
        }
        var problem = Small("");
        problem.Visibility = Visibility.Collapsed;
        yield return Card(L("Shortcut", "الاختصار"), new StackPanel { Children = { Glow.Row(L("Open Chef Driver", "افتح شيف درايفر"), Glow.Choice(L("Shortcut", "الاختصار"), [.. Shortcuts.All.Select(s => (s.name, s.name))], settings.Shortcut, name =>
        {
            settings.Shortcut = name;
            Keep();
            var works = host.UseShortcut();
            problem.Text = works ? "" : L($"{name} is used by another app. Pick another one, or click the icon.", $"الاختصار {name} مستخدم في برنامج تاني. اختار غيره، أو دوس على الأيقونة.");
            problem.Visibility = works ? Visibility.Collapsed : Visibility.Visible;
        })), problem } });
        var words = new TextBox { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 90, Text = settings.CustomInstructions, MaxHeight = 220, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalContentAlignment = VerticalAlignment.Top };
        keepWords = () => { if (words.Text.Trim() == settings.CustomInstructions) return; settings.CustomInstructions = words.Text.Trim(); KeepAndTell(); };
        words.LostKeyboardFocus += (_, _) => keepWords?.Invoke();
        yield return Card(L("Custom instructions", "تعليماتك"), Glow.Field(words, L("Custom instructions", "تعليماتك"), hint: L("e.g. Prefer keyboard shortcuts. My browser is Edge.", "مثلًا: استخدم اختصارات الكيبورد، والمتصفح بتاعي Edge.")), Small(L("Added to every task.", "بتتضاف على كل مهمة.")));
    }

    private string shownProvider = "";
    /// Another provider brings other cards.
    private void Later()
    {
        var kind = settings.Provider == "claude" ? "claude" : "api";
        if (shownProvider == kind) return;
        shownProvider = kind;
        Window.Dispatcher.BeginInvoke(() => { if (page != Page.General) return; page = (Page)(-1); Show(Page.General); }, DispatcherPriority.Background);
    }

    private void FillClaude()
    {
        shownProvider = "claude";
        if (claude is null) return;
        claude.Children.Clear();
        var status = new StackPanel { Orientation = Orientation.Horizontal };
        var line = Glow.Text(BrainPane.ClaudeLine, 13);
        line.VerticalAlignment = VerticalAlignment.Center;
        line.Margin = new(0, 0, 10, 0);
        status.Children.Add(line);
        status.Children.Add(Glow.Button(L("Check again", "راجع تاني"), () => { line.Text = L("Checking…", "براجع…"); brain?.AskClaude(); }));
        claude.Children.Add(Glow.Row(L("Status", "الحالة"), status));
        if ((string?)BrainPane.Claude?["version"] is { } version) claude.Children.Add(Glow.Row(L("Version", "الإصدار"), Glow.Text(version, 13, opacity: 0.7)));
        var path = new TextBox { Text = settings.ClaudePath };
        void Use() { var text = path.Text.Trim().Trim('"'); if (text == settings.ClaudePath) return; settings.ClaudePath = text; KeepAndTell(); brain?.AskClaude(); }
        path.LostKeyboardFocus += (_, _) => Use();
        path.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Use(); };
        claude.Children.Add(Glow.Row(L("Location", "مكان تاني"), Glow.Field(path, L("Claude Code path", "مكان برنامج Claude Code"), 330, (string?)BrainPane.Claude?["path"] ?? L("Found by itself", "بيلاقيه لوحده"))));
        if ((bool?)BrainPane.Claude?["signedIn"] == true) { Space(claude); return; }
        if (BrainPane.Claude is null) { Space(claude); return; }
        if ((bool?)BrainPane.Claude["installed"] == true && (string?)BrainPane.Claude["path"] is { } found) claude.Children.Add(ClaudeSignIn.Row(found, () => brain?.AskClaude()));
        else
        {
            claude.Children.Add(Small(L("Chef works with Claude Code and your Claude subscription. Install it from a PowerShell window, then come back and choose “Check again”:", "شيف بيشتغل ببرنامج Claude Code وباشتراكك في Claude. نزّله من شباك PowerShell، وبعدها ارجع هنا واختار «راجع تاني»:")));
            claude.Children.Add(Glow.Code("irm https://claude.ai/install.ps1 | iex"));
        }
        Space(claude);
    }

    private static void Space(StackPanel rows) { for (var i = 1; i < rows.Children.Count; i++) ((FrameworkElement)rows.Children[i]).Margin = new(0, 12, 0, 0); }

    private IEnumerable<FrameworkElement> Behavior()
    {
        var steps = Glow.Text(settings.MaxSteps.ToString(), 14, FontWeights.SemiBold);
        (steps.Width, steps.TextAlignment, steps.VerticalAlignment) = (44, TextAlignment.Center, VerticalAlignment.Center);
        void Step(int by) { settings.MaxSteps = Math.Clamp(settings.MaxSteps + by, 5, 200); steps.Text = settings.MaxSteps.ToString(); KeepAndTell(); }
        yield return Card(L("While it works", "وهو شغال"),
            Glow.Row(L("Mouse speed", "سرعة الماوس"), Glow.Choice(L("Mouse speed", "سرعة الماوس"), [("instant", L("Instant", "فوري")), ("fast", L("Fast", "سريع")), ("balanced", L("Balanced", "متوازن")), ("deliberate", L("Deliberate", "على مهله"))], settings.MouseSpeed, v => { settings.MouseSpeed = v; Keep(); })),
            Glow.Row(L("Screenshots", "صور الشاشة"), Glow.Choice(L("Screenshots", "صور الشاشة"), [("auto", L("Auto", "لوحده")), ("always", L("Always", "دايمًا")), ("never", L("Never", "أبدًا"))], settings.Screenshots, v => { settings.Screenshots = v; KeepAndTell(); })),
            Glow.Row(L("Screenshot width", "عرض صورة الشاشة"), Glow.Choice(L("Screenshot width", "عرض صورة الشاشة"), [(1024, L("1024 px", "1024 بكسل")), (1280, L("1280 px", "1280 بكسل")), (1568, L("1568 px", "1568 بكسل"))], settings.ScreenshotWidth, v => { settings.ScreenshotWidth = v; KeepAndTell(); })),
            Glow.Row(L("Max steps per task", "أقصى خطوات للمهمة"), new StackPanel { Orientation = Orientation.Horizontal, Children = { Glow.Button("−", () => Step(-5)), steps, Glow.Button("+", () => Step(5)) } }),
            Glow.Switch(L("Pause when I use the mouse or keyboard", "استنى لما أستخدم الماوس أو الكيبورد"), L("Whenever you touch the mouse or keyboard while Chef or his team works, everybody stands still, and goes on a moment after you let go. Turn it off to go on in another app while he works in the background.", "أول ما تلمس الماوس أو الكيبورد وشيف أو فريقه شغالين، الكل بيقف، وبيكمّلوا بعد ما تسيبه بلحظة. اقفله لو عايز تشتغل في برنامج تاني وهو شغال في الخلفية."), settings.PauseOnUserInput, v => { settings.PauseOnUserInput = v; Keep(); }),
            Glow.Switch(L("Run simple requests instantly", "نفّذ الطلبات البسيطة على طول"), L("Requests like “open Edge”, “new tab” or “scroll down” run straight away, without asking the AI model first.", "طلبات زي «افتح المتصفح» أو «صفحة جديدة» أو «انزل تحت» بتتنفذ فورًا، من غير ما يسأل الموديل الأول."), settings.InstantCommands, v => { settings.InstantCommands = v; KeepAndTell(); }),
            Glow.Switch(L("Take the short way", "خد الطريق القصير"), L("Chef works on files and Excel sheets directly, without opening windows, and uses the mouse only for the rest. Deleting a file or replacing what is in one always asks you first.", "شيف بيشتغل على الملفات وجداول الإكسيل مباشرة من غير ما يفتح شبابيك، وبيستخدم الماوس للباقي بس. حذف ملف أو استبدال اللي جواه بيسألك عليه الأول دايمًا."), settings.ShortWay, v => { settings.ShortWay = v; KeepAndTell(); }),
            Glow.Switch(L("Say what he is doing", "قول بيعمل إيه"), L("A line in the bubble shows the step Chef is at. Without it, the bubble only says that he works. He asks before sending, paying or deleting either way.", "سطر في الشريط بيوريك الخطوة اللي شيف فيها. من غيره الشريط بيقول إنه شغال بس. وفي الحالتين بيسألك قبل ما يبعت أو يدفع أو يحذف."), settings.ShowSteps, v => { settings.ShowSteps = v; Keep(); }));
        yield return Card(L("Longer tasks", "المهام الطويلة"),
            Glow.Row(L("The plan, and going on after a break", "الخطة، والتكملة بعد ما يقف"), Glow.Choice(L("The plan, and going on after a break", "الخطة، والتكملة بعد ما يقف"), [(false, L("Ask me first", "اسألني الأول")), (true, L("Go on alone", "كمّل لوحدك"))], settings.GoesOnAlone, v => { settings.GoesOnAlone = v; KeepAndTell(); })),
            Small(L("Chef splits a longer task into steps, tells you the plan and remembers where he is. After a lost connection, sleep or a restart he goes on from the same step, and always looks at the screen first. Sending, paying and deleting ask you either way.", "شيف بيقسم المهمة الطويلة خطوات، ويقول لك الخطة، ويفتكر هو فين. لو النت قطع أو الجهاز نام أو اتقفل، بيكمّل من نفس الخطوة، وبيبص على الشاشة الأول دايمًا. الإرسال والدفع والحذف بيسألك عليهم في كل الأحوال.")));
        void UseCard() { Keep(); host.UseCard(); }
        var small = Glow.Switch(L("Also after small tasks", "وبعد المهام الصغيرة كمان"), L("A card also for “I opened Edge”. Off: only when there is something to read.", "كارت حتى لو قال «فتحت البرنامج». لو مقفول: بيظهر بس لما يكون فيه حاجة تتقري."), settings.ShowsSmallResults, v => { settings.ShowsSmallResults = v; KeepAndTell(); });
        small.Visibility = settings.ShowsResults ? Visibility.Visible : Visibility.Collapsed;
        yield return Card(L("Cards and drawings on the screen", "الكروت والرسم على الشاشة"),
            Glow.Switch(L("Always show the result in a card", "ورّيني النتيجة في كارت دايمًا"), L("When Chef or his team is done, what they found or did comes up in a card, with its links to click on.", "لما شيف أو فريقه يخلّص، اللي لقاه أو عمله بيظهر في كارت، ومعاه لينكاته تدوس عليها."), settings.ShowsResults, v => { settings.ShowsResults = v; small.Visibility = v ? Visibility.Visible : Visibility.Collapsed; KeepAndTell(); }),
            small,
            Glow.Switch(L("Show answers as charts and tables", "ورّيني الإجابات في رسوم وجداول"), L("When an answer is easier to see, Chef shows a chart, a table, numbers, steps or a drawing next to his words. Every number says where it is from.", "لما الإجابة تتفهم أسهل بالعين، شيف بيوريك رسم بياني أو جدول أو أرقام أو خطوات جنب كلامه. وكل رقم مكتوب جه منين."), settings.VisualAnswers, v => { settings.VisualAnswers = v; KeepAndTell(); }),
            Glow.Row(L("The card stays", "الكارت بيفضل"), Glow.Choice(L("The card stays", "الكارت بيفضل"), [(30, L("30 s", "30 ثانية")), (60, L("1 min", "دقيقة")), (180, L("3 min", "3 دقايق")), (0, L("Until I close it", "لحد ما أقفله"))], settings.CardStays, v => { settings.CardStays = v; UseCard(); })),
            Glow.Row(L("Size", "الحجم"), Glow.Choice(L("Card size", "حجم الكارت"), [("small", L("Small", "صغير")), ("medium", L("Medium", "وسط")), ("large", L("Large", "كبير"))], settings.CardSize, v => { settings.CardSize = v; UseCard(); })),
            Glow.Row(L("Place", "المكان"), Glow.Choice(L("Card place", "مكان الكارت"), [("left", L("Left", "شمال")), ("middle", L("Middle", "في النص")), ("right", L("Right", "يمين"))], settings.CardPlace, v => { settings.CardPlace = v; UseCard(); })),
            Glow.Row(L("Kept cards are saved in", "الكروت اللي تحتفظ بيها بتتحفظ في"), CardFolder()),
            Small(L("The time starts again when you point at the card or ask about it. “Keep” also saves it as a picture. How see-through it is follows the calm bar.", "الوقت بيبدأ من الأول لما تقف على الكارت أو تسأل عنه. «احتفظ بها» بتحفظه صورة كمان. وشفافيته زي شفافية الشريط الهادي.")),
            Glow.Switch(L("Draw on the screen", "ارسم على الشاشة"), L("Chef may circle something or point at it with an arrow.", "شيف ممكن يحط دايرة على حاجة أو يشاور عليها بسهم."), settings.ShowDrawings, v => { settings.ShowDrawings = v; UseCard(); }),
            Glow.Row(L("Drawings stay", "الرسم بيفضل"), Glow.Choice(L("Drawings stay", "الرسم بيفضل"), [(10, L("10 s", "10 ثواني")), (30, L("30 s", "30 ثانية")), (0, L("Until I clear them", "لحد ما أمسحه"))], settings.DrawingsStay, v => { settings.DrawingsStay = v; Keep(); })),
            Small(L("To clear the card and the drawings, right-click Chef and choose “Clear the card and drawings”. A new task clears the drawings as well.", "عشان تمسح الكارت والرسم، دوس كليك يمين على شيف واختار «امسح الكارت والرسم». ومع كل مهمة جديدة الرسم بيتمسح لوحده.")));
        yield return Card(L("Memory", "الذاكرة"), Memory());
        yield return Card(L("On this PC", "على الجهاز ده"),
            Glow.Switch(L("Start with Windows", "ابدأ مع ويندوز"), L("Chef is there when you sign in.", "شيف بيبقى موجود أول ما تفتح الجهاز."), Startup.Enabled, v => { if (!SettingsStore.Trial) Startup.Enabled = v; }), // a trial copy leaves the installed app's start alone
            Glow.Switch(L("Calmer movements", "حركة أهدى"), L("Chef moves in simple lines, and nothing sways or bounces. Applies after a restart of Chef Driver.", "شيف بيتحرك في خطوط بسيطة، ومفيش حاجة بتتهز أو تنط. بتبدأ لما تقفل شيف درايفر وتفتحه تاني."), settings.ReduceMotion, v => { settings.ReduceMotion = v; Keep(); }));
    }

    /// Where kept cards go, with a way to another folder and back.
    private StackPanel CardFolder()
    {
        var where = Small("");
        (where.TextTrimming, where.MaxWidth, where.VerticalAlignment, where.Margin) = (TextTrimming.CharacterEllipsis, 210, VerticalAlignment.Center, new(0, 0, 10, 0));
        string Now() => settings.CardFolder.Length > 0 ? settings.CardFolder : SettingsStore.UsualCardFolder;
        Button reset = null!;
        void Say() { (where.Text, where.ToolTip, reset.Visibility) = (settings.CardFolder.Length > 0 ? settings.CardFolder : L("Pictures › Chef", "الصور، فولدر Chef"), Now(), settings.CardFolder.Length > 0 ? Visibility.Visible : Visibility.Collapsed); }
        void Use(string folder) { settings.CardFolder = folder; Keep(); Say(); }
        var choose = Glow.Button(L("Choose…", "اختار…"), () =>
        {
            var ask = new Microsoft.Win32.OpenFolderDialog { Title = L("Where kept cards are saved", "مكان حفظ الكروت"), InitialDirectory = System.IO.Directory.Exists(Now()) ? Now() : "" };
            if (ask.ShowDialog(Window) == true) Use(ask.FolderName);
        });
        reset = Glow.Button(L("Reset", "رجّعه"), () => Use(""));
        var show = Glow.Button(L("Show", "ورّيني"), () =>
        {
            // The folder only exists once something was kept.
            try { System.IO.Directory.CreateDirectory(Now()); System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(Now()) { UseShellExecute = true }); }
            catch (Exception e) when (e is System.IO.IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception) { where.Text = e.Message; }
        });
        Say();
        return new StackPanel { Orientation = Orientation.Horizontal, Children = { where, choose, reset, show } };
    }

    /// The switch, and what is kept now: every note can be removed, or everything at once.
    private FrameworkElement[] Memory()
    {
        var list = new StackPanel();
        void Show()
        {
            list.Children.Clear();
            var notes = MemoryFile.Notes;
            foreach (var note in notes)
            {
                var row = new DockPanel { Margin = new(0, 5, 0, 5) };
                var gone = Glow.Click(Glow.Icon("\uE711", 11, s => s.Ink(0.6)), L("Forget: ", "انسى: ") + note, () => { MemoryFile.Remove(note); Show(); });
                (gone.Padding, gone.VerticalAlignment) = (new(8), VerticalAlignment.Center);
                DockPanel.SetDock(gone, Dock.Right);
                row.Children.Add(gone);
                var words = Glow.Text(note, 13, opacity: 0.85);
                (words.VerticalAlignment, words.TextWrapping) = (VerticalAlignment.Center, TextWrapping.Wrap);
                if (Speaker.LanguageOf(note) == "ar") words.FlowDirection = FlowDirection.RightToLeft;
                row.Children.Add(words);
                list.Children.Add(row);
            }
            var tasks = MemoryFile.Tasks.Count;
            if (notes.Count == 0 && tasks == 0) { list.Children.Add(Small(L("Nothing yet. Say for example “remember that my reports go in Excel”.", "مفيش حاجة لسه. قول مثلًا «افتكر إن تقاريري بتتكتب في الإكسيل»."))); return; }
            if (tasks > 0) list.Children.Add(Small(tasks == 1 ? L("And your last task with its result.", "ومعاهم آخر مهمة ليك ونتيجتها.") : Counted(tasks, "of your last tasks with their results.", "", "ومعاهم آخر مهمتين ليك ونتايجهم.", "مهام أخيرة بنتايجهم.", "مهمة أخيرة بنتايجهم.")));
            var sure = false;
            Button clear = null!;
            clear = Glow.Button(L("Forget everything", "انسى كل حاجة"), async () =>
            {
                if (sure) { MemoryFile.Clear(); Show(); return; }
                sure = true;
                Glow.Retitle(clear, L("Sure? Forget it all", "أكيد؟ انسى كله"));
                await Task.Delay(4000);
                sure = false;
                Glow.Retitle(clear, L("Forget everything", "انسى كل حاجة"));
            });
            (clear.HorizontalAlignment, clear.Margin) = (HorizontalAlignment.Left, new(0, 8, 0, 0));
            list.Children.Add(clear);
        }
        Show();
        return
        [
            Glow.Switch(L("Remember between tasks", "افتكر من مهمة للتانية"), L("Chef keeps what you ask him to remember, and your last tasks, so “the same as last time” works. It stays in a file on this PC and goes to your AI model with a task. Passwords and codes are never kept.", "شيف بيحفظ اللي تطلب منه يفتكره، وآخر مهامك، عشان «زي المرة اللي فاتت» تنفع. ده بيفضل في ملف على جهازك، وبيروح للموديل مع المهمة. كلمات السر والأكواد عمرها ما بتتحفظ."), settings.Memory, v => { settings.Memory = v; KeepAndTell(); }),
            list,
        ];
    }

    private IEnumerable<FrameworkElement> Looks()
    {
        var more = new StackPanel();
        yield return Card(L("Language", "اللغة"), Glow.Row(L("Language of the app", "لغة البرنامج"), Languages(settings)),
            Small(L("All of Chef Driver is written in it. He answers you in the language you speak or write to him.", "شيف درايفر كله بيتكتب بيها. وهو بيرد عليك باللغة اللي تكلمه أو تكتب له بيها.")));
        yield return Card(L("How Chef looks", "شكل شيف"), new LookChoice(settings, UseLook), Small(L("The change shows at once, also while Chef works.", "التغيير بيظهر على طول، حتى وشيف شغال.")));
        more.Children.Add(Card(L("The calm look", "الشكل الهادي"),
            Glow.Row(L("Agents on the screen", "الوكلاء على الشاشة"), Glow.Choice(L("Agents on the screen", "الوكلاء على الشاشة"), [("ring", L("Ring", "حلقة")), ("arrow", L("Pointer", "مؤشر")), ("chef", L("Chef", "شيف"))], settings.AgentForm, v => { settings.AgentForm = v; Keep(); UseLook(); })),
            Glow.Row(L("Light", "الإضاءة"), Glow.Choice(L("Light", "الإضاءة"), [("system", L("Like Windows", "زي ويندوز")), ("dark", L("Dark", "غامق")), ("light", L("Light", "فاتح"))], settings.Tone, v => { settings.Tone = v; Keep(); UseLook(); })),
            Glow.Row(L("See-through bar", "شفافية الشريط"), Glow.Choice(L("See-through bar", "شفافية الشريط"), [("none", L("Off", "مقفول")), ("little", L("A little", "شوية")), ("more", L("More", "أكتر"))], settings.SeeThrough, v => { settings.SeeThrough = v; Keep(); host.UseLook(); })),
            Small(L("Drag the bar to move it along the lower edge of any screen.", "اسحب الشريط عشان تنقله على الحرف اللي تحت في أي شاشة."))));
        yield return more.Wear(s => more.Visibility = s.IsCalm ? Visibility.Visible : Visibility.Collapsed);
    }

    /// Each language by its own name in the other's place would be found by nobody: so both are named in the language of the interface, as on the Mac.
    internal static FrameworkElement Languages(SettingsStore settings) => Glow.Choice(L("Language of the app", "لغة البرنامج"), [("ar", L("Arabic", "العربية")), ("en", L("English", "الإنجليزية"))], IsArabic ? "ar" : "en",
        v => System.Windows.Threading.Dispatcher.CurrentDispatcher.BeginInvoke(() => Choose(settings, v))); // a moment later: the page is built anew

    private IEnumerable<FrameworkElement> Agents()
    {
        yield return Card(L("Working together", "الشغل مع بعض"),
            Glow.Switch(L("Work as a team", "اشتغلوا فريق"), L("On: a task that needs several apps goes to several agents by itself. Off: one agent does your task, unless you say “as a team”. It is the same switch as the three-people button in the bar: change it here or there.", "لو شغال: المهمة اللي محتاجة كذا برنامج بتتوزع على كذا وكيل لوحدها. لو مقفول: وكيل واحد بيعمل شغلك، إلا لو قلت «كفريق». ده هو نفس زرار التلات أشخاص اللي في الشريط: اللي تغيّره هنا بيتغيّر هناك."), settings.SplitsAlone, v => { settings.SplitsAlone = v; Keep(); host.ShowTeam(); }),
            Glow.Switch(L("Share the screen between agents", "قسّم الشاشة بين الوكلاء"), L("When several agents work at the same time, each one gets its own part of the screen, so they never get in each other's way.", "لما كذا وكيل يشتغلوا مع بعض، كل واحد بياخد جزء من الشاشة، عشان محدش يعطّل التاني."), settings.SplitScreen, v => { settings.SplitScreen = v; Keep(); }),
            Glow.Switch(L("Work in the background", "اشتغلوا في الخلفية"), L("Chef works in his own window and borrows your mouse and keyboard only for a moment, when your hands are still. With “Pause when I use the mouse or keyboard” off, you can go on in another app meanwhile.", "شيف بيشتغل في الشباك بتاعه، وبيستلف منك الماوس والكيبورد لحظة بس لما إيدك تكون ثابتة. فلو «استنى لما أستخدم الماوس أو الكيبورد» مقفول، تقدر تكمّل شغلك في برنامج تاني."), settings.Background, v => { settings.Background = v; Keep(); }),
            Small(L("These take effect for the next task.", "دي بتبدأ من المهمة الجاية.")));
        yield return Card(L("How agents look", "شكل الوكلاء"),
            Glow.Switch(L("Speech bubbles", "فقاعات الكلام"), L("A small bubble under the agent shows in writing what it answers you, in the agent's own colour. Whether he also says it aloud is chosen under Voice.", "فقاعة صغيرة تحت الوكيل مكتوب فيها بيرد عليك بإيه، بلونه هو. أما هيقولها بصوته ولا لأ، فده من صفحة الصوت."), settings.SpeechBubbles, v => { settings.SpeechBubbles = v; Keep(); }),
            Glow.Switch(L("Glow around the window an agent controls", "نور حوالين الشباك اللي الوكيل ماسكه"), L("A thin, bright frame in the agent's colour around the window it is working in.", "إطار رفيع ومنوّر بلون الوكيل حوالين الشباك اللي بيشتغل فيه."), settings.WindowGlow, v => { settings.WindowGlow = v; Keep(); }));
    }
    private static (string id, string name)[] languages =>
    [
        ("auto", L("Recognize it by itself", "يعرفها لوحده")), ("ar", L("Arabic", "العربية")), ("en", L("English", "الإنجليزية")), ("fr", L("French", "فرنساوي")), ("de", L("German", "ألماني")), ("es", L("Spanish", "إسباني")), ("it", L("Italian", "إيطالي")), ("pt", L("Portuguese", "برتغالي")), ("nl", L("Dutch", "هولندي")),
        ("pl", L("Polish", "بولندي")), ("tr", L("Turkish", "تركي")), ("ru", L("Russian", "روسي")), ("ur", L("Urdu", "أردو")), ("hi", L("Hindi", "هندي")), ("ja", L("Japanese", "ياباني")), ("ko", L("Korean", "كوري")), ("zh", L("Chinese", "صيني")),
    ];

    private IEnumerable<FrameworkElement> Voice()
    {
        var state = Glow.Text("", 13, opacity: 0.75);
        state.VerticalAlignment = VerticalAlignment.Center;
        var get = Glow.Button(L("Download", "نزّله"), () => _ = Task.Run(async () => { try { await ChefDriver.VoiceModel.Get(settings.VoiceModel); } catch (Exception) { } }));
        get.Margin = new(10, 0, 0, 0);
        void Show()
        {
            var here = ChefDriver.VoiceModel.IsHere(settings.VoiceModel);
            state.Text = ChefDriver.VoiceModel.Busy || ChefDriver.VoiceModel.State.StartsWith("Couldn't", StringComparison.Ordinal) ? ChefDriver.VoiceModel.Shown : here ? L("Ready", "جاهز") : L("Not downloaded yet", "لسه مش متنزّل");
            get.Visibility = here || ChefDriver.VoiceModel.Busy ? Visibility.Collapsed : Visibility.Visible;
        }
        void Tell() => Window.Dispatcher.BeginInvoke(Show);
        ChefDriver.VoiceModel.Changed += Tell;
        state.Unloaded += (_, _) => ChefDriver.VoiceModel.Changed -= Tell;
        Show();
        var way = Small("");
        void Explain() => way.Text = settings.AlwaysListen
            ? L("The microphone stays on and waits for his name, on this PC only. What is said before his name is not kept and goes nowhere. A small microphone on Chef shows it all the time. The speech model stays in memory.", "الميكروفون بيفضل شغال ومستني اسمه، على الجهاز ده بس. الكلام اللي قبل اسمه ما بيتحفظش وما بيروحش في حتة. ميكروفون صغير على شيف بيبيّن كده طول الوقت. وموديل السمع بيفضل في الذاكرة.")
            : L("The microphone is off until you click it. Then everything you say is for Chef, and it goes off by itself when nobody speaks.", "الميكروفون مقفول لحد ما تدوس عليه. بعدها كل اللي بتقوله لشيف. وبيقفل لوحده لما محدش يتكلم.");
        Explain();
        yield return Card(L("Talking with Chef", "الكلام مع شيف"),
            Glow.Row(L("Listen", "السمع"), Glow.Choice(L("Listen", "السمع"), [(false, L("When I click", "لما أدوس")), (true, L("Always, for “Hey Chef”", "دايمًا، لما أقول «يا شيف»"))], settings.AlwaysListen, v => { settings.AlwaysListen = v; Keep(); Explain(); host.UseListening(); })),
            way,
            Small(L("Say “Hey Chef”, then what you want. While he works: “Hey Chef, wait”, “make it March”, “go on” or “stop”. A plain yes is enough to send something; for paying and deleting, say the word that he shows on the screen.", "قول «يا شيف» وبعدها طلبك. وهو شغال: «يا شيف، استنى»، «خليها شهر مارس»، «كمّل»، أو «وقف». كلمة أيوه بتكفي للإرسال. أما الدفع والحذف، فقول الكلمة اللي بيوريهالك على الشاشة.")),
            Glow.Switch(L("Let Claude find out what is meant for Chef", "خلّي Claude يعرف الكلام لشيف ولا لأ"), L("While Chef listens, after his name or while he waits for an answer, the words said around him go to Claude (or the model you chose), which tells him what is for him and what is only talk. Never what is said before his name, and never your voice.", "وهو صاحي وسامعك، الكلام اللي بيتقال حواليه بيروح لـ Claude (أو الموديل اللي اخترته) عشان يفرّق بين اللي ليه واللي بينكم. الكلام اللي قبل اسمه ما بيروحش، وصوتك ما بيروحش أبدًا. لو قفلته، جهازك بس اللي بيقرر، وهيغلط أكتر شوية."), settings.Understands, v => { settings.Understands = v; Keep(); }));
        var more = new StackPanel { Margin = new(0, 13, 0, 0), Children =
        {
            Glow.Row(L("Of a long answer", "لو الرد طويل"), Glow.Choice(L("Of a long answer", "لو الرد طويل"), [(false, L("All of it", "كله")), (true, L("Only the point", "الخلاصة بس"))], settings.SaysShort, v => { settings.SaysShort = v; Keep(); })),
            Glow.Switch(L("Tell me how far he is", "قول لي وصل لفين"), L("In a longer task he also says the plan and each finished step.", "في المهمة الطويلة بيقول كمان الخطة وكل خطوة خلصت."), settings.TellsSteps, v => { settings.TellsSteps = v; Keep(); }),
        } };
        ((FrameworkElement)more.Children[1]).Margin = new(0, 13, 0, 0);
        var when = new StackPanel();
        // Another voice can bring another answer to "when", as long as the user never chose one.
        void Aloud()
        {
            when.Children.Clear();
            when.Children.Add(Glow.Row(L("He answers aloud", "يرد بصوته"), Glow.Choice(L("He answers aloud", "يرد بصوته"), [("always", L("Always", "دايمًا")), ("spoken", L("When I talk to him", "لما أكلمه بصوتي")), ("never", L("Never", "أبدًا"))], settings.SpeaksWhen, v => { settings.Speaks = v; Keep(); More(); })));
            More();
        }
        void More() => more.Visibility = settings.SpeaksWhen == "never" ? Visibility.Collapsed : Visibility.Visible;
        Aloud();
        foreach (var card in LivePane.Cards(settings, Card, () => { host.UseVoice(); Aloud(); })) yield return card;
        yield return Card(L("What he says aloud", "بيقول إيه بصوته"), new StackPanel { Children = { when, more } },
            Small(L("Everything is always on the screen as well. It is said with the voice chosen above.", "كل حاجة مكتوبة على الشاشة برضه. وبيقولها بالصوت المختار فوق.") + (Speaker.HasVoice("ar") || settings.VoiceServer != "local" ? "" : L(" For Arabic with “This PC”, add an Arabic voice in Windows Settings > Time & language > Speech.", " عشان «الجهاز ده» يتكلم عربي، ضيف صوت عربي من إعدادات ويندوز: الوقت واللغة، ثم الكلام."))));
        yield return Card(L("Listening", "السمع"),
            Glow.Row(L("Language", "لغة الكلام"), new Glow.Menu(L("Language", "لغة الكلام"), languages, settings.VoiceLanguage, v => { settings.VoiceLanguage = v; Keep(); host.UseVoice(); })),
            Glow.Row(L("Listens with", "بيسمع بـ"), Glow.Choice(L("Listens with", "بيسمع بـ"), ChefDriver.VoiceModel.Choices, ChefDriver.VoiceModel.Chosen(settings.VoiceModel), v => { settings.VoiceModel = v; Keep(); Show(); host.UseVoice(); })),
            Glow.Row(L("Speech model", "موديل السمع"), new StackPanel { Orientation = Orientation.Horizontal, Children = { state, get } }),
            Glow.Row(L("Send after a pause of", "ابعت بعد سكوت"), Glow.Choice(L("Pause", "السكوت"), [(0.5, L("0.5 s", "0.5 ث")), (0.8, L("0.8 s", "0.8 ث")), (1.2, L("1.2 s", "1.2 ث")), (1.8, L("1.8 s", "1.8 ث"))], settings.VoicePause, v => { settings.VoicePause = v; Keep(); host.UseVoice(); })),
            Glow.Switch(L("Start while I'm still talking", "ابدأ وأنا لسه بتكلم"), L("Chef begins at your first short breath, and adds the rest of what you say while he already works.", "شيف بيبدأ مع أول نفَس تاخده، وبيزوّد باقي كلامك وهو شغال."), settings.StartEarly, v => { settings.StartEarly = v; Keep(); host.UseVoice(); }),
            Small(L("With “This PC”, your voice is turned into text here and is never sent anywhere.", "مع «الجهاز ده»، صوتك بيتحول لكتابة هنا وما بيتبعتش لأي مكان.") + (WindowsEars.OnlyEnglish ? L(" What comes with Windows knows only English on this PC; the recommended one knows Arabic and English.", " سمع ويندوز على الجهاز ده بيعرف إنجليزي بس. الموديل المرشّح بيعرف عربي وإنجليزي.") : "")));
    }
    private IEnumerable<FrameworkElement> Connections()
    {
        var details = new StackPanel();
        var problem = Small("");
        var more = new StackPanel { Children = { details } };
        void Apply()
        {
            Keep();
            problem.Text = host.UseConnector() ?? "";
            problem.Visibility = problem.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            more.Visibility = settings.Connector ? Visibility.Visible : Visibility.Collapsed;
        }
        var port = new TextBox { Text = settings.ConnectorPort.ToString(), MaxLength = 5 };
        var examples = new StackPanel();
        void Examples()
        {
            var ask = "$token = Get-Content \"$env:APPDATA\\Chef Driver\\connector-token\"\nInvoke-RestMethod http://127.0.0.1:" + settings.ConnectorPort;
            examples.Children.Clear();
            examples.Children.Add(Glow.Code(ask + "/v1/tasks -Method Post -Headers @{Authorization=\"Bearer $token\"} `\n  -Body '{\"task\":\"open Calculator\"}'"));
            examples.Children.Add(Glow.Code(ask + "/v1/status -Headers @{Authorization=\"Bearer $token\"}"));
        }
        port.LostKeyboardFocus += (_, _) =>
        {
            if (int.TryParse(port.Text, out var number) && number is >= 1024 and <= 65535 && number != settings.ConnectorPort) { settings.ConnectorPort = number; Examples(); Apply(); }
            port.Text = settings.ConnectorPort.ToString();
        };
        Button copy = null!, renew = null!;
        copy = Glow.Button(L("Copy", "انسخ"), async () => { ConnectorToken.Copy(); Glow.Retitle(copy, L("Copied", "اتنسخ")); await Task.Delay(1500); Glow.Retitle(copy, L("Copy", "انسخ")); });
        var sure = false;
        renew = Glow.Button(L("Make a new one", "اعمل واحد جديد"), async () =>
        {
            if (!sure) { sure = true; Glow.Retitle(renew, L("Sure? Connected apps stop working", "أكيد؟ البرامج المربوطة هتقف")); await Task.Delay(4000); if (sure) { sure = false; Glow.Retitle(renew, L("Make a new one", "اعمل واحد جديد")); } return; }
            sure = false;
            ConnectorToken.Renew();
            Glow.Retitle(renew, L("New one made", "اتعمل واحد جديد"));
            await Task.Delay(1500);
            Glow.Retitle(renew, L("Make a new one", "اعمل واحد جديد"));
        });
        renew.Margin = new(8, 0, 0, 0);
        details.Children.Add(Glow.Row(L("Port on this PC (127.0.0.1)", "رقم المنفذ على الجهاز ده (127.0.0.1)"), Glow.Field(port, L("Port", "رقم المنفذ"), 84)));
        details.Children.Add(Glow.Row(L("Secret token", "المفتاح السري"), new StackPanel { Orientation = Orientation.Horizontal, Children = { copy, renew } }));
        yield return Card(L("Connector", "الموصّل"),
            Glow.Switch(L("Let other apps send tasks", "خلّي برامج تانية تبعت مهام"), L("Opens a small door that works on this PC only. An app such as OpenBot or Claude Code can then hand Chef a task and read the result. Risky steps still ask you on the screen.", "بيفتح باب صغير بيشتغل على الجهاز ده بس. ساعتها برنامج تاني، زي OpenBot، يقدر يدّي شيف درايفر مهمة ويقرا نتيجتها. لازم يكون معاه المفتاح السري اللي تحت. الخطوات الخطرة (الإرسال والدفع والحذف) بتسألك على الشاشة برضه. ومقفول من الأساس."), settings.Connector, v => { settings.Connector = v; Apply(); }),
            problem, more,
            Small(L("The token is a long secret. Only apps you give it to can use the door.", "المفتاح ده سر طويل، ومحدش يستخدم الباب غير البرامج اللي تدّيهولها.")));
        yield return Card(L("Connect an app that speaks MCP", "اربط برنامج وكلاء"),
            Small(L("It gets three tools: run_task, get_status and stop_task.", "انسخ الإعداد ده وحطه في برنامج الوكلاء اللي عندك (زي OpenBot أو Claude Code). بعدها يقدر يبعت لشيف مهمة، ويسأل عن حالتها، ويوقفها.")),
            Glow.Code("{\n  \"mcpServers\": {\n    \"chef-driver\": {\n      \"command\": " + System.Text.Json.JsonSerializer.Serialize(Environment.ProcessPath ?? "ChefDriver.exe", new System.Text.Json.JsonSerializerOptions { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }) + ",\n      \"args\": [\"--mcp-stdio\"]\n    }\n  }\n}"));
        yield return Card(L("Connect with a web request", "اربط بطلب ويب"),
            Small(L("Any program can send a task. The token is read from its file, so it never appears in the command.", "أي برنامج يقدر يبعت مهمة بطلب ويب عادي. المفتاح بيتقري من ملفه، فمش بيظهر في الأمر.")), examples,
            Small(L("GET /v1/manifest describes everything for a program, and POST /v1/stop stops the task.", "الأمر الأول بيبدأ مهمة (واحدة في المرة)، والتاني بيوريك الحالة والرد.")));
        Examples();
        problem.Text = settings.Connector ? host.UseConnector() ?? "" : "";
        problem.Visibility = problem.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        more.Visibility = settings.Connector ? Visibility.Visible : Visibility.Collapsed;
    }

    private IEnumerable<FrameworkElement> Permissions()
    {
        static FrameworkElement Line(string glyph, string title, string detail, string state, bool good, Action? act = null, string action = "")
        {
            var tile = new Border { Width = 38, Height = 38, CornerRadius = new(11), Child = Glow.Icon(glyph, 17, s => good ? s.OnAccent(0.8) : s.Ink(0.8)) };
            tile.Wear(s => tile.Background = good ? s.Accent() : s.Fill(0.08));
            DockPanel.SetDock(tile, Dock.Left);
            var right = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Margin = new(14, 0, 0, 0) };
            var words = Glow.Text(state, 13, FontWeights.SemiBold);
            words.Wear(s => words.Foreground = good ? s.AccentWords : s.Ink(0.7));
            words.VerticalAlignment = VerticalAlignment.Center;
            right.Children.Add(words);
            if (act is not null) { var b = Glow.Button(action, act); b.Margin = new(12, 0, 0, 0); right.Children.Add(b); }
            DockPanel.SetDock(right, Dock.Right);
            return new DockPanel { Children = { tile, right, new StackPanel { Margin = new(14, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, Children = { Glow.Text(title, 14, FontWeights.SemiBold), Small(detail) } } } };
        }
        static void Open(string page) => Process.Start(new ProcessStartInfo("ms-settings:" + page) { UseShellExecute = true })?.Dispose();
        var (ears, eyes) = (Microphone.Allowed, HandCamera.Allowed);
        yield return Card(L("On this PC", "على الجهاز ده"),
            Line("\uE7B3", L("See the screen", "يشوف الشاشة"), L("Reads the front window, and takes a picture when the text isn't enough.", "بيقرا الشباك اللي قدام، وبياخد صورة لما الكلام اللي عليه ما يكفيش."), L("On", "شغال"), true),
            Line("\uE8B0", L("Mouse and keyboard", "الماوس والكيبورد"), L("Clicks and types for you. Password fields always ask first.", "بيدوس وبيكتب بدالك. خانات كلمة السر بيسألك عليها الأول دايمًا."), L("On", "شغال"), true),
            Line("\uE720", L("Microphone", "الميكروفون"), settings.AlwaysListen ? L("Always on, waiting for his name. What is said before it never leaves this PC.", "شغال دايمًا ومستني اسمه. الكلام اللي قبل اسمه ما بيخرجش من الجهاز.") : L("Only while you talk to Chef. Your speech is turned into text on this PC.", "وإنت بتكلم شيف بس. كلامك بيتحول لكتابة على جهازك."), ears ? L("On", "شغال") : L("Off", "مقفول"), ears, () => Open("privacy-microphone"), L("Open Settings", "افتح الإعدادات")),
            Line("\uE722", L("Camera", "الكاميرا"), L("Only while you use or try your hand in place of the mouse. The picture stays in memory and is never kept or sent.", "وإنت بتستخدم إيدك بدل الماوس أو بتجربها بس. الصورة ما بتتحفظش ولا بتتبعت."), eyes ? L("Allowed", "مسموح") : L("Off", "مقفول"), eyes, () => Open("privacy-webcam"), L("Open Settings", "افتح الإعدادات")));
        yield return Card(L("Good to know", "للعلم"), Small(L("Windows doesn't let Chef click in apps that run as administrator, on the lock screen, or in its own permission questions. That is on purpose, and Chef doesn't work around it.", "ويندوز ما بيسمحش لشيف يدوس في البرامج اللي شغالة كمسؤول، ولا على شاشة القفل، ولا في أسئلة الأذونات بتاعته. ده مقصود، وشيف ما بيلفّش حواليه.")));
    }

    // What the engine answers

    public void Hear(string name, JsonObject p)
    {
        if (name == "routines") { routines?.Hear(p); return; }
        brain?.Hear(name, p);
        if (name == "claudeStatus") FillClaude();
    }
}

/// Three agents in conversation: whoever talks is looked at by the others.
internal sealed class AgentsTalking : StackPanel
{
    public AgentsTalking(bool calm)
    {
        Orientation = Orientation.Horizontal;
        double[] hues = [272, Chef3D.ChefHue, 30];
        var figures = hues.Select(h => new Figure(46, h, calm) { Margin = new(17, 0, 17, 0), RenderTransform = new TranslateTransform() }).ToArray();
        foreach (var f in figures) Children.Add(f);
        var speaker = 0;
        void Turn()
        {
            for (var i = 0; i < 3; i++)
            {
                figures[i].Mood = i == speaker ? Mood.Talking : Mood.Happy;
                figures[i].Gaze = new(i == speaker ? (i == 0 ? 0.9 : i == 2 ? -0.9 : 0) : Math.Sign(speaker - i) * 0.9, 0);
                ((TranslateTransform)figures[i].RenderTransform).BeginAnimation(TranslateTransform.YProperty, Skin.Now(this).Move(i == speaker ? Skin.Now(this).IsCalm ? -3 : -7 : 0, 380));
                // A ring has no face: the one who talks is the clear one.
                figures[i].Opacity = Skin.Now(this).IsCalm && i != speaker ? 0.5 : 1;
            }
        }
        this.Wear(_ => Turn());
        if (calm) return;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.8) };
        timer.Tick += (_, _) => { speaker = (speaker + Random.Shared.Next(1, 3)) % 3; Turn(); };
        Loaded += (_, _) => timer.Start();
        Unloaded += (_, _) => timer.Stop();
    }
}
