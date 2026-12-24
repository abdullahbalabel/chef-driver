using System.Diagnostics;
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

/// What the bubble is showing.
internal enum PanelState { Idle, Working, Asking, Done, Stopped, Trouble, Interrupted }

/// What the microphone does: off, waiting for his name, or listening to the user.
internal enum Hearing { Off, Waiting, Listening }

/// The floating Chef icon and the bubble next to it: one line to ask in, and as much more as the moment needs. While he
/// works it shows the step and a Stop button; then his answer; and his questions with Cancel and Continue.
internal sealed class Panel : Front
{
    private static readonly Color orange = Color.FromRgb(0xFF, 0x66, 0x26), red = Color.FromRgb(0xE8, 0x2C, 0x1E);
    private const double BubbleWidth = 398;

    private readonly Window icon = Look.Floating(false), bubble = Look.Floating(true);
    private readonly nint iconHandle, bubbleHandle;

    // The icon
    private readonly Grid face = new() { Width = 84, Height = 84, Background = Brushes.Transparent, Cursor = Cursors.Hand };
    private readonly Chef3D chef;
    private Pose pose = Pose.Rest, goal = Pose.Rest;
    private bool turning;
    private long lastTurn;
    private Native.POINT? wasAt;
    private Native.POINT dragStart, iconStart;
    private bool pressed, dragged;

    /// On Chef himself whenever the microphone is on, also while the bubble is closed.
    private readonly Border ear = new() { Width = 24, Height = 24, CornerRadius = new(12), BorderThickness = new(2), BorderBrush = Brushes.White, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new(0, 0, 6, 6), Visibility = Visibility.Collapsed, IsHitTestVisible = false, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new ScaleTransform(1, 1) };

    /// On Chef himself while the hand in front of the camera is on: nobody forgets that the camera sees him.
    private readonly Border camera = new() { Width = 24, Height = 24, CornerRadius = new(12), BorderThickness = new(2), BorderBrush = Brushes.White, Background = Look.Brush(HandOverlay.Green), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom, Margin = new(6, 0, 0, 6), Visibility = Visibility.Collapsed, IsHitTestVisible = false };

