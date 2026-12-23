using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace ChefDriver;

/// The colours of the calm look, dark or light. The brushes change in place when Windows or the user switches.
internal sealed class CalmTone
{
    public readonly SolidColorBrush Bar = new(), Ink = new(), Soft = new(), Line = new(), Fill = new(), Track = new(), Accent = new(), Amber = new();
    /// The bar's own surface: like `Bar`, but what is behind it may show through.
    public readonly SolidColorBrush Glass = new();
    public bool Dark { get; private set; }

    public CalmTone(bool dark) => Show(dark, false);

    /// Colours that stay as they are, for everything that takes another tone when it changes.
    public static CalmTone Fixed(bool dark)
    {
        var tone = new CalmTone(dark);
        foreach (var brush in new[] { tone.Bar, tone.Ink, tone.Soft, tone.Line, tone.Fill, tone.Track, tone.Accent, tone.Amber, tone.Glass }) brush.Freeze();
        return tone;
    }

    private string seeThrough = "none";

    public void Show(bool dark, bool animated = true) => Show(dark, seeThrough, animated);

    /// `through`: none, little or more.
    public void Show(bool dark, string through, bool animated)
    {
        (Dark, seeThrough) = (dark, through);
        void Set(SolidColorBrush brush, uint onDark, uint onLight)
        {
            var v = dark ? onDark : onLight;
            var colour = Color.FromArgb((byte)(v >> 24), (byte)(v >> 16), (byte)(v >> 8), (byte)v);
            if (animated) brush.BeginAnimation(SolidColorBrush.ColorProperty, new ColorAnimation(colour, TimeSpan.FromMilliseconds(400))); else brush.Color = colour;
        }
        Set(Bar, 0xFF17191C, 0xFFFDFDFC);
        // Light needs more of itself: dark words over a dark window behind it would be hard to read.
        Set(Glass, (uint)(through switch { "more" => 0xA6, "little" => 0xC4, "faint" => 0xE2, _ => 0xFF }) << 24 | 0x17191C, (uint)(through switch { "more" => 0xB3, "little" => 0xD6, "faint" => 0xEA, _ => 0xFF }) << 24 | 0xFDFDFC);
        Set(Ink, 0xFFF1F2F2, 0xFF1A1C1F);
        Set(Soft, 0xFFA1A7AD, 0xFF62676E);
        Set(Line, 0x1FFFFFFF, 0x2114181C);
        Set(Fill, 0x14FFFFFF, 0x0F14181C);
        Set(Track, 0x29FFFFFF, 0x1F14181C);
        Set(Accent, 0xFFA5DFAE, 0xFF2C8A5A);
        Set(Amber, 0xFFE8BF83, 0xFFA86F1C);
    }

    /// An agent's colour: Chef's own green, or his teammate's, quieter than in the other look.
    public static Color Of(double hue, bool dark) => hue == Chef3D.ChefHue ? (dark ? Color.FromRgb(0xA5, 0xDF, 0xAE) : Color.FromRgb(0x2C, 0x8A, 0x5A)) : dark ? Look.FromHue(hue, 0.36, 0.92) : Look.FromHue(hue, 0.68, 0.68);

    /// How much shows through the bar: as the user chose, and nothing while Windows' own transparency effects are off.
    public static string Through(SettingsStore settings) =>
        Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "EnableTransparency", 1) is 0 || SystemParameters.HighContrast ? "none" : settings.SeeThrough;

    /// Dark or light, as the user chose or as Windows is.
    public static bool IsDark(SettingsStore settings) => settings.Tone switch
    {
        "dark" => true, "light" => false,
        _ => Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0,
    };
}

/// Quick at first, a little too far, and settled: the one movement of the calm look.
internal sealed class Settle : EasingFunctionBase
{
    private static readonly (double at, double value)[] curve = [(0, 0), (0.021, 0.035), (0.045, 0.141), (0.067, 0.281), (0.129, 0.723), (0.167, 0.938), (0.205, 1.017), (0.243, 1.047), (0.27, 1.05), (0.4, 1.007), (0.53, 0.999), (1, 1)];
    public Settle() => EasingMode = EasingMode.EaseIn; // as written
    protected override Freezable CreateInstanceCore() => new Settle();
    protected override double EaseInCore(double t)
    {
        for (var i = 1; i < curve.Length; i++)
            if (t <= curve[i].at)
            {
                var (a, b) = (curve[i - 1], curve[i]);
                var k = (t - a.at) / (b.at - a.at);
                // Smooth between the points.
                double before = i > 1 ? (b.value - curve[i - 2].value) / (b.at - curve[i - 2].at) : 0, after = i + 1 < curve.Length ? (curve[i + 1].value - a.value) / (curve[i + 1].at - a.at) : 0, width = b.at - a.at;
                double k2 = k * k, k3 = k2 * k;
                return (2 * k3 - 3 * k2 + 1) * a.value + (k3 - 2 * k2 + k) * width * before + (-2 * k3 + 3 * k2) * b.value + (k3 - k2) * width * after;
            }
        return 1;
    }

