using System.Numerics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace ChefDriver;

/// How Chef is standing at one moment. Angles in degrees; `Lift` is 0 on the screen and 1 at the top of a jump.
internal readonly record struct Pose(double Yaw, double Pitch, double Roll, double Lift, double Squash, double LookX, double LookY)
{
    /// Resting: turned a little to the side, so that he never looks like a flat picture.
    public static readonly Pose Rest = new(-20, 7, 0, 0, 0, 0, 0);
}

/// Chef as a solid, furry figure with a face. Every agent is the same figure in its own colour.
internal sealed class Chef3D : System.Windows.Controls.Image
{
    /// Chef's own colour, and the ones for his teammates: well apart from each other and from green.
    public const double ChefHue = 97;
    public static readonly double[] Palette = [8, 212, 272, 30, 320, 185, 50, 160];

    private static double resolution;
    private readonly FurRenderer renderer;
    private readonly List<FacePart> parts = [];
    private readonly double hue;
    private readonly Vector3 brow, lid;

    public ChefLife Life { get; } = new();

    /// `zoom`: how much larger than `side` he can get on the screen.
    public Chef3D(double side, double hue = ChefHue, double zoom = 1.25)
    {
        (Width, Height, IsHitTestVisible, Stretch) = (side, side, false, Stretch.Fill);
        if (resolution == 0) resolution = Native.GetDpiForSystem() / 96.0;
        // Deep fur reads as a colder colour than the flat accent, so it is made a little warmer.
        this.hue = ((hue - 13) / 360 + 1) % 1;
        brow = Linear(Look.FromHue(this.hue * 360, 0.92, 0.33));
        lid = Linear(Look.FromHue(this.hue * 360, 0.84, 0.76));
        renderer = new FurRenderer((int)Math.Clamp(Math.Ceiling(side * resolution * zoom), 32, 1200));
        Source = renderer.Picture;
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
        Show(Pose.Rest);
    }

    private static Vector3 Linear(Color c)
    {
        static float One(byte v) { var s = v / 255.0; return (float)(s <= 0.04045 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4)); }
        return new(One(c.R), One(c.G), One(c.B));
    }

    private static readonly Vector3 dark = Linear(Color.FromRgb(0x21, 0x0F, 0x0F)), tongue = Linear(Color.FromRgb(0xED, 0x5C, 0x66)), white = Linear(Color.FromRgb(0xF6, 0xF6, 0xF2)), black = Linear(Color.FromRgb(0x0F, 0x0F, 0x12));

    private static float Radians(double degrees) => (float)(degrees * Math.PI / 180);
    private static Matrix4x4 At(double x, double y, double z) => Matrix4x4.CreateTranslation((float)x, (float)y, (float)z);
    private static Matrix4x4 Size(double s) => Matrix4x4.CreateScale((float)s);

    public void Show(Pose p)
    {
        double wide = Life.Jelly.At.Y, side = 1 + p.Squash * 0.55 + wide * 0.5;
        var body = Matrix4x4.CreateScale((float)side, (float)(1 - p.Squash - wide), (float)side)
            * Matrix4x4.CreateRotationZ(Radians(p.Roll) + Life.Jelly.At.X * 1.1f) * Matrix4x4.CreateRotationY(Radians(p.Yaw)) * Matrix4x4.CreateRotationX(Radians(p.Pitch));
        // The wind is on the screen; turn it into his own directions.
        var back = Matrix4x4.CreateRotationX(-Radians(p.Pitch)) * Matrix4x4.CreateRotationY(-Radians(p.Yaw));
        parts.Clear();
        var face = Life.Face;
        double lookX = Math.Clamp(p.LookX + face.LookX, -1, 1), lookY = Math.Clamp(p.LookY + face.LookY, -1, 1);
        Eye(body, -0.33, -1, face, Life.Blink, lookX, lookY);
        Eye(body, 0.27, 1, face, Life.Blink, lookX, lookY);
        Mouths(body, face);
        renderer.Draw(new()
        {
            Body = body, Middle = Vector3.Transform(Life.Middle.At, back), Tips = Vector3.Transform(Life.Tips.At, back),
            MiddleTwist = Life.MiddleTwist.At * Radians(1), TipTwist = Life.TipTwist.At * Radians(1),
            Hue = (float)hue, Clock = (float)(Life.Clock % 1000), Ruffle = (float)Life.Ruffle, Parts = parts,
        });
    }

    private void Eye(Matrix4x4 body, double x, int side, Face f, double blink, double lookX, double lookY)
    {
        double shown = Math.Clamp(1 - f.Arcs * 1.6, 0, 1), smiling = Math.Clamp(f.Arcs * 1.6 - 0.6, 0, 1);
        if (shown >= 0.05)
        {
            var ball = Size(f.Eyes * (0.6 + 0.4 * shown)) * At(x, 0.27, 0.63) * body;
            parts.Add(new(ChefShapes.EyeBall, ball, white, true));
            var pupil = Matrix4x4.CreateScale((float)f.Pupils, (float)f.Pupils, 1) * At(lookX * 0.075, lookY * 0.075, 0.095 - 0.05 * blink) * ball;
            parts.Add(new(ChefShapes.Pupil, pupil, black, true));
            parts.Add(new(ChefShapes.Shine, At(0.035, 0.04, 0.042) * pupil, Vector3.One, false));
            // Turned back, a lid hides inside the head; at 0 it covers its half of the eye.
            var tilt = Matrix4x4.CreateScale(1, 1, 0.8f) * Matrix4x4.CreateRotationZ(Radians(side * f.LidTilt * (1 - blink))) * ball;
            parts.Add(new(ChefShapes.UpperLid, Matrix4x4.CreateRotationX(Radians(-88 * f.UpperLid * (1 - blink))) * tilt, lid, false));
            parts.Add(new(ChefShapes.LowerLid, Matrix4x4.CreateRotationX(Radians(88 * f.LowerLid * (1 - blink))) * tilt, lid, false));
        }
        if (smiling >= 0.05) parts.Add(new(ChefShapes.HappyEye, Size(smiling) * At(x, 0.2, 0.72) * body, dark, false));
        parts.Add(new(ChefShapes.Brow, Matrix4x4.CreateRotationZ(Radians(side * f.BrowTilt)) * At(x * 0.94, 0.56 + f.BrowLift + side * f.BrowSkew * 0.6 - blink * 0.02, 0.72) * body, brow, false));
    }

    private void Mouths(Matrix4x4 body, Face f)
    {
        void Mouth(double x, double y, double weight, params ReadOnlySpan<(int mesh, Vector3 colour, Matrix4x4 at)> pieces)
        {
            var w = Math.Clamp(weight * 1.25 - 0.25, 0, 1);
            if (w < 0.02) return;
            var place = Matrix4x4.CreateScale((float)(0.5 + 0.5 * w), (float)w, (float)w) * At(x, y, 0.62) * body;
            foreach (var (mesh, colour, at) in pieces) parts.Add(new(mesh, at * place, colour, false));
        }
        var here = Matrix4x4.Identity;
        Mouth(-0.03, -0.04, f.Smile, (ChefShapes.Smile, dark, here), (ChefShapes.SmileTongue, tongue, At(0, -0.1, 0.05)));
        Mouth(-0.03, -0.02, f.Grin, (ChefShapes.Grin, dark, here), (ChefShapes.Teeth, white, At(0, -0.005, 0.055)), (ChefShapes.GrinTongue, tongue, At(0, -0.17, 0.055)));
        Mouth(0.07, -0.13, f.Smirk, (ChefShapes.Smirk, dark, Matrix4x4.CreateRotationZ(Radians(14))));
        Mouth(-0.03, -0.13, f.Line, (ChefShapes.Line, dark, here));
        Mouth(-0.03, -0.14, f.Round, (ChefShapes.Round, dark, here), (ChefShapes.RoundTongue, tongue, At(0, -0.06, 0.05)));
        Mouth(-0.03, -0.2, f.Frown, (ChefShapes.Frown, dark, here));
    }
}

