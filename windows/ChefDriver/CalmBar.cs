using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace ChefDriver;

/// The calm look: one small bar above the taskbar that becomes what the moment needs, and nothing else on the screen.
internal sealed class CalmBar : Front
{
    private enum View { None, Idle, Type, Listen, Steer, Plan, Told, Work, Team, Ask, Agree, Value, Done, Trouble, Interrupted }

    /// What the bar holds at the moment. `Refresh` brings it up to date without building it again.
    private sealed record Layer(FrameworkElement Root, double Width, Action Refresh);

    private const double Side = 40, Below = 40, Gap = 12;

    private readonly Window window = Look.Floating(true), shade = Look.Floating(false);
    private readonly nint handle, shadeHandle;
    private readonly CalmTone tone;
    private readonly BarShape slab, shadow;
    /// The shadow lies around the bar, not under it: there it would darken what shows through.
    private readonly Grid hollow = new();
    private readonly Grid stage = new();
    private readonly Grid front = new() { VerticalAlignment = VerticalAlignment.Top };
    private readonly TranslateTransform rise = new();
    private readonly Canvas clip = new();
    private readonly DispatcherTimer watch = new() { Interval = TimeSpan.FromMilliseconds(200) };
    private readonly bool calm;

    private readonly TextBox input;
    private readonly TextBlock placeholder = new() { FontSize = 14.5, IsHitTestVisible = false, Margin = new(2, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly Grid field;

    private View view;
    private Layer? layer;
    private bool arabic, typing, withField;
    private (bool talk, bool team) tools;
    private int quiet, crewSize;
    private int? stepCount;
    private Native.RECT placedIn;
    private readonly List<VoiceLine> voices = [];

    public CalmBar(SettingsStore settings, Front? before = null) : base(settings, before)
    {
        calm = settings.CalmMotion;
        tone = new CalmTone(CalmTone.IsDark(settings));
        tone.Show(tone.Dark, CalmTone.Through(settings), false);
        slab = new BarShape(tone.Glass, tone.Line, Below) { Cursor = Cursors.Hand };
        shadow = new BarShape(Brushes.Black, null, Below) { Effect = new DropShadowEffect { BlurRadius = 34, ShadowDepth = 12, Direction = 270, Opacity = 0.42 } };

        input = new TextBox { FontSize = 14.5, Background = Brushes.Transparent, BorderThickness = new(0), Padding = new(0, 2, 0, 3), TextWrapping = TextWrapping.Wrap, MaxHeight = 126, Foreground = tone.Ink, CaretBrush = tone.Ink, SelectionBrush = tone.Accent,
            VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, MaxLength = 8000, VerticalAlignment = VerticalAlignment.Center, FocusVisualStyle = null };
        Glow.Named(input, "Ask Chef");
        placeholder.Foreground = tone.Soft;
        input.TextChanged += (_, _) =>
        {
            placeholder.Visibility = input.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            Turn(input, input.Text.Length > 0 ? input.Text : placeholder.Text);
            if (input.Text.Length > 0) Typing();
            Fit();
        };
        input.PreviewKeyDown += OnKey;
        field = new Grid { Children = { placeholder, input } };

        front.RenderTransform = rise;
        clip.Children.Add(front);
        stage.Children.Add(slab);
        stage.Children.Add(clip);
        slab.Changed = Follow;
        hollow.Children.Add(shadow);
        shadow.Changed = Hollow;
        foreach (var (w, content) in new (Window, UIElement)[] { (shade, hollow), (window, stage) })
        {
            (w.SizeToContent, w.Width, w.Height, w.Content, w.FontFamily) = (SizeToContent.Manual, 500, 620, content, CalmMark.Font);
            w.Show();
        }
        front.Width = 500;
        handle = new WindowInteropHelper(window).Handle;
        shadeHandle = new WindowInteropHelper(shade).Handle;
        Native.MakeOverlay(shadeHandle, clickThrough: true);
        Native.SetWindowLongPtr(handle, Native.GWL_EXSTYLE, Native.GetWindowLongPtr(handle, Native.GWL_EXSTYLE) | Native.WS_EX_TOOLWINDOW);
        Native.HideFromCapture(handle);

        window.Activated += (_, _) => Lay();
        window.Deactivated += (_, _) => { if (input.Text.Length == 0) typing = false; Lay(); };
        stage.MouseLeftButtonDown += (_, e) => { Native.GetCursorPos(out pressedAt); (pressed, dragged) = (true, false); stage.CaptureMouse(); };
        stage.MouseMove += (_, _) => { if (pressed) Drag(); };
        stage.MouseLeftButtonUp += (_, _) =>
        {
            if (!pressed) return;
            pressed = false;
            stage.ReleaseMouseCapture();
            if (dragged) settings.Save(); else Open(focus: true);
        };
        stage.MouseRightButtonUp += (_, _) => ShowMenu(slab);
        watch.Tick += (_, _) => Tick();
        watch.Start();
        Microsoft.Win32.SystemEvents.UserPreferenceChanged += OnWindowsChanged;
        window.UpdateLayout();
        Place();
        Place(); // the first call can change the DPI, the second uses it
        Lay();
        if (before is not null && now.Words.Length > 0 && now.Hearing != Hearing.Listening) input.Text = now.Words;
    }

    public override void Leave()
    {
        watch.Stop();
        Microsoft.Win32.SystemEvents.UserPreferenceChanged -= OnWindowsChanged;
        window.Close();
        shade.Close();
    }

    /// The bar and its shadow as they are now (tests).
    internal (System.Windows.Media.Imaging.RenderTargetBitmap bar, System.Windows.Media.Imaging.RenderTargetBitmap shadow) Pictures()
    {
        static System.Windows.Media.Imaging.RenderTargetBitmap Of(Window w) { var b = new System.Windows.Media.Imaging.RenderTargetBitmap(500, 620, 96, 96, PixelFormats.Pbgra32); b.Render((Visual)w.Content); return b; }
        return (Of(window), Of(shade));
    }

    protected override bool HasKeyboard => window.IsActive;

    // Colours

    private void OnWindowsChanged(object sender, Microsoft.Win32.UserPreferenceChangedEventArgs e) { if (e.Category == Microsoft.Win32.UserPreferenceCategory.General) window.Dispatcher.BeginInvoke(ShowTone); }

    /// The user or Windows changed to dark or light, or the user chose another language.
    public void ShowTone() { tone.Show(CalmTone.IsDark(settings), CalmTone.Through(settings), !calm); Lay(); }

    // Placing

    private Native.POINT pressedAt;
    private bool pressed, dragged;

    private Native.RECT Area() => Native.WorkArea(settings.BarX is { } x && settings.BarY is { } y ? Native.MonitorFromPoint(new() { X = x, Y = y }, 2) : Native.MonitorFromPoint(default, 1));

    private void Place()
    {
        placedIn = Area();
        var scale = VisualTreeHelper.GetDpi(window).DpiScaleX;
        double half = Math.Max(slab.Wide, 200) / 2 * scale;
        var middle = Math.Clamp(settings.BarX ?? (placedIn.Left + placedIn.Right) / 2.0, placedIn.Left + half + 8, Math.Max(placedIn.Left + half + 8, placedIn.Right - half - 8));
        int left = (int)Math.Round(middle - 250 * scale), top = (int)Math.Round(placedIn.Bottom - (620 - Below + Gap) * scale);
        Native.SetWindowPos(handle, Native.HWND_TOPMOST, left, top, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
        Native.SetWindowPos(shadeHandle, handle, left, top, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
    }

    /// Along the lower edge of any screen; near the middle it snaps back to it.
    private void Drag()
    {
        Native.GetCursorPos(out var at);
        if (!dragged && Math.Abs(at.X - pressedAt.X) + Math.Abs(at.Y - pressedAt.Y) < 8) return;
        dragged = true;
        var area = Native.WorkArea(Native.MonitorFromPoint(at, 2));
        var middle = (area.Left + area.Right) / 2;
        var primary = Native.WorkArea(Native.MonitorFromPoint(default, 1));
        var snaps = Math.Abs(at.X - middle) < 40;
        if (snaps && area.Left == primary.Left && area.Top == primary.Top) (settings.BarX, settings.BarY) = (null, null);
        else (settings.BarX, settings.BarY) = (snaps ? middle : at.X, (area.Top + area.Bottom) / 2);
        Place();
    }

    public override void PassThrough(bool on)
    {
        var style = Native.GetWindowLongPtr(handle, Native.GWL_EXSTYLE);
        Native.SetWindowLongPtr(handle, Native.GWL_EXSTYLE, on ? style | Native.WS_EX_TRANSPARENT : style & ~Native.WS_EX_TRANSPARENT);
    }

    public override void Feel(Mood mood) { }
    public override void Loudness(double level) { foreach (var line in voices) line.Level(level); }
    protected override void HearingChanged() { if (now.Hearing != Hearing.Listening) Loudness(0); }

    // Opening and closing

    public override void Open(bool focus)
    {
        quiet = 0;
        if (!focus) return;
        typing = true;
        if (now.State is PanelState.Done or PanelState.Stopped) now.State = PanelState.Idle;
        window.Activate();
        if (Native.GetForegroundWindow() != handle) Apps.Activate(handle);
        Lay();
        input.Focus();
        Keyboard.Focus(input);
        input.SelectAll();
    }

    public override void Toggle() { if (typing && window.IsActive && !IsAsking) Close(); else Open(focus: true); }

    private void Close()
    {
        typing = false;
        if (now.Hearing == Hearing.Listening && !settings.AlwaysListen) talk?.Invoke();
        if (now.State is PanelState.Done or PanelState.Stopped or PanelState.Trouble) { now.State = PanelState.Idle; now.Trouble = ""; }
        if (window.IsActive) ReturnFocus();
        Lay();
    }

    public override void Finish(PanelState how, string title, string details = "") { quiet = 0; base.Finish(how, title, details); }

    private void Tick()
    {
        if (view == View.Told && !ShowsPlan) Lay();
        if (now.Busy || view is View.Listen) layer?.Refresh();
        var area = Area();
        if (!pressed && (area.Bottom != placedIn.Bottom || area.Left != placedIn.Left || area.Right != placedIn.Right)) Place();
        // What he said stays long enough to be read.
        if (now.State is not (PanelState.Done or PanelState.Stopped or PanelState.Trouble) || typing || now.Busy || Listening || Pointed()) { quiet = 0; return; }
        var limit = now.State switch { PanelState.Done => Math.Clamp(Said.Sum(l => l.Text.Length) / 12, 5, 30), PanelState.Trouble => 20, _ => 2.5 };
        if (now.CanKeep && now.State == PanelState.Done) limit = Math.Max(limit, 9);
        if (++quiet * 0.2 <= limit) return;
        Rested();
        Lay();
    }

    private bool Pointed()
    {
        Native.GetCursorPos(out var p);
        if (!Native.GetWindowRect(handle, out var r)) return false;
        var scale = VisualTreeHelper.GetDpi(window).DpiScaleX;
        return slab.Bounds.Contains((p.X - r.Left) / scale, (p.Y - r.Top) / scale);
    }

    // What to show

    private string T(string text) => BarWords.Of(text, arabic);
    private string Waits => BarWords.Preparing(now.Preparing, arabic);
    private bool Listening => now.Hearing == Hearing.Listening;

    private View Now() => AsksValue ? View.Value : IsAsking ? (AsksAboutPlan ? View.Agree : View.Ask)
        : ShowsPlan && now.Status != "Listening to you…" ? View.Told
        : now.Busy && now.Status == "Listening to you…" ? View.Steer
        : now.Busy ? (now.Crew.Count == 0 ? View.Work : now.Planning ? View.Plan : View.Team)
        : Listening && !typing && (now.State == PanelState.Idle || now.Words.Length > 0) ? View.Listen
        : now.State == PanelState.Trouble ? View.Trouble
        : now.State == PanelState.Interrupted && !typing ? View.Interrupted
        : typing ? View.Type
        : now.State is PanelState.Done or PanelState.Stopped ? View.Done
        : View.Idle;

    protected override void Lay()
    {
        if (handle == 0) return; // still being built
        if (now.Talk.Count > 0 && now.Talk[^1].Mine && now.Talk[^1].Text.Any(char.IsLetter) && (Look.Direction(now.Talk[^1].Text) == FlowDirection.RightToLeft) is var mine && settings.WroteArabic != mine) { settings.WroteArabic = mine; settings.Save(); }
        var (next, language) = (Now(), BarWords.Arabic(settings));
        var needsField = next is View.Type or View.Value || next is View.Work or View.Team or View.Ask or View.Agree or View.Told or View.Trouble && typing;
        if (next != view || language != arabic || needsField != withField || next is View.Team or View.Plan && now.Crew.Count != crewSize || next is View.Told or View.Agree or View.Work && now.Steps?.Steps.Count != stepCount || tools != (talk is not null, team is not null) || layer is null)
        {
            tools = (talk is not null, team is not null);
            (view, arabic, withField, crewSize, stepCount) = (next, language, needsField, now.Crew.Count, now.Steps?.Steps.Count);
            Change(Build(next));
        }
        placeholder.Text = now.Preparing.Length > 0 ? Waits : T(AsksValue ? "Say it, or write it" : IsAsking ? "Or tell Chef what to do instead…" : now.Busy ? "Add to the task…" : "What should I do?");
        if (input.Text.Length == 0) Turn(input, placeholder.Text);
        Turn(placeholder, placeholder.Text);
        layer!.Refresh();
        Fit();
    }

    /// The new content comes in from below while the old one leaves upwards.
    private void Change(Layer next)
    {
        var old = front.Children.OfType<FrameworkElement>().ToList();
        layer = next;
        next.Root.HorizontalAlignment = HorizontalAlignment.Center;
        next.Root.VerticalAlignment = VerticalAlignment.Top;
        next.Root.MaxWidth = 460;
        next.Root.SizeChanged += (_, _) => { if (layer == next) Fit(); };
        front.Children.Add(next.Root);
        if (calm || old.Count == 0) { foreach (var o in old) front.Children.Remove(o); return; }
        foreach (var o in old)
        {
            o.IsHitTestVisible = false;
            var fade = new DoubleAnimation(0, TimeSpan.FromMilliseconds(200));
            fade.Completed += (_, _) => front.Children.Remove(o);
            o.BeginAnimation(UIElement.OpacityProperty, fade);
            var up = new TranslateTransform();
            o.RenderTransform = up;
            up.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(-5, TimeSpan.FromMilliseconds(220)));
        }
        var move = new TranslateTransform(0, 7);
        var blur = new BlurEffect { Radius = 5 };
        (next.Root.Opacity, next.Root.RenderTransform, next.Root.Effect) = (0, move, blur);
        var start = TimeSpan.FromMilliseconds(90);
        next.Root.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(220)) { BeginTime = start });
        var clear = new DoubleAnimation(0, TimeSpan.FromMilliseconds(280)) { BeginTime = start };
        clear.Completed += (_, _) => next.Root.Effect = null;
        blur.BeginAnimation(BlurEffect.RadiusProperty, clear);
        var settle = Settle.To(0, 500);
        settle.BeginTime = start;
        move.BeginAnimation(TranslateTransform.YProperty, settle);
    }

    private (double wide, double high) fitted;

    /// Gives the bar the size of what it holds.
    private void Fit()
    {
        if (layer is null) return;
        var root = layer.Root;
        root.Width = double.IsNaN(layer.Width) ? double.NaN : layer.Width - 2;
        window.UpdateLayout(); // a text inside that changed reaches the root only this way
        double wide = double.IsNaN(layer.Width) ? Math.Ceiling(root.DesiredSize.Width) + 2 : layer.Width, high = Math.Ceiling(root.DesiredSize.Height) + 2;
        if (fitted == (wide, high)) return;
        var first = fitted == default;
        fitted = (wide, high);
        var corner = high < 60 ? Math.Min(24, high / 2) : 20;
        slab.Grow(wide, high, corner, !first && !calm);
        shadow.Grow(wide, high, corner, !first && !calm);
        if (first) { Follow(); Hollow(); }
    }

    private void Hollow()
    {
        var r = shadow.Bounds;
        var corner = Math.Min(shadow.Corner, r.Height / 2);
        hollow.Clip = r.Width > 2 && r.Height > 2 ? new CombinedGeometry(GeometryCombineMode.Exclude, new RectangleGeometry(new Rect(-200, -200, 900, 1020)), new RectangleGeometry(r, corner, corner)) : null;
    }

    private void Follow()
    {
        var r = slab.Bounds;
        rise.Y = r.Top + 1;
        if (r.Width > 2 && r.Height > 2) clip.Clip = new RectangleGeometry(r, Math.Min(slab.Corner, r.Height / 2), Math.Min(slab.Corner, r.Height / 2));
    }

    // Pieces

    /// The text in its own direction, but starting where the bar's lines start.
    private void Turn(FrameworkElement e, string text)
    {
        var direction = text.Any(char.IsLetter) ? Look.Direction(text) : arabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
        e.FlowDirection = direction;
        var side = direction == FlowDirection.RightToLeft == arabic ? TextAlignment.Left : TextAlignment.Right;
        if (e is TextBlock block) block.TextAlignment = side; else if (e is TextBox box) box.TextAlignment = side;
    }

    private TextBlock Words(double size, Brush brush, bool bold = false, bool wraps = false) => new()
    { FontSize = size, Foreground = brush, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, TextWrapping = wraps ? TextWrapping.Wrap : TextWrapping.NoWrap, TextTrimming = wraps ? TextTrimming.None : TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };

    /// Another text in the same place: a short fade instead of a jump.
    private void Put(TextBlock block, string text)
    {
        if (block.Text == text) return;
        var first = block.Text.Length == 0;
        block.Text = text;
        Turn(block, text);
        if (!first && !calm) block.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0.2, 1, TimeSpan.FromMilliseconds(240)));
    }

    /// One line: `lead`, `middle` with all the room there is, and what stands at the end.
    private static Grid Row(FrameworkElement? lead, FrameworkElement middle, params FrameworkElement?[] ends)
    {
        var row = new Grid { MinHeight = 24, ColumnDefinitions = { new() { Width = GridLength.Auto }, new() } };
        void Add(FrameworkElement e, int column) { Grid.SetColumn(e, column); row.Children.Add(e); }
        if (lead is not null) { lead.Margin = new(0, 0, 11, 0); Add(lead, 0); }
        Add(middle, 1);
        foreach (var end in ends.OfType<FrameworkElement>())
        {
            row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            end.Margin = new(end.Margin.Left + 9, end.Margin.Top, end.Margin.Right, end.Margin.Bottom);
            Add(end, row.ColumnDefinitions.Count - 1);
        }
        return row;
    }

    private Button Sign(string glyph, string name, Action act, out TextBlock sign)
    {
        sign = new TextBlock { Text = glyph, FontFamily = Glow.Icons, FontSize = 14, Foreground = tone.Soft, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var face = new Border { Width = 28, Height = 28, CornerRadius = new(14), Background = Brushes.Transparent, Child = sign, Margin = new(0, -2, 0, -2) };
        var button = Glow.Click(face, name, act);
        button.VerticalAlignment = VerticalAlignment.Center;
        button.ToolTip = name;
        button.Focusable = false;
        button.MouseEnter += (_, _) => face.Background = tone.Fill;
        button.MouseLeave += (_, _) => face.Background = Brushes.Transparent;
        return button;
    }

    /// The microphone, always in the same corner: grey while it is off, green whenever it is open.
    private (FrameworkElement? button, Action refresh) Microphone(bool withLine = true)
    {
        if (talk is null) return (null, () => { });
        var button = Sign("\uE720", T("Talk to Chef"), () => talk?.Invoke(), out var sign);
        var line = new VoiceLine(tone.Accent, 44, calm) { Visibility = Visibility.Collapsed };
        voices.Add(line);
        return (new StackPanel { Orientation = Orientation.Horizontal, Children = { line, button } }, () =>
        {
            sign.Foreground = now.Hearing == Hearing.Off ? tone.Soft : tone.Accent;
            line.Visibility = withLine && Listening ? Visibility.Visible : Visibility.Collapsed;
            button.ToolTip = T(now.Hearing switch { Hearing.Waiting => "The microphone waits for “Hey Chef”", Hearing.Listening => "Stop listening", _ => "Talk to Chef" });
            Glow.Named(button, (string)button.ToolTip);
        });
    }

    private Button Halt()
    {
        var button = Sign("", T("Stop"), () => Stop(), out _);
        ((Border)button.Content).Child = new Rectangle { Width = 10, Height = 10, RadiusX = 2.5, RadiusY = 2.5, Fill = tone.Soft };
        return button;
    }

    private Button Answering(string text, bool prominent, Action act)
    {
        var face = new Border { CornerRadius = new(10), MinHeight = 36, Background = prominent ? tone.Ink : tone.Fill, Padding = new(14, 6, 14, 8), RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new ScaleTransform(),
            Child = new TextBlock { Text = text, FontSize = 13.5, FontWeight = FontWeights.SemiBold, Foreground = prominent ? tone.Bar : tone.Ink, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
        var button = Glow.Click(face, text, act);
        button.Focusable = false; // no key press can answer by accident
        button.MouseEnter += (_, _) => face.Opacity = 0.84;
        button.MouseLeave += (_, _) => face.Opacity = 1;
        void Size(double s) { if (!calm) foreach (var p in new[] { ScaleTransform.ScaleXProperty, ScaleTransform.ScaleYProperty }) ((ScaleTransform)face.RenderTransform).BeginAnimation(p, new DoubleAnimation(s, TimeSpan.FromMilliseconds(130))); }
        button.PreviewMouseLeftButtonDown += (_, _) => Size(0.97);
        button.PreviewMouseLeftButtonUp += (_, _) => Size(1);
        return button;
    }

    private static Grid Buttons(params Button[] buttons)
    {
        var row = new Grid { Margin = new(0, 11, 0, 0) };
        for (var i = 0; i < buttons.Length; i++)
        {
            row.ColumnDefinitions.Add(new());
            Grid.SetColumn(buttons[i], i);
            buttons[i].Margin = new(i == 0 ? 0 : 8, 0, 0, 0);
            row.Children.Add(buttons[i]);
        }
        return row;
    }

    /// What was said, to read and to copy.
    private ScrollViewer Reading(double height) => new() { MaxHeight = height, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Focusable = false, Content = new StackPanel() };

    private void Fill(ScrollViewer reading, IReadOnlyList<Line> lines, bool strong = false)
    {
        var list = (StackPanel)reading.Content;
        if (list.Children.Count == lines.Count && list.Children.OfType<TextBox>().Select(t => t.Text).SequenceEqual(lines.Select(l => l.Text))) return;
        list.Children.Clear();
        foreach (var line in lines)
        {
            var text = new TextBox { Text = line.Text, FontSize = 14, FontWeight = strong && line.Text.Length < 90 ? FontWeights.SemiBold : FontWeights.Normal, TextWrapping = TextWrapping.Wrap, IsReadOnly = true, IsTabStop = false, Background = Brushes.Transparent, BorderThickness = new(0), Padding = new(-2, 0, 0, 0), Foreground = line.Mine ? tone.Soft : tone.Ink,
                SelectionBrush = tone.Accent, Margin = new(0, list.Children.Count == 0 ? 0 : line.Mine ? 10 : 4, 0, 0), FocusVisualStyle = null, Cursor = Cursors.Arrow };
            Block.SetLineHeight(text, 21);
            Turn(text, line.Text);
            list.Children.Add(text);
        }
        reading.ScrollToEnd();
    }

    /// The line to write in, below whatever the bar shows.
    private FrameworkElement Field()
    {
        (field.Parent as System.Windows.Controls.Panel)?.Children.Remove(field);
        var had = input.IsKeyboardFocusWithin;
        var (mic, refresh) = view == View.Type ? Microphone() : (null, () => { });
        micRefresh = refresh;
        Button? crew = null, model = null;
        if (view == View.Type)
        {
            if (team is not null)
            {
                crew = Sign("\uE716", T("Work as a team"), () => { settings.TeamNext = !settings.TeamNext; team(settings.TeamNext); Lay(); }, out var sign);
                teamRefresh = () => sign.Foreground = settings.TeamNext ? tone.Accent : tone.Soft;
            }
            model = Sign("\uE9E9", T("Model") + ": " + now.Model, () => ShowModels(model!, System.Windows.Controls.Primitives.PlacementMode.Top), out _);
        }
        if (typing || had) window.Dispatcher.BeginInvoke(() => { if (window.IsActive) Keyboard.Focus(input); }, DispatcherPriority.Input);
        return Row(view == View.Type ? new Orb(tone, tone.Accent, calm) : null, field, crew, model, mic);
    }
    private Action micRefresh = () => { }, teamRefresh = () => { };

    // The views

    private Layer Build(View next)
    {
        voices.Clear();
        (micRefresh, teamRefresh) = (() => { }, () => { });
        var (root, width, refresh) = next switch
        {
            View.Type => Typed(), View.Listen => Listen(false), View.Steer => Listen(true), View.Plan => PlanOf(), View.Work => Work(), View.Team => Crew(),
            View.Ask => Question(), View.Told or View.Agree => Told(view == View.Agree), View.Value => Value(), View.Interrupted => Broken(), View.Done => Over(), View.Trouble => Wrong(), _ => Rest(),
        };
        if (withField && next != View.Type) ((StackPanel)root).Children.Add(new Border { BorderBrush = tone.Line, BorderThickness = new(0, 1, 0, 0), Margin = new(0, 11, 0, 0), Padding = new(0, 9, 0, 0), Child = Field() });
        (FrameworkElement line, Action refresh)? live = next is View.None or View.Idle ? null : LiveLine();
        if (live is { } l) ((StackPanel)root).Children.Add(l.line);
        var page = new Border { Child = root, Padding = new(16, 10, 16, 11), FlowDirection = arabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight };
        return new(page, width, () => { refresh(); micRefresh(); teamRefresh(); live?.refresh(); });
    }

    private static readonly Brush leaves = Look.Brush(Color.FromRgb(0xF2, 0x54, 0x49));
    private Brush LiveColour => now.Live.Hears ? leaves : now.Live.Silence is not null ? tone.Amber : now.Live.State == LiveState.Opening ? tone.Soft : tone.Accent;

    /// The last line of the bar while the live voice is open: a point that is red when the user's voice leaves this PC, and the time.
    private (FrameworkElement line, Action refresh) LiveLine()
    {
        var dot = new Ellipse { Width = 7, Height = 7, VerticalAlignment = VerticalAlignment.Center, Margin = new(0, 1, 0, 0) };
        TextBlock words = Words(11.5, tone.Soft), time = Words(11.5, tone.Soft);
        var line = Row(dot, words, time);
        (line.MinHeight, line.Margin, line.Background, line.Visibility) = (15, new(0, 9, 0, 0), Brushes.Transparent, Visibility.Collapsed);
        dot.Margin = new(0, 1, 7, 0);
        return (line, () =>
        {
            line.Visibility = now.Live.Shows ? Visibility.Visible : Visibility.Collapsed;
            if (!now.Live.Shows) return;
            dot.Fill = LiveColour;
            words.Foreground = now.Live.Hears || now.Live.Silence is not null ? tone.Ink : tone.Soft;
            Put(words, now.Live.Words(arabic));
            time.Text = now.Live.Time(arabic);
            line.ToolTip = now.Live.Meaning(arabic);
        });
    }

    private static StackPanel Stack(params UIElement[] parts) { var stack = new StackPanel(); foreach (var part in parts) stack.Children.Add(part); return stack; }

    private (FrameworkElement, double, Action) Rest()
    {
        var name = Words(14.5, tone.Ink, bold: true);
        var hint = Words(12.5, tone.Soft);
        hint.Margin = new(9, 1, 0, 0);
        var (mic, refresh) = Microphone();
        var dot = new Ellipse { Width = 7, Height = 7, VerticalAlignment = VerticalAlignment.Center, Margin = new(10, 2, -3, 0) };
        var middle = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Children = { name, dot, hint } };
        return (Stack(Row(new Orb(tone, tone.Accent, calm), middle, mic)), double.NaN, () =>
        {
            Put(name, T("Chef"));
            var live = now.Live.Shows;
            dot.Visibility = live ? Visibility.Visible : Visibility.Collapsed;
            dot.Fill = LiveColour;
            middle.ToolTip = live ? now.Live.Meaning(arabic) : null;
            Put(hint, now.Preparing.Length > 0 ? Waits : live ? now.Live.Words(arabic) + (now.Live.Time(arabic) is { Length: > 0 } time ? "  ·  " + time : "") : T(settings.AlwaysListen && now.Hearing != Hearing.Off ? "Say “Hey Chef”" : "Ask me anything"));
            refresh();
        });
    }

    private (FrameworkElement, double, Action) Typed()
    {
        var talkSoFar = Reading(280);
        talkSoFar.Margin = new(0, 0, 0, 10);
        var line = Field();
        return (Stack(talkSoFar, line), 420, () =>
        {
            var lines = now.Talk.TakeLast(14).ToList();
            talkSoFar.Visibility = lines.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            Fill(talkSoFar, lines);
        });
    }

    /// The user's words one after another, and a line that moves with the voice.
    private (FrameworkElement, double, Action) Listen(bool interrupted)
    {
        var label = Words(12.5, tone.Soft);
        var voice = new VoiceLine(tone.Accent, interrupted ? 90 : 110, calm);
        voices.Add(voice);
        var end = talk is null ? null : Sign("\uE711", T("Stop listening"), () => talk?.Invoke(), out _);
        var said = Words(15, tone.Ink, wraps: true);
        (said.FontWeight, said.LineHeight, said.Margin) = (FontWeights.Medium, 24, new(0, 5, 0, 1));
        var shown = new List<string>();
        var heardAt = 0L;
        return (Stack(Row(null, label, voice, end), said), interrupted ? 340 : 400, () =>
        {
            Put(label, now.Preparing.Length > 0 ? Waits : T(interrupted ? "I stopped to listen" : "I'm listening"));
            var words = now.Words.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            var isEmpty = words.Length == 0;
            // A finished sentence stays until he does something with it.
            if (!isEmpty) heardAt = Environment.TickCount64; else if (Environment.TickCount64 - heardAt < 1500) return;
            if (isEmpty) words = [T(interrupted ? "Say “go on”, or change anything" : "Tell me what you need")];
            if (shown.SequenceEqual(words)) return;
            var same = 0;
            while (same < shown.Count && same < words.Length && shown[same] == words[same]) same++;
            while (said.Inlines.Count > same) said.Inlines.Remove(said.Inlines.LastInline);
            for (var i = same; i < words.Length; i++)
            {
                var brush = (isEmpty ? tone.Soft : tone.Ink).Clone();
                said.Inlines.Add(new Run((i > 0 ? " " : "") + words[i]) { Foreground = brush });
                if (!calm) { brush.Opacity = 0; brush.BeginAnimation(Brush.OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(350)) { BeginTime = TimeSpan.FromMilliseconds((i - same) * 70) }); }
            }
            shown.Clear();
            shown.AddRange(words);
            Turn(said, string.Join(' ', words));
        });
    }

    private string Clock { get { var time = now.Working.Elapsed; return $"{(int)time.TotalMinutes}:{time.Seconds:00}"; } }

    private (FrameworkElement, double, Action) Work()
    {
        var step = Words(14.5, tone.Ink, bold: true);
        var clock = Words(12.5, tone.Soft);
        System.Windows.Documents.Typography.SetNumeralAlignment(clock, FontNumeralAlignment.Tabular);
        var steps = new StepBar(tone.Track, tone.Accent) { Margin = new(0, 10, 0, 2) };
        var last = Words(13, tone.Soft, wraps: true);
        (last.MaxHeight, last.LineHeight, last.Margin, last.TextTrimming) = (60, 20, new(33, 4, 4, 0), TextTrimming.CharacterEllipsis);
        var (mic, refresh) = Microphone(withLine: false);
        return (Stack(Row(new Orb(tone, tone.Accent, calm) { Spins = true }, step, clock, mic, Halt()), last, steps), 370, () =>
        {
            var doing = arabic && now.StatusArabic is not null ? now.StatusArabic : T(now.Status);
            var place = HasSteps ? now.Steps : null;
            steps.Visibility = place is null ? Visibility.Collapsed : Visibility.Visible;
            if (place is not null) steps.Show(place.Steps.Count, place.At, calm);
            // In a longer task the step is what matters; what he clicks on comes below it.
            Put(step, place is null || now.Status == "Paused while you use the PC" ? doing : place.Steps[Math.Min(place.At, place.Steps.Count - 1)].Text);
            clock.Text = place is null ? Clock : BarWords.Of(Math.Min(place.At + 1, place.Steps.Count), place.Steps.Count, arabic);
            var said = place is not null && settings.ShowSteps && now.Status is not ("Thinking…" or "Working…") ? doing : Said.LastOrDefault().Text ?? "";
            last.Visibility = said.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            Put(last, said);
            refresh();
        });
    }

    private (FrameworkElement, double, Action) PlanOf()
    {
        var title = Words(14.5, tone.Ink, bold: true);
        return (Stack(Row(null, title, Halt()), Numbered(now.Crew.Select(one => ($"{one.Name}: {one.Job}", one.Job)))), 390, () => Put(title, BarWords.TeamPlan(now.Crew.Count, arabic)));
    }

    /// The steps he is going to take. `asks`: he waits for a yes, or for a change.
    private (FrameworkElement, double, Action) Told(bool asks)
    {
        var title = Words(14.5, tone.Ink, bold: true);
        var steps = now.Steps?.Steps ?? [];
        var hint = Words(12.5, tone.Soft);
        var voice = new VoiceLine(tone.Accent, 64, calm);
        voices.Add(voice);
        var byVoice = Row(null, hint, voice);
        byVoice.Margin = new(0, 9, 0, 0);
        var all = Stack(Row(null, title, asks ? null : Halt()), Numbered(steps.Select(s => (s.Text, s.Text))));
        if (asks) { all.Children.Add(Buttons(Answering(T("Start"), true, () => Answer(true)), Answering(T("Cancel"), false, () => Answer(false)))); all.Children.Add(byVoice); }
        return (all, 370, () =>
        {
            Put(title, BarWords.PlanTitle(steps.Count, arabic));
            Put(hint, T(now.WordHint?.StartsWith("I heard") == true ? now.WordHint : "Say “start”, or change any step"));
            byVoice.Visibility = now.Hearing == Hearing.Off ? Visibility.Collapsed : Visibility.Visible;
        });
    }

    /// One value he needs, with what it probably is.
    private (FrameworkElement, double, Action) Value()
    {
        var question = Words(14.5, tone.Ink, bold: true, wraps: true);
        question.LineHeight = 22;
        var guess = Words(19, tone.Ink, bold: true);
        var hint = Words(12.5, tone.Soft, wraps: true);
        var card = new Border { CornerRadius = new(12), Background = tone.Fill, Padding = new(13, 8, 13, 9), Margin = new(0, 10, 0, 0), Child = Stack(guess, hint) };
        var has = now.Suggestion is { Length: > 0 };
        var voice = new VoiceLine(tone.Accent, 64, calm);
        voices.Add(voice);
        var buttons = has ? Buttons(Answering(T("That's right"), true, () => GiveValue(now.Suggestion)), Answering(T("Cancel"), false, () => GiveValue(null))) : Buttons(Answering(T("Cancel"), false, () => GiveValue(null)));
        return (Stack(Row(null, question, voice), card, buttons), 350, () =>
        {
            Put(question, now.Question);
            card.Visibility = has || now.WordHint is not null ? Visibility.Visible : Visibility.Collapsed;
            guess.Visibility = has ? Visibility.Visible : Visibility.Collapsed;
            Put(guess, now.Suggestion ?? "");
            Put(hint, T(now.WordHint ?? "Say “yes”, or something else"));
            hint.Foreground = now.WordHint is null ? tone.Soft : tone.Amber;
            hint.Visibility = voice.Visibility = now.Hearing == Hearing.Off ? Visibility.Collapsed : Visibility.Visible;
        });
    }

    /// Something came in between; he knows where he was.
    private (FrameworkElement, double, Action) Broken()
    {
        var title = Words(14.5, tone.Ink, bold: true);
        var details = Words(13, tone.Soft, wraps: true);
        (details.LineHeight, details.Margin) = (20, new(33, 3, 0, 0));
        var steps = new StepBar(tone.Track, tone.Amber) { Margin = new(0, 10, 0, 0) };
        var hint = Words(12.5, tone.Soft);
        hint.Margin = new(0, 9, 0, 0);
        return (Stack(Row(new Orb(tone, tone.Amber, calm), title), details, steps, Buttons(Answering(T("Continue"), true, () => GoOn()), Answering(T("Leave it"), false, () => LeaveIt())), hint), 370, () =>
        {
            var place = now.Steps;
            Put(title, BarWords.StoppedAt((place?.At ?? 0) + 1, place?.Steps.Count ?? 0, arabic));
            Put(details, BarWords.Why(now.Trouble, arabic) + " " + T(place?.GoesOn == true ? "I'll go on by myself in a moment." : "I'll look at the screen first, so nothing is done twice."));
            steps.Visibility = HasSteps ? Visibility.Visible : Visibility.Collapsed;
            if (HasSteps) steps.Show(place!.Steps.Count, place.At, true);
            Put(hint, T("Say “go on” or “leave it”"));
            hint.Visibility = now.Hearing == Hearing.Off ? Visibility.Collapsed : Visibility.Visible;
        });
    }

    /// Short lines with a number, one after another.
    private StackPanel Numbered(IEnumerable<(string text, string direction)> lines)
    {
        var list = new StackPanel { Margin = new(0, 8, 0, 2) };
        var number = 0;
        foreach (var (text, direction) in lines)
        {
            var count = Words(13.5, tone.Soft);
            count.Text = $"{++number}";
            count.Width = 14;
            var job = Words(13.5, tone.Ink, wraps: true);
            (job.MaxHeight, job.TextTrimming) = (38, TextTrimming.CharacterEllipsis);
            job.Text = text;
            Turn(job, direction);
            count.VerticalAlignment = job.VerticalAlignment = VerticalAlignment.Top;
            var row = Row(count, job);
            row.Margin = new(0, 3, 0, 3);
            list.Children.Add(row);
            if (calm) continue;
            var move = new TranslateTransform(0, 6);
            (row.Opacity, row.RenderTransform) = (0, move);
            Glow.Fade(row, 1, 320, 160 + number * 110);
            var settle = Settle.To(0, 500);
            settle.BeginTime = TimeSpan.FromMilliseconds(160 + number * 110);
            move.BeginAnimation(TranslateTransform.YProperty, settle);
        }
        return list;
    }

    private (FrameworkElement, double, Action) Crew()
    {
        var title = Words(14.5, tone.Ink, bold: true);
        var clock = Words(12.5, tone.Soft);
        var (mic, refresh) = Microphone();
        var table = new Grid { Margin = new(0, 6, 0, 1), ColumnDefinitions = { new() { Width = GridLength.Auto }, new() { Width = GridLength.Auto }, new(), new() { Width = GridLength.Auto } } };
        var rows = new List<Action<TeamRow>>();
        foreach (var one in now.Crew)
        {
            var colour = Look.Brush(CalmTone.Of(one.Hue, tone.Dark));
            var orb = new Orb(tone, colour, calm, 20);
            var name = Words(13, tone.Ink, bold: true);
            var doing = Words(12.5, tone.Soft);
            var track = new ThinTrack(tone.Track, colour, 54);
            (name.Text, name.Margin, doing.Margin, track.Margin) = (one.Name, new(9, 0, 9, 0), new(0, 1, 10, 0), new(0));
            table.RowDefinitions.Add(new() { Height = new(27) });
            foreach (var (part, column) in new (UIElement, int)[] { (orb, 0), (name, 1), (doing, 2), (track, 3) }) { Grid.SetRow(part, rows.Count); Grid.SetColumn(part, column); table.Children.Add(part); }
            rows.Add(t =>
            {
                orb.Spins = !t.Over;
                if (t.Over) orb.Fill(1);
                Put(doing, t.Over ? T(t.Failed ? "didn't finish" : "is done") : arabic && t.DoingArabic is not null ? t.DoingArabic : T(t.Doing.Length > 0 ? t.Doing : "Thinking…"));
                track.Show(!t.Over, calm);
            });
        }
        return (Stack(Row(null, title, clock, mic, Halt()), table), 400, () =>
        {
            Put(title, BarWords.TeamAtWork(now.Crew.Count, arabic));
            clock.Text = Clock;
            for (var i = 0; i < rows.Count && i < now.Crew.Count; i++) rows[i](now.Crew[i]);
            refresh();
        });
    }

    private (FrameworkElement, double, Action) Question()
    {
        var question = Words(14.5, tone.Ink, bold: true, wraps: true);
        question.LineHeight = 22;
        var hint = Words(12.5, tone.Soft, wraps: true);
        var word = Words(21, tone.Ink, bold: true);
        word.Margin = new(0, 1, 0, 0);
        var card = new Border { CornerRadius = new(12), Background = tone.Fill, Padding = new(13, 8, 13, 9), Margin = new(0, 10, 0, 0), Child = Stack(hint, word) };
        var or = Words(12.5, tone.Soft);
        var voice = new VoiceLine(tone.Accent, 64, calm);
        voices.Add(voice);
        var byVoice = Row(null, or, voice);
        byVoice.Margin = new(0, 9, 0, 0);
        return (Stack(question, card, Buttons(Answering(T("Continue"), true, () => Answer(true)), Answering(T("Cancel"), false, () => Answer(false))), byVoice), 350, () =>
        {
            Put(question, arabic && now.QuestionArabic is not null ? now.QuestionArabic : now.Question);
            var hears = now.Hearing != Hearing.Off && now.WordHint is not null;
            var needsWord = now.WordHint is not null && !now.WordHint.StartsWith("Say yes");
            card.Visibility = hears && needsWord ? Visibility.Visible : Visibility.Collapsed;
            Put(hint, T(now.WordHint ?? ""));
            hint.Foreground = now.WordHint?.StartsWith("That wasn't") == true || now.WordHint?.StartsWith("I heard") == true ? tone.Amber : tone.Soft;
            word.Text = now.Word ?? "";
            Turn(word, word.Text);
            word.Visibility = now.Word is null ? Visibility.Collapsed : Visibility.Visible;
            byVoice.Visibility = hears ? Visibility.Visible : Visibility.Collapsed;
            Put(or, T(needsWord ? "I'm listening" : "Or say “yes”"));
        });
    }

    private (FrameworkElement, double, Action) Over()
    {
        FrameworkElement lead;
        if (now.State == PanelState.Stopped) lead = new Orb(tone, tone.Soft, calm);
        else
        {
            var tick = new Path { Data = Geometry.Parse("M5,11.5 L9,15.5 L17,6.5"), Stroke = tone.Accent, StrokeThickness = 2.2, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round, StrokeDashArray = [9], FlowDirection = FlowDirection.LeftToRight, Width = 22, Height = 22 };
            if (!calm) tick.BeginAnimation(Shape.StrokeDashOffsetProperty, new DoubleAnimation(9, 0, TimeSpan.FromMilliseconds(500)) { BeginTime = TimeSpan.FromMilliseconds(200), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } });
            lead = tick;
        }
        lead.VerticalAlignment = VerticalAlignment.Top;
        var title = Words(14.5, tone.Ink, bold: true);
        var answer = Reading(300);
        var (mic, refresh) = Microphone();
        if (mic is not null) mic.VerticalAlignment = VerticalAlignment.Top;
        var keep = Words(12.5, tone.Soft);
        var keepButton = Glow.Click(keep, T("Say “save it as …” and I'll do it again for you"), () => { Open(focus: true); input.Text = arabic ? "احفظها باسم " : "Save it as "; input.CaretIndex = input.Text.Length; });
        keepButton.HorizontalAlignment = HorizontalAlignment.Left;
        keepButton.Margin = new(33, 5, 0, 0);
        keepButton.Focusable = false;
        return (Stack(Row(lead, new Grid { Children = { title, answer } }, mic), keepButton), 380, () =>
        {
            keepButton.Visibility = now.CanKeep && now.State == PanelState.Done ? Visibility.Visible : Visibility.Collapsed;
            Put(keep, T("Say “save it as …” and I'll do it again for you"));
            var said = Said.ToList();
            var hasWords = said.Count > 0 && now.State == PanelState.Done;
            (title.Visibility, answer.Visibility) = (hasWords ? Visibility.Collapsed : Visibility.Visible, hasWords ? Visibility.Visible : Visibility.Collapsed);
            Put(title, T(now.State == PanelState.Stopped ? "Stopped" : "Done"));
            if (hasWords) Fill(answer, said, strong: said.Count == 1);
            refresh();
        });
    }

    private (FrameworkElement, double, Action) Wrong()
    {
        var title = Words(14.5, tone.Ink, bold: true);
        var details = Words(13, tone.Soft, wraps: true);
        (details.LineHeight, details.Margin) = (20, new(33, 3, 0, 0));
        var settingsButton = Answering(T("Settings…"), now.LastAsked.Length == 0, () => OpenSettings());
        var buttons = now.LastAsked.Length > 0 ? Buttons(Answering(T("Try Again"), true, () => { ReturnFocus(); Submit(now.LastAsked); }), settingsButton) : Buttons(settingsButton);
        return (Stack(Row(new Orb(tone, tone.Amber, calm), title), details, buttons), 370, () =>
        {
            Put(title, T(now.Status));
            Put(details, now.Trouble);
            details.Visibility = now.Trouble.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        });
    }

    // Keys

    private void OnKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Return && (Keyboard.Modifiers & ModifierKeys.Shift) != 0)
        {
            var at = input.CaretIndex;
            input.Text = input.Text.Insert(at, "\n");
            input.CaretIndex = at + 1;
            e.Handled = true;
        }
        else if (e.Key == Key.Return)
        {
            e.Handled = true;
            var text = input.Text.Trim();
            if (text.Length == 0) return;
            input.Clear();
            typing = false;
            if (IsAsking && !AsksAboutPlan) Answer(false); // something else instead
            ReturnFocus();
            Submit(text);
        }
        else if (e.Key == Key.D && (Keyboard.Modifiers & ModifierKeys.Control) != 0) { e.Handled = true; typing = false; talk?.Invoke(); }
        else if (e.Key == Key.Escape && !now.Busy) { e.Handled = true; Close(); }
    }
}
