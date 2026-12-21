using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace ChefDriver;

/// The floating Chef icon and the bubble next to it: a field to ask in, what Chef is doing, his replies and his questions.
internal sealed class Panel
{
    public Action<string> Submit { get; set; } = _ => { };
    public Action Stop { get; set; } = () => { };
    public Action NewConversation { get; set; } = () => { };
    public Action OpenSettings { get; set; } = () => { };
    public Action Typing { get; set; } = () => { };
    public Func<IEnumerable<(string title, bool current, Action pick)>> ModelChoices { get; set; } = () => [];
    /// Puts the app the user was in back in front.
    public Action ReturnFocus { get; set; } = () => { };

    private readonly SettingsStore settings;
    private readonly Window icon = Look.Floating(false), bubble = Look.Floating(true);
    private readonly nint iconHandle, bubbleHandle;
    private readonly Grid face = new() { Width = 84, Height = 84, Background = Brushes.Transparent, Cursor = Cursors.Hand };
    private readonly Ellipse spinner;
    private readonly Chef3D chef;
    private readonly BubbleSlab slab;
    private Pose pose = Pose.Rest, goal = Pose.Rest;
    private bool turning;
    private long lastTurn;
    private Native.POINT? wasAt;
    private readonly Border card;
    private readonly TextBlock status = new() { FontSize = 12.5, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock reply = new() { FontSize = 14.5, TextWrapping = TextWrapping.Wrap, LineHeight = 21 };
    private readonly ScrollViewer replyScroll;
    private readonly TextBox input;
    private readonly TextBlock placeholder = new() { Text = "Ask Chef to do something…", FontSize = 14.5, IsHitTestVisible = false, Margin = new(12, 9, 12, 9), Opacity = 0.55 };
    private readonly Button stop, model;
    private readonly StackPanel question = new() { Visibility = Visibility.Collapsed, Margin = new(0, 8, 0, 2) };
    private readonly TextBlock questionText = new() { FontSize = 14.5, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, Margin = new(0, 0, 0, 10) };
    private TaskCompletionSource<bool>? pendingAnswer;
    private readonly DispatcherTimer hover = new() { Interval = TimeSpan.FromMilliseconds(200) };
    private int quiet;
    private bool open, busy, fromRight;
    private Native.POINT dragStart, iconStart;
    private bool pressed, dragged;

    public Panel(SettingsStore settings)
    {
        this.settings = settings;
        var ink = Look.Brush(Look.Ink);

        // Icon
        spinner = new Ellipse { Width = 74, Height = 74, StrokeThickness = 4, Opacity = 0, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new RotateTransform(),
            Stroke = new LinearGradientBrush(Look.Accent, Color.FromArgb(0, Look.Accent.R, Look.Accent.G, Look.Accent.B), 90) };
        face.Children.Add(spinner);
        chef = new Chef3D(118) { Margin = new(-19), Effect = new DropShadowEffect { BlurRadius = 10, ShadowDepth = 5, Direction = 300, Opacity = 0.45 } };
        face.Children.Add(chef);
        icon.Content = face;
        face.RenderTransformOrigin = new(0.5, 0.5);

        // Bubble
        stop = Look.Button("■ Stop", () => Stop());
        stop.Visibility = Visibility.Collapsed;
        model = Look.Button("", ShowModels);
        model.FontSize = 12;
        var header = new DockPanel { Margin = new(2, 0, 0, 8) };
        var tools = new StackPanel { Orientation = Orientation.Horizontal };
        DockPanel.SetDock(tools, Dock.Right);
        tools.Children.Add(stop);
        foreach (var (glyph, tip, act) in new (string, string, Action)[] { ("\uE710", "New conversation", () => { Reply(""); NewConversation(); }), ("\uE713", "Settings", () => OpenSettings()), ("\uE711", "Close", () => Close()) })
            tools.Children.Add(Glyph(glyph, tip, act));
        header.Children.Add(tools);
        header.Children.Add(status);
        replyScroll = new ScrollViewer { Content = reply, MaxHeight = 280, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new(2, 0, 0, 8), Visibility = Visibility.Collapsed, Focusable = false };
        input = new TextBox { FontSize = 14.5, Background = Brushes.Transparent, BorderThickness = new(0), Padding = new(8), TextWrapping = TextWrapping.Wrap, MaxHeight = 120, AcceptsReturn = false, Foreground = ink, CaretBrush = ink,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxLength = 8000 };
        System.Windows.Automation.AutomationProperties.SetName(input, "Ask Chef");
        input.TextChanged += (_, _) =>
        {
            placeholder.Visibility = input.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            input.FlowDirection = Look.Direction(input.Text);
            if (input.Text.Length > 0) Typing();
        };
        input.PreviewKeyDown += OnKey;
        var field = new Border { Background = Look.Brush(Colors.White, 0.72), CornerRadius = new(13), Child = new Grid { Children = { placeholder, input } } };
        var send = Look.Button("Go", Send, prominent: true);
        send.Margin = new(8, 0, 0, 0);
        var row = new DockPanel();
        DockPanel.SetDock(send, Dock.Right);
        row.Children.Add(send);
        row.Children.Add(field);
        question.Children.Add(questionText);
        var answers = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new(0, 0, 0, 10) };
        answers.Children.Add(Look.Button("Cancel", () => Answer(false)));
        var go = Look.Button("Continue", () => Answer(true), prominent: true);
        go.Margin = new(8, 0, 0, 0);
        answers.Children.Add(go);
        question.Children.Add(answers);
        var footer = new DockPanel { Margin = new(0, 8, 0, 0) };
        footer.Children.Add(model);
        model.HorizontalAlignment = HorizontalAlignment.Left;
        var content = new StackPanel { Width = 350, Children = { header, replyScroll, question, row, footer } };
        TextElement(content, ink);
        card = new Border
        {
            Background = new LinearGradientBrush(Color.FromRgb(0xC4, 0xFB, 0x8C), Look.Accent, 90), CornerRadius = new(BubbleSlab.Corner), Padding = new(16, 13, 16, 13), Child = content,
        };
        slab = new BubbleSlab(card, settings.CalmMotion);
        bubble.Content = slab;
        bubble.SizeChanged += (_, _) => { if (open) PlaceBubble(); };

        icon.Show();
        iconHandle = new WindowInteropHelper(icon).Handle;
        Native.MakeOverlay(iconHandle, clickThrough: false);
        bubble.Show();
        bubbleHandle = new WindowInteropHelper(bubble).Handle;
        Native.SetWindowLongPtr(bubbleHandle, Native.GWL_EXSTYLE, Native.GetWindowLongPtr(bubbleHandle, Native.GWL_EXSTYLE) | Native.WS_EX_TOOLWINDOW);
        Native.HideFromCapture(bubbleHandle);
        PlaceIcon();
        Status("Ready");

        face.MouseLeftButtonDown += (_, _) =>
        {
            Native.GetCursorPos(out dragStart);
            Native.GetWindowRect(iconHandle, out var r);
            iconStart = new() { X = r.Left, Y = r.Top };
            (pressed, dragged) = (true, false);
            face.CaptureMouse();
        };
        face.MouseMove += (_, _) => { if (pressed) Drag(); };
        face.MouseLeftButtonUp += (_, _) =>
        {
            if (!pressed) return;
            pressed = false;
            face.ReleaseMouseCapture();
            if (dragged)
            {
                Native.GetWindowRect(iconHandle, out var r);
                (settings.IconX, settings.IconY) = (r.Left, r.Top);
                settings.Save();
            }
            else Open(focus: true);
        };
        face.MouseEnter += (_, _) => { if (!pressed) Open(focus: false); };
        face.MouseRightButtonUp += (_, _) => OpenSettings();
        hover.Tick += (_, _) => { CloseWhenLeft(); WatchPointer(); };
        hover.Start();
    }

