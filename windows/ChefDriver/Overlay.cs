using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;

namespace ChefDriver;

/// Chef's own cursor and the drawings he makes on the screen. Clicks pass through all of it.
internal sealed class Overlay
{
    private const double Tip = ChefStage.Tip; // where the exact click point sits inside the cursor window

    private readonly Window cursor = Look.Floating(false);
    private readonly Canvas stage = new() { Width = ChefStage.Side, Height = ChefStage.Side };
    private ChefStage? furry;
    private CalmMark? mark;
    private FrameworkElement figure = null!;
    private readonly ChefLife life = new(); // of a figure without a face
    private Color accent;
    /// The colours of the calm look; null in the other one.
    private CalmTone? tone;
    private readonly string name;
    public double Hue { get; }
    private readonly bool calm;
    private readonly Ellipse ring;
    private readonly nint handle;
    private double x, y;
    private bool shown;
    private int trip;

    private Window? board;
    private Canvas? sheet;

    /// How long trips take, against the usual; 0 jumps.
    public double Pace { get; set; } = 1;
    public static double PaceOf(string speed) => speed switch { "instant" => 0, "fast" => 0.55, "deliberate" => 1.9, _ => 1 };

    public Overlay(bool calm = false, double hue = Chef3D.ChefHue, string name = "Chef")
    {
        this.calm = calm;
        Hue = hue;
        accent = hue == Chef3D.ChefHue ? Look.Accent : Look.AccentFor(hue);
        this.name = name;
        // The wave of a click lies on the screen's surface, like Chef's shadow.
        ring = new Ellipse { Width = 76, Height = 44, StrokeThickness = 4, Opacity = 0, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new ScaleTransform(0.2, 0.2) };
        stage.Children.Add(ring);
        Wear(null, "chef");
        cursor.Content = stage;
        cursor.Show();
        handle = new WindowInteropHelper(cursor).Handle;
        Native.MakeOverlay(handle, clickThrough: true);
    }

    /// Looks as the user chose: Chef himself, or in the calm look also a ring or an arrow. Can change at any time.
    public void Dress(SettingsStore settings)
    {
        if (settings.Style != "calm") { if (tone is not null) Wear(null, "chef"); return; }
        Wear(new CalmTone(CalmTone.IsDark(settings)), settings.AgentForm);
    }

    private void Wear(CalmTone? with, string form)
    {
        tone = with;
        accent = with is not null ? CalmTone.Of(Hue, with.Dark) : Hue == Chef3D.ChefHue ? Look.Accent : Look.AccentFor(Hue);
        if (figure is not null) stage.Children.Remove(figure);
        // Chef keeps his own bright name tag only in his own look.
        (furry, mark) = with is null || form == "chef" ? (new ChefStage(Hue, name, with), (CalmMark?)null) : (null, new CalmMark(form, Hue, name, with, calm));
        figure = (FrameworkElement?)furry ?? mark!;
        figure.RenderTransformOrigin = new(Tip / stage.Width, Tip / stage.Height);
        figure.Opacity = shown ? 1 : 0;
        stage.Children.Add(figure);
        (ring.Width, ring.Height, ring.StrokeThickness, ring.Stroke) = mark is null ? (76, 44, with is null ? 4 : 2, Look.Brush(accent)) : (48, 48, 1.8, Look.Brush(accent));
        Canvas.SetLeft(ring, Tip - ring.Width / 2);
        Canvas.SetTop(ring, Tip - ring.Height / 2);
        // The small windows around him are made again in the new colours when they are needed.
        foreach (var window in new[] { speech, frame }) window?.Close();
        (speech, words, frame) = (null, null, null);
        var working = framed;
        follow.Stop();
        framedAt = default;
        if (working != 0) Frame(working);
        if (shown) { life.Feel(feeling); furry?.Life.Feel(feeling); Run(); }
    }

    private ChefLife Life => furry?.Life ?? life;

    private double Scale => VisualTreeHelper.GetDpi(cursor).DpiScaleX;

    private void Place() => Native.SetWindowPos(handle, Native.HWND_TOPMOST, (int)Math.Round(x - Tip * Scale), (int)Math.Round(y - Tip * Scale), 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);

