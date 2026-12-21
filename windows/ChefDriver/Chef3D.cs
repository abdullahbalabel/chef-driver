using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Media.Media3D;

namespace ChefDriver;

/// How Chef is standing at one moment. Angles in degrees; `Lift` is 0 on the screen and 1 at the top of a jump.
internal readonly record struct Pose(double Yaw, double Pitch, double Roll, double Lift, double Squash, double LookX, double LookY)
{
    /// Resting: turned a little to the side, so that he never looks like a flat picture.
    public static readonly Pose Rest = new(-20, 7, 0, 0, 0, 0, 0);
}

/// Chef as a solid, furry figure with his own light, in a view with perspective.
internal sealed class Chef3D : Viewport3D
{
    private const int Shells = 16;
    private const double FurLength = 0.15;

    // Shared by every figure: building them takes a moment.
    private static readonly Lazy<Model3DGroup> body = new(BuildBody);

    private readonly AxisAngleRotation3D yaw = new(new(0, 1, 0), 0), pitch = new(new(1, 0, 0), 0), roll = new(new(0, 0, 1), 0);
    private readonly ScaleTransform3D size = new(1, 1, 1);
    private readonly TranslateTransform3D leftPupil = new(), rightPupil = new();

    public Chef3D(double side)
    {
        (Width, Height, ClipToBounds, IsHitTestVisible) = (side, side, false, false);
        Camera = new PerspectiveCamera(new(0, 0, 6.4), new(0, 0, -1), new(0, 1, 0), 30);
        var figure = new Model3DGroup();
        figure.Children.Add(body.Value);
        figure.Children.Add(Eye(-0.33, 0.27, leftPupil));
        figure.Children.Add(Eye(0.27, 0.27, rightPupil));
        figure.Children.Add(Mouth());
        figure.Transform = new Transform3DGroup { Children = { size, new RotateTransform3D(roll), new RotateTransform3D(yaw), new RotateTransform3D(pitch) } };
        var scene = new Model3DGroup();
        scene.Children.Add(new AmbientLight(Color.FromRgb(0x6A, 0x70, 0x78)));
        scene.Children.Add(new DirectionalLight(Color.FromRgb(0xD8, 0xD2, 0xC4), new(0.55, -0.9, -0.95)));
        scene.Children.Add(new DirectionalLight(Color.FromRgb(0x30, 0x48, 0x60), new(-1, 0.5, 0.1))); // cool light from behind
        scene.Children.Add(figure);
        Children.Add(new ModelVisual3D { Content = scene });
        Show(Pose.Rest);
    }

    public void Show(Pose p)
    {
        yaw.Angle = p.Yaw;
        pitch.Angle = p.Pitch;
        roll.Angle = p.Roll;
        size.ScaleY = 1 - p.Squash;
        size.ScaleX = size.ScaleZ = 1 + p.Squash * 0.55;
        foreach (var pupil in new[] { leftPupil, rightPupil }) (pupil.OffsetX, pupil.OffsetY) = (Math.Clamp(p.LookX, -1, 1) * 0.06, Math.Clamp(p.LookY, -1, 1) * 0.06);
    }

    /// A plump rounded triangle, wide on the left and coming to a soft point on the right.
    private static Point3D Surface(double u, double v)
    {
        double around = u * 2 * Math.PI, up = (v - 0.5) * Math.PI;
        double x = Math.Cos(around), y = Math.Sin(around);
        // Radius of a triangle with corners at 0°, 120° and 240°, softened towards a circle.
        var sector = Math.Abs(((around + Math.PI / 3) % (2 * Math.PI / 3)) - Math.PI / 3);
        var triangle = 0.62 / Math.Cos(Math.PI / 3 - sector);
        var radius = 1 / Math.Pow(Math.Pow(1 / triangle, 7) + Math.Pow(1 / 1.0, 7), 1.0 / 7) * 1.13;
        var ring = Math.Pow(Math.Max(0, Math.Cos(up)), 0.62) * radius;
        return new(x * ring + 0.02, y * ring, Math.Sign(Math.Sin(up)) * Math.Pow(Math.Abs(Math.Sin(up)), 0.85) * 0.5);
    }

