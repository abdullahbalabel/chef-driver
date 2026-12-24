using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

namespace ChefDriver;

/// The ring that follows the finger, a glow around what it is on, and one line at the bottom that says what just happened. Clicks pass through all of
/// it, and Chef, who looks at the screen too, doesn't see it. Each is a small window of its own: one over the whole screen would be drawn anew thirty times a second.
internal sealed class HandOverlay
{
    public static readonly Color Green = Color.FromRgb(0xA5, 0xE6, 0xB0);
    internal static readonly Brush Ink = Look.Brush(Green), Dark = Look.Brush(Color.FromRgb(26, 26, 26), 0.93);

    private readonly Piece ring = new(), glow = new(), hold = new(), pill = new();
    private readonly RingShape face = new();
    private readonly GlowShape light = new();
    private readonly HoldShape clock = new();
    private readonly DispatcherTimer hides = new();
    private Native.POINT point;
    private bool isPointing;
    /// What was said last, for tests.
    public string Said { get; private set; } = "";

    public HandOverlay() => hides.Tick += (_, _) => { hides.Stop(); pill.Hide(); };

    private static Native.RECT Screen => Native.MonitorRect(Native.MonitorFromPoint(default, 1));

    /// In physical pixels.
    public void Point(Native.POINT at, bool holds)
    {
        (point, isPointing) = (at, true);
        if (face.Holds != holds) { face.Holds = holds; face.InvalidateVisual(); }
        ring.Show(face);
        ring.Center(at);
    }

    /// A small microphone at the ring while he is heard.
    public void Voice(bool speaks) { if (face.Speaks == speaks) return; face.Speaks = speaks; face.InvalidateVisual(); }

    public void Glow(Native.RECT? frame, string name)
    {
        if (frame is not { } f || !isPointing) { glow.Hide(); return; }
        if (light.Name_ != name || light.Holds != face.Holds) { (light.Name_, light.Holds) = (name, face.Holds); light.InvalidateMeasure(); light.InvalidateVisual(); }
        glow.Show(light);
        // The name stands above it, or below where there is no room.
        var (scale, screen) = (glow.Scale, Screen);
        var side = (int)Math.Max(0, (light.NameWidth * scale - f.Width) / 2 + 8 * scale);
        var above = f.Top - screen.Top > 40 * scale;
        light.Set(new Rect((side + 6 * scale) / scale, (above ? 40 * scale : 8 * scale) / scale, f.Width / scale, f.Height / scale), above);
        glow.Place(f.Left - side - (int)(6 * scale), f.Top - (int)((above ? 40 : 8) * scale), f.Width + 2 * side + (int)(12 * scale), f.Height + (int)(48 * scale));
    }

    /// `sign`: what it is going to be, inside the ring.
    public void Hold(double progress, string? sign = null)
    {
        if (progress <= (sign is null ? 0.15 : 0.02)) { hold.Hide(); return; }
        (clock.Progress, clock.Sign) = (progress, sign);
        clock.InvalidateVisual();
        hold.Show(clock);
        var screen = Screen;
        hold.Center(new() { X = (screen.Left + screen.Right) / 2, Y = screen.Bottom - (int)(168 * hold.Scale) });
    }

    public void Say(string text, string sign, double seconds = 2.2)
    {
        Said = text;
        pill.Show(Line(text, sign, Screen.Width / pill.Scale - 80));
        var screen = Screen;
        pill.Center(new() { X = (screen.Left + screen.Right) / 2, Y = screen.Bottom - (int)(86 * pill.Scale) });
        hides.Stop();
        hides.Interval = TimeSpan.FromSeconds(seconds);
        hides.Start();
    }

    public void Away() { isPointing = false; (face.Holds, face.Speaks) = (false, false); face.InvalidateVisual(); ring.Hide(); glow.Hide(); hold.Hide(); }
    public void Close() { Away(); hides.Stop(); foreach (var one in new[] { ring, glow, hold, pill }) one.Close(); }

