using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;

namespace ChefDriver;

/// What Setup and Settings wear: moving light, glass and Chef's green, or the calm look, dark or light. Every part says
/// once how it is painted (`Wear`), and is painted again where it stands when the user or Windows chooses another look:
/// nothing is built again, so the page and whatever was typed stay. Another look is one more `Skin` here.
internal sealed class Skin
{
    public static readonly Skin Classic = new(null, "");
    private static readonly Dictionary<(bool dark, string form), Skin> calm = [];
    /// What the windows wear now. New parts that are expensive to paint start with it.
    public static Skin Shown { get; private set; } = Classic;

    /// The calm colours; null in the first look.
    public CalmTone? Tone { get; }
    /// How agents look in the calm look: ring, arrow or chef.
    public string Form { get; }
    public bool IsCalm => Tone is not null;

    private Skin(CalmTone? tone, string form)
    {
        (Tone, Form) = (tone, form);
        if (tone is null) { (Ground, AccentWords) = (Look.Brush(Glow.Night), Look.Brush(Glow.Lime)); return; }
        Ground = Look.Brush(tone.Dark ? Color.FromRgb(0x10, 0x12, 0x14) : Color.FromRgb(0xF2, 0xF3, 0xF1));
        AccentWords = tone.Dark ? tone.Accent : Look.Brush(Color.FromRgb(0x1F, 0x70, 0x48));
    }

    /// What the user chose.
    public static Skin Of(SettingsStore settings)
    {
        if (settings.Style != "calm") return Classic;
        var key = (CalmTone.IsDark(settings), settings.AgentForm);
        return calm.TryGetValue(key, out var known) ? known : calm[key] = new(CalmTone.Fixed(key.Item1), key.AgentForm);
    }

    public static Skin Choose(SettingsStore settings) => Shown = Of(settings);

    // Colours. The numbers are how bright white is on the moving light; the calm look has fewer steps.

    public Brush Ink(double opacity = 1) => Tone is null ? Glow.White(opacity) : opacity >= 0.8 ? Tone.Ink : Tone.Soft;
    public Brush Fill(double opacity) => Tone is null ? Glow.White(opacity) : opacity >= 0.13 ? Tone.Track : Tone.Fill;
    public Brush Line(double opacity) => Tone is null ? Glow.White(opacity) : Tone.Line;
    public Brush Accent(double angle = 25) => Tone is null ? Glow.Shine(angle) : Tone.Accent;
    /// Black or white on the accent.
    public Brush OnAccent(double opacity) => Tone is null ? Look.Brush(Colors.Black, opacity) : Tone.Bar;
    /// For words and small signs in the accent: dark enough to read on white.
    public Brush AccentWords { get; }
    public Brush Warning => Tone is null ? Look.Brush(Color.FromRgb(0xF2, 0xB0, 0x5E)) : Tone.Amber;
    public Color Colour => Tone?.Accent.Color ?? Glow.Lime;
    /// Behind everything.
    public Brush Ground { get; }
    public FontFamily Font => IsCalm ? CalmMark.Font : Glow.Display;

    /// Light around something; the calm look has none.
    public Effect? Shine(double blur, double opacity) => IsCalm ? null : new DropShadowEffect { Color = Glow.Lime, BlurRadius = blur, ShadowDepth = 0, Opacity = opacity };

    /// A pane: glass with a light edge at the top that fades downwards, or a quiet flat card.
    public void Pane(Border pane, double radius, bool lit)
    {
        pane.BorderThickness = new(lit ? 1.5 : 1);
        if (Tone is not null) { (pane.CornerRadius, pane.Background, pane.BorderBrush) = (new(Math.Round(radius * 0.64)), Tone.Bar, lit ? Tone.Accent : Tone.Line); return; }
        (pane.CornerRadius, pane.Background) = (new(radius), Glow.White(lit ? 0.09 : 0.055));
        pane.BorderBrush = lit ? new LinearGradientBrush(Glow.Lime, Color.FromArgb(90, Glow.Lime.R, Glow.Lime.G, Glow.Lime.B), 90) : new LinearGradientBrush(Color.FromArgb(62, 255, 255, 255), Color.FromArgb(10, 255, 255, 255), 90);
    }