    private static MeshGeometry3D Mesh(double grow, int columns, int rows)
    {
        var mesh = new MeshGeometry3D();
        for (var j = 0; j <= rows; j++)
            for (var i = 0; i <= columns; i++)
            {
                double u = (double)i / columns, v = Math.Clamp((double)j / rows, 0.004, 0.996);
                const double e = 0.004;
                var p = Surface(u, v);
                var along = Surface(u + e, v) - Surface(u - e + 1, v);
                var across = Surface(u, Math.Min(0.999, v + e)) - Surface(u, Math.Max(0.001, v - e));
                var normal = Vector3D.CrossProduct(along, across);
                if (Math.Abs(v - 0.5) > 0.45) normal = new(0, 0, v > 0.5 ? 1 : -1);
                normal.Normalize();
                // Hair droops a little: gravity pulls the tips.
                p += normal * grow + new Vector3D(0.1, -0.35, 0) * grow * grow * 3;
                mesh.Positions.Add(p);
                mesh.Normals.Add(normal);
                mesh.TextureCoordinates.Add(new(p.X * 0.75 + (normal.Z > 0 ? 0 : 0.37), p.Y * 0.75));
            }
        for (var j = 0; j < rows; j++)
            for (var i = 0; i < columns; i++)
            {
                int a = j * (columns + 1) + i, b = a + 1, c = a + columns + 1, d = c + 1;
                foreach (var n in new[] { a, b, d, a, d, c }) mesh.TriangleIndices.Add(n);
            }
        mesh.Freeze();
        return mesh;
    }

    private static Model3DGroup BuildBody()
    {
        var group = new Model3DGroup();
        group.Children.Add(new GeometryModel3D(Mesh(0, 72, 28), new DiffuseMaterial(Look.Brush(Color.FromRgb(0x64, 0xA8, 0x11)))));
        // Fur: thin layers, each keeping fewer and thinner hairs than the one below it.
        const int side = 256;
        var random = new Random(7);
        var hair = new float[side * side];
        var shade = new float[side * side];
        for (var i = 0; i < hair.Length; i++) (hair[i], shade[i]) = ((float)random.NextDouble(), (float)random.NextDouble());
        for (var layer = 1; layer <= Shells; layer++)
        {
            var height = (double)layer / Shells;
            var pixels = new byte[side * side * 4];
            for (var i = 0; i < hair.Length; i++)
            {
                if (hair[i] < 0.18 + height * 0.78) continue;
                var light = (0.62 + 0.42 * height) * (0.86 + 0.28 * shade[i]);
                var alpha = 1 - height * 0.45;
                pixels[i * 4] = (byte)Math.Clamp(0x2E * light * alpha, 0, 255);
                pixels[i * 4 + 1] = (byte)Math.Clamp(0xFF * light * alpha, 0, 255 * alpha);
                pixels[i * 4 + 2] = (byte)Math.Clamp(0xAB * light * alpha, 0, 255);
                pixels[i * 4 + 3] = (byte)(255 * alpha);
            }
            var picture = BitmapSource.Create(side, side, 96, 96, PixelFormats.Pbgra32, null, pixels, side * 4);
            var brush = new ImageBrush(picture) { TileMode = TileMode.Tile, ViewportUnits = BrushMappingMode.Absolute, Viewport = new(0, 0, 1, 1) };
            brush.Freeze();
            group.Children.Add(new GeometryModel3D(Mesh(FurLength * height, 72, 28), new DiffuseMaterial(brush)));
        }
        group.Freeze();
        return group;
    }