    private static void TextElement(StackPanel panel, Brush ink) { System.Windows.Documents.TextElement.SetForeground(panel, ink); }

    private static Button Glyph(string glyph, string tip, Action act)
    {
        var button = Look.Button(glyph, act);
        button.FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
        button.FontWeight = FontWeights.Normal;
        button.FontSize = 12;
        button.Margin = new(5, 0, 0, 0);
        button.ToolTip = tip;
        System.Windows.Automation.AutomationProperties.SetName(button, tip);
        return button;
    }

    /// While on, clicks go through the icon and the bubble to what is behind them. Any thread.
    public void PassThrough(bool on)
    {
        foreach (var h in new[] { iconHandle, bubbleHandle })
        {
            var style = Native.GetWindowLongPtr(h, Native.GWL_EXSTYLE);
            Native.SetWindowLongPtr(h, Native.GWL_EXSTYLE, on ? style | Native.WS_EX_TRANSPARENT : style & ~Native.WS_EX_TRANSPARENT);
        }
    }

    // Placing

    private static void Move(nint handle, int x, int y) => Native.SetWindowPos(handle, Native.HWND_TOPMOST, x, y, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);

    private void PlaceIcon()
    {
        var area = Native.WorkArea(Native.MonitorFromPoint(settings.IconX is { } sx && settings.IconY is { } sy ? new() { X = sx + 40, Y = sy + 40 } : default, settings.IconX is null ? 1u : 2u));
        Native.GetWindowRect(iconHandle, out var size);
        var x = settings.IconX ?? area.Right - size.Width - 24;
        var y = settings.IconY ?? area.Bottom - size.Height - 24;
        for (var i = 0; i < 2; i++) // the second pass uses the size after a DPI change
        {
            Native.GetWindowRect(iconHandle, out size);
            Move(iconHandle, Math.Clamp(x, area.Left, Math.Max(area.Left, area.Right - size.Width)), Math.Clamp(y, area.Top, Math.Max(area.Top, area.Bottom - size.Height)));
        }
    }