    /// The way something moves: with a little bounce, or quick and settled.
    public DoubleAnimation Move(double to, int ms, double amplitude = 0.35) => IsCalm ? Settle.To(to, ms <= 1 ? 1 : 620) : Glow.Spring(to, ms, amplitude);
    /// How large something gets under the pointer or finger.
    public DoubleAnimation Size(double to, int ms) => IsCalm ? new(Math.Clamp(to, 0.97, 1), TimeSpan.FromMilliseconds(130)) : Glow.Spring(to, ms);

    // Wearing it

    /// The look of a window and of everything in it. Null outside such a window: there a part looks as in the first look,
    /// and one that was taken out keeps what it wore.
    public static readonly DependencyProperty NowProperty = DependencyProperty.RegisterAttached("Now", typeof(Skin), typeof(Skin),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.Inherits, (d, e) => { if (e.NewValue is Skin skin && d.GetValue(PaintsProperty) is List<Paint> all) foreach (var one in all) one.Put(skin); }));
    private static readonly DependencyProperty PaintsProperty = DependencyProperty.RegisterAttached("Paints", typeof(List<Paint>), typeof(Skin));
    public static Skin Now(DependencyObject e) => (Skin?)e.GetValue(NowProperty) ?? Classic;
    public static void SetNow(DependencyObject e, Skin skin) => e.SetValue(NowProperty, skin);

    private sealed class Paint(Action<Skin> put)
    {
        private Skin? last;
        public void Put(Skin skin) { if (skin == last) return; last = skin; put(skin); }
    }

    internal static void Add(FrameworkElement e, Action<Skin> paint, Skin? first)
    {
        if (e.GetValue(PaintsProperty) is not List<Paint> all) e.SetValue(PaintsProperty, all = []);
        var one = new Paint(paint);
        all.Add(one);
        one.Put(first ?? Now(e));
    }

    /// The window wears what the user chose, also when Windows turns dark or light.
    public static void Follow(Window window, SettingsStore settings)
    {
        window.Wear(s => (window.Background, window.FontFamily) = (s.Ground, s.Font));
        void Dress() => SetNow(window, Choose(settings));
        void OnWindowsChanged(object sender, Microsoft.Win32.UserPreferenceChangedEventArgs e) { if (e.Category == Microsoft.Win32.UserPreferenceCategory.General) window.Dispatcher.BeginInvoke(Dress); }
        Microsoft.Win32.SystemEvents.UserPreferenceChanged += OnWindowsChanged;
        window.Closed += (_, _) => Microsoft.Win32.SystemEvents.UserPreferenceChanged -= OnWindowsChanged;
        Dress();
    }
}

internal static class Wearing
{
    /// Paints the element now and whenever its window wears another look. `first`: what to start with, when it isn't in a window yet.
    public static T Wear<T>(this T e, Action<Skin> paint, Skin? first = null) where T : FrameworkElement { Skin.Add(e, paint, first); return e; }
}

/// Behind a page: slow northern lights, or nothing but the calm ground.
internal sealed class Backdrop : Grid
{
    private Aurora? lights;
    private double phase;
    private bool again;

    public Backdrop(double strength, bool still)
    {
        IsHitTestVisible = false;
        this.Wear(s =>
        {
            Children.Clear();
            lights = s.IsCalm ? null : new Aurora(strength, still);
            if (lights is null) { again = true; return; }
            Children.Add(lights);
            if (again) lights.Loaded += (sender, _) => ((Aurora)sender).Phase(phase);
            again = true;
        }, Skin.Shown);
    }

    public void Phase(double to) { phase = to; lights?.Phase(to); }
}

/// An agent alive inside a window: Chef himself, or the ring or arrow the user chose for the calm look.
internal sealed class Figure : Grid
{
    private readonly double size, hue;
    private readonly bool still;
    /// Made once and hidden while a ring or an arrow stands here: his fur takes a lot of the graphics card's memory.
    private ChefFigure? chef;
    private CalmFigure? mark;
    private Mood? mood;
    private Point? gaze;

    public Figure(double size, double hue = Chef3D.ChefHue, bool still = false)
    {
        (this.size, this.hue, this.still, Width, Height, IsHitTestVisible) = (size, hue, still, size, size, false);
        this.Wear(Dress, Skin.Shown);
    }

    public Mood Mood { set { mood = value; if (chef is not null) chef.Mood = value; } }
    /// Where he looks; see `ChefFigure`.
    public Point? Gaze { set { gaze = value; if (chef is not null) chef.Gaze = value; } }