    /// `half` keeps the lower half and closes it with a flat top.
    private static MeshGeometry3D Ball(double rx, double ry, double rz, bool half = false)
    {
        var mesh = new MeshGeometry3D();
        const int columns = 24, rows = 14;
        for (var j = 0; j <= rows; j++)
            for (var i = 0; i <= columns; i++)
            {
                double a = i * 2 * Math.PI / columns, b = (j / (double)rows - 0.5) * Math.PI;
                var n = new Vector3D(Math.Cos(a) * Math.Cos(b), Math.Sin(b), -Math.Sin(a) * Math.Cos(b));
                mesh.Positions.Add(new(n.X * rx, (half ? Math.Min(0, n.Y) : n.Y) * ry, n.Z * rz));
                n = half && n.Y > 0 ? new(0, 1, 0) : new(n.X / rx, n.Y / ry, n.Z / rz);
                n.Normalize();
                mesh.Normals.Add(n);
            }
        for (var j = 0; j < rows; j++)
            for (var i = 0; i < columns; i++)
            {
                int a = j * (columns + 1) + i, b = a + 1, c = a + columns + 1, d = c + 1;
                foreach (var n in new[] { a, b, d, a, d, c }) mesh.TriangleIndices.Add(n);
            }
        mesh.Freeze();
        return mesh;
    }

    private static Material Glossy(Color color) => new MaterialGroup { Children = { new DiffuseMaterial(Look.Brush(color)), new SpecularMaterial(Look.Brush(Colors.White, 0.9), 60) } };

    private static Model3DGroup Eye(double x, double y, TranslateTransform3D gaze)
    {
        var white = new GeometryModel3D(Ball(0.19, 0.19, 0.12), Glossy(Color.FromRgb(0xF4, 0xF4, 0xF0)));
        var pupil = new GeometryModel3D(Ball(0.095, 0.095, 0.05), Glossy(Color.FromRgb(0x10, 0x10, 0x12))) { Transform = new Transform3DGroup { Children = { new TranslateTransform3D(0, 0, 0.1), gaze } } };
        return new Model3DGroup { Children = { white, pupil }, Transform = new TranslateTransform3D(x, y, 0.62) };
    }

    private static Model3DGroup Mouth()
    {
        // An open smile: the lower half of a dark ball, with a tongue in it.
        var lips = new GeometryModel3D(Ball(0.22, 0.21, 0.09, half: true), new DiffuseMaterial(Look.Brush(Color.FromRgb(0x22, 0x10, 0x10))));
        var tongue = new GeometryModel3D(Ball(0.12, 0.08, 0.05, half: true), new DiffuseMaterial(Look.Brush(Color.FromRgb(0xEE, 0x5C, 0x66)))) { Transform = new TranslateTransform3D(0, -0.1, 0.05) };
        return new Model3DGroup { Children = { lips, tongue }, Transform = new TranslateTransform3D(-0.03, -0.03, 0.6) };
    }
}

/// The path and posture of one trip: Chef rises towards the viewer, banks into the turn, and comes down on the point.
internal sealed class Flight(double fromX, double fromY, double toX, double toY, bool calm = false)
{
    private readonly double dx = toX - fromX, dy = toY - fromY;
    public double Distance => Math.Sqrt(dx * dx + dy * dy);
    public double Milliseconds => calm ? Math.Clamp(120 + Distance * 0.15, 140, 300) : Math.Clamp(230 + Distance * 0.26, 260, 560);

    /// `t` runs from 0 to 1.
    public (double x, double y, Pose pose) At(double t)
    {
        t = Math.Clamp(t, 0, 1);
        if (Distance < 1) return (toX, toY, Pose.Rest);
        var k = t < 0.5 ? 4 * t * t * t : 1 - Math.Pow(-2 * t + 2, 3) / 2;
        var speed = Math.Sin(Math.PI * t);
        double unitX = dx / Distance, unitY = dy / Distance;
        if (calm) return (fromX + dx * k, fromY + dy * k, Pose.Rest with { LookX = unitX, LookY = -unitY });
        var arc = Math.Sin(Math.PI * k) * Math.Min(Distance * 0.1, 70) * (dx >= 0 ? -1 : 1);
        var strength = Math.Min(1, Distance / 350);
        var lift = Math.Pow(speed, 0.8) * (0.35 + 0.65 * strength);
        var pose = new Pose(
            Yaw: Pose.Rest.Yaw * (1 - speed) + unitX * 52 * speed * strength,
            Pitch: Pose.Rest.Pitch * (1 - speed) + (unitY * 38 + 10 * Math.Cos(Math.PI * t)) * speed * strength,
            Roll: -unitX * 24 * Math.Sin(2 * Math.PI * Math.Min(1, t * 1.05)) * strength,
            Lift: lift,
            Squash: t < 0.12 ? 0.14 * Math.Sin(Math.PI * t / 0.12) : -0.07 * speed, // a crouch before the jump, a stretch in the air
            LookX: unitX, LookY: -unitY);
        return (fromX + dx * k - unitY * arc, fromY + dy * k + unitX * arc, pose);
    }