    public static DoubleAnimation To(double value, int milliseconds = 620) => new(value, TimeSpan.FromMilliseconds(milliseconds)) { EasingFunction = new Settle() };
}

/// The bar itself: a rounded shape that grows and shrinks from the middle of its lower edge. With `shade` only its shadow.
internal sealed class BarShape : FrameworkElement
{
    private static DependencyProperty Number(string name) => DependencyProperty.Register(name, typeof(double), typeof(BarShape), new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender, (d, _) => ((BarShape)d).Changed?.Invoke()));
    public static readonly DependencyProperty WideProperty = Number("Wide"), HighProperty = Number("High"), CornerProperty = Number("Corner");
    public double Wide => (double)GetValue(WideProperty);
    public double High => (double)GetValue(HighProperty);
    public double Corner => (double)GetValue(CornerProperty);
    public Action? Changed { get; set; }

    private readonly Brush fill;
    private readonly Pen? line;
    /// From the lower edge of this element to the bar.
    private readonly double below;

    public BarShape(Brush fill, Brush? line, double below)
    {
        (this.fill, this.below) = (fill, below);
        this.line = line is null ? null : new Pen(line, 1);
    }

    public Rect Bounds => new(Math.Round((ActualWidth - Wide) / 2 * 2) / 2, ActualHeight - below - High, Math.Max(0, Wide), Math.Max(0, High));

    protected override void OnRender(DrawingContext c)
    {
        var r = Bounds;
        if (line is not null && r.Width > 1 && r.Height > 1) r.Inflate(-0.5, -0.5);
        var corner = Math.Min(Corner, r.Height / 2);
        c.DrawRoundedRectangle(fill, line, r, corner, corner);
    }

    public void Grow(double wide, double high, double corner, bool animated)
    {
        foreach (var (property, value) in new[] { (WideProperty, wide), (HighProperty, high), (CornerProperty, corner) })
            if (animated) BeginAnimation(property, Settle.To(value)); else { BeginAnimation(property, null); SetValue(property, value); }
    }
}

/// A small ring with a point in the middle: still, going round while he works, or filled as far as something is done.
internal sealed class Orb : FrameworkElement
{
    private static readonly DependencyProperty TurnProperty = DependencyProperty.Register("Turn", typeof(double), typeof(Orb), new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender));
    private static readonly DependencyProperty FilledProperty = DependencyProperty.Register("Filled", typeof(double), typeof(Orb), new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender));
    private readonly Pen track, arc;
    private readonly Brush colour;
    private readonly bool calm;
    private bool spins;

    public Orb(CalmTone tone, Brush colour, bool calm, double size = 22)
    {
        (this.colour, this.calm, Width, Height, VerticalAlignment, IsHitTestVisible) = (colour, calm, size, size, VerticalAlignment.Center, false);
        track = new Pen(tone.Track, 2);
        arc = new Pen(colour, 2) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
        IsVisibleChanged += (_, _) => Move();
    }

    public bool Spins { get => spins; set { if (spins == value) return; spins = value; Move(); } }
    /// 0 to 1.
    public void Fill(double part) => BeginAnimation(FilledProperty, new DoubleAnimation(part, TimeSpan.FromMilliseconds(calm ? 1 : 700)) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } });

    private void Move()
    {
        BeginAnimation(TurnProperty, spins && IsVisible && !calm ? new DoubleAnimation(0, 360, TimeSpan.FromSeconds(1.9)) { RepeatBehavior = RepeatBehavior.Forever } : null);
        InvalidateVisual();
    }

    protected override void OnRender(DrawingContext c)
    {
        var middle = new Point(Width / 2, Height / 2);
        var radius = Width / 2 - 2;
        c.DrawEllipse(null, track, middle, radius, radius);
        c.DrawEllipse(colour, null, middle, Width * 0.14, Width * 0.14);
        double filled = spins ? 0.32 : (double)GetValue(FilledProperty), from = ((double)GetValue(TurnProperty) - 90) * Math.PI / 180;
        if (filled <= 0.005) return;
        if (filled > 0.995) { c.DrawEllipse(null, arc, middle, radius, radius); return; }
        Point At(double angle) => new(middle.X + radius * Math.Cos(angle), middle.Y + radius * Math.Sin(angle));
        var shape = new StreamGeometry();
        using (var g = shape.Open()) { g.BeginFigure(At(from), false, false); g.ArcTo(At(from + filled * Math.PI * 2), new(radius, radius), 0, filled > 0.5, SweepDirection.Clockwise, true, true); }
        c.DrawGeometry(null, arc, shape);
    }
}