    private void Drag()
    {
        Native.GetCursorPos(out var now);
        if (!dragged && Math.Abs(now.X - dragStart.X) + Math.Abs(now.Y - dragStart.Y) < 6) return;
        Wake();
        if (!dragged) { dragged = true; Close(force: true); }
        Move(iconHandle, iconStart.X + now.X - dragStart.X, iconStart.Y + now.Y - dragStart.Y);
    }

    private void PlaceBubble()
    {
        Native.GetWindowRect(iconHandle, out var i);
        var area = Native.WorkArea(Native.MonitorFromWindow(iconHandle, 2));
        Native.GetWindowRect(bubbleHandle, out var b);
        var left = (i.Left + i.Right) / 2 > (area.Left + area.Right) / 2;
        var x = left ? i.Left - b.Width + 12 : i.Right - 12;
        var y = (i.Top + i.Bottom) / 2 > (area.Top + area.Bottom) / 2 ? i.Bottom - b.Height : i.Top;
        fromRight = left;
        Move(bubbleHandle, Math.Clamp(x, area.Left, Math.Max(area.Left, area.Right - b.Width)), Math.Clamp(y, area.Top, Math.Max(area.Top, area.Bottom - b.Height)));
    }

    // Chef turns to watch the pointer; frames are drawn only while he turns.

    private void WatchPointer()
    {
        Native.GetCursorPos(out var p);
        Native.GetWindowRect(iconHandle, out var i);
        double dx = p.X - (i.Left + i.Right) / 2.0, dy = p.Y - (i.Top + i.Bottom) / 2.0, distance = Math.Sqrt(dx * dx + dy * dy);
        if (open && Native.GetWindowRect(bubbleHandle, out var b)) slab.Lean((p.X - b.Left) / (double)Math.Max(1, b.Width) - 0.5, (p.Y - b.Top) / (double)Math.Max(1, b.Height) - 0.5);
        if (chef.Life.WantsBlink || !chef.Life.AtRest) Wake();
        if (settings.CalmMotion || distance < 1) return;
        var pull = Math.Min(1, distance / 420);
        goal = new Pose(dx / distance * 42 * pull, dy / distance * 30 * pull, 0, 0, 0, dx / distance * pull, -dy / distance * pull);
        if (turning || Math.Abs(goal.Yaw - pose.Yaw) + Math.Abs(goal.Pitch - pose.Pitch) < 1.5) return;
        Wake();
    }

    public void Feel(Mood mood)
    {
        chef.Life.Feel(mood);
        Wake();
    }

    private void Wake()
    {
        if (turning) return;
        turning = true;
        lastTurn = Environment.TickCount64;
        CompositionTarget.Rendering += Turn;
    }

    private void Turn(object? sender, EventArgs e)
    {
        var now = Environment.TickCount64;
        if (now - lastTurn < 15) return;
        var dt = Math.Min(0.1, (now - lastTurn) / 1000.0);
        lastTurn = now;
        var k = 1 - Math.Exp(-dt * 9);
        pose = pose with { Yaw = pose.Yaw + (goal.Yaw - pose.Yaw) * k, Pitch = pose.Pitch + (goal.Pitch - pose.Pitch) * k, LookX = pose.LookX + (goal.LookX - pose.LookX) * k * 2, LookY = pose.LookY + (goal.LookY - pose.LookY) * k * 2 };
        // Being dragged around ruffles him too.
        Native.GetWindowRect(iconHandle, out var at);
        chef.Life.Advance(dt, pose, wasAt is { } w && !settings.CalmMotion ? (at.Left - w.X) / dt : 0, wasAt is { } v && !settings.CalmMotion ? (at.Top - v.Y) / dt : 0);
        wasAt = new() { X = at.Left, Y = at.Top };
        chef.Show(pose);
        if (Math.Abs(goal.Yaw - pose.Yaw) + Math.Abs(goal.Pitch - pose.Pitch) > 0.3 || pressed || busy || !chef.Life.AtRest) return;
        turning = false;
        CompositionTarget.Rendering -= Turn;
    }