    /// The press: down onto the button, then a springy way back. `t` in milliseconds.
    public static Pose Press(double t)
    {
        if (t < 90) return Pose.Rest with { Squash = 0.3 * Math.Sin(Math.PI / 2 * t / 90), Pitch = 7 + 16 * t / 90, LookY = -1 };
        var s = (t - 90) / 420;
        if (s >= 1) return Pose.Rest;
        var spring = Math.Exp(-4.2 * s) * Math.Cos(13 * s);
        return Pose.Rest with { Squash = 0.3 * spring, Pitch = 7 + 16 * spring, Lift = Math.Max(0, 0.28 * Math.Sin(Math.PI * Math.Min(1, s * 1.8))) };
    }
}

/// Chef over the screen's surface: figure, shadow, name and the exact point. The higher he flies, the bigger he
/// gets and the further and softer his shadow falls.
internal sealed class ChefStage : Canvas
{
    public const double Side = 300, Tip = 110;
    private readonly Chef3D figure = new(120);
    private readonly ScaleTransform grow = new(1, 1), shadowSize = new(1, 1);
    private readonly TranslateTransform rise = new(), shadowMove = new(), tagRise = new();
    private readonly System.Windows.Shapes.Ellipse shadow;
    private readonly Border tag;
    private readonly RadialGradientBrush dark;

    public ChefStage()
    {
        (Width, Height) = (Side, Side);
        dark = new RadialGradientBrush { GradientStops = { new(Color.FromArgb(150, 0, 0, 0), 0), new(Color.FromArgb(70, 0, 0, 0), 0.55), new(Color.FromArgb(0, 0, 0, 0), 1) } };
        shadow = new() { Width = 78, Height = 34, Fill = dark, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new TransformGroup { Children = { shadowSize, shadowMove } } };
        tag = new Border
        {
            Background = new LinearGradientBrush(Color.FromRgb(0xD2, 0xFF, 0xA0), Look.Accent, 90), BorderBrush = Brushes.White, BorderThickness = new(1.8), CornerRadius = new(13), Padding = new(11, 2, 11, 3),
            Child = new TextBlock { Text = "Chef", FontWeight = FontWeights.Bold, FontSize = 14, Foreground = Look.Brush(Look.Ink) }, RenderTransform = tagRise,
        };
        var aim = new System.Windows.Shapes.Ellipse { Width = 13, Height = 13, Fill = Look.Brush(Look.Accent), Stroke = Brushes.White, StrokeThickness = 2.4 };
        figure.RenderTransformOrigin = new(0.5, 0.5);
        figure.RenderTransform = new TransformGroup { Children = { grow, rise } };
        void Put(UIElement e, double left, double top) { SetLeft(e, left); SetTop(e, top); Children.Add(e); }
        Put(shadow, Tip + 4, Tip + 52);
        Put(aim, Tip - 6.5, Tip - 6.5);
        Put(figure, Tip - 18, Tip - 20);
        Put(tag, Tip + 60, Tip + 66);
        Show(Pose.Rest);
    }

    public void Show(Pose p)
    {
        figure.Show(p);
        grow.ScaleX = grow.ScaleY = 1 + p.Lift * 0.5;
        rise.Y = -p.Lift * 34;
        shadowSize.ScaleX = shadowSize.ScaleY = 1 + p.Lift * 0.45 + p.Squash * 0.5;
        (shadowMove.X, shadowMove.Y) = (p.Lift * 26, p.Lift * 34);
        shadow.Opacity = 1 - p.Lift * 0.6;
        tagRise.Y = p.Lift * 10;
    }
}
