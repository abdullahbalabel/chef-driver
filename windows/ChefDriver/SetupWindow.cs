using System.Diagnostics;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace ChefDriver;

/// First run: Chef introduces himself and asks for one thing at a time: a brain, and ears if the user likes.
/// Windows needs no permission for the rest.
internal sealed class SetupWindow
{
    private enum Step { Hello, Look, Brain, Voice, Ready }

    private static (string title, string text, Mood mood)[] words =>
    [
        (L("Hi, I'm Chef.", "أهلًا، أنا شيف."), L("Tell me what you want done on your PC. I click, type and point things out while you watch, and I ask before anything risky.", "قول لي عايز إيه يتعمل على جهازك. أنا بدوس وبكتب وبشاور وإنت بتتفرج، وبسألك قبل أي حاجة خطرة."), Mood.Happy),
        (L("Pick my look.", "اختار شكلي."), L("Playful, or calm and out of the way. I work the same in both, and you can switch at any time in Settings.", "مرح، أو هادي وبعيد عن شغلك. بشتغل بنفس الطريقة في الاتنين، وتقدر تغيّر في أي وقت من الإعدادات."), Mood.Proud),
        (L("Pick my brain.", "اختار عقلي."), L("The AI model that reads your screen and decides the next step. You can change it whenever you like.", "موديل الذكاء الاصطناعي اللي بيقرا شاشتك ويقرر الخطوة الجاية. تقدر تغيّره وقت ما تحب."), Mood.Thinking),
        (L("Rather talk?", "تحب نتكلم؟"), L("Hold a conversation instead of typing. Your speech is turned into text on this PC. You can skip this.", "كلّمني بدل ما تكتب. كلامك بيتحول لكتابة على جهازك. وتقدر تعدّي الخطوة دي."), Mood.Talking),
        (L("We're ready.", "جاهزين."), L("Press the shortcut anywhere and tell me what you need. Press Esc twice to stop me at any moment.", "دوس على الاختصار من أي مكان وقول لي عايز إيه. ودوس زرار esc مرتين عشان توقفني في أي لحظة."), Mood.Proud),
    ];

    public Window Window { get; }
    private readonly SettingsHost host;
    private readonly SettingsStore settings;
    private readonly Action finished;
    private Backdrop backdrop = null!;
    private Figure chef = null!;
    private readonly RadialGradientBrush halo = new(Color.FromArgb(56, Glow.Lime.R, Glow.Lime.G, Glow.Lime.B), Color.FromArgb(0, Glow.Lime.R, Glow.Lime.G, Glow.Lime.B));
    private Grid pageHolder = new() { VerticalAlignment = VerticalAlignment.Center };
    private StackPanel dots = new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
    private Button main = null!, skip = null!;
    private readonly Grid root = new();
    private readonly DispatcherTimer watch = new() { Interval = TimeSpan.FromSeconds(1) };
    private BrainPane? brain;
    private StackPanel? brainArea;
    private Step step = (Step)(-1);

    public SetupWindow(SettingsHost host, Action finished, string start = "Hello")
    {
        (this.host, settings, this.finished) = (host, host.Settings, finished);
        Skin.Choose(settings);
        Build();
        Window = Glow.Window(L("Welcome to Chef Driver", "أهلًا بيك في شيف درايفر"), 976, Math.Min(640, SystemParameters.WorkArea.Height), false, root, settings);
        // Coming back from a terminal (after signing in) or from Windows Settings checks again.
        Window.Activated += (_, _) => { if (step == Step.Brain && brain is { Ready: false }) brain.AskClaude(); };
        watch.Tick += (_, _) => Refresh();
        Window.Loaded += (_, _) => watch.Start();
        Window.Closed += (_, _) => { watch.Stop(); settings.Welcomed = true; settings.Save(); };
        Go(Enum.Parse<Step>(start));
        host.Engine.Send("claudeStatus", new() { ["claudePath"] = settings.ClaudePath });
    }

