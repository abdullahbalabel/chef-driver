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
    private const double Tip = 40; // where the exact click point sits inside the cursor window

    private readonly Window cursor = Look.Floating(false);
    private readonly Canvas stage = new() { Width = 190, Height = 170 };
    private readonly Grid figure = new();
    private readonly Ellipse ring;
    private readonly nint handle;
    private double x, y;
    private bool shown;
    private int trip;

    private Window? board;
    private Canvas? sheet;

    public Overlay()
    {
        var accent = Look.Brush(Look.Accent);
        var halo = new Ellipse { Width = 110, Height = 110, Fill = new RadialGradientBrush(Color.FromArgb(130, Look.Accent.R, Look.Accent.G, Look.Accent.B), Color.FromArgb(0, Look.Accent.R, Look.Accent.G, Look.Accent.B)) };
        halo.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0.55, 1, TimeSpan.FromSeconds(1.1)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
        var picture = new System.Windows.Controls.Image { Source = Look.Chef, Width = 60, Height = 60, Effect = new DropShadowEffect { BlurRadius = 9, ShadowDepth = 2, Opacity = 0.4 } };
        var pill = new Border
        {
            Background = accent, BorderBrush = Brushes.White, BorderThickness = new(1.8), CornerRadius = new(13), Padding = new(11, 2, 11, 3),
            Child = new TextBlock { Text = "Chef", FontWeight = FontWeights.Bold, FontSize = 14, Foreground = Look.Brush(Look.Ink) },
        };
        var aim = new Ellipse { Width = 13, Height = 13, Fill = accent, Stroke = Brushes.White, StrokeThickness = 2.4 };
        ring = new Ellipse { Width = 60, Height = 60, Stroke = accent, StrokeThickness = 4, Opacity = 0, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new ScaleTransform(0.2, 0.2) };

        var inner = new Canvas { Width = stage.Width, Height = stage.Height };
        void Put(UIElement e, double left, double top) { Canvas.SetLeft(e, left); Canvas.SetTop(e, top); inner.Children.Add(e); }
        Put(halo, Tip + 36 - 55, Tip + 36 - 55);
        Put(picture, Tip + 6, Tip + 6);
        Put(pill, Tip + 54, Tip + 60);
        Put(aim, Tip - 6.5, Tip - 6.5);
        figure.Children.Add(inner);
        figure.RenderTransformOrigin = new(Tip / stage.Width, Tip / stage.Height);
        figure.Opacity = 0;
        stage.Children.Add(figure);
        Canvas.SetLeft(ring, Tip - 30);
        Canvas.SetTop(ring, Tip - 30);
        stage.Children.Add(ring);
        cursor.Content = stage;
        cursor.Show();
        handle = new WindowInteropHelper(cursor).Handle;
        Native.MakeOverlay(handle, clickThrough: true);
    }

    private double Scale => VisualTreeHelper.GetDpi(cursor).DpiScaleX;

    private void Place() => Native.SetWindowPos(handle, Native.HWND_TOPMOST, (int)Math.Round(x - Tip * Scale), (int)Math.Round(y - Tip * Scale), 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);

    /// Moves Chef to a point on a gently curved path; completes on arrival. A newer trip replaces this one.
    public async Task MoveTo(int toX, int toY)
    {
        if (!shown)
        {
            shown = true;
            (x, y) = (toX, toY);
            Place();
            Place(); // the first call can change the DPI, the second uses it
            await Look.Pop(figure, true);
            return;
        }
        var mine = ++trip;
        double fromX = x, fromY = y, dx = toX - fromX, dy = toY - fromY, distance = Math.Sqrt(dx * dx + dy * dy);
        if (distance < 2) return;
        var duration = Math.Clamp(140 + distance * 0.22, 160, 420);
        var bend = Math.Min(distance * 0.08, 50) * (dx >= 0 ? -1 : 1);
        var clock = Stopwatch.StartNew();
        var arrived = new TaskCompletionSource();
        void Frame(object? s, EventArgs e)
        {
            var t = Math.Min(1, clock.Elapsed.TotalMilliseconds / duration);
            if (mine == trip)
            {
                var k = t < 0.5 ? 4 * t * t * t : 1 - Math.Pow(-2 * t + 2, 3) / 2;
                var arc = Math.Sin(Math.PI * k) * bend;
                x = fromX + dx * k - dy / distance * arc;
                y = fromY + dy * k + dx / distance * arc;
                Place();
            }
            if (t >= 1 || mine != trip) { CompositionTarget.Rendering -= Frame; arrived.TrySetResult(); }
        }
        CompositionTarget.Rendering += Frame;
        await arrived.Task;
    }

    public void Click()
    {
        var grow = new DoubleAnimation(0.2, 1, TimeSpan.FromMilliseconds(380)) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
        ((ScaleTransform)ring.RenderTransform).BeginAnimation(ScaleTransform.ScaleXProperty, grow);
        ((ScaleTransform)ring.RenderTransform).BeginAnimation(ScaleTransform.ScaleYProperty, grow);
        ring.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0.95, 0, TimeSpan.FromMilliseconds(420)));
    }

    public async void Hide()
    {
        if (!shown) return;
        shown = false;
        trip++;
        await Look.Pop(figure, false);
        if (!shown) Native.SetWindowPos(handle, 0, -32000, -32000, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 4);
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