    // One clock draws every frame while he is on screen: flight, press, face and fur.

    private (Flight path, double start, TaskCompletionSource arrived)? flight;
    private double? pressed;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private double lastFrame;
    private bool ticking;

    private void Run()
    {
        if (ticking) return;
        ticking = true;
        lastFrame = clock.Elapsed.TotalSeconds;
        CompositionTarget.Rendering += Tick;
    }

    private void Tick(object? sender, EventArgs e)
    {
        var now = clock.Elapsed.TotalSeconds;
        var dt = now - lastFrame;
        // In the air every frame counts; standing, half of them do.
        if (dt < (flight is null && pressed is null && glide is null ? 0.03 : 0.004)) return;
        lastFrame = now;
        var pose = Pose.Rest;
        double fromX = x, fromY = y;
        if (flight is { } f)
        {
            var t = Math.Min(1, (now - f.start) * 1000 / f.path.Milliseconds);
            (x, y, pose) = f.path.At(t);
            Place();
            if (t >= 1) { flight = null; f.arrived.TrySetResult(); }
        }
        else if (glide is { } g2) Glide(g2, Math.Min(dt, 0.032));
        else if (pressed is { } start)
        {
            pose = Flight.Press((now - start) * 1000);
            if (now - start > 0.51) pressed = null;
        }
        if (flight is null && gaze is { } g && now < gazeUntil)
        {
            double dx = g.X - x, dy = g.Y - y, far = Math.Max(1, Math.Sqrt(dx * dx + dy * dy));
            turned = (turned.x + (dx / far - turned.x) * Math.Min(1, dt * 8), turned.y + (dy / far - turned.y) * Math.Min(1, dt * 8));
        }
        else turned = (turned.x * Math.Max(0, 1 - dt * 6), turned.y * Math.Max(0, 1 - dt * 6));
        if (flight is null) pose = pose with { Yaw = pose.Yaw * (1 - Math.Abs(turned.x)) + turned.x * 46, Pitch = pose.Pitch + turned.y * 16 + (now < nodUntil ? 17 * Math.Sin((nodUntil - now) / 0.55 * Math.PI * 2) : 0), LookX = Math.Clamp(pose.LookX + turned.x, -1, 1), LookY = Math.Clamp(pose.LookY - turned.y, -1, 1) };
        PlaceSpeech();
        if (furry is not null) { furry.Life.Advance(dt, pose, calm ? 0 : (x - fromX) / Scale / dt, calm ? 0 : (y - fromY) / Scale / dt); furry.Show(pose); }
        else mark!.Next(dt, (x - fromX) / Scale, (y - fromY) / Scale);
        if (shown || flight is not null || glide is not null) return;
        ticking = false;
        CompositionTarget.Rendering -= Tick;
    }

    // The ring and the arrow glide on one spring: a new goal bends the way they are on, without a stop.

    private (double x, double y, double since, TaskCompletionSource arrived)? glide;
    private double speedX, speedY;

    private void Glide((double x, double y, double since, TaskCompletionSource arrived) to, double dt)
    {
        // Critically damped, so that it never swings past what will be clicked.
        var pull = 13.5 / Math.Max(0.3, Pace);
        for (var i = 0; i < 4; i++)
        {
            var h = dt / 4;
            speedX += ((to.x - x) * pull * pull - speedX * 2 * pull) * h;
            speedY += ((to.y - y) * pull * pull - speedY * 2 * pull) * h;
            (x, y) = (x + speedX * h, y + speedY * h);
        }
        if (Math.Abs(to.x - x) + Math.Abs(to.y - y) < 1.5 || clock.Elapsed.TotalSeconds - to.since > 2.5 * Math.Max(1, Pace))
        {
            (x, y, speedX, speedY, glide) = (to.x, to.y, 0, 0, null);
            to.arrived.TrySetResult();
        }
        Place();
    }

    public void Feel(Mood mood) { feeling = mood; if (clock.Elapsed.TotalSeconds > talksUntil) Life.Feel(mood); }

    // Talking to each other, and to the person

    private Mood feeling = Mood.Happy; // to go back to after talking
    private Native.POINT? gaze;
    private (double x, double y) turned;
    private double gazeUntil, nodUntil, talksUntil;
    private Window? speech;
    private Border? words;
    private nint speechHandle;
    private int saying;