    /// Everything around the page, in the language of now.
    private void Build()
    {
        backdrop = new Backdrop(1, settings.CalmMotion);
        chef = new Figure(218, still: settings.CalmMotion);
        var floating = new TranslateTransform();
        chef.RenderTransform = floating;
        var lights = new Grid { Children = {
            new Ellipse { Width = 440, Height = 440, Fill = halo, Margin = new(-30) },
            new Ellipse { Width = 350, Height = 104, Fill = new RadialGradientBrush(Color.FromArgb(130, Glow.Lime.R, Glow.Lime.G, Glow.Lime.B), Color.FromArgb(0, Glow.Lime.R, Glow.Lime.G, Glow.Lime.B)), RenderTransform = new TranslateTransform(0, 162) } } };
        var stage = new Grid { Width = 400, Margin = new(10, 0, 0, 0), Children = { lights, chef } };
        // Chef floats over a pool of light; in the calm look nothing does.
        stage.Wear(s =>
        {
            lights.Visibility = s.IsCalm ? Visibility.Collapsed : Visibility.Visible;
            floating.BeginAnimation(TranslateTransform.YProperty, s.IsCalm || settings.CalmMotion ? null : new DoubleAnimation(8, -8, TimeSpan.FromSeconds(1.9)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever, EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut } });
        });

