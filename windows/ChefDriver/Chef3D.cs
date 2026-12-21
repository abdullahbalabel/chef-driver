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
    private const int Shells = 26, Columns = 60, Rows = 26;
    private const double FurLength = 0.4;

    // Shared by every figure: building them takes a moment.
    private static readonly Lazy<(MeshGeometry3D mesh, Material material)[]> layers = new(BuildLayers);

    private readonly AxisAngleRotation3D yaw = new(new(0, 1, 0), 0), pitch = new(new(1, 0, 0), 0), roll = new(new(0, 0, 1), 0);
    private readonly ScaleTransform3D size = new(1, 1, 1);
    private readonly List<(double bend, TranslateTransform3D move, AxisAngleRotation3D turn)> fur = [];
    private readonly Eye left, right;
    private readonly (ScaleTransform3D size, Func<Face, double> weight)[] mouths;

    public ChefLife Life { get; } = new();

    public Chef3D(double side)
    {
        (Width, Height, ClipToBounds, IsHitTestVisible) = (side, side, false, false);
        Camera = new PerspectiveCamera(new(0, 0, 6.4), new(0, 0, -1), new(0, 1, 0), 32);
        var figure = new Model3DGroup();
        for (var i = 0; i < layers.Value.Length; i++)
        {
            var (mesh, material) = layers.Value[i];
            var height = (double)i / Shells;
            var move = new TranslateTransform3D();
            var turn = new AxisAngleRotation3D(new(0, 1, 0), 0);
            // Roots stay on the skin, tips move the most: every hair bends.
            fur.Add((Math.Pow(height, 1.7), move, turn));
            figure.Children.Add(new GeometryModel3D(mesh, material) { Transform = new Transform3DGroup { Children = { new RotateTransform3D(turn), move } } });
        }
        left = new Eye(figure, -0.33, -1);
        right = new Eye(figure, 0.27, 1);
        mouths = Mouths(figure);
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
        // The wind is on the screen; turn it into his own directions.
        var sway = Life.Sway;
        var back = new Matrix3D();
        back.Rotate(new Quaternion(new(1, 0, 0), -p.Pitch));
        back.Rotate(new Quaternion(new(0, 1, 0), -p.Yaw));
        sway = back.Transform(sway);
        var twist = Life.Twist;
        var angle = twist.Length;
        foreach (var (bend, move, turn) in fur)
        {
            (move.OffsetX, move.OffsetY, move.OffsetZ) = (sway.X * bend, sway.Y * bend, sway.Z * bend);
            if (angle > 0.01) turn.Axis = twist / angle;
            turn.Angle = angle * bend;
        }
        var face = Life.Face;
        double lookX = Math.Clamp(p.LookX + face.LookX, -1, 1), lookY = Math.Clamp(p.LookY + face.LookY, -1, 1);
        left.Show(face, Life.Blink, lookX, lookY);
        right.Show(face, Life.Blink, lookX, lookY);
        foreach (var (scale, weight) in mouths)
        {
            // Hidden parts shrink to nothing behind the fur.
            var w = Math.Clamp(weight(face) * 1.25 - 0.25, 0, 1);
            (scale.ScaleX, scale.ScaleY, scale.ScaleZ) = w < 0.02 ? (0.001, 0.001, 0.001) : (0.5 + 0.5 * w, w, w);
        }
    }

    /// A plump rounded triangle, wide on the left and coming to a soft point on the right.
    private static Point3D Surface(double u, double v)
    {
        double around = u * 2 * Math.PI, up = (v - 0.5) * Math.PI;
        double x = Math.Cos(around), y = Math.Sin(around);
        // Radius of a triangle with corners at 0°, 120° and 240°, softened towards a circle.
        var sector = Math.Abs(((around + Math.PI / 3 + 2 * Math.PI) % (2 * Math.PI / 3)) - Math.PI / 3);
        var triangle = 0.62 / Math.Cos(Math.PI / 3 - sector);
        var radius = 1.02 / Math.Pow(Math.Pow(1 / triangle, 7) + 1, 1.0 / 7);
        var ring = Math.Pow(Math.Max(0, Math.Cos(up)), 0.62) * radius;
        return new(x * ring + 0.02, y * ring, Math.Sign(Math.Sin(up)) * Math.Pow(Math.Abs(Math.Sin(up)), 0.85) * 0.5);
    }

    /// How long the fur is at a point: short around the face, with a tuft at the top corner.
    private static double Length(Point3D p)
    {
        var face = p.Z > 0 ? Smooth((Math.Sqrt(Math.Pow((p.X + 0.08) / 1.2, 2) + Math.Pow((p.Y - 0.22) / 1.05, 2)) - 0.36) / 0.36) : 1;
        var tuft = Math.Exp(-(Math.Pow(p.X + 0.45, 2) + Math.Pow(p.Y - 0.85, 2)) / 0.09);
        return 0.16 + 0.84 * face + 0.55 * tuft;
    }

    private static double Smooth(double t) { t = Math.Clamp(t, 0, 1); return t * t * (3 - 2 * t); }

    private static MeshGeometry3D Mesh(double height)
    {
        var mesh = new MeshGeometry3D();
        for (var j = 0; j <= Rows; j++)
            for (var i = 0; i <= Columns; i++)
            {
                double u = (double)i / Columns, v = Math.Clamp((double)j / Rows, 0.00001, 0.99999);
                const double e = 0.004;
                var root = Surface(u, v);
                var along = Surface(u + e, v) - Surface(u - e + 1, v);
                var across = Surface(u, Math.Min(0.999, v + e)) - Surface(u, Math.Max(0.001, v - e));
                var normal = Vector3D.CrossProduct(along, across);
                if (Math.Abs(v - 0.5) > 0.45) normal = new(0, 0, v > 0.5 ? 1 : -1);
                normal.Normalize();
                var length = Length(root);
                var grow = FurLength * length * height;
                // Hair hangs towards its tip and lies in locks that wave a little.
                var hang = new Vector3D(0.05, -0.42, 0.05) * (FurLength * length * height * height);
                var wave = new Vector3D(Math.Sin(root.Y * 11 + root.Z * 6), 0.6 * Math.Sin(root.X * 10 - root.Z * 7), Math.Sin(root.X * 8 + root.Y * 9)) * (0.05 * length * height * height);
                mesh.Positions.Add(root + normal * grow + hang + wave);
                mesh.Normals.Add(normal);
                mesh.TextureCoordinates.Add(new(root.X * 0.75 + (normal.Z > 0 ? 0 : 0.37), root.Y * 0.75));
            }
        for (var j = 0; j < Rows; j++)
            for (var i = 0; i < Columns; i++)
            {
                int a = j * (Columns + 1) + i, b = a + 1, c = a + Columns + 1, d = c + 1;
                foreach (var n in new[] { a, b, d, a, d, c }) mesh.TriangleIndices.Add(n);
            }
        mesh.Freeze();
        return mesh;
    }

    private static (MeshGeometry3D, Material)[] BuildLayers()
    {
        var made = new List<(MeshGeometry3D, Material)>();
        var skin = new DiffuseMaterial(Look.Brush(Color.FromRgb(0x4E, 0x8C, 0x0C)));
        skin.Freeze();
        made.Add((Mesh(0), skin));
        // Fur: thin layers. Hairs are two dots wide and end at their own height; neighbours form locks.
        const int hairs = 144, side = hairs * 2, locks = 18;
        var random = new Random(7);
        var lockLength = new double[locks * locks];
        var lockLight = new double[locks * locks];
        for (var i = 0; i < lockLength.Length; i++) (lockLength[i], lockLight[i]) = (0.62 + 0.38 * random.NextDouble(), 0.84 + 0.3 * random.NextDouble());
        var ends = new double[hairs * hairs];
        var light = new double[hairs * hairs];
        for (var y = 0; y < hairs; y++)
            for (var x = 0; x < hairs; x++)
            {
                double wander = random.NextDouble() - 0.5, stray = random.NextDouble() - 0.5;
                int cx = ((int)Math.Floor((x + wander * 5) * locks / hairs) + locks) % locks, cy = ((int)Math.Floor((y + stray * 5) * locks / hairs) + locks) % locks;
                // Longest in the middle of a lock, so that it comes to a point.
                double fx = (double)x * locks / hairs % 1 - 0.5, fy = (double)y * locks / hairs % 1 - 0.5;
                var middle = 1 - 0.75 * Math.Sqrt(fx * fx + fy * fy);
                var thin = random.NextDouble();
                ends[y * hairs + x] = thin < 0.2 ? 0 : lockLength[cy * locks + cx] * middle * (0.55 + 0.45 * random.NextDouble()) * 1.12;
                light[y * hairs + x] = lockLight[cy * locks + cx] * (0.9 + 0.2 * random.NextDouble());
            }
        for (var layer = 1; layer <= Shells; layer++)
        {
            var height = (double)layer / Shells;
            var pixels = new byte[side * side * 4];
            for (var y = 0; y < side; y++)
                for (var x = 0; x < side; x++)
                {
                    var hair = y / 2 * hairs + x / 2;
                    if (ends[hair] < height || (ends[hair] - height < 0.12 && (x + y) % 2 == 0)) continue; // tips are thinner
                    var bright = (0.5 + 0.62 * height) * light[hair];
                    var alpha = 1 - height * 0.3;
                    var at = (y * side + x) * 4;
                    pixels[at] = (byte)Math.Clamp((0x24 + 0x30 * height) * bright * alpha, 0, 255 * alpha);
                    pixels[at + 1] = (byte)Math.Clamp(0xFF * bright * alpha, 0, 255 * alpha);
                    pixels[at + 2] = (byte)Math.Clamp((0xA4 + 0x1C * height) * bright * alpha, 0, 255 * alpha);
                    pixels[at + 3] = (byte)(255 * alpha);
                }
            var picture = BitmapSource.Create(side, side, 96, 96, PixelFormats.Pbgra32, null, pixels, side * 4);
            var brush = new ImageBrush(picture) { TileMode = TileMode.Tile, ViewportUnits = BrushMappingMode.Absolute, Viewport = new(0, 0, 1, 1) };
            brush.Freeze();
            var material = new DiffuseMaterial(brush);
            material.Freeze();
            made.Add((Mesh(height), material));
        }
        return [.. made];
    }

    // Face

    private static readonly Color Brow = Color.FromRgb(0x2C, 0x5A, 0x08), Lid = Color.FromRgb(0x7C, 0xC4, 0x1E), Dark = Color.FromRgb(0x22, 0x10, 0x10), Tongue = Color.FromRgb(0xEE, 0x5C, 0x66);

    /// `half`: -1 keeps the lower half and closes it with a flat top, 1 keeps the upper half.
    private static MeshGeometry3D Ball(double rx, double ry, double rz, int half = 0)
    {
        var mesh = new MeshGeometry3D();
        const int columns = 24, rows = 14;
        for (var j = 0; j <= rows; j++)
            for (var i = 0; i <= columns; i++)
            {
                double a = i * 2 * Math.PI / columns, b = (j / (double)rows - 0.5) * Math.PI;
                var n = new Vector3D(Math.Cos(a) * Math.Cos(b), Math.Sin(b), -Math.Sin(a) * Math.Cos(b));
                var cut = half < 0 && n.Y > 0 || half > 0 && n.Y < 0;
                mesh.Positions.Add(new(n.X * rx, cut ? 0 : n.Y * ry, n.Z * rz));
                n = cut ? new(0, -half, 0) : new(n.X / rx, n.Y / ry, n.Z / rz);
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

    /// A round stroke along a flat curve: `bow` above 0 arches up, below 0 hangs down.
    private static MeshGeometry3D Stroke(double width, double bow, double thick)
    {
        var mesh = new MeshGeometry3D();
        const int steps = 18, around = 10;
        for (var i = 0; i <= steps; i++)
        {
            var t = (double)i / steps * 2 - 1;
            var middle = new Point3D(t * width / 2, bow * (1 - t * t), 0);
            var along = new Vector3D(width / 2, -2 * bow * t, 0);
            along.Normalize();
            var side = new Vector3D(-along.Y, along.X, 0);
            var radius = thick * Math.Sqrt(Math.Max(0, 1 - Math.Pow(t, 6)));
            for (var j = 0; j <= around; j++)
            {
                var a = j * 2 * Math.PI / around;
                var n = side * Math.Cos(a) + new Vector3D(0, 0, 1) * Math.Sin(a);
                mesh.Positions.Add(middle + n * radius);
                mesh.Normals.Add(n);
            }
        }
        for (var i = 0; i < steps; i++)
            for (var j = 0; j < around; j++)
            {
                int a = i * (around + 1) + j, b = a + 1, c = a + around + 1, d = c + 1;
                foreach (var n in new[] { a, c, d, a, d, b }) mesh.TriangleIndices.Add(n);
            }
        mesh.Freeze();
        return mesh;
    }

    private static GeometryModel3D Part(MeshGeometry3D mesh, Color color, bool glossy = false, Transform3D? place = null)
    {
        Material material = new DiffuseMaterial(Look.Brush(color));
        if (glossy) material = new MaterialGroup { Children = { material, new SpecularMaterial(Look.Brush(Colors.White, 0.9), 60) } };
        return new GeometryModel3D(mesh, material) { BackMaterial = material, Transform = place ?? Transform3D.Identity };
    }

    private sealed class Eye
    {
        private readonly int side; // -1 left, 1 right
        private readonly ScaleTransform3D size = new(1, 1, 1), pupilSize = new(1, 1, 1), arcSize = new(0.001, 0.001, 0.001);
        private readonly TranslateTransform3D gaze = new(), browMove = new();
        private readonly AxisAngleRotation3D upper = new(new(1, 0, 0), 0), lower = new(new(1, 0, 0), 0), tilt = new(new(0, 0, 1), 0), browTurn = new(new(0, 0, 1), 0);

        public Eye(Model3DGroup figure, double x, int side)
        {
            this.side = side;
            var place = new TranslateTransform3D(x, 0.27, 0.63);
            var pupil = new Model3DGroup { Children = { Part(Ball(0.1, 0.1, 0.05), Color.FromRgb(0x10, 0x10, 0x12), glossy: true), Part(Ball(0.026, 0.026, 0.02), Colors.White, place: new TranslateTransform3D(0.035, 0.04, 0.042)) },
                Transform = new Transform3DGroup { Children = { pupilSize, new TranslateTransform3D(0, 0, 0.095), gaze } } };
            var flat = new ScaleTransform3D(1, 1, 0.8);
            GeometryModel3D Cover(int half, AxisAngleRotation3D turn) => Part(Ball(0.212, 0.212, 0.212, half), Lid, place: new Transform3DGroup { Children = { new RotateTransform3D(turn), flat, new RotateTransform3D(tilt) } });
            var ball = new Model3DGroup { Children = { Part(Ball(0.195, 0.195, 0.125), Color.FromRgb(0xF6, 0xF6, 0xF2), glossy: true), pupil, Cover(1, upper), Cover(-1, lower) } };
            ball.Transform = new Transform3DGroup { Children = { size, place } };
            figure.Children.Add(ball);
            figure.Children.Add(Part(Stroke(0.34, 0.15, 0.042), Dark, place: new Transform3DGroup { Children = { arcSize, new TranslateTransform3D(x, 0.2, 0.72) } }));
            figure.Children.Add(Part(Stroke(0.33, 0.045, 0.045), Brow, place: new Transform3DGroup { Children = { new RotateTransform3D(browTurn), browMove, new TranslateTransform3D(x * 0.94, 0.56, 0.72) } }));
        }

        public void Show(Face f, double blink, double lookX, double lookY)
        {
            var shown = Math.Clamp(1 - f.Arcs * 1.6, 0, 1);
            size.ScaleX = size.ScaleY = size.ScaleZ = Math.Max(0.001, f.Eyes * (shown < 0.05 ? 0 : 0.6 + 0.4 * shown));
            var arc = Math.Clamp(f.Arcs * 1.6 - 0.6, 0, 1);
            arcSize.ScaleX = arcSize.ScaleY = arcSize.ScaleZ = Math.Max(0.001, arc);
            pupilSize.ScaleX = pupilSize.ScaleY = f.Pupils;
            (gaze.OffsetX, gaze.OffsetY) = (lookX * 0.075, lookY * 0.075);
            // Turned back, a lid hides inside the head; at 0 it covers its half of the eye.
            upper.Angle = -88 * f.UpperLid * (1 - blink);
            lower.Angle = 88 * f.LowerLid * (1 - blink);
            tilt.Angle = -side * -f.LidTilt * (1 - blink);
            browTurn.Angle = side * f.BrowTilt;
            browMove.OffsetY = f.BrowLift + side * f.BrowSkew * 0.6 - blink * 0.02;
        }
    }

    private static (ScaleTransform3D, Func<Face, double>)[] Mouths(Model3DGroup figure)
    {
        var made = new List<(ScaleTransform3D, Func<Face, double>)>();
        void Add(double x, double y, Func<Face, double> weight, params GeometryModel3D[] parts)
        {
            var scale = new ScaleTransform3D(0.001, 0.001, 0.001);
            var group = new Model3DGroup { Transform = new Transform3DGroup { Children = { scale, new TranslateTransform3D(x, y, 0.62) } } };
            foreach (var part in parts) group.Children.Add(part);
            figure.Children.Add(group);
            made.Add((scale, weight));
        }
        Add(-0.03, -0.04, f => f.Smile, Part(Ball(0.21, 0.19, 0.09, -1), Dark), Part(Ball(0.12, 0.07, 0.05, -1), Tongue, place: new TranslateTransform3D(0, -0.1, 0.05)));
        Add(-0.03, -0.02, f => f.Grin, Part(Ball(0.29, 0.31, 0.1, -1), Dark), Part(Ball(0.25, 0.06, 0.06, -1), Color.FromRgb(0xF6, 0xF6, 0xF2), place: new TranslateTransform3D(0, -0.005, 0.055)), Part(Ball(0.16, 0.1, 0.05, -1), Tongue, place: new TranslateTransform3D(0, -0.17, 0.055)));
        Add(0.07, -0.13, f => f.Smirk, Part(Stroke(0.2, -0.035, 0.036), Dark, place: new RotateTransform3D(new AxisAngleRotation3D(new(0, 0, 1), 14))));
        Add(-0.03, -0.13, f => f.Line, Part(Stroke(0.25, -0.03, 0.036), Dark));
        Add(-0.03, -0.14, f => f.Round, Part(Ball(0.1, 0.125, 0.08), Dark), Part(Ball(0.06, 0.045, 0.04), Tongue, place: new TranslateTransform3D(0, -0.06, 0.05)));
        Add(-0.03, -0.2, f => f.Frown, Part(Stroke(0.29, 0.09, 0.038), Dark));
        return [.. made];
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
    private readonly Chef3D figure = new(156);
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
        Put(shadow, Tip + 6, Tip + 60);
        Put(aim, Tip - 6.5, Tip - 6.5);
        Put(figure, Tip - 32, Tip - 34);
        Put(tag, Tip + 66, Tip + 74);
        Show(Pose.Rest);
    }

    public ChefLife Life => figure.Life;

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