/// One line that moves with the user's voice.
internal sealed class VoiceLine : FrameworkElement
{
    private readonly Pen pen;
    private readonly bool calm;
    private double loud, shown;
    private long last;

    public VoiceLine(Brush colour, double width, bool calm)
    {
        (this.calm, Width, Height, VerticalAlignment, IsHitTestVisible) = (calm, width, 20, VerticalAlignment.Center, false);
        pen = new Pen(colour, 1.8) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
        IsVisibleChanged += (_, _) => { CompositionTarget.Rendering -= Next; if (IsVisible) CompositionTarget.Rendering += Next; };
        Unloaded += (_, _) => CompositionTarget.Rendering -= Next;
    }

    public void Level(double level) => loud = Math.Clamp(level, 0, 1);

    private void Next(object? sender, EventArgs e)
    {
        var now = Environment.TickCount64;
        if (now - last < 15) return;
        last = now;
        shown += (loud - shown) * 0.22;
        // Without movement it only gets higher and lower with the voice.
        if (!calm || Math.Abs(loud - shown) > 0.01) InvalidateVisual();
    }

    protected override void OnRender(DrawingContext c)
    {
        double t = calm ? 0 : Environment.TickCount64 % 1_000_000 / 1000.0, reach = 1.2 + 7.6 * Math.Min(1, shown * 1.5);
        var shape = new StreamGeometry();
        using (var g = shape.Open())
            for (var x = 0.0; x <= Width; x += 2.5)
            {
                var y = Height / 2 + Math.Pow(Math.Sin(Math.PI * x / Width), 1.6) * reach * (Math.Sin(x * 0.16 + t * 5.2) * 0.6 + Math.Sin(x * 0.27 - t * 7.1) * 0.4);
                if (x == 0) g.BeginFigure(new(x, y), false, false); else g.LineTo(new(x, y), true, true);
            }
        c.DrawGeometry(null, pen, shape);
    }
}

/// A thin line under a teammate: a slow light while he works, full when he is done.
internal sealed class ThinTrack : FrameworkElement
{
    private static readonly DependencyProperty AtProperty = DependencyProperty.Register("At", typeof(double), typeof(ThinTrack), new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender));
    private readonly Brush track, colour;
    private bool? works;

    public ThinTrack(Brush track, Brush colour, double width) => (this.track, this.colour, Width, Height, VerticalAlignment, IsHitTestVisible) = (track, colour, width, 3, VerticalAlignment.Center, false);

    public void Show(bool isWorking, bool calm)
    {
        if (works == isWorking) return;
        works = isWorking;
        if (isWorking && !calm) BeginAnimation(AtProperty, new DoubleAnimation(-0.35, 1, TimeSpan.FromSeconds(1.7)) { RepeatBehavior = RepeatBehavior.Forever, EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut } });
        else BeginAnimation(AtProperty, null);
        InvalidateVisual();
    }

    protected override void OnRender(DrawingContext c)
    {
        c.PushClip(new RectangleGeometry(new(0, 0, Width, 3), 1.5, 1.5));
        c.DrawRectangle(track, null, new(0, 0, Width, 3));
        if (works == false) c.DrawRectangle(colour, null, new(0, 0, Width, 3));
        else if (HasAnimatedProperties) c.DrawRoundedRectangle(colour, null, new(Width * (double)GetValue(AtProperty), 0, Width * 0.35, 3), 1.5, 1.5);
        else c.DrawRoundedRectangle(colour, null, new(0, 0, Width * 0.35, 3), 1.5, 1.5);
        c.Pop();
    }
}

/// How an agent looks on the screen in the calm look: a ring or an arrow in its colour, a soft light that follows a moment
/// later, and its name.
internal sealed class CalmMark : System.Windows.Controls.Canvas
{
    public static readonly FontFamily Font = new("Segoe UI Variable Text, Segoe UI");
    private readonly TranslateTransform lag = new();
    private readonly RotateTransform turn = new();
    private readonly bool calm;
    private double haloX, haloY;