    // The bubble
    private readonly BubbleSlab slab;
    private readonly Grid lead = new() { Width = 22, Height = 22, VerticalAlignment = VerticalAlignment.Center };
    private readonly System.Windows.Controls.Image small = new() { Source = Look.Chef, Width = 22, Height = 22 };
    private readonly Ellipse spinner = new() { Width = 14, Height = 14, StrokeThickness = 2.2, StrokeDashArray = [13, 6], StrokeDashCap = PenLineCap.Round, Stroke = Look.Brush(orange), RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new RotateTransform() };
    private readonly TextBlock sign = new() { FontFamily = Glow.Icons, FontSize = 14, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock status = new() { FontSize = 14, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock clockText = new() { FontSize = 11.5, Opacity = 0.45, VerticalAlignment = VerticalAlignment.Center, Margin = new(8, 0, 8, 0) };
    private readonly Grid statusRow = new() { MinHeight = 30 };
    private readonly Button stop, teamButton, handButton, model, mic, cancel, go, retry, openSettings, goOn, leave;
    private readonly StepBar steps = new(Look.Brush(Look.Ink, 0.14), Look.Brush(orange)) { Margin = new(34, 2, 12, 6) };
    private readonly TextBlock modelText = new() { FontSize = 12, FontWeight = FontWeights.Medium, Opacity = 0.62, MaxWidth = 116, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
    private readonly Border teamFace, handFace, micFace;
    private readonly VoiceBars waves = new(13, 18, Look.Brush(orange), 2.4, 1.8);
    private readonly Grid inputRow = new() { MinHeight = 30 };
    private readonly StackPanel inputTools = new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBox input;
    private readonly TextBlock placeholder = new() { FontSize = 14, IsHitTestVisible = false, Margin = new(3, 0, 0, 0), Opacity = 0.5, VerticalAlignment = VerticalAlignment.Center };
    private readonly StackPanel lines = new();
    private readonly ScrollViewer body;
    private readonly TextBlock questionText = new() { FontSize = 14, FontWeight = FontWeights.Medium, TextWrapping = TextWrapping.Wrap, LineHeight = 20, Margin = new(34, 2, 12, 2) };
    private readonly Border wordCard = new() { CornerRadius = new(10), Background = Look.Brush(orange, 0.16), Padding = new(12, 7, 12, 8), Margin = new(34, 6, 12, 2) };
    private readonly TextBlock wordHint = new() { FontSize = 12, Opacity = 0.7, TextWrapping = TextWrapping.Wrap }, wordText = new() { FontSize = 20, FontWeight = FontWeights.Bold };
    private readonly Ellipse liveDot = new() { Width = 7, Height = 7, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock liveWords = new() { FontSize = 11.5, Opacity = 0.75, VerticalAlignment = VerticalAlignment.Center }, liveTime = new() { FontSize = 11.5, Opacity = 0.55, VerticalAlignment = VerticalAlignment.Center, Margin = new(8, 0, 12, 0) };
    /// The last line of the bubble while the live voice is open.
    private readonly Grid liveRow = new() { MinHeight = 22, Background = Brushes.Transparent, Visibility = Visibility.Collapsed };
    private readonly StackPanel answers = new() { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new(0, 8, 4, 4) };
    // Short names for what both looks share
    private List<Line> talkSoFar => now.Talk;
    private PanelState state { get => now.State; set => now.State = value; }
    private bool busy => now.Busy;
    private bool listening => now.Hearing == Hearing.Listening;
    private string preparing => now.Preparing;

    private readonly DispatcherTimer hover = new() { Interval = TimeSpan.FromMilliseconds(200) };
    private int quiet;
    private bool open, above, pointed;

    public Panel(SettingsStore settings, Front? before = null) : base(settings, before)
    {
        var ink = Look.Brush(Look.Ink);
        chef = new Chef3D(118) { Margin = new(-19), Effect = new DropShadowEffect { BlurRadius = 10, ShadowDepth = 5, Direction = 300, Opacity = 0.45 } };
        face.Children.Add(chef);
        ear.Child = Glow.Icon("\uE720", 12, Brushes.White);
        ear.ToolTip = T("The microphone is on");
        face.Children.Add(ear);
        camera.Child = HandSigns.Make("palm", 13, Look.Brush(Color.FromRgb(0x10, 0x2A, 0x18)));
        face.Children.Add(camera);
        icon.Content = face;

        // What he does, or what is wrong
        lead.Children.Add(small);
        lead.Children.Add(spinner);
        lead.Children.Add(sign);
        stop = Glow.Click(Pill(red, 0.14, new TextBlock { Text = "■", FontSize = 9, Margin = new(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center, Foreground = Look.Brush(red) }, new TextBlock { Text = T("Stop"), FontWeight = FontWeights.SemiBold, FontSize = 12.5, Foreground = Look.Brush(red) }), T("Stop"), () => Stop());
        statusRow.ColumnDefinitions.Add(new() { Width = new(34) });
        statusRow.ColumnDefinitions.Add(new());
        statusRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        Put(statusRow, status, 1);
        Put(statusRow, new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Children = { clockText, stop } }, 2);

        // The line to ask in
        input = new TextBox { FontSize = 14, FontWeight = FontWeights.Medium, Background = Brushes.Transparent, BorderThickness = new(0), Padding = new(0, 4, 0, 5), TextWrapping = TextWrapping.Wrap, MaxHeight = 126, Foreground = ink, CaretBrush = ink, SelectionBrush = Look.Brush(orange, 0.6),
            VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, MaxLength = 8000, VerticalAlignment = VerticalAlignment.Center, FocusVisualStyle = null };
        Glow.Named(input, T("Ask Chef"));
        input.TextChanged += (_, _) =>
        {
            placeholder.Visibility = input.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            Turn(input, input.Text);
            if (input.Text.Length > 0) Typing();
        };
        input.PreviewKeyDown += OnKey;
        teamFace = new Border { CornerRadius = new(10), Padding = new(6, 3, 6, 4), Child = new TextBlock { Text = "\uE716", FontFamily = Glow.Icons, FontSize = 13, Foreground = Look.Brush(orange) } };
        teamButton = Glow.Click(teamFace, T("Work as a team"), SwitchTeam);
        handFace = new Border { CornerRadius = new(10), Padding = new(6, 4, 6, 4), Child = HandSigns.Make("palm", 14, Look.Brush(orange)) };
        handButton = Glow.Click(handFace, HandName(false), () => hand?.Invoke());
        model = Glow.Click(new StackPanel { Orientation = Orientation.Horizontal, Margin = new(7, 4, 7, 4), Children = { modelText, new TextBlock { Text = "\uE70D", FontFamily = Glow.Icons, FontSize = 7.5, Opacity = 0.55, Margin = new(5, 1, 0, 0), VerticalAlignment = VerticalAlignment.Center } } }, T("Model"), () => ShowModels(model!));
        var micGlyph = new TextBlock { Text = "\uE720", FontFamily = Glow.Icons, FontSize = 15, Opacity = 0.75, Margin = new(5, 3, 5, 3) };
        micFace = new Border { CornerRadius = new(11), Child = new Grid { Children = { micGlyph, waves } } };
        waves.Margin = new(8, 2, 6, 2);
        waves.Visibility = Visibility.Collapsed;
        mic = Glow.Click(micFace, T("Talk to Chef"), () => talk?.Invoke());
        mic.ToolTip = T("Talk to Chef") + " (Ctrl+D)";
        foreach (var tool in new[] { teamButton, handButton, model, mic }) { tool.VerticalAlignment = VerticalAlignment.Center; inputTools.Children.Add(tool); }
        inputRow.ColumnDefinitions.Add(new() { Width = new(34) });
        inputRow.ColumnDefinitions.Add(new());
        inputRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        Put(inputRow, new Grid { Children = { placeholder, input } }, 1);
        Put(inputRow, inputTools, 2);

        body = new ScrollViewer { Content = lines, MaxHeight = 300, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Focusable = false, Margin = new(34, 0, 10, 4) };
        cancel = Answering(T("Cancel"), false, () => { if (AsksValue) GiveValue(null); else Answer(false); });
        go = Answering(T("Continue"), true, () => { if (AsksValue) GiveValue(now.Suggestion is { Length: > 0 } s ? s : null); else Agree(); });
        goOn = Answering(T("Continue"), true, () => GoOn());
        leave = Answering(T("Leave it"), false, () => LeaveIt());
        openSettings = Answering(T("Settings…"), false, () => OpenSettings());
        retry = Answering(T("Try Again"), true, () => { if (now.LastAsked.Length > 0) { ReturnFocus(); Submit(now.LastAsked); } });
        foreach (var b in new[] { openSettings, cancel, retry, go, leave, goOn }) answers.Children.Add(b);

        foreach (var wide in new GridLength[] { new(34), new(1, GridUnitType.Star), GridLength.Auto }) liveRow.ColumnDefinitions.Add(new() { Width = wide });
        Put(liveRow, liveDot, 0);
        Put(liveRow, liveWords, 1);
        Put(liveRow, liveTime, 2);

        var content = new Grid { Width = BubbleWidth - 20, FlowDirection = Side };
        wordCard.Child = new StackPanel { Children = { wordHint, wordText } };
        for (var i = 0; i < 8; i++) content.RowDefinitions.Add(new() { Height = GridLength.Auto });
        foreach (var (part, row) in new (UIElement, int)[] { (statusRow, 0), (body, 1), (questionText, 2), (wordCard, 3), (answers, 5), (steps, 4), (inputRow, 6), (liveRow, 7) }) { Grid.SetRow(part, row); content.Children.Add(part); }
        content.Children.Add(lead);
        lead.HorizontalAlignment = HorizontalAlignment.Left;
        lead.VerticalAlignment = VerticalAlignment.Top;
        lead.Margin = new(4, 4, 0, 0);
        System.Windows.Documents.TextElement.SetForeground(content, ink);
        var card = new Border { CornerRadius = new(BubbleSlab.Corner), Padding = new(8, 4, 8, 4), Child = content };
        slab = new BubbleSlab(card, Look.Accent, settings.CalmMotion);
        bubble.FontFamily = Glow.Display;
        bubble.Content = slab;
        bubble.SizeChanged += (_, _) => { if (open) PlaceBubble(); };
        bubble.Activated += (_, _) => Lay();
        bubble.Deactivated += (_, _) => Lay();

        icon.Show();
        iconHandle = new WindowInteropHelper(icon).Handle;
        Native.MakeOverlay(iconHandle, clickThrough: false);
        bubble.Show();
        bubbleHandle = new WindowInteropHelper(bubble).Handle;
        Native.SetWindowLongPtr(bubbleHandle, Native.GWL_EXSTYLE, Native.GetWindowLongPtr(bubbleHandle, Native.GWL_EXSTYLE) | Native.WS_EX_TOOLWINDOW);
        Native.HideFromCapture(bubbleHandle);
        PlaceIcon();
        Lay();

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
        face.MouseRightButtonUp += (_, _) => ShowMenu(face);
        hover.Tick += (_, _) => { CloseWhenLeft(); WatchPointer(); if (busy) ShowClock(); };
        hover.Start();
        if (before is null) return;
        input.Text = now.Words;
        HearingChanged();
        if (busy || IsAsking || state != PanelState.Idle) Open(focus: false);
    }

    public override void Leave()
    {
        hover.Stop();
        CompositionTarget.Rendering -= Turn;
        icon.Close();
        bubble.Close();
    }

    protected override bool HasKeyboard => bubble.IsActive;

    private static void Put(Grid grid, UIElement part, int column) { Grid.SetColumn(part, column); grid.Children.Add(part); }

    private static Border Pill(Color colour, double strength, params UIElement[] parts)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var part in parts) row.Children.Add(part);
        return new() { CornerRadius = new(11), Background = Look.Brush(colour, strength), Padding = new(11, 3, 11, 4), Child = row };
    }

    private static Button Answering(string text, bool prominent, Action act)
    {
        var face = new Border { CornerRadius = new(8), Background = prominent ? Look.Brush(orange) : Look.Brush(Look.Ink, 0.1), Padding = new(12, 5, 12, 6), Child = new TextBlock { Text = text, FontSize = 13, FontWeight = FontWeights.SemiBold } };
        var button = Glow.Click(face, text, act);
        button.Focusable = false; // no key press can answer by accident
        button.Margin = new(8, 0, 0, 0);
        button.MouseEnter += (_, _) => face.Opacity = 0.82;
        button.MouseLeave += (_, _) => face.Opacity = 1;
        return button;
    }

    public override void PassThrough(bool on)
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

    /// Below Chef, or above him in the lower half of the screen, with the tail pointing at him.
    private void PlaceBubble()
    {
        Native.GetWindowRect(iconHandle, out var i);
        var area = Native.WorkArea(Native.MonitorFromWindow(iconHandle, 2));
        var scale = VisualTreeHelper.GetDpi(bubble).DpiScaleX;
        // The size WPF has just worked out; the window itself follows a moment later.
        int width = (int)Math.Round(bubble.ActualWidth * scale), height = (int)Math.Round(bubble.ActualHeight * scale);
        var room = (int)(BubbleSlab.Room * scale);
        int middle = (i.Left + i.Right) / 2, gap = (int)(5 * scale);
        above = (i.Top + i.Bottom) / 2 > (area.Top + area.Bottom) / 2;
        var x = Math.Clamp(middle - width / 2, area.Left - room + 8, Math.Max(area.Left - room + 8, area.Right - width + room - 8));
        var y = above ? i.Top - height + room - gap : i.Bottom - room + gap;
        slab.Point((middle - x) / scale - BubbleSlab.Room, above);
        Move(bubbleHandle, x, Math.Clamp(y, area.Top - room, Math.Max(area.Top - room, area.Bottom - height + room)));
    }

    // Chef turns to watch the pointer; frames are drawn only while he moves.

    private void WatchPointer()
    {
        Native.GetCursorPos(out var p);
        Native.GetWindowRect(iconHandle, out var i);
        double dx = p.X - (i.Left + i.Right) / 2.0, dy = p.Y - (i.Top + i.Bottom) / 2.0, distance = Math.Sqrt(dx * dx + dy * dy);
        if (open && Native.GetWindowRect(bubbleHandle, out var b)) slab.Lean((p.X - b.Left) / (double)Math.Max(1, b.Width) - 0.5, (p.Y - b.Top) / (double)Math.Max(1, b.Height) - 0.5);
        if (!turning) chef.Life.Skip(0.2);
        if (chef.Life.WantsBlink || !chef.Life.AtRest) Wake();
        if (settings.CalmMotion || distance < 1) return;
        var pull = Math.Min(1, distance / 420);
        goal = new Pose(dx / distance * 42 * pull, dy / distance * 30 * pull, 0, 0, 0, dx / distance * pull, -dy / distance * pull);
        if (turning || Math.Abs(goal.Yaw - pose.Yaw) + Math.Abs(goal.Pitch - pose.Pitch) < 1.5) return;
        Wake();
    }

    public override void Feel(Mood mood)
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
        if (Math.Abs(goal.Yaw - pose.Yaw) + Math.Abs(goal.Pitch - pose.Pitch) > 0.3 || pressed || !chef.Life.AtRest) return;
        turning = false;
        CompositionTarget.Rendering -= Turn;
    }

    // Opening and closing

    public override void Open(bool focus)
    {
        quiet = 0;
        if (!open)
        {
            open = true;
            Lay();
            bubble.UpdateLayout();
            PlaceBubble();
            PlaceBubble();
            _ = slab.Unfold(true, above);
        }
        if (!focus) return;
        bubble.Activate();
        if (Native.GetForegroundWindow() != bubbleHandle) Apps.Activate(bubbleHandle);
        Lay();
        input.Focus();
        Keyboard.Focus(input);
        input.SelectAll();
    }

    public override void Toggle() { if (open && bubble.IsActive && !IsAsking) Close(); else Open(focus: true); }

    /// Closes the bubble; an unanswered question keeps it open.
    public async void Close(bool force = false)
    {
        if (!open || (IsAsking || AsksValue) && !force) return;
        open = false;
        if (listening && !settings.AlwaysListen) talk?.Invoke();
        if (bubble.IsActive) ReturnFocus();
        await slab.Unfold(false, above);
        if (open) return;
        Move(bubbleHandle, -32000, -32000);
        // What was read is out of the way the next time.
        if (state is PanelState.Done or PanelState.Stopped or PanelState.Trouble) { Rested(); Lay(); }
    }

    private void CloseWhenLeft()
    {
        if (!open) return;
        Native.GetCursorPos(out var p);
        bool Near(nint h) => Native.GetWindowRect(h, out var r) && p.X >= r.Left && p.X <= r.Right && p.Y >= r.Top && p.Y <= r.Bottom;
        // Pointing at an answer brings the line to go on from there.
        if (pointed != Near(bubbleHandle)) { pointed = !pointed; Lay(); }
        if (busy || IsAsking || AsksValue || bubble.IsActive || listening || input.Text.Length > 0 || Near(iconHandle) || Near(bubbleHandle)) { quiet = 0; return; }
        // A reply stays long enough to be read.
        var limit = state switch { PanelState.Done => Math.Clamp(Said.Sum(l => l.Text.Length) / 12, 5, 30), PanelState.Trouble => 20, PanelState.Interrupted => 120, PanelState.Stopped => 2.5, _ => 1 };
        if (++quiet * 0.2 > limit) Close();
    }

    // Content

    /// Puts every part where the moment needs it.
    protected override void Lay()
    {
        if (bubbleHandle == 0) return; // still being built
        status.Text = BarWords.Step(now.Status, now.StatusArabic, IsArabic);
        modelText.Text = now.Model;
        Glow.Named(model, T("Model") + ": " + now.Model);
        questionText.Text = AsksAboutPlan ? BarWords.PlanTitle(now.Steps!.Steps.Count, IsArabic) + "\n" + string.Join("\n", now.Steps.Steps.Select((s, i) => $"{i + 1}.  {s.Text}")) : (IsArabic && now.QuestionArabic is not null ? now.QuestionArabic : now.Question) + (now.Suggestion is { Length: > 0 } guess ? $"\n{guess}{L("?", "؟")}" : "");
        Turn(questionText, AsksAboutPlan ? now.Steps!.Steps[0].Text : questionText.Text);
        Name(go, T(AsksAboutPlan ? "Start" : AsksValue ? "That's right" : "Continue"));
        if (state == PanelState.Interrupted) status.Text = BarWords.StoppedAt((now.Steps?.At ?? 0) + 1, now.Steps?.Steps.Count ?? 0, IsArabic);
        else if (busy && HasSteps && state == PanelState.Working) status.Text = $"{Math.Min(now.Steps!.At + 1, now.Steps.Steps.Count)}/{now.Steps.Steps.Count}  {(settings.ShowSteps && now.Status is not ("Thinking…" or "Working…") ? status.Text : now.Steps.Steps[Math.Min(now.Steps.At, now.Steps.Steps.Count - 1)].Text)}";
        (wordHint.Text, wordText.Text) = (T(now.WordHint ?? ""), now.Word ?? "");
        Turn(status, status.Text);
        Turn(wordHint, wordHint.Text);
        Turn(wordText, wordText.Text);
        wordText.Visibility = now.Word is null ? Visibility.Collapsed : Visibility.Visible;
        wordCard.Opacity = now.WordHint is null ? 0 : 1;
        bool idle = state == PanelState.Idle, engaged = bubble.IsActive || input.Text.Length > 0 || listening || pointed;
        // Once he is spoken to again, the last answer becomes part of the conversation.
        if (state is PanelState.Done or PanelState.Stopped && (bubble.IsActive || listening)) idle = true;
        void See(UIElement e, bool visible) => e.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        var asks = idle || engaged || AsksValue || state == PanelState.Trouble && engaged;
        See(statusRow, !idle);
        See(inputRow, asks);
        Grid.SetRow(inputRow, idle ? 0 : 6);
        See(liveRow, now.Live.Shows);
        (liveWords.Text, liveTime.Text, liveRow.ToolTip) = (now.Live.Words(IsArabic), now.Live.Time(IsArabic), now.Live.Meaning(IsArabic));
        liveDot.Fill = Look.Brush(now.Live.Hears ? red : now.Live.Silence is not null ? orange : Look.Ink, now.Live.Hears || now.Live.Silence is not null ? 1 : 0.45);
        // Also on Chef himself, while the bubble is closed.
        ear.Background = now.Live.Hears ? Look.Brush(red) : listening ? Look.Brush(orange) : Look.Brush(Color.FromRgb(0x3A, 0x44, 0x34));
        ear.ToolTip = now.Live.Hears ? now.Live.Words(IsArabic) : T("The microphone is on");
        See(steps, HasSteps && (state is PanelState.Working or PanelState.Interrupted) && !idle);
        if (HasSteps) steps.Show(now.Steps!.Steps.Count, now.Steps.At, settings.CalmMotion);
        See(small, idle || state == PanelState.Working && now.Status == "Thinking…");
        See(spinner, state == PanelState.Working && now.Status != "Thinking…");
        (sign.Text, sign.Foreground) = state switch
        {
            PanelState.Asking => ("\uE9CE", Look.Brush(orange)), PanelState.Done => ("\uE73E", Look.Brush(orange)), PanelState.Trouble => ("\uE783", Look.Brush(red)), PanelState.Interrupted => ("\uE769", Look.Brush(orange)), PanelState.Stopped => ("\uE71A", Look.Brush(Look.Ink, 0.7)), _ => ("", Look.Brush(Look.Ink)),
        };
        See(sign, !idle && state != PanelState.Working);
        See(clockText, busy);
        See(stop, busy);
        placeholder.Text = preparing.Length > 0 ? BarWords.Preparing(preparing, IsArabic) : listening ? L("Listening…", "بسمعك…") : AsksValue ? L("Write the answer…", "اكتب الرد…") : AsksAboutPlan ? L("Or change the plan…", "أو غيّر الخطة…") : T(state == PanelState.Asking ? "Or tell Chef what to do instead…" : busy ? "Add to the task…" : "What should I do?");
        if (input.Text.Length == 0) Turn(input, placeholder.Text);
        Turn(placeholder, placeholder.Text);
        See(teamButton, idle && team is not null && !listening);
        teamFace.Background = Look.Brush(settings.SplitsAlone ? orange : Look.Ink, settings.SplitsAlone ? 0.28 : 0.06);
        teamButton.ToolTip = settings.SplitsAlone ? L("Work as a team: on", "اشتغلوا فريق: شغّال") : L("Work as a team: off", "اشتغلوا فريق: مقفول");
        var isSeen = hand is not null && now.HandIsOn;
        See(handButton, hand is not null && !listening && (idle || isSeen));
        handFace.Background = isSeen ? Look.Brush(HandOverlay.Green) : Look.Brush(Look.Ink, 0.06);
        handButton.ToolTip = HandName(isSeen);
        Glow.Named(handButton, HandName(isSeen));
        See(camera, isSeen);
        See(model, idle && !listening);
        See(mic, talk is not null);
        See(waves, listening);
        See(((Grid)micFace.Child).Children[0], !listening);
        micFace.Background = listening ? Look.Brush(orange, 0.16) : null;
        See(questionText, state == PanelState.Asking);
        See(wordCard, state == PanelState.Asking && now.Hearing != Hearing.Off);
        See(cancel, state == PanelState.Asking);
        See(go, state == PanelState.Asking && now.Suggestion != "");
        See(goOn, state == PanelState.Interrupted && !idle);
        See(leave, state == PanelState.Interrupted && !idle);
        See(openSettings, state == PanelState.Trouble && !idle);
        See(retry, state == PanelState.Trouble && !idle && now.LastAsked.Length > 0);
        See(answers, state is PanelState.Asking or PanelState.Trouble or PanelState.Interrupted && !idle);
        Fill(idle);
        ((RotateTransform)spinner.RenderTransform).BeginAnimation(RotateTransform.AngleProperty, spinner.IsVisible || spinner.Visibility == Visibility.Visible ? new DoubleAnimation(0, 360, TimeSpan.FromSeconds(0.9)) { RepeatBehavior = RepeatBehavior.Forever } : null);
    }

    /// The conversation while nothing runs; only this task's answer otherwise.
    private void Fill(bool idle)
    {
        lines.Children.Clear();
        var shown = state == PanelState.Interrupted ? [new Line(BarWords.Why(now.Trouble, IsArabic) + " " + T(now.Steps?.GoesOn == true ? "I'll go on by myself in a moment." : "I'll look at the screen first, so nothing is done twice."), false)] : state == PanelState.Trouble && now.Trouble.Length > 0 && !idle ? [new Line(BarWords.Problem(now.Trouble, IsArabic), false)] : state == PanelState.Asking ? [] : idle ? (bubble.IsActive ? talkSoFar.TakeLast(14) : []) : state == PanelState.Working ? Said.TakeLast(1) : Said;
        var first = true;
        foreach (var line in shown)
        {
            var text = new TextBox { Text = line.Text, FontSize = 14, TextWrapping = TextWrapping.Wrap, IsReadOnly = true, IsReadOnlyCaretVisible = false, IsTabStop = false, Background = Brushes.Transparent, BorderThickness = new(0), Padding = new(-2, 0, 0, 0), Foreground = Look.Brush(Look.Ink, line.Mine ? 0.58 : 1),
                SelectionBrush = Look.Brush(orange, 0.6), Margin = new(0, first ? 2 : line.Mine ? 11 : 4, 0, 0), FocusVisualStyle = null };
            Turn(text, line.Text);
            System.Windows.Documents.Block.SetLineHeight(text, 20);
            lines.Children.Add(text);
            first = false;
        }
        body.Visibility = lines.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        body.ScrollToEnd();
    }

    private static void Name(Button button, string text) { if (((Border)button.Content).Child is TextBlock block && block.Text != text) { block.Text = text; Glow.Named(button, text); } }

    private void ShowClock()
    {
        var time = now.Working.Elapsed;
        clockText.Text = $"{(int)time.TotalMinutes}:{time.Seconds:00}";
    }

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
        else if (e.Key == Key.D && (Keyboard.Modifiers & ModifierKeys.Control) != 0) { e.Handled = true; talk?.Invoke(); }
        else if (e.Key == Key.Escape && !busy) { e.Handled = true; Close(); }
    }

    private void Send()
    {
        var text = input.Text.Trim();
        if (text.Length == 0) return;
        input.Clear();
        if (IsAsking && !AsksAboutPlan) Answer(false); // something else instead
        ReturnFocus();
        Submit(text);
    }

    public override void Finish(PanelState how, string title, string details = "") { quiet = 0; base.Finish(how, title, details); }

    // Voice

    /// Waiting for his name shows on Chef only; listening also in the bubble.
    protected override void HearingChanged()
    {
        ear.Visibility = now.Hearing == Hearing.Off ? Visibility.Collapsed : Visibility.Visible;
        var beat = listening && !settings.CalmMotion ? new DoubleAnimation(1, 1.16, TimeSpan.FromSeconds(0.55)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever } : null;
        foreach (var side in new[] { ScaleTransform.ScaleXProperty, ScaleTransform.ScaleYProperty }) ((ScaleTransform)ear.RenderTransform).BeginAnimation(side, beat);
        if (!listening) waves.Level(0);
    }

    public override void Loudness(double level) => waves.Level(level);
    public override void Heard(string text) { base.Heard(text); input.Text = text; input.CaretIndex = text.Length; }
}