    public Native.POINT At => new() { X = (int)x, Y = (int)y };
    public bool Visible => shown;

    /// Turns to a point on the screen for a while.
    public void LookAt(Native.POINT? point, double seconds) { gaze = point; gazeUntil = clock.Elapsed.TotalSeconds + seconds; }
    public void Nod() { if (!calm) nodUntil = clock.Elapsed.TotalSeconds + 0.55; }

    /// Says something in a small bubble below him, in his colour.
    public async void Speak(string text, double seconds)
    {
        if (!shown || text.Length == 0) return;
        var mine = ++saying;
        if (speech is null)
        {
            words = new Border { CornerRadius = new(15), Background = new LinearGradientBrush(Look.Lighter(accent), accent, 90), BorderBrush = Brushes.White, BorderThickness = new(1.8), Padding = new(13, 7, 13, 8), MaxWidth = 300, Margin = new(12, 6, 12, 16),
                Effect = new DropShadowEffect { BlurRadius = 12, ShadowDepth = 4, Direction = 280, Opacity = 0.4 }, Child = new TextBlock { FontSize = 14, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, Foreground = Look.Brush(Look.Ink) } };
            if (tone is not null)
            {
                (words.Background, words.BorderBrush, words.BorderThickness, words.CornerRadius) = (tone.Bar, tone.Line, new(1), new(12));
                ((TextBlock)words.Child).Foreground = tone.Ink;
                (((TextBlock)words.Child).FontSize, ((TextBlock)words.Child).FontWeight) = (13, FontWeights.Normal);
            }
            speech = Look.Floating(false);
            speech.Content = words;
            words.RenderTransformOrigin = new(0.3, 0);
            words.Opacity = 0;
            speech.Show();
            speechHandle = new WindowInteropHelper(speech).Handle;
            Native.MakeOverlay(speechHandle, clickThrough: true);
        }
        var line = (TextBlock)words!.Child;
        line.Text = Sides.Shown(text.Length > 160 ? text[..159] + "…" : text);
        line.FlowDirection = Look.Direction(text);
        speech.UpdateLayout();
        PlaceSpeech();
        talksUntil = clock.Elapsed.TotalSeconds + Math.Min(seconds, 0.5 + text.Length / 26.0);
        Life.Feel(Mood.Talking);
        Run();
        _ = Look.Pop(words, true);
        await Task.Delay((int)(Math.Min(seconds, 0.5 + text.Length / 26.0) * 1000));
        if (mine == saying) Life.Feel(feeling);
        await Task.Delay((int)(Math.Max(0.1, seconds - (0.5 + text.Length / 26.0)) * 1000));
        if (mine != saying) return;
        await Look.Pop(words, false);
        if (mine == saying) Native.SetWindowPos(speechHandle, 0, -32000, -32000, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 4);
    }