    public CalmMark(string form, double hue, string name, CalmTone tone, bool calm)
    {
        this.calm = calm;
        const double tip = ChefStage.Tip;
        (Width, Height) = (ChefStage.Side, ChefStage.Side);
        var colour = CalmTone.Of(hue, tone.Dark);
        var brush = Look.Brush(colour);
        void Put(UIElement e, double left, double top) { SetLeft(e, left); SetTop(e, top); Children.Add(e); }
        var light = new RadialGradientBrush { GradientStops = { new(Color.FromArgb(78, colour.R, colour.G, colour.B), 0), new(Color.FromArgb(44, colour.R, colour.G, colour.B), 0.5), new(Color.FromArgb(0, colour.R, colour.G, colour.B), 1) } };
        Put(new System.Windows.Shapes.Ellipse { Width = 58, Height = 58, Fill = light, RenderTransform = lag }, tip - 29, tip - 29);
        var shade = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 5, ShadowDepth = 1.5, Direction = 270, Opacity = 0.35 };
        if (form == "arrow")
            Put(new System.Windows.Shapes.Path { Data = Geometry.Parse("M3,2.6 L18.2,9.4 C19.2,9.9 19.1,11.3 18.1,11.6 L12.1,13.4 9.2,19.1 C8.7,20.1 7.3,19.9 7,18.9 L1.7,4 C1.5,3.1 2.2,2.3 3,2.6 Z"), Fill = brush, Stroke = tone.Bar, StrokeThickness = 1.6, StrokeLineJoin = PenLineJoin.Round, Effect = shade }, tip - 3, tip - 2);
        else
        {
            Put(new System.Windows.Shapes.Ellipse { Width = 24, Height = 24, Fill = tone.Bar, Stroke = tone.Track, StrokeThickness = 2, Effect = shade }, tip - 12, tip - 12);
            var arc = new System.Windows.Shapes.Path { Data = Geometry.Parse("M12,2 A10,10 0 0 1 21.1,16.2"), Stroke = brush, StrokeThickness = 2.2, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, Width = 24, Height = 24, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = turn };
            Put(arc, tip - 12, tip - 12);
            Put(new System.Windows.Shapes.Ellipse { Width = 6.4, Height = 6.4, Fill = brush }, tip - 3.2, tip - 3.2);
        }
        Put(NameTag(name, tone), tip + 15, tip + 9);
    }

    public static System.Windows.Controls.Border NameTag(string name, CalmTone tone) => new()
    {
        Background = tone.Bar, BorderBrush = tone.Line, BorderThickness = new(1), CornerRadius = new(8), Padding = new(8, 3, 8, 4),
        Child = new System.Windows.Controls.TextBlock { Text = name, FontFamily = Font, FontSize = 11.5, FontWeight = FontWeights.SemiBold, Foreground = tone.Ink, FlowDirection = Look.Direction(name) },
    };

    /// One frame: how far he moved since the last one, in this element's own units.
    public void Next(double dt, double movedX, double movedY)
    {
        if (calm) return;
        turn.Angle = (turn.Angle + dt * 95) % 360;
        var k = Math.Exp(-dt * 7);
        (haloX, haloY) = ((haloX - movedX) * k, (haloY - movedY) * k);
        (lag.X, lag.Y) = (Math.Clamp(haloX, -70, 70), Math.Clamp(haloY, -70, 70));
    }
}

/// The steps of a longer task as short lines: full for what is done, and a slow light in the one he is at.
internal sealed class StepBar : FrameworkElement
{
    private static readonly DependencyProperty LightProperty = DependencyProperty.Register("Light", typeof(double), typeof(StepBar), new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender));
    private readonly Brush track, colour;
    private int count, at;
    private bool still = true;

    public StepBar(Brush track, Brush colour) => (this.track, this.colour, Height, IsHitTestVisible) = (track, colour, 3, false);

    public void Show(int steps, int current, bool calm)
    {
        if (count == steps && at == current && still == calm) return;
        (count, at, still) = (steps, current, calm);
        BeginAnimation(LightProperty, calm || current >= steps ? null : new DoubleAnimation(0.12, 0.85, TimeSpan.FromSeconds(1.6)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever, EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut } });
        InvalidateVisual();
    }

    protected override void OnRender(DrawingContext c)
    {
        if (count == 0) return;
        double wide = (ActualWidth - (count - 1) * 4) / count;
        for (var i = 0; i < count && wide > 1; i++)
        {
            var r = new Rect(i * (wide + 4), 0, wide, 3);
            c.DrawRoundedRectangle(i < at ? colour : track, null, r, 1.5, 1.5);
            if (i == at) c.DrawRoundedRectangle(colour, null, r with { Width = wide * (still ? 0.4 : (double)GetValue(LightProperty)) }, 1.5, 1.5);
        }
    }
}
