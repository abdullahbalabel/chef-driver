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
    private readonly ChefStage figure = new();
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

    public Overlay(bool calm = false)
    {
        this.calm = calm;
        // The wave of a click lies on the screen's surface, like Chef's shadow.
        ring = new Ellipse { Width = 76, Height = 44, Stroke = Look.Brush(Look.Accent), StrokeThickness = 4, Opacity = 0, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new ScaleTransform(0.2, 0.2) };
        figure.RenderTransformOrigin = new(Tip / stage.Width, Tip / stage.Height);
        figure.Opacity = 0;
        Canvas.SetLeft(ring, Tip - 38);
        Canvas.SetTop(ring, Tip - 22);
        stage.Children.Add(ring);
        stage.Children.Add(figure);
        cursor.Content = stage;
        cursor.Show();
        handle = new WindowInteropHelper(cursor).Handle;
        Native.MakeOverlay(handle, clickThrough: true);
    }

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
        CompositionTarget.Rendering += Frame;
    }

    private void Frame(object? sender, EventArgs e)
    {
        var now = clock.Elapsed.TotalSeconds;
        var dt = now - lastFrame;
        // In the air every frame counts; standing, half of them do.
        if (dt < (flight is null && pressed is null ? 0.03 : 0.004)) return;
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
        else if (pressed is { } start)
        {
            pose = Flight.Press((now - start) * 1000);
            if (now - start > 0.51) pressed = null;
        }
        figure.Life.Advance(dt, pose, calm ? 0 : (x - fromX) / Scale / dt, calm ? 0 : (y - fromY) / Scale / dt);
        figure.Show(pose);
        if (shown || flight is not null) return;
        ticking = false;
        CompositionTarget.Rendering -= Frame;
    }

    public void Feel(Mood mood) => figure.Life.Feel(mood);

    /// Moves Chef to a point on a gently curved path; completes on arrival. A newer trip replaces this one.
    public async Task MoveTo(int toX, int toY)
    {
        trip++;
        if (!shown)
        {
            shown = true;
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
        var path = new Flight(x, y, toX, toY, calm) { Pace = Pace };
        if (path.Distance < 2) return;
        if (Pace <= 0) { (x, y) = (toX, toY); Place(); Run(); return; }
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
        var brush = Look.Accent;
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
            var tag = new Border { Background = stroke, CornerRadius = new(8), Padding = new(9, 3, 9, 4), Child = new TextBlock { Text = label, FontWeight = FontWeights.SemiBold, FontSize = 14, Foreground = Look.Brush(Look.Ink), FlowDirection = Look.Direction(label) } };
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