    private void PlaceSpeech()
    {
        if (speech is null || words!.Opacity <= 0 && saying == 0 || !shown) return;
        var area = Native.WorkArea(Native.MonitorFromPoint(At, 2));
        int width = (int)(speech.ActualWidth * Scale), height = (int)(speech.ActualHeight * Scale);
        var top = (int)(y + (mark is null ? 112 : 40) * Scale);
        if (top + height > area.Bottom) top = (int)(y - 24 * Scale) - height;
        Native.SetWindowPos(speechHandle, Native.HWND_TOPMOST, Math.Clamp((int)(x - 14 * Scale), area.Left, Math.Max(area.Left, area.Right - width)), Math.Max(area.Top, top), 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
    }

    /// A little card in his colour flies to a teammate, turning in the air.
    public const double NoteFlight = 0.8;
    public async void SendNote(Native.POINT to)
    {
        if (calm || !shown) return;
        var from = At;
        var card = new Border { Width = 46, Height = 34, CornerRadius = new(8), Background = Brushes.White, BorderBrush = Look.Brush(accent), BorderThickness = new(3), Margin = new(24), RenderTransformOrigin = new(0.5, 0.5), Effect = new DropShadowEffect { BlurRadius = 10, ShadowDepth = 6, Opacity = 0.4 },
            Child = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new(6, 0, 6, 0), Children = { new Border { Height = 3, CornerRadius = new(1.5), Background = Look.Brush(accent), Margin = new(0, 0, 0, 4) }, new Border { Height = 3, CornerRadius = new(1.5), Background = Look.Brush(accent, 0.55), Margin = new(0, 0, 9, 0) } } } };
        var turn = new RotateTransform();
        var size = new ScaleTransform();
        card.RenderTransform = new TransformGroup { Children = { size, turn } };
        var window = Look.Floating(false);
        window.Content = card;
        window.Show();
        var h = new WindowInteropHelper(window).Handle;
        Native.MakeOverlay(h, clickThrough: true);
        double startX = from.X + 46 * Scale, startY = from.Y + 30 * Scale, endX = to.X + 46 * Scale, endY = to.Y + 40 * Scale, rise = Math.Max(90, Math.Sqrt(Math.Pow(endX - startX, 2) + Math.Pow(endY - startY, 2)) * 0.28);
        double controlX = (startX + endX) / 2, controlY = Math.Min(startY, endY) - rise, half = 47 * Scale;
        var began = clock.Elapsed.TotalSeconds;
        var landed = new TaskCompletionSource();
        void Fly(object? s, EventArgs e)
        {
            var t = Math.Min(1, (clock.Elapsed.TotalSeconds - began) / NoteFlight);
            var k = t < 0.5 ? 2 * t * t : 1 - Math.Pow(-2 * t + 2, 2) / 2;
            double px = (1 - k) * (1 - k) * startX + 2 * k * (1 - k) * controlX + k * k * endX, py = (1 - k) * (1 - k) * startY + 2 * k * (1 - k) * controlY + k * k * endY;
            turn.Angle = Math.Sin(t * Math.PI * 2) * 22;
            size.ScaleX = Math.Cos(t * Math.PI * 2) * 0.35 + 0.65;
            size.ScaleY = 0.6 + 0.5 * Math.Sin(t * Math.PI);
            Native.SetWindowPos(h, Native.HWND_TOPMOST, (int)(px - half), (int)(py - half * 0.85), 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
            if (t >= 1) landed.TrySetResult();
        }
        CompositionTarget.Rendering += Fly;
        await landed.Task;
        CompositionTarget.Rendering -= Fly;
        window.Close();
    }

    // A thin bright frame around the window he works in

    private Window? frame;
    private nint frameHandle, framed;
    internal nint FrameHandle => frameHandle;
    private readonly System.Windows.Threading.DispatcherTimer follow = new() { Interval = TimeSpan.FromMilliseconds(40) };
    private Native.RECT framedAt;
    private bool follows;

    public void Frame(nint window)
    {
        if (Apps.IsShell(window)) window = 0; // not around the taskbar or the desktop
        framed = window;
        if (window == 0) { follow.Stop(); framedAt = default; if (frame is not null) Native.SetWindowPos(frameHandle, 0, -32000, -32000, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 4); return; }
        if (frame is null)
        {
            frame = Look.Floating(false);
            frame.Topmost = false;
            frame.SizeToContent = SizeToContent.Manual;
            var line = new Border { BorderBrush = Look.Brush(accent), BorderThickness = new(3), CornerRadius = new(10), Margin = new(9), Effect = new DropShadowEffect { Color = accent, BlurRadius = 16, ShadowDepth = 0, Opacity = 0.95 } };
            if (tone is not null) (line.BorderThickness, line.Effect, line.Opacity) = (new(1.6), null, 0.85);
            else if (!calm) line.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0.62, 1, TimeSpan.FromSeconds(1.4)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
            frame.Content = line;
            frame.Show();
            frameHandle = new WindowInteropHelper(frame).Handle;
            Native.MakeOverlay(frameHandle, clickThrough: true);
            if (!follows) { follows = true; follow.Tick += (_, _) => FollowWindow(); }
        }
        follow.Start();
        FollowWindow();
    }

    private void FollowWindow()
    {
        // Only while the window can be seen: another one in front of it hides the frame too.
        var here = Native.IsWindow(framed) && Native.IsWindowVisible(framed) && !Native.IsIconic(framed) && Native.DwmGetWindowAttribute(framed, 9, out Native.RECT r, 16) == 0 ? r : default;
        if (here.Width > 0)
        {
            var middle = Native.GetAncestor(Native.WindowFromPoint(new() { X = (here.Left + here.Right) / 2, Y = here.Top + Math.Min(40, here.Height / 2) }), Native.GA_ROOT);
            if (middle != 0 && Native.Pid(middle) != Environment.ProcessId && Native.Pid(middle) != Native.Pid(framed)) here = default;
        }
        if (here.Left == framedAt.Left && here.Top == framedAt.Top && here.Right == framedAt.Right && here.Bottom == framedAt.Bottom) { if (here.Width > 0) StayRightAbove(); return; }
        framedAt = here;
        var edge = (int)(9 * Scale);
        if (here.Width == 0) Native.SetWindowPos(frameHandle, 0, -32000, -32000, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 4);
        else
        {
            Native.SetWindowPos(frameHandle, 0, here.Left - edge, here.Top - edge, here.Width + edge * 2, here.Height + edge * 2, Native.SWP_NOACTIVATE | 4);
            StayRightAbove();
        }
    }

    /// The frame lies directly on the window it belongs to: Chef's own bar, menus and whatever is in front of that window stay over it.
    private void StayRightAbove()
    {
        static bool IsTopmost(nint h) => (Native.GetWindowLongPtr(h, Native.GWL_EXSTYLE) & 8) != 0;
        var above = Native.GetWindow(framed, 3); // GW_HWNDPREV
        if (above == frameHandle) return;
        var topmost = IsTopmost(framed);
        var after = above != 0 && IsTopmost(above) == topmost ? above : topmost ? Native.HWND_TOPMOST : 0;
        Native.SetWindowPos(frameHandle, after, 0, 0, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 2);
    }

    public void Close()
    {
        follow.Stop();
        CompositionTarget.Rendering -= Tick;
        foreach (var window in new[] { cursor, speech, frame, board }) window?.Close();
    }

    /// Moves Chef to a point on a gently curved path; completes on arrival. A newer trip replaces this one.
    public async Task MoveTo(int toX, int toY)
    {
        trip++;
        if (!shown)
        {
            shown = true;
            (glide, speedX, speedY) = (null, 0, 0);
            (x, y) = (toX, toY);
            Place();
            Place(); // the first call can change the DPI, the second uses it
            Run();
            await Look.Pop(figure, true);
            return;
        }
        flight?.arrived.TrySetResult();
        flight = null;
        pressed = null;
        if (mark is not null && !calm && Pace > 0)
        {
            glide?.arrived.TrySetResult();
            var there = new TaskCompletionSource();
            glide = (toX, toY, clock.Elapsed.TotalSeconds, there);
            Run();
            await there.Task;
            return;
        }
        var path = new Flight(x, y, toX, toY, calm) { Pace = Pace };
        if (path.Distance < 2) return;
        if (Pace <= 0) { glide?.arrived.TrySetResult(); glide = null; (x, y) = (toX, toY); Place(); Run(); return; }
        var arrived = new TaskCompletionSource();
        flight = (path, clock.Elapsed.TotalSeconds, arrived);
        Run();
        await arrived.Task;
    }

    public void Click()
    {
        var grow = new DoubleAnimation(0.2, 1, TimeSpan.FromMilliseconds(380)) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
        ((ScaleTransform)ring.RenderTransform).BeginAnimation(ScaleTransform.ScaleXProperty, grow);
        ((ScaleTransform)ring.RenderTransform).BeginAnimation(ScaleTransform.ScaleYProperty, grow);
        ring.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0.95, 0, TimeSpan.FromMilliseconds(420)));
        if (!calm && shown) pressed = clock.Elapsed.TotalSeconds;
    }

    public async void Hide()
    {
        if (!shown) return;
        shown = false;
        glide?.arrived.TrySetResult();
        glide = null;
        saying++;
        if (speech is not null) { words!.Opacity = 0; Native.SetWindowPos(speechHandle, 0, -32000, -32000, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 4); }
        var mine = ++trip;
        await Look.Pop(figure, false);
        if (!shown && mine == trip) Native.SetWindowPos(handle, 0, -32000, -32000, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 4);
    }

    // Drawings

    public void Draw(string kind, double[]? rect, List<double[]> points, string? label, string? color)
    {
        var anchor = rect is not null ? new Native.POINT { X = (int)(rect[0] + rect[2] / 2), Y = (int)(rect[1] + rect[3] / 2) }
            : points.Count > 0 ? new Native.POINT { X = (int)points[0][0], Y = (int)points[0][1] } : default;
        var display = Native.MonitorRect(Native.MonitorFromPoint(anchor, 2));
        OpenBoard(display);
        var scale = VisualTreeHelper.GetDpi(board!).DpiScaleX;
        double X(double v) => (v - display.Left) / scale;
        double Y(double v) => (v - display.Top) / scale;
        var brush = accent;
        if (color is not null) try { brush = (Color)ColorConverter.ConvertFromString(color); } catch (FormatException) { }
        var stroke = Look.Brush(brush);
        Shape? shape = null;
        double labelX = 0, labelY = 0;
        if (rect is not null)
        {
            double left = X(rect[0]) - 5, top = Y(rect[1]) - 5, width = rect[2] / scale + 10, height = rect[3] / scale + 10;
            shape = kind is "circle" or "ellipse" ? new Ellipse() : new Rectangle { RadiusX = 9, RadiusY = 9 };
            (shape.Width, shape.Height) = (width, height);
            if (kind == "highlight") shape.Fill = Look.Brush(brush, 0.25);
            Canvas.SetLeft(shape, left);
            Canvas.SetTop(shape, top);
            (labelX, labelY) = (left, top + height + 6);
        }
        if (points.Count >= 2)
        {
            var line = new Polyline { Points = new PointCollection(points.Select(p => new Point(X(p[0]), Y(p[1])))) };
            if (kind == "arrow")
            {
                Point tip = line.Points[^1], from = line.Points[^2];
                var angle = Math.Atan2(tip.Y - from.Y, tip.X - from.X);
                Point Wing(double turn) => new(tip.X - 20 * Math.Cos(angle + turn), tip.Y - 20 * Math.Sin(angle + turn));
                foreach (var p in new[] { Wing(0.45), tip, Wing(-0.45) }) line.Points.Add(p);
            }
            shape = line;
            (labelX, labelY) = (line.Points[0].X, line.Points[0].Y + 8);
        }
        if (shape is not null)
        {
            shape.Stroke = stroke;
            shape.StrokeThickness = 4;
            shape.StrokeLineJoin = PenLineJoin.Round;
            shape.StrokeStartLineCap = shape.StrokeEndLineCap = PenLineCap.Round;
            shape.Effect = new DropShadowEffect { BlurRadius = 6, ShadowDepth = 0, Opacity = 0.6 };
            sheet!.Children.Add(shape);
        }
        if (!string.IsNullOrWhiteSpace(label))
        {
            if (shape is null) (labelX, labelY) = (X(anchor.X), Y(anchor.Y));
            var tag = new Border { Background = stroke, CornerRadius = new(8), Padding = new(9, 3, 9, 4), Child = new TextBlock { Text = Sides.Shown(label), FontWeight = FontWeights.SemiBold, FontSize = 14, Foreground = Look.Brush(Look.Ink), FlowDirection = Look.Direction(label) } };
            Canvas.SetLeft(tag, Math.Max(4, labelX));
            Canvas.SetTop(tag, Math.Min(Math.Max(4, labelY), display.Height / scale - 40));
            sheet!.Children.Add(tag);
        }
    }

    private void OpenBoard(Native.RECT display)
    {
        if (board is null)
        {
            board = Look.Floating(false);
            board.SizeToContent = SizeToContent.Manual;
            board.Content = sheet = new Canvas();
            board.Show();
            Native.MakeOverlay(new WindowInteropHelper(board).Handle, clickThrough: true);
        }
        board.Visibility = Visibility.Visible;
        Native.SetWindowPos(new WindowInteropHelper(board).Handle, Native.HWND_TOPMOST, display.Left, display.Top, display.Width, display.Height, Native.SWP_NOACTIVATE);
    }

    public void ClearDrawings()
    {
        sheet?.Children.Clear();
        board?.Hide();
    }
}
