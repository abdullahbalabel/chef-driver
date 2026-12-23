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
}

/// Settings: Chef and the pages on the left, the cards of a page on the right. Saved as you go.
internal sealed class SettingsWindow
{
    private enum Page { General, Look, Behavior, Routines, Agents, Voice, Connections, Permissions }

    private static readonly (Page page, string glyph, string tagline, Mood mood)[] pages =
    [
        (Page.General, "\uE9E9", "Which brain to use, and how to wake it up", Mood.Happy), (Page.Look, "\uE790", "Two looks, one Chef", Mood.Proud),
        (Page.Behavior, "\uE8B0", "How fast, how careful and how polite", Mood.Focused),
        (Page.Routines, "\uE8EE", "What he does again for you, by name or by the clock", Mood.Focused),
        (Page.Agents, "\uE716", "How your agents look and work together", Mood.Proud), (Page.Voice, "\uE720", "Talk to it, and let it talk back", Mood.Talking),
        (Page.Connections, "\uE71B", "Let other apps send it work", Mood.Thinking), (Page.Permissions, "\uEA18", "What Windows lets it see and touch", Mood.Asking),
    ];

    public Window Window { get; }
    private readonly SettingsHost host;
    private readonly SettingsStore settings;
    private readonly Backdrop backdrop;
    private readonly Figure chef;
    private readonly List<Action> tabs = [];
    private readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Focusable = false };
    private BrainPane? brain;
    private StackPanel? claude;
    private RoutinesPage? routines;
    private Page page = (Page)(-1);
    /// Saves the custom instructions as they are on the page now.
    private Action? keepWords;

    public SettingsWindow(SettingsHost host, string start = "General")
    {
        (this.host, settings) = (host, host.Settings);
        Skin.Choose(settings);
        backdrop = new Backdrop(0.85, settings.CalmMotion);
        chef = new Figure(50, still: settings.CalmMotion);
        var side = new DockPanel { Margin = new(14, 30, 14, 16) };
        var name = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new(14, 0, 0, 0), Children = { Glow.Text("Chef Driver", 17, FontWeights.Bold), Glow.Text("Settings", 12.5, FontWeights.Medium, 0.6) } };
        var head = new StackPanel { Orientation = Orientation.Horizontal, Margin = new(12, 10, 0, 24), Children = { chef, name } };
        DockPanel.SetDock(head, Dock.Top);
        side.Children.Add(head);
        var foot = new DockPanel { Margin = new(6, 0, 6, 0) };
        var done = Glow.Button("Done", () => Window!.Close());
        DockPanel.SetDock(done, Dock.Right);
        foot.Children.Add(done);
        var note = Glow.Text("Saved as you go", 11.5, FontWeights.Medium, 0.4);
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
        Window = Glow.Window("Chef Driver Settings", 980, Math.Min(720, SystemParameters.WorkArea.Height), true, new Grid { Children = { backdrop, both } }, settings);
        (Window.MinWidth, Window.MinHeight) = (860, 520);
        Window.PreviewKeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Escape) Window.Close(); };
        Window.Closing += (_, _) => keepWords?.Invoke();
        Show(Enum.Parse<Page>(start));
    }

    private Button Tab(Page p, string glyph)
    {
        var sign = Glow.Icon(glyph, 14, Brushes.White);
        var tile = new Border { Width = 30, Height = 30, CornerRadius = new(9), Child = sign };
        var title = Glow.Text(p.ToString(), 14, FontWeights.Medium, 0.65);
        title.Margin = new(12, 0, 0, 0);
        title.VerticalAlignment = VerticalAlignment.Center;
        var row = new Border { Padding = new(7), BorderThickness = new(1), Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { tile, title } } };
        var tab = Glow.Click(row, p.ToString(), () => Show(p));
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
            sign.Foreground = !isOn ? s.Ink(0.65) : s.IsCalm ? s.AccentWords : s.OnAccent(0.8);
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
        backdrop.Phase((int)next / 8.0);
        (brain, claude, routines) = (null, null, null);
        var stack = new StackPanel { Margin = new(34, 34, 34, 28), MaxWidth = 752 };
        var title = Glow.Title(next.ToString(), 38);
        var tag = Glow.Text(tagline, 14.5, FontWeights.Medium, 0.62);
        tag.Margin = new(1, 2, 0, 0);
        var scene = Scene(next, glyphs);
        DockPanel.SetDock(scene, Dock.Right);
        stack.Children.Add(new DockPanel { MinHeight = 100, Margin = new(0, 0, 0, 14), Children = { scene, new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { title, tag } } } });
        foreach (var card in next switch { Page.General => General(), Page.Look => Looks(), Page.Behavior => Behavior(), Page.Routines => [routines = new RoutinesPage(host)], Page.Agents => Agents(), Page.Voice => Voice(), Page.Connections => Connections(), _ => Permissions() }) stack.Children.Add(card);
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

    /// A small living scene about the page.
    private FrameworkElement Scene(Page p, string glyph)
    {
        FrameworkElement scene = p switch
        {
            Page.General => new Keycaps(settings.Shortcut, 40, settings.CalmMotion),
            Page.Agents => new AgentsTalking(settings.CalmMotion),
            Page.Look => new Figure(92, still: settings.CalmMotion),
            Page.Voice => new Speaking(21, 54, settings.CalmMotion),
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
        yield return Card("AI provider", brain);
        if (settings.Provider == "claude")
        {
            claude = new StackPanel();
            FillClaude();
            yield return Card("Claude Code", claude);
        }
        var problem = Small("");
        problem.Visibility = Visibility.Collapsed;
        yield return Card("Shortcut", new StackPanel { Children = { Glow.Row("Open Chef Driver", Glow.Choice("Shortcut", [.. Shortcuts.All.Select(s => (s.name, s.name))], settings.Shortcut, name =>
        {
            settings.Shortcut = name;
            Keep();
            var works = host.UseShortcut();
            problem.Text = works ? "" : $"{name} is used by another app. Pick another one, or click the icon.";
            problem.Visibility = works ? Visibility.Collapsed : Visibility.Visible;
        })), problem } });
        var words = new TextBox { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 90, Text = settings.CustomInstructions, MaxHeight = 220, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalContentAlignment = VerticalAlignment.Top };
        keepWords = () => { if (words.Text.Trim() == settings.CustomInstructions) return; settings.CustomInstructions = words.Text.Trim(); KeepAndTell(); };
        words.LostKeyboardFocus += (_, _) => keepWords?.Invoke();
        yield return Card("Custom instructions", Glow.Field(words, "Custom instructions", hint: "e.g. Prefer keyboard shortcuts. My browser is Edge."), Small("Added to every task."));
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
        status.Children.Add(Glow.Button("Check again", () => { line.Text = "Checking…"; brain?.AskClaude(); }));
        claude.Children.Add(Glow.Row("Status", status));
        if ((string?)BrainPane.Claude?["version"] is { } version) claude.Children.Add(Glow.Row("Version", Glow.Text(version, 13, opacity: 0.7)));
        var path = new TextBox { Text = settings.ClaudePath };
        void Use() { var text = path.Text.Trim().Trim('"'); if (text == settings.ClaudePath) return; settings.ClaudePath = text; KeepAndTell(); brain?.AskClaude(); }
        path.LostKeyboardFocus += (_, _) => Use();
        path.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Use(); };
        claude.Children.Add(Glow.Row("Location", Glow.Field(path, "Claude Code path", 330, (string?)BrainPane.Claude?["path"] ?? "Found by itself")));
        if ((bool?)BrainPane.Claude?["signedIn"] == true) { Space(claude); return; }
        if (BrainPane.Claude is null) { Space(claude); return; }
        if ((bool?)BrainPane.Claude["installed"] == true && (string?)BrainPane.Claude["path"] is { } found) claude.Children.Add(ClaudeSignIn.Row(found, () => brain?.AskClaude()));
        else
        {
            claude.Children.Add(Small("Chef works with Claude Code and your Claude subscription. Install it from a PowerShell window, then come back and choose “Check again”:"));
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
        yield return Card("While it works",
            Glow.Row("Mouse speed", Glow.Choice("Mouse speed", [("instant", "Instant"), ("fast", "Fast"), ("balanced", "Balanced"), ("deliberate", "Deliberate")], settings.MouseSpeed, v => { settings.MouseSpeed = v; Keep(); })),
            Glow.Row("Screenshots", Glow.Choice("Screenshots", [("auto", "Auto"), ("always", "Always"), ("never", "Never")], settings.Screenshots, v => { settings.Screenshots = v; KeepAndTell(); })),
            Glow.Row("Screenshot width", Glow.Choice("Screenshot width", [(1024, "1024 px"), (1280, "1280 px"), (1568, "1568 px")], settings.ScreenshotWidth, v => { settings.ScreenshotWidth = v; KeepAndTell(); })),
            Glow.Row("Max steps per task", new StackPanel { Orientation = Orientation.Horizontal, Children = { Glow.Button("−", () => Step(-5)), steps, Glow.Button("+", () => Step(5)) } }),
            Glow.Switch("Pause when I use the mouse or keyboard", "Whenever you touch the mouse or keyboard while Chef or his team works, everybody stands still, and goes on a moment after you let go. Turn it off to go on in another app while he works in the background.", settings.PauseOnUserInput, v => { settings.PauseOnUserInput = v; Keep(); }),
            Glow.Switch("Run simple requests instantly", "Requests like “open Edge”, “new tab” or “scroll down” run straight away, without asking the AI model first.", settings.InstantCommands, v => { settings.InstantCommands = v; KeepAndTell(); }),
            Glow.Switch("Take the short way", "Chef works on files and Excel sheets directly, without opening windows, and uses the mouse only for the rest. Deleting a file or replacing what is in one always asks you first.", settings.ShortWay, v => { settings.ShortWay = v; KeepAndTell(); }),
            Glow.Switch("Say what he is doing", "A line in the bubble shows the step Chef is at. Without it, the bubble only says that he works. He asks before sending, paying or deleting either way.", settings.ShowSteps, v => { settings.ShowSteps = v; Keep(); }));
        yield return Card("Longer tasks",
            Glow.Row("The plan, and going on after a break", Glow.Choice("The plan, and going on after a break", [(false, "Ask me first"), (true, "Go on alone")], settings.GoesOnAlone, v => { settings.GoesOnAlone = v; KeepAndTell(); })),
            Small("Chef splits a longer task into steps, tells you the plan and remembers where he is. After a lost connection, sleep or a restart he goes on from the same step, and always looks at the screen first. Sending, paying and deleting ask you either way."));
        void UseCard() { Keep(); host.UseCard(); }
        var small = Glow.Switch("Also after small tasks", "A card also for “I opened Edge”. Off: only when there is something to read.", settings.ShowsSmallResults, v => { settings.ShowsSmallResults = v; KeepAndTell(); });
        small.Visibility = settings.ShowsResults ? Visibility.Visible : Visibility.Collapsed;
        yield return Card("Cards and drawings on the screen",
            Glow.Switch("Always show the result in a card", "When Chef or his team is done, what they found or did comes up in a card, with its links to click on.", settings.ShowsResults, v => { settings.ShowsResults = v; small.Visibility = v ? Visibility.Visible : Visibility.Collapsed; KeepAndTell(); }),
            small,
            Glow.Switch("Show answers as charts and tables", "When an answer is easier to see, Chef shows a chart, a table, numbers, steps or a drawing next to his words. Every number says where it is from.", settings.VisualAnswers, v => { settings.VisualAnswers = v; KeepAndTell(); }),
            Glow.Row("The card stays", Glow.Choice("The card stays", [(30, "30 s"), (60, "1 min"), (180, "3 min"), (0, "Until I close it")], settings.CardStays, v => { settings.CardStays = v; UseCard(); })),
            Glow.Row("Size", Glow.Choice("Card size", [("small", "Small"), ("medium", "Medium"), ("large", "Large")], settings.CardSize, v => { settings.CardSize = v; UseCard(); })),
            Glow.Row("Place", Glow.Choice("Card place", [("left", "Left"), ("middle", "Middle"), ("right", "Right")], settings.CardPlace, v => { settings.CardPlace = v; UseCard(); })),
            Glow.Row("Kept cards are saved in", CardFolder()),
            Small("The time starts again when you point at the card or ask about it. “Keep” also saves it as a picture. How see-through it is follows the calm bar."),
            Glow.Switch("Draw on the screen", "Chef may circle something or point at it with an arrow.", settings.ShowDrawings, v => { settings.ShowDrawings = v; UseCard(); }),
            Glow.Row("Drawings stay", Glow.Choice("Drawings stay", [(10, "10 s"), (30, "30 s"), (0, "Until I clear them")], settings.DrawingsStay, v => { settings.DrawingsStay = v; Keep(); })),
            Small("To clear the card and the drawings, right-click Chef and choose “Clear the card and drawings”. A new task clears the drawings as well."));
        yield return Card("Memory", Memory());
        yield return Card("On this PC",
            Glow.Switch("Start with Windows", "Chef is there when you sign in.", Startup.Enabled, v => { if (!SettingsStore.Trial) Startup.Enabled = v; }), // a trial copy leaves the installed app's start alone
            Glow.Switch("Calmer movements", "Chef moves in simple lines, and nothing sways or bounces. Applies after a restart of Chef Driver.", settings.ReduceMotion, v => { settings.ReduceMotion = v; Keep(); }));
    }

    /// Where kept cards go, with a way to another folder and back.
    private StackPanel CardFolder()
    {
        var where = Small("");
        (where.TextTrimming, where.MaxWidth, where.VerticalAlignment, where.Margin) = (TextTrimming.CharacterEllipsis, 210, VerticalAlignment.Center, new(0, 0, 10, 0));
        string Now() => settings.CardFolder.Length > 0 ? settings.CardFolder : SettingsStore.UsualCardFolder;
        Button reset = null!;
        void Say() { (where.Text, where.ToolTip, reset.Visibility) = (settings.CardFolder.Length > 0 ? settings.CardFolder : "Pictures › Chef", Now(), settings.CardFolder.Length > 0 ? Visibility.Visible : Visibility.Collapsed); }
        void Use(string folder) { settings.CardFolder = folder; Keep(); Say(); }
        var choose = Glow.Button("Choose…", () =>
        {
            var ask = new Microsoft.Win32.OpenFolderDialog { Title = "Where kept cards are saved", InitialDirectory = System.IO.Directory.Exists(Now()) ? Now() : "" };
            if (ask.ShowDialog(Window) == true) Use(ask.FolderName);
        });
        reset = Glow.Button("Reset", () => Use(""));
        var show = Glow.Button("Show", () =>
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
                var gone = Glow.Click(Glow.Icon("\uE711", 11, s => s.Ink(0.6)), "Forget: " + note, () => { MemoryFile.Remove(note); Show(); });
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
            if (notes.Count == 0 && tasks == 0) { list.Children.Add(Small("Nothing yet. Say for example “remember that my reports go in Excel”.")); return; }
            if (tasks > 0) list.Children.Add(Small(tasks == 1 ? "And your last task with its result." : $"And your last {tasks} tasks with their results."));
            var sure = false;
            Button clear = null!;
            clear = Glow.Button("Forget everything", async () =>
            {
                if (sure) { MemoryFile.Clear(); Show(); return; }
                sure = true;
                Glow.Retitle(clear, "Sure? Forget it all");
                await Task.Delay(4000);
                sure = false;
                Glow.Retitle(clear, "Forget everything");
            });
            (clear.HorizontalAlignment, clear.Margin) = (HorizontalAlignment.Left, new(0, 8, 0, 0));
            list.Children.Add(clear);
        }
        Show();
        return
        [
            Glow.Switch("Remember between tasks", "Chef keeps what you ask him to remember, and your last tasks, so “the same as last time” works. It stays in a file on this PC and goes to your AI model with a task. Passwords and codes are never kept.", settings.Memory, v => { settings.Memory = v; KeepAndTell(); }),
            list,
        ];
    }

    private IEnumerable<FrameworkElement> Looks()
    {
        var more = new StackPanel();
        yield return Card("How Chef looks", new LookChoice(settings, UseLook), Small("The change shows at once, also while Chef works."));
        more.Children.Add(Card("The calm look",
            Glow.Row("Agents on the screen", Glow.Choice("Agents on the screen", [("ring", "Ring"), ("arrow", "Pointer"), ("chef", "Chef")], settings.AgentForm, v => { settings.AgentForm = v; Keep(); UseLook(); })),
            Glow.Row("Light", Glow.Choice("Light", [("system", "Like Windows"), ("dark", "Dark"), ("light", "Light")], settings.Tone, v => { settings.Tone = v; Keep(); UseLook(); })),
            Glow.Row("See-through bar", Glow.Choice("See-through bar", [("none", "Off"), ("little", "A little"), ("more", "More")], settings.SeeThrough, v => { settings.SeeThrough = v; Keep(); host.UseLook(); })),
            Glow.Row("Words in the bar", Glow.Choice("Words in the bar", [("auto", "As I speak or write"), ("ar", "العربية"), ("en", "English")], settings.BarLanguage, v => { settings.BarLanguage = v; Keep(); host.UseLook(); })),
            Small("Drag the bar to move it along the lower edge of any screen.")));
        yield return more.Wear(s => more.Visibility = s.IsCalm ? Visibility.Visible : Visibility.Collapsed);
    }

    private IEnumerable<FrameworkElement> Agents()
    {
        yield return Card("Working together",
            Glow.Switch("Split work without asking", "Off: one agent does your task, and a team starts only when you say “as a team” or press the three-people button, which counts for the next task only. On: a task with several parts, like a search on three websites, goes to several agents by itself. Quick requests stay with one.", settings.SplitsAlone, v => { settings.SplitsAlone = v; Keep(); }),
            Glow.Switch("Share the screen between agents", "When several agents work at the same time, each one gets its own part of the screen, so they never get in each other's way.", settings.SplitScreen, v => { settings.SplitScreen = v; Keep(); }),
            Glow.Switch("Work in the background", "Chef works in his own window and borrows your mouse and keyboard only for a moment, when your hands are still. With “Pause when I use the mouse or keyboard” off, you can go on in another app meanwhile.", settings.Background, v => { settings.Background = v; Keep(); }),
            Small("These take effect for the next task."));
        yield return Card("How agents look",
            Glow.Switch("Speech bubbles", "A small bubble under the agent shows in writing what it answers you, in the agent's own colour. Whether he also says it aloud is chosen under Voice.", settings.SpeechBubbles, v => { settings.SpeechBubbles = v; Keep(); }),
            Glow.Switch("Glow around the window an agent controls", "A thin, bright frame in the agent's colour around the window it is working in.", settings.WindowGlow, v => { settings.WindowGlow = v; Keep(); }));
    }
    private static readonly (string id, string name)[] languages =
    [
        ("auto", "Recognize it by itself"), ("ar", "Arabic"), ("en", "English"), ("fr", "French"), ("de", "German"), ("es", "Spanish"), ("it", "Italian"), ("pt", "Portuguese"), ("nl", "Dutch"),
        ("pl", "Polish"), ("tr", "Turkish"), ("ru", "Russian"), ("ur", "Urdu"), ("hi", "Hindi"), ("ja", "Japanese"), ("ko", "Korean"), ("zh", "Chinese"),
    ];

    private IEnumerable<FrameworkElement> Voice()
    {
        var state = Glow.Text("", 13, opacity: 0.75);
        state.VerticalAlignment = VerticalAlignment.Center;
        var get = Glow.Button("Download", () => _ = Task.Run(async () => { try { await ChefDriver.VoiceModel.Get(settings.VoiceModel); } catch (Exception) { } }));
        get.Margin = new(10, 0, 0, 0);
        void Show()
        {
            var here = ChefDriver.VoiceModel.IsHere(settings.VoiceModel);
            state.Text = ChefDriver.VoiceModel.Busy || ChefDriver.VoiceModel.State.StartsWith("Couldn't", StringComparison.Ordinal) ? ChefDriver.VoiceModel.State : here ? "Ready" : "Not downloaded yet";
            get.Visibility = here || ChefDriver.VoiceModel.Busy ? Visibility.Collapsed : Visibility.Visible;
        }
        void Tell() => Window.Dispatcher.BeginInvoke(Show);
        ChefDriver.VoiceModel.Changed += Tell;
        state.Unloaded += (_, _) => ChefDriver.VoiceModel.Changed -= Tell;
        Show();
        var way = Small("");
        void Explain() => way.Text = settings.AlwaysListen
            ? "The microphone stays on and waits for his name, on this PC only. What is said before his name is not kept and goes nowhere. A small microphone on Chef shows it all the time. The speech model stays in memory."
            : "The microphone is off until you click it. Then everything you say is for Chef, and it goes off by itself when nobody speaks.";
        Explain();
        var arabic = Small("قول «يا شيف» وبعدها طلبك. وهو شغال: «يا شيف، استنى»، «خليها شهر مارس»، «كمل»، أو «وقف».");
        (arabic.FlowDirection, arabic.TextWrapping) = (FlowDirection.RightToLeft, TextWrapping.Wrap);
        var understands = Small("وهو صاحي وسامعك، الكلام اللي بيتقال حواليه بيروح لـ Claude عشان يفرّق بين اللي ليه واللي بينكم. لو مش عايز كده اقفله: ساعتها جهازك بس اللي بيقرر، وهيغلط أكتر شوية، والطلبات نفسها بس هي اللي بتروح لـ Claude.");
        (understands.FlowDirection, understands.TextWrapping) = (FlowDirection.RightToLeft, TextWrapping.Wrap);
        yield return Card("Talking with Chef",
            Glow.Row("Listen", Glow.Choice("Listen", [(false, "When I click"), (true, "Always, for “Hey Chef”")], settings.AlwaysListen, v => { settings.AlwaysListen = v; Keep(); Explain(); host.UseListening(); })),
            way,
            Small("Say “Hey Chef”, then what you want. While he works: “Hey Chef, wait”, “make it March”, “go on” or “stop”. A plain yes is enough to send something; for paying and deleting, say the word that he shows on the screen."),
            arabic,
            Glow.Switch("Let Claude find out what is meant for Chef", "While Chef listens, after his name or while he waits for an answer, the words said around him go to Claude (or the model you chose), which tells him what is for him and what is only talk. Never what is said before his name, and never your voice.", settings.Understands, v => { settings.Understands = v; Keep(); }),
            understands);
        var more = new StackPanel { Margin = new(0, 13, 0, 0), Children =
        {
            Glow.Row("Of a long answer", Glow.Choice("Of a long answer", [(false, "All of it"), (true, "Only the point")], settings.SaysShort, v => { settings.SaysShort = v; Keep(); })),
            Glow.Switch("Tell me how far he is", "In a longer task he also says the plan and each finished step.", settings.TellsSteps, v => { settings.TellsSteps = v; Keep(); }),
        } };
        ((FrameworkElement)more.Children[1]).Margin = new(0, 13, 0, 0);
        var when = new StackPanel();
        // Another voice can bring another answer to "when", as long as the user never chose one.
        void Aloud()
        {
            when.Children.Clear();
            when.Children.Add(Glow.Row("He answers aloud", Glow.Choice("He answers aloud", [("always", "Always"), ("spoken", "When I talk to him"), ("never", "Never")], settings.SpeaksWhen, v => { settings.Speaks = v; Keep(); More(); })));
            More();
        }
        void More() => more.Visibility = settings.SpeaksWhen == "never" ? Visibility.Collapsed : Visibility.Visible;
        Aloud();
        foreach (var card in LivePane.Cards(settings, Card, () => { host.UseVoice(); Aloud(); })) yield return card;
        yield return Card("What he says aloud", new StackPanel { Children = { when, more } },
            Small("Everything is always on the screen as well. It is said with the voice chosen above." + (Speaker.HasVoice("ar") || settings.VoiceServer != "local" ? "" : " For Arabic with “This PC”, add an Arabic voice in Windows Settings > Time & language > Speech.")));
        yield return Card("Listening",
            Glow.Row("Language", new Glow.Menu("Language", languages, settings.VoiceLanguage, v => { settings.VoiceLanguage = v; Keep(); host.UseVoice(); })),
            Glow.Row("Listens with", Glow.Choice("Listens with", ChefDriver.VoiceModel.Choices, ChefDriver.VoiceModel.Chosen(settings.VoiceModel), v => { settings.VoiceModel = v; Keep(); Show(); host.UseVoice(); })),
            Glow.Row("Speech model", new StackPanel { Orientation = Orientation.Horizontal, Children = { state, get } }),
            Glow.Row("Send after a pause of", Glow.Choice("Pause", [(0.5, "0.5 s"), (0.8, "0.8 s"), (1.2, "1.2 s"), (1.8, "1.8 s")], settings.VoicePause, v => { settings.VoicePause = v; Keep(); host.UseVoice(); })),
            Glow.Switch("Start while I'm still talking", "Chef begins at your first short breath, and adds the rest of what you say while he already works.", settings.StartEarly, v => { settings.StartEarly = v; Keep(); host.UseVoice(); }),
            Small("With “This PC”, your voice is turned into text here and is never sent anywhere." + (ChefDriver.VoiceModel.Choices.Any(c => c.title.Contains("English only")) ? " What comes with Windows knows only English on this PC; the recommended one knows Arabic and English." : "")));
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
        copy = Glow.Button("Copy", async () => { ConnectorToken.Copy(); Glow.Retitle(copy, "Copied"); await Task.Delay(1500); Glow.Retitle(copy, "Copy"); });
        var sure = false;
        renew = Glow.Button("Make a new one", async () =>
        {
            if (!sure) { sure = true; Glow.Retitle(renew, "Sure? Connected apps stop working"); await Task.Delay(4000); if (sure) { sure = false; Glow.Retitle(renew, "Make a new one"); } return; }
            sure = false;
            ConnectorToken.Renew();
            Glow.Retitle(renew, "New one made");
            await Task.Delay(1500);
            Glow.Retitle(renew, "Make a new one");
        });
        renew.Margin = new(8, 0, 0, 0);
        details.Children.Add(Glow.Row("Port on this PC (127.0.0.1)", Glow.Field(port, "Port", 84)));
        details.Children.Add(Glow.Row("Secret token", new StackPanel { Orientation = Orientation.Horizontal, Children = { copy, renew } }));
        yield return Card("Connector",
            Glow.Switch("Let other apps send tasks", "Opens a small door that works on this PC only. An app such as OpenBot or Claude Code can then hand Chef a task and read the result. Risky steps still ask you on the screen.", settings.Connector, v => { settings.Connector = v; Apply(); }),
            problem, more,
            Small("The token is a long secret. Only apps you give it to can use the door."));
        yield return Card("Connect an app that speaks MCP",
            Small("It gets three tools: run_task, get_status and stop_task."),
            Glow.Code("{\n  \"mcpServers\": {\n    \"chef-driver\": {\n      \"command\": " + System.Text.Json.JsonSerializer.Serialize(Environment.ProcessPath ?? "ChefDriver.exe", new System.Text.Json.JsonSerializerOptions { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }) + ",\n      \"args\": [\"--mcp-stdio\"]\n    }\n  }\n}"));
        yield return Card("Connect with a web request",
            Small("Any program can send a task. The token is read from its file, so it never appears in the command."), examples,
            Small("GET /v1/manifest describes everything for a program, and POST /v1/stop stops the task."));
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
        var ears = Microphone.Allowed;
        yield return Card("On this PC",
            Line("\uE7B3", "See the screen", "Reads the front window, and takes a picture when the text isn't enough.", "On", true),
            Line("\uE8B0", "Mouse and keyboard", "Clicks and types for you. Password fields always ask first.", "On", true),
            Line("\uE720", "Microphone", settings.AlwaysListen ? "Always on, waiting for his name. What is said before it never leaves this PC." : "Only while you talk to Chef. Your speech is turned into text on this PC.", ears ? "On" : "Off", ears, () => Open("privacy-microphone"), "Open Settings"));
        yield return Card("Good to know", Small("Windows doesn't let Chef click in apps that run as administrator, on the lock screen, or in its own permission questions. That is on purpose, and Chef doesn't work around it."));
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