    internal static FrameworkElement Line(string text, string sign, double most)
    {
        var words = new TextBlock { Text = text, FontFamily = Look.Font, FontSize = 16.5, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = Math.Max(200, most - 74), VerticalAlignment = VerticalAlignment.Center };
        var icon = HandSigns.Make(sign, 21, Ink);
        icon.Margin = new(14, 0, 0, 0);
        return new Border { Background = Dark, BorderBrush = Look.Brush(Green, 0.5), BorderThickness = new(1), CornerRadius = new(23), Height = 46, Padding = new(20, 0, 17, 1), FlowDirection = Side, Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { words, icon } } };
    }

    /// One small window, made when it is needed the first time.
    private sealed class Piece
    {
        private Window? window;
        private nint handle;
        private bool shown;
        public double Scale => window is null ? Native.GetDpiForSystem() / 96.0 : VisualTreeHelper.GetDpi(window).DpiScaleX;

        public void Show(FrameworkElement content)
        {
            if (window is null)
            {
                window = Look.Floating(false);
                window.Content = content;
                window.Show();
                handle = new WindowInteropHelper(window).Handle;
                Native.MakeOverlay(handle, clickThrough: true);
            }
            if (window.Content != content) window.Content = content;
            if (!shown) { shown = true; window.Visibility = Visibility.Visible; }
        }
        public void Center(Native.POINT at) { window!.UpdateLayout(); Native.SetWindowPos(handle, Native.HWND_TOPMOST, at.X - (int)(window.ActualWidth * Scale / 2), at.Y - (int)(window.ActualHeight * Scale / 2), 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE); }
        public void Place(int x, int y, int width, int height)
        {
            ((FrameworkElement)window!.Content).Width = width / Scale;
            ((FrameworkElement)window.Content).Height = height / Scale;
            window.UpdateLayout();
            Native.SetWindowPos(handle, Native.HWND_TOPMOST, x, y, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
        }
        public void Hide() { if (!shown) return; shown = false; window!.Visibility = Visibility.Hidden; }
        public void Close() { window?.Close(); (window, shown) = (null, false); }
    }

    internal sealed class RingShape : FrameworkElement
    {
        public bool Holds, Speaks;
        private static readonly Pen shade = Frozen(new Pen(Look.Brush(Colors.Black, 0.35), 6)), line = Frozen(new Pen(Ink, 3));
        public RingShape() => (Width, Height, FlowDirection) = (96, 96, FlowDirection.LeftToRight);
        protected override void OnRender(DrawingContext c)
        {
            var middle = new Point(48, 48);
            var r = Holds ? 9 : 17;
            c.DrawEllipse(null, shade, middle, r, r);
            c.DrawEllipse(null, line, middle, r, r);
            c.DrawEllipse(Ink, null, middle, 3, 3);
            if (!Speaks) return;
            c.DrawEllipse(Ink, null, new(78, 76), 14, 14);
            c.PushTransform(new TranslateTransform(69, 67));
            c.PushTransform(new ScaleTransform(0.75, 0.75));
            c.DrawGeometry(Brushes.Black, null, HandSigns.Of("mic"));
            c.Pop(); c.Pop();
        }
    }

    internal sealed class GlowShape : FrameworkElement
    {
        public string Name_ = "";
        public bool Holds;
        private Rect box;
        private bool above;
        public GlowShape() => FlowDirection = FlowDirection.LeftToRight;
        private FormattedText? Words => Name_.Length == 0 ? null : new(Name_.Length > 44 ? Name_[..44] : Name_, System.Globalization.CultureInfo.InvariantCulture, Look.Direction(Name_), new Typeface(Look.Font, FontStyles.Normal, FontWeights.Medium, FontStretches.Normal), 12, Brushes.White, 1.5) { MaxTextWidth = 320, MaxLineCount = 1, Trimming = TextTrimming.CharacterEllipsis };
        public double NameWidth => Words is { } w ? Math.Min(320, w.WidthIncludingTrailingWhitespace) + 18 : 0;
        public void Set(Rect frame, bool nameAbove) { if (box == frame && above == nameAbove) return; (box, above) = (frame, nameAbove); InvalidateVisual(); }
        protected override void OnRender(DrawingContext c)
        {
            var around = Rect.Inflate(box, 5, 5);
            c.DrawRoundedRectangle(Look.Brush(Green, Holds ? 0.34 : 0.16), Frozen(new Pen(Ink, 2.5)), around, 10, 10);
            if (Words is not { } words) return;
            var w = NameWidth;
            var tag = new Rect(box.X + box.Width / 2 - w / 2, above ? box.Top - 34 : box.Bottom + 10, w, 23);
            c.DrawRoundedRectangle(Look.Brush(Color.FromRgb(26, 26, 26), 0.9), null, tag, 11.5, 11.5);
            words.MaxTextWidth = Math.Max(1, w - 18 + 1);
            c.DrawText(words, new(tag.X + 9, tag.Y + 3.5));
        }
    }

    /// How long something still has to be held.
    internal sealed class HoldShape : FrameworkElement
    {
        public double Progress;
        public string? Sign;
        public HoldShape() => (Width, Height, FlowDirection) = (92, 92, FlowDirection.LeftToRight);
        protected override void OnRender(DrawingContext c)
        {
            double r = Sign is null ? 26 : 38;
            var middle = new Point(46, 46);
            c.DrawEllipse(Look.Brush(Colors.Black, Sign is null ? 0.3 : 0.6), null, middle, r, r);
            var pen = Frozen(new Pen(Ink, 5) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round });
            if (Progress >= 0.999) c.DrawEllipse(null, pen, middle, r, r);
            else
            {
                Point At(double part) => new(46 + r * Math.Sin(part * 2 * Math.PI), 46 - r * Math.Cos(part * 2 * Math.PI));
                var arc = new StreamGeometry();
                using (var g = arc.Open()) { g.BeginFigure(At(0), false, false); g.ArcTo(At(Progress), new(r, r), 0, Progress > 0.5, SweepDirection.Clockwise, true, true); }
                c.DrawGeometry(null, pen, arc);
            }
            if (Sign is null) return;
            c.PushTransform(new TranslateTransform(30, 30));
            c.PushTransform(new ScaleTransform(32 / 24.0, 32 / 24.0));
            c.DrawGeometry(Brushes.White, null, HandSigns.Of(Sign));
            c.Pop(); c.Pop();
        }
    }

    private static Pen Frozen(Pen pen) { pen.Freeze(); return pen; }
}