        main = Glow.Button(L("Let's go", "يلا بينا"), Main, filled: true, large: true);
        main.IsDefault = true;
        var later = Glow.Text(L("Skip", "عدّيها"), 13.5, FontWeights.Medium, 0.6);
        skip = Glow.Click(later, L("Skip", "عدّيها"), Next);
        (skip.VerticalAlignment, skip.Margin) = (VerticalAlignment.Center, new(0, 0, 18, 0));
        var foot = new DockPanel { Height = 50 };
        DockPanel.SetDock(main, Dock.Right);
        DockPanel.SetDock(skip, Dock.Right);
        foot.Children.Add(main);
        foot.Children.Add(skip);
        foot.Children.Add(dots);
        var right = new DockPanel { Margin = new(0, 48, 54, 32) };
        DockPanel.SetDock(foot, Dock.Bottom);
        right.Children.Add(foot);
        right.Children.Add(pageHolder);
        var both = new DockPanel();
        DockPanel.SetDock(stage, Dock.Left);
        both.Children.Add(stage);
        both.Children.Add(right);
        root.FlowDirection = Side;
        root.Children.Clear();
        root.Children.Add(backdrop);
        root.Children.Add(both);
    }

    /// Another language was chosen: the same window and step, written again.
    public void Reword()
    {
        var now = step;
        step = (Step)(-1);
        pageHolder = new() { VerticalAlignment = VerticalAlignment.Center };
        dots = new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        Build();
        Window.Title = L("Welcome to Chef Driver", "أهلًا بيك في شيف درايفر");
        Go(now);
    }

    /// The user chose another look. The page and what is typed in it stay.
    public void Dress() => Skin.SetNow(Window, Skin.Choose(settings));

    private void UseLook() { host.UseLook(); Dress(); }

    // Pages

    private void Go(Step next)
    {
        if (next == step) return;
        var forward = next > step;
        step = next;
        var (title, text, _) = words[(int)next];
        var big = Glow.Title(title, next is Step.Hello or Step.Ready ? 56 : 47);
        big.FontFamily = Glow.Display;
        big.Wear(s => big.Foreground = s.IsCalm ? s.Ink() : new LinearGradientBrush(Colors.White, Color.FromArgb(199, 255, 255, 255), 90));
        big.TextWrapping = TextWrapping.NoWrap;
        var line = Glow.Text(text, 16.5, opacity: 0.74);
        (line.LineHeight, line.MaxWidth, line.HorizontalAlignment, line.Margin) = (25, 450, HorizontalAlignment.Left, new(2, 10, 0, 0));
        var page = new StackPanel { Children = { big, line } };
        if (Extra() is { } extra) { extra.Margin = new(0, 26, 0, 0); page.Children.Add(extra); }
        Slide(page, forward);

        dots.Children.Clear();
        foreach (var one in Enum.GetValues<Step>())
        {
            var dot = new Border { Width = one == step ? 34 : 9, Height = 9, CornerRadius = new(4.5), Margin = new(0, 8, 7, 8) };
            dot.Wear(s => dot.Background = one == step ? s.Accent(0) : s.IsCalm ? one < step ? s.Ink(0.5) : s.Fill(0.17) : Glow.White(one < step ? 0.5 : 0.17));
            dots.Children.Add(Glow.Click(dot, L($"Step {(int)one + 1} of {words.Length}: {words[(int)one].title}", $"خطوة {(int)one + 1} من {words.Length}: {words[(int)one].title}"), () => Go(one)));
        }
        backdrop.Phase((int)step / 4.0);
        if (step == Step.Ready && !settings.CalmMotion && !Skin.Now(root).IsCalm) root.Children.Add(new Confetti());
        Refresh();
    }

    private void Slide(FrameworkElement page, bool forward)
    {
        if (settings.CalmMotion || pageHolder.Children.Count == 0) { pageHolder.Children.Clear(); pageHolder.Children.Add(page); return; }
        var old = (FrameworkElement)pageHolder.Children[^1];
        var isCalm = Skin.Now(root).IsCalm;
        var far = isCalm ? 14 : 70;
        while (pageHolder.Children.Count > 1) pageHolder.Children.RemoveAt(0);
        void Move(FrameworkElement e, double from, double to, double fromShown, double toShown, Action? after = null)
        {
            var place = new TranslateTransform(from, 0);
            var blur = isCalm ? null : new BlurEffect { Radius = Math.Abs(from) / 7 };
            (e.RenderTransform, e.Effect) = (place, blur);
            var time = TimeSpan.FromMilliseconds(isCalm ? 260 : 420);
            var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
            var slide = new DoubleAnimation(from, to, time) { EasingFunction = ease };
            slide.Completed += (_, _) => { e.Effect = null; after?.Invoke(); };
            place.BeginAnimation(TranslateTransform.XProperty, slide);
            blur?.BeginAnimation(BlurEffect.RadiusProperty, new DoubleAnimation(Math.Abs(to) / 7, time) { EasingFunction = ease });
            e.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(fromShown, toShown, time));
        }
        pageHolder.Children.Add(page);
        old.IsHitTestVisible = false;
        Move(old, 0, forward ? -far : far, 1, 0, () => pageHolder.Children.Remove(old));
        Move(page, forward ? far : -far, 0, 0, 1);
    }

    private FrameworkElement? Extra()
    {
        (brain, brainArea) = (null, null);
        switch (step)
        {
            case Step.Hello:
                var row = new WrapPanel();
                foreach (var (glyph, name) in new[] { ("\uE8B0", L("Clicks", "بدوس")), ("\uE765", L("Types", "بكتب")), ("\uE76D", L("Points things out", "بشاور لك")) })
                {
                    var label = new TextBlock { Text = name, FontSize = 13, FontWeight = FontWeights.Medium, Margin = new(9, 0, 0, 0) };
                    label.Wear(s => label.Foreground = s.Ink());
                    var chip = Glow.Glass(new StackPanel { Orientation = Orientation.Horizontal, Margin = new(14, 9, 14, 10), Children = { Glow.Icon(glyph, 14), label } }, 16);
                    chip.Margin = new(0, 0, 10, 8);
                    row.Children.Add(chip);
                }
                return row;
            case Step.Look:
                var tongue = Glow.Row(L("Language of the app", "لغة البرنامج"), SettingsWindow.Languages(settings));
                tongue.Margin = new(3, 0, 0, 16);
                return new StackPanel { Width = 452, HorizontalAlignment = HorizontalAlignment.Left, Children = { tongue, new LookChoice(settings, UseLook) } };
            case Step.Brain:
                brainArea = new StackPanel();
                FillBrain();
                return brainArea;
            case Step.Voice:
                var pane = Glow.Glass(new StackPanel { Orientation = Orientation.Horizontal, Margin = new(26, 18, 26, 18), Children = { Glow.Icon("\uE720", 24), new Speaking(34, 60, settings.CalmMotion) { Margin = new(20, 0, 0, 0) } } }, 28);
                pane.HorizontalAlignment = HorizontalAlignment.Left;
                return pane;
            default:
                var tries = Glow.Text(L("Try one of these", "جرّب واحدة من دول"), 12.5, FontWeights.SemiBold, 0.5);
                tries.Margin = new(0, 22, 0, 9);
                var ready = new StackPanel { Children = { new Keycaps(settings.Shortcut, 56, settings.CalmMotion), tries } };
                foreach (var idea in new[] { L("Where do I change my wallpaper? Show me", "أغيّر خلفية الشاشة منين؟ ورّيني"), L("Open Calculator and work out 15% of 240", "افتح الآلة الحاسبة واحسب 15% من 240") })
                {
                    var words = Glow.Text(L($"“{idea}”", $"«{idea}»"), 13.5, FontWeights.Medium);
                    words.Margin = new(15, 8, 15, 9);
                    var chip = Glow.Glass(words, 15);
                    (chip.HorizontalAlignment, chip.Margin) = (HorizontalAlignment.Left, new(0, 0, 0, 9));
                    ready.Children.Add(chip);
                }
                return ready;
        }
    }

    // The AI model

    private string shownBrain = "";

    private void FillBrain()
    {
        if (brainArea is null) return;
        brainArea.Children.Clear();
        var isClaude = settings.Provider == "claude";
        shownBrain = settings.Provider + BrainPane.ClaudeLine;
        brain = new BrainPane(settings, host.Engine, host.Providers, () => { host.Reconfigure(); Window.Dispatcher.BeginInvoke(Refresh); }, compact: true);
        var other = host.Providers().FirstOrDefault(p => (string?)p["id"] == settings.Provider);
        void Pick(string id) { if (settings.Provider == id) return; settings.Provider = id; settings.Save(); host.Reconfigure(); FillBrain(); Refresh(); }
        var cards = new StackPanel { Orientation = Orientation.Horizontal };
        cards.Children.Add(Choice(isClaude, "\uE945", "Claude Code", BrainPane.ClaudeLine, () => Pick("claude")));
        cards.Children.Add(Choice(!isClaude, "\uE8D7", isClaude ? L("Another model", "موديل تاني") : other is null ? "" : ProviderWords.Short(other), isClaude ? L("Your own key, or a model on this PC", "بمفتاحك، أو موديل على جهازك") : brain.Ready ? L("Ready", "جاهز") : L("Needs a few details", "ناقصه كام حاجة"),
            () => { if (isClaude && host.Providers().FirstOrDefault(p => (string?)p["id"] != "claude") is { } first) Pick((string)first["id"]!); }));
        brainArea.Children.Add(cards);
        if (!isClaude)
        {
            var pane = Glow.Glass(new ScrollViewer { Content = brain, MaxHeight = 200, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Focusable = false, Padding = new(18, 16, 18, 4) }, 18);
            pane.Margin = new(0, 14, 0, 0);
            brainArea.Children.Add(pane);
        }
        else if (BrainPane.Claude is not null && !brain.Ready)
        {
            if ((bool?)BrainPane.Claude["installed"] == true && (string?)BrainPane.Claude["path"] is { } found)
            {
                var row = ClaudeSignIn.Row(found, () => brain?.AskClaude());
                row.Margin = new(0, 14, 0, 0);
                brainArea.Children.Add(row);
                return;
            }
            var help = Glow.Text(L("Install it from a PowerShell window, then come back here:", "نزّله من شباك PowerShell، وبعدها ارجع هنا:"), 13, opacity: 0.7);
            help.Margin = new(0, 14, 0, 7);
            brainArea.Children.Add(help);
            brainArea.Children.Add(Glow.Code("irm https://claude.ai/install.ps1 | iex"));
        }
    }

    private static FrameworkElement Choice(bool isOn, string glyph, string title, string detail, Action act)
    {
        var mark = Glow.Icon(isOn ? "\uE73E" : "", 11, s => s.OnAccent(0.85));
        var badge = new Border { Width = 19, Height = 19, CornerRadius = new(9.5), BorderThickness = new(1.4), Child = mark };
        badge.Wear(s => (badge.Background, badge.BorderBrush) = (isOn ? Look.Brush(s.Colour) : null, isOn ? Brushes.Transparent : s.IsCalm ? s.Ink(0.5) : Glow.White(0.25)));
        DockPanel.SetDock(badge, Dock.Right);
        var sign = Glow.Icon(glyph, 19, s => isOn ? s.AccentWords : s.Ink(0.6));
        sign.HorizontalAlignment = HorizontalAlignment.Left;
        var small = Glow.Text(detail, 12, opacity: 0.6);
        (small.TextWrapping, small.TextTrimming, small.Margin) = (TextWrapping.NoWrap, TextTrimming.CharacterEllipsis, new(0, 2, 0, 0));
        var name = Glow.Text(title, 16, FontWeights.SemiBold);
        name.Margin = new(0, 12, 0, 0);
        var pane = Glow.Glass(new StackPanel { Width = 186, Margin = new(18), Children = { new DockPanel { Children = { badge, sign } }, name, small } }, 20, isOn);
        if (isOn) pane.Wear(s => pane.Effect = s.Shine(24, 0.25));
        var card = Glow.Click(pane, title + (isOn ? L(", chosen", "، مختار") : ""), act);
        card.Margin = new(0, 0, 14, 0);
        (card.RenderTransformOrigin, card.RenderTransform) = (new(0.5, 0.5), new ScaleTransform());
        void Size(double s) { foreach (var p in new[] { ScaleTransform.ScaleXProperty, ScaleTransform.ScaleYProperty }) ((ScaleTransform)card.RenderTransform).BeginAnimation(p, Skin.Now(card).Size(s, 240)); }
        card.MouseEnter += (_, _) => Size(1.03);
        card.MouseLeave += (_, _) => Size(1);
        return card;
    }

    // Moving on

    private void Refresh()
    {
        if (step == Step.Brain && settings.Provider + BrainPane.ClaudeLine != shownBrain && !(brain?.IsKeyboardFocusWithin ?? false)) FillBrain();
        var ready = step switch { Step.Brain => brain?.Ready == true, Step.Voice => Microphone.Allowed, _ => true };
        chef.Mood = step == Step.Brain && ready ? Mood.Happy : words[(int)step].mood;
        Glow.Retitle(main, step switch { Step.Hello => L("Let's go", "يلا بينا"), Step.Voice when !ready => L("Open Windows Settings", "افتح إعدادات ويندوز"), Step.Ready => L("Start", "ابدأ"), _ => L("Continue", "كمّل") });
        main.IsEnabled = step != Step.Brain || ready;
        skip.Visibility = ready || step is Step.Hello or Step.Ready ? Visibility.Collapsed : Visibility.Visible;
    }

    private void Next() => Go(step + 1);

    private void Main()
    {
        if (step == Step.Voice && !Microphone.Allowed) { Process.Start(new ProcessStartInfo("ms-settings:privacy-microphone") { UseShellExecute = true })?.Dispose(); return; }
        if (step != Step.Ready) { Next(); return; }
        Window.Close();
        finished();
    }

    public void Hear(string name, JsonObject p)
    {
        brain?.Hear(name, p);
        if (name == "claudeStatus") BrainPane.Claude = p;
        if (name == "claudeStatus" && step == Step.Brain) FillBrain();
        Refresh();
    }
}
