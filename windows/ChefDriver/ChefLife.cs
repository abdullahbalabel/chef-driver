using System.Windows.Media.Media3D;

namespace ChefDriver;

/// What Chef feels, from what the agent is doing.
internal enum Mood { Happy, Thinking, Focused, Asking, Proud, Sorry }

/// One look of the face. Eyelids: 1 is wide open. Tilts in degrees; positive is stern, negative is sad.
internal readonly record struct Face(double Eyes, double Pupils, double UpperLid, double LowerLid, double LidTilt, double BrowLift, double BrowTilt, double BrowSkew,
    double LookX, double LookY, double Smile, double Smirk, double Line, double Round, double Grin, double Frown, double Arcs)
{
    public static Face Of(Mood mood) => mood switch
    {
        Mood.Thinking => new(1, 1, 0.6, 1, 0, 0.05, 2, 0.11, 0.75, 0.95, 0, 1, 0, 0, 0, 0, 0),
        Mood.Focused => new(1, 1, 0.44, 0.6, 7, -0.05, 11, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0),
        Mood.Asking => new(1.2, 0.85, 1, 1, 0, 0.15, -6, 0, 0, 0.1, 0, 0, 0, 1, 0, 0, 0),
        Mood.Proud => new(1, 1, 1, 1, 0, 0.1, -8, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1),
        Mood.Sorry => new(1.04, 1.12, 0.42, 1, -17, 0.03, -24, 0, 0, -0.65, 0, 0, 0, 0, 0, 1, 0),
        _ => new(1, 1, 0.84, 1, -3, 0.02, -5, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0),
    };

    private static double Mix(double a, double b, double k) => a + (b - a) * k;

    public Face Towards(Face b, double k) => new(Mix(Eyes, b.Eyes, k), Mix(Pupils, b.Pupils, k), Mix(UpperLid, b.UpperLid, k), Mix(LowerLid, b.LowerLid, k), Mix(LidTilt, b.LidTilt, k),
        Mix(BrowLift, b.BrowLift, k), Mix(BrowTilt, b.BrowTilt, k), Mix(BrowSkew, b.BrowSkew, k), Mix(LookX, b.LookX, k), Mix(LookY, b.LookY, k), Mix(Smile, b.Smile, k), Mix(Smirk, b.Smirk, k),
        Mix(Line, b.Line, k), Mix(Round, b.Round, k), Mix(Grin, b.Grin, k), Mix(Frown, b.Frown, k), Mix(Arcs, b.Arcs, k));
}

/// What moves by itself: the face easing from one mood to the next, blinking, and the fur, whose tips trail behind
/// every movement and swing back. Kept the same as ChefLife in Sources/ChefDriver/UI/ChefLife.swift.
internal sealed class ChefLife
{
    public Mood Mood { get; private set; } = Mood.Happy;
    public Face Face { get; private set; } = Face.Of(Mood.Happy);
    /// Where the tips of the fur are, against where they rest.
    public Vector3D Sway { get; private set; }
    /// How far the tips lag behind a turn, in degrees around x, y and z.
    public Vector3D Twist { get; private set; }

    private readonly Random random = new(11);
    private Vector3D swaySpeed, twistSpeed;
    private Pose last = Pose.Rest;
    private double clock, moodAge = 100, nextBlink = 1.5;

    /// The mood that goes with what the engine reports; null keeps the present one.
    public static Mood? For(string? phase) => phase switch { "starting" or "thinking" => Mood.Thinking, "acting" => Mood.Focused, "confirming" => Mood.Asking, "error" => Mood.Sorry, "paused" => Mood.Happy, _ => null };

    public void Feel(Mood mood)
    {
        if (mood == Mood) return;
        Mood = mood;
        moodAge = 0;
    }

    /// Still enough that no frame needs drawing until the next blink or mood.
    public bool AtRest => moodAge > 0.7 && Sway.Length < 0.004 && swaySpeed.Length < 0.01 && Twist.Length < 0.4 && twistSpeed.Length < 1 && clock < nextBlink;
    public bool WantsBlink => clock >= nextBlink;

    /// `speedX` and `speedY`: how fast he crosses the screen, in points a second, y down.
    public void Advance(double dt, Pose pose, double speedX = 0, double speedY = 0)
    {
        clock += dt;
        moodAge += dt;
        Face = Face.Towards(Face.Of(Mood), 1 - Math.Exp(-dt * 13));
        if (clock > nextBlink + 0.16) nextBlink = clock + 2.2 + random.NextDouble() * 3.4;

        // Small steps keep the springs steady when a frame comes late.
        var steps = Math.Max(1, (int)Math.Ceiling(dt / 0.008));
        var h = Math.Min(dt, 0.1) / steps;
        var turned = new Vector3D(pose.Pitch - last.Pitch, pose.Yaw - last.Yaw, pose.Roll - last.Roll) / Math.Max(dt, 0.001);
        var bounce = (pose.Squash - last.Squash) / Math.Max(dt, 0.001);
        last = pose;
        var breeze = new Vector3D(Math.Sin(clock * 1.7) + 0.5 * Math.Sin(clock * 3.1), 0.4 * Math.Sin(clock * 2.3), 0) * 0.012;
        var pull = Limit(new Vector3D(-speedX, speedY, 0) * 0.00028 + new Vector3D(0, bounce * 0.035, 0), 0.34) + breeze;
        var drag = Limit(turned * -0.13, 34);
        for (var i = 0; i < steps; i++)
        {
            swaySpeed += ((pull - Sway) * 190 - swaySpeed * 9) * h;
            Sway += swaySpeed * h;
            twistSpeed += ((drag - Twist) * 170 - twistSpeed * 8) * h;
            Twist += twistSpeed * h;
        }
    }

    /// 0 open, 1 shut.
    public double Blink => clock < nextBlink ? 0 : Math.Sin(Math.PI * Math.Clamp((clock - nextBlink) / 0.16, 0, 1));

    private static Vector3D Limit(Vector3D v, double most) => v.Length > most ? v * (most / v.Length) : v;
}