    private void Dress(Skin s)
    {
        Children.Remove(mark);
        mark = null;
        if (s.Tone is { } tone && s.Form != "chef")
        {
            if (chef is not null) chef.Visibility = Visibility.Collapsed;
            Children.Add(mark = new CalmFigure(s.Form, hue, tone, size * (size > 100 ? 0.56 : 0.72), still));
            return;
        }
        if (chef is null)
        {
            Children.Add(chef = new ChefFigure(size, hue, still) { Gaze = gaze, RenderTransformOrigin = new(0.5, 0.5) });
            if (mood is { } m) chef.Mood = m;
        }
        chef.Visibility = Visibility.Visible;
        chef.RenderTransform = s.IsCalm ? new ScaleTransform(0.76, 0.76) : null;
    }
}

/// The ring or the arrow of the calm look, large, and going round slowly.
internal sealed class CalmFigure : Grid
{
    public CalmFigure(string form, double hue, CalmTone tone, double side, bool still)
    {
        (Width, Height) = (side, side);
        var colour = CalmTone.Of(hue, tone.Dark);
        var brush = Look.Brush(colour);
        Color Faint(byte alpha) => Color.FromArgb(alpha, colour.R, colour.G, colour.B);
        byte light = tone.Dark ? (byte)56 : (byte)40;
        if (side > 60) Children.Add(new Ellipse { Width = side * 2.4, Height = side * 2.4, Margin = new(-side * 0.7), Fill = new RadialGradientBrush { GradientStops = { new(Faint(light), 0), new(Faint((byte)(light / 2)), 0.5), new(Faint(0), 1) } } });
        var shape = new Canvas { Width = 24, Height = 24, LayoutTransform = new ScaleTransform(side / 24, side / 24) };
        Children.Add(shape);
        if (form == "arrow")
        {
            var arrow = new Path { Data = Geometry.Parse("M3,2.6 L18.2,9.4 C19.2,9.9 19.1,11.3 18.1,11.6 L12.1,13.4 9.2,19.1 C8.7,20.1 7.3,19.9 7,18.9 L1.7,4 C1.5,3.1 2.2,2.3 3,2.6 Z"), Fill = brush, StrokeLineJoin = PenLineJoin.Round };
            Canvas.SetLeft(arrow, 1.6);
            Canvas.SetTop(arrow, 1);
            shape.Children.Add(arrow);
            return;
        }
        // A thick line looks heavy when it is large.
        double line = side > 60 ? 1.3 : 2;
        var turn = new RotateTransform(0, 12, 12);
        var point = new Ellipse { Width = 6.4, Height = 6.4, Fill = brush };
        Canvas.SetLeft(point, 8.8);
        Canvas.SetTop(point, 8.8);
        shape.Children.Add(new Ellipse { Width = 24, Height = 24, Fill = tone.Bar });
        shape.Children.Add(new Path { Data = new EllipseGeometry(new(12, 12), 10, 10), Stroke = tone.Track, StrokeThickness = line });
        shape.Children.Add(new Path { Data = Geometry.Parse("M12,2 A10,10 0 0 1 21.1,16.2"), Stroke = brush, StrokeThickness = line + 0.2, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, RenderTransform = turn });
        shape.Children.Add(point);
        if (still) return;
        IsVisibleChanged += (_, _) =>
        {
            var round = IsVisible ? new DoubleAnimation(0, 360, TimeSpan.FromSeconds(7)) { RepeatBehavior = RepeatBehavior.Forever } : null;
            if (round is not null) Timeline.SetDesiredFrameRate(round, 30);
            turn.BeginAnimation(RotateTransform.AngleProperty, round);
        };
    }
}

/// As if somebody speaks: many bright bars, or one quiet line.
internal sealed class Speaking : Grid
{
    public Speaking(int count, double height, bool still)
    {
        (Height, IsHitTestVisible) = (height, false);
        this.Wear(s =>
        {
            Children.Clear();
            if (s.Tone is null) { Children.Add(new VoiceBars(count, height, calm: still)); return; }
            var line = new VoiceLine(s.Tone.Accent, count * 8, still) { LayoutTransform = new ScaleTransform(1, 1.6) };
            line.Level(0.55);
            Children.Add(line);
        }, Skin.Shown);
    }
}