/// The path and posture of one trip: Chef rises towards the viewer, banks into the turn, and comes down on the point.
internal sealed class Flight(double fromX, double fromY, double toX, double toY, bool calm = false)
{
    private readonly double dx = toX - fromX, dy = toY - fromY;
    public double Distance => Math.Sqrt(dx * dx + dy * dy);
    public double Pace { get; init; } = 1;
    public double Milliseconds => Pace * (calm ? Math.Clamp(120 + Distance * 0.15, 140, 300) : Math.Clamp(230 + Distance * 0.26, 260, 560));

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
    private readonly Chef3D figure;
    private readonly ScaleTransform grow = new(1, 1), shadowSize = new(1, 1);
    private readonly TranslateTransform rise = new(), shadowMove = new(), tagRise = new();
    private readonly System.Windows.Shapes.Ellipse shadow;
    private readonly Border tag;
    private readonly RadialGradientBrush dark;

    /// `calm`: his name on a quiet tag, in the colours of the calm look.
    public ChefStage(double hue = Chef3D.ChefHue, string name = "Chef", CalmTone? calm = null)
    {
        figure = new(156, hue, 1.5);
        var accent = calm is null ? Look.AccentFor(hue) : CalmTone.Of(hue, calm.Dark);
        (Width, Height) = (Side, Side);
        dark = new RadialGradientBrush { GradientStops = { new(Color.FromArgb(150, 0, 0, 0), 0), new(Color.FromArgb(70, 0, 0, 0), 0.55), new(Color.FromArgb(0, 0, 0, 0), 1) } };
        shadow = new() { Width = 78, Height = 34, Fill = dark, RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new TransformGroup { Children = { shadowSize, shadowMove } } };
        tag = new Border
        {
            Background = new LinearGradientBrush(Look.Lighter(accent), accent, 90), BorderBrush = Brushes.White, BorderThickness = new(1.8), CornerRadius = new(13), Padding = new(11, 2, 11, 3),
            Child = new TextBlock { Text = name, FontWeight = FontWeights.Bold, FontSize = 14, Foreground = Look.Brush(Look.Ink) }, RenderTransform = tagRise,
        };
        if (calm is not null) { tag = CalmMark.NameTag(name, calm); tag.RenderTransform = tagRise; }
        var aim = new System.Windows.Shapes.Ellipse { Width = 13, Height = 13, Fill = Look.Brush(accent), Stroke = Brushes.White, StrokeThickness = 2.4 };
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
