using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Media.Media3D;

namespace ChefDriver;

/// The bubble as a slab with a thickness, a shadow behind it and a tail that points at Chef. It swings open like a card
/// on a hinge: a picture of it turns in 3D, then the real, sharp controls take its place. Its side shifts as the
/// pointer moves over it.
internal sealed class BubbleSlab : Grid
{
    public const double Corner = 19;
    public const double Room = 34, Tail = 11;
    private const int Slices = 7;

    private readonly Grid front = new() { Margin = new(Room) };
    private readonly List<TranslateTransform> sides = [];
    private readonly List<System.Windows.Shapes.Path> tails = [];
    private readonly TranslateTransform shade = new();
    private readonly bool calm;
    private Viewport3D? turning;
    private int turn;

    public BubbleSlab(Border card, Color accent, bool calm)
    {
        this.calm = calm;
        front.Children.Add(new Border { CornerRadius = new(Corner), Background = Brushes.Black, Opacity = 0.38, RenderTransform = shade, Effect = new BlurEffect { Radius = 18 } });
        for (var depth = Slices; depth >= 1; depth--)
        {
            var move = new TranslateTransform();
            sides.Insert(0, move);
            var light = 0.62 - depth * 0.035;
            front.Children.Add(Plate(new Border { CornerRadius = new(Corner) }, Look.Brush(Color.FromRgb((byte)(accent.R * light), (byte)(accent.G * light), (byte)(accent.B * light))), move));
        }
        front.Children.Add(Plate(card, Look.Brush(accent), null));
        front.Opacity = 0;
        Children.Add(front);
        Lean(0, 0);
    }

    /// One layer of the slab with its own tail.
    private Grid Plate(Border body, Brush brush, Transform? move)
    {
        body.Background = brush;
        var tail = new System.Windows.Shapes.Path { Data = Geometry.Parse("M 0,12 C 5,11 7,1.5 11,0 C 15,1.5 17,11 22,12 Z"), Fill = brush, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, RenderTransformOrigin = new(0.5, 0.5) };
        tails.Add(tail);
        return new Grid { RenderTransform = move ?? Transform.Identity, Children = { tail, body } };
    }

    /// Points the tail at `x` (from the bubble's left edge), at the top or the bottom side.
    public void Point(double x, bool below)
    {
        foreach (var tail in tails)
        {
            tail.VerticalAlignment = below ? VerticalAlignment.Bottom : VerticalAlignment.Top;
            tail.Margin = new(Math.Clamp(x - 11, 14, Math.Max(14, front.ActualWidth - 36)), below ? 0 : -Tail, 0, below ? -Tail : 0);
            tail.RenderTransform = new ScaleTransform(1, below ? -1 : 1);
        }
    }

    /// `x` and `y` are where the pointer is on the bubble, from -0.5 to 0.5.
    public void Lean(double x, double y)
    {
        if (calm) (x, y) = (0, 0);
        double dx = 0.75 - Math.Clamp(x, -0.8, 0.8) * 1.3, dy = 1 - Math.Clamp(y, -0.8, 0.8) * 0.5;
        void Slide(TranslateTransform t, double toX, double toY)
        {
            var time = TimeSpan.FromMilliseconds(200);
            t.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(toX, time));
            t.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(toY, time));
        }
        for (var i = 0; i < sides.Count; i++) Slide(sides[i], dx * (i + 1), dy * (i + 1));
        Slide(shade, dx * 11, dy * 13);
    }

    public async Task Unfold(bool open, bool above)
    {
        var mine = ++turn;
        front.BeginAnimation(OpacityProperty, null);
        if (calm || ActualWidth < 1)
        {
            front.BeginAnimation(OpacityProperty, new DoubleAnimation(open ? 1 : 0, TimeSpan.FromMilliseconds(120)));
            await Task.Delay(120);
            return;
        }
        // A picture of the slab, taken at the display's real resolution.
        front.Opacity = 1;
        UpdateLayout();
        var dpi = VisualTreeHelper.GetDpi(this);
        double width = ActualWidth, height = ActualHeight;
        var picture = new RenderTargetBitmap((int)(width * dpi.DpiScaleX), (int)(height * dpi.DpiScaleY), dpi.PixelsPerInchX, dpi.PixelsPerInchY, PixelFormats.Pbgra32);
        picture.Render(front);
        front.Opacity = 0;
        front.IsHitTestVisible = false;

        var hinge = above ? -height / 2 + Room : height / 2 - Room;
        var swing = new AxisAngleRotation3D(new(1, 0.1, 0), 0);
        var size = new ScaleTransform3D(1, 1, 1, 0, hinge, 0);
        var plate = new GeometryModel3D(
            new MeshGeometry3D
            {
                Positions = { new(-width / 2, height / 2, 0), new(-width / 2, -height / 2, 0), new(width / 2, -height / 2, 0), new(width / 2, height / 2, 0) },
                TextureCoordinates = { new(0, 0), new(0, 1), new(1, 1), new(1, 0) }, TriangleIndices = { 0, 1, 2, 0, 2, 3 },
            },
            new DiffuseMaterial(new ImageBrush(picture))) { Transform = new Transform3DGroup { Children = { size, new RotateTransform3D(swing, 0, hinge, 0) } } };
        plate.BackMaterial = plate.Material;
        const double view = 32;
        var far = width / 2 / Math.Tan(view / 2 * Math.PI / 180); // at this distance the plate is shown at its real size
        if (turning is not null) Children.Remove(turning);
        turning = new Viewport3D { ClipToBounds = false, IsHitTestVisible = false, Camera = new PerspectiveCamera(new(0, 0, far), new(0, 0, -1), new(0, 1, 0), view) };
        turning.Children.Add(new ModelVisual3D { Content = new Model3DGroup { Children = { new AmbientLight(Colors.White), plate } } });
        Children.Add(turning);

        var closed = above ? 80.0 : -80.0;
        var time = TimeSpan.FromMilliseconds(open ? 420 : 190);
        IEasingFunction ease = open ? new BackEase { Amplitude = 0.45, EasingMode = EasingMode.EaseOut } : new CubicEase { EasingMode = EasingMode.EaseIn };
        swing.BeginAnimation(AxisAngleRotation3D.AngleProperty, new DoubleAnimation(open ? closed : 0, open ? 0 : closed, time) { EasingFunction = ease });
        var grow = new DoubleAnimation(open ? 0.45 : 1, open ? 1 : 0.45, time) { EasingFunction = ease };
        size.BeginAnimation(ScaleTransform3D.ScaleXProperty, grow);
        size.BeginAnimation(ScaleTransform3D.ScaleYProperty, grow);
        turning.BeginAnimation(OpacityProperty, new DoubleAnimation(open ? 0 : 1, open ? 1 : 0, TimeSpan.FromMilliseconds(open ? 120 : 190)));
        await Task.Delay(time + TimeSpan.FromMilliseconds(20));
        if (mine != turn) return;
        front.Opacity = open ? 1 : 0;
        front.IsHitTestVisible = open;
        Children.Remove(turning);
        turning = null;
    }
}