    // Opening and closing

    public void Open(bool focus)
    {
        quiet = 0;
        if (!open)
        {
            open = true;
            bubble.UpdateLayout();
            PlaceBubble();
            PlaceBubble();
            _ = slab.Unfold(true, fromRight);
        }
        if (!focus) return;
        bubble.Activate();
        if (Native.GetForegroundWindow() != bubbleHandle) Apps.Activate(bubbleHandle);
        input.Focus();
        Keyboard.Focus(input);
        input.SelectAll();
    }

    public void Toggle() { if (open && bubble.IsActive) Close(); else Open(focus: true); }

    /// Closes the bubble; an unanswered question keeps it open.
    public async void Close(bool force = false)
    {
        if (!open || (pendingAnswer is not null && !force)) return;
        open = false;
        if (bubble.IsActive) ReturnFocus();
        await slab.Unfold(false, fromRight);
        if (!open) Move(bubbleHandle, -32000, -32000);
    }

    private void CloseWhenLeft()
    {
        if (!open) return;
        Native.GetCursorPos(out var p);
        bool Near(nint h) => Native.GetWindowRect(h, out var r) && p.X >= r.Left && p.X <= r.Right && p.Y >= r.Top && p.Y <= r.Bottom;
        if (busy || pendingAnswer is not null || bubble.IsActive || input.Text.Length > 0 || Near(iconHandle) || Near(bubbleHandle)) { quiet = 0; return; }
        // A reply stays long enough to be read.
        var limit = reply.Text.Length > 0 && replyScroll.Visibility == Visibility.Visible ? Math.Clamp(reply.Text.Length / 12, 5, 25) : 1;
        if (++quiet * 0.2 > limit) Close();
    }

    // Content

    private void OnKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Return && (Keyboard.Modifiers & ModifierKeys.Shift) != 0)
        {
            var at = input.CaretIndex;
            input.Text = input.Text.Insert(at, "\n");
            input.CaretIndex = at + 1;
            e.Handled = true;
        }
        else if (e.Key == Key.Return) { e.Handled = true; Send(); }
        else if (e.Key == Key.Escape && !busy) { e.Handled = true; Close(); }
    }

    private void Send()
    {
        var text = input.Text.Trim();
        if (text.Length == 0 || pendingAnswer is not null) return;
        input.Clear();
        ReturnFocus();
        Submit(text);
    }

    public void Status(string text) => status.Text = text;

    public void Reply(string text)
    {
        reply.Text = text;
        reply.FlowDirection = Look.Direction(text);
        replyScroll.Visibility = text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        if (text.Length == 0) return;
        replyScroll.ScrollToEnd();
        Open(focus: false);
    }

    public string ModelTitle { set => model.Content = value + "  ▾"; }

    public void Busy(bool now)
    {
        if (busy == now) return;
        busy = now;
        stop.Visibility = now ? Visibility.Visible : Visibility.Collapsed;
        spinner.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(now ? 1 : 0, TimeSpan.FromMilliseconds(200)));
        ((RotateTransform)spinner.RenderTransform).BeginAnimation(RotateTransform.AngleProperty, now ? new DoubleAnimation(0, 360, TimeSpan.FromSeconds(1.1)) { RepeatBehavior = RepeatBehavior.Forever } : null);
    }

    /// Shows a question. Only a click on Continue counts as yes: no key press can answer it by accident.
    public Task<bool> Ask(string text)
    {
        Answer(false);
        pendingAnswer = new(TaskCreationOptions.RunContinuationsAsynchronously);
        questionText.Text = text;
        questionText.FlowDirection = Look.Direction(text);
        question.Visibility = Visibility.Visible;
        Open(focus: false);
        System.Media.SystemSounds.Asterisk.Play();
        return pendingAnswer.Task;
    }

    public void Answer(bool approved)
    {
        question.Visibility = Visibility.Collapsed;
        var pending = pendingAnswer;
        pendingAnswer = null;
        if (bubble.IsActive && pending is not null) ReturnFocus();
        pending?.TrySetResult(approved);
    }

    private void ShowModels()
    {
        var menu = new ContextMenu { PlacementTarget = model, Placement = System.Windows.Controls.Primitives.PlacementMode.Top };
        foreach (var (title, current, pick) in ModelChoices())
        {
            var item = new MenuItem { Header = title.Replace("_", "__"), IsChecked = current };
            item.Click += (_, _) => pick();
            menu.Items.Add(item);
        }
        menu.Items.Add(new Separator());
        var more = new MenuItem { Header = "Other models…" };
        more.Click += (_, _) => OpenSettings();
        menu.Items.Add(more);
        menu.IsOpen = true;
    }
}
