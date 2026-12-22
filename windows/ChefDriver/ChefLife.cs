using System.Numerics;

namespace ChefDriver;

/// What Chef feels, from what the agent is doing.
internal enum Mood { Happy, Thinking, Focused, Asking, Proud, Sorry, Talking }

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
        Mood.Talking => new(1.06, 1, 0.95, 1, -3, 0.08, -5, 0, 0, 0, 0, 0, 0, 0.85, 0, 0, 0),
        Mood.Sorry => new(1.04, 1.12, 0.42, 1, -17, 0.03, -24, 0, 0, -0.65, 0, 0, 0, 0, 0, 1, 0),
        _ => new(1, 1, 0.84, 1, -3, 0.02, -5, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0),
    };

    private static double Mix(double a, double b, double k) => a + (b - a) * k;

    public Face Towards(Face b, double k) => new(Mix(Eyes, b.Eyes, k), Mix(Pupils, b.Pupils, k), Mix(UpperLid, b.UpperLid, k), Mix(LowerLid, b.LowerLid, k), Mix(LidTilt, b.LidTilt, k),
        Mix(BrowLift, b.BrowLift, k), Mix(BrowTilt, b.BrowTilt, k), Mix(BrowSkew, b.BrowSkew, k), Mix(LookX, b.LookX, k), Mix(LookY, b.LookY, k), Mix(Smile, b.Smile, k), Mix(Smirk, b.Smirk, k),
        Mix(Line, b.Line, k), Mix(Round, b.Round, k), Mix(Grin, b.Grin, k), Mix(Frown, b.Frown, k), Mix(Arcs, b.Arcs, k));
}

/// What moves by itself: the face easing from one mood to the next, blinking, and everything soft. The fur is a
/// chain: the middle of each hair follows the body, the tips follow the middle, so a movement runs outwards as a wave
/// and swings out slowly. The body itself wobbles a little, like jelly.
/// Kept the same as ChefLife in Sources/ChefDriver/UI/ChefLife.swift.
internal sealed class ChefLife
{
    /// A value on a spring.
    public struct Spring
    {
        public Vector3 At, Speed;
        public void Step(Vector3 goal, float stiffness, float damping, float h)
        {
            Speed += ((goal - At) * stiffness - Speed * damping) * h;
            At += Speed * h;
        }
        public readonly bool IsStill(float size) => At.Length() < size && Speed.Length() < size * 5;
    }

    public Mood Mood { get; private set; } = Mood.Happy;
    public Face Face { get; private set; } = Face.Of(Mood.Happy);
    /// How far the middles and the tips of the hairs are from where they rest.
    public Spring Middle, Tips;
    /// How far they lag behind a turn, in degrees around x, y and z.
    public Spring MiddleTwist, TipTwist;
    /// The body's own wobble: x leans it, y stretches it.
    public Spring Jelly;
    public double Clock { get; private set; }
    /// How ruffled the fur is, 0 to 1: small ripples run through it while it settles.
    public double Ruffle { get; private set; }

    private readonly Random random = new();
    private Vector3 lastSpeed;
    private Pose last = Pose.Rest;
    private double moodAge = 100, nextBlink = 1.5;

    /// The mood that goes with what the engine reports; null keeps the present one.
    public static Mood? For(string? phase) => phase switch { "starting" or "thinking" => Mood.Thinking, "acting" => Mood.Focused, "confirming" => Mood.Asking, "error" => Mood.Sorry, "paused" => Mood.Happy, _ => null };

    public void Feel(Mood mood)
    {
        if (mood == Mood) return;
        Mood = mood;
        moodAge = 0;
    }

    /// Still enough that no frame needs drawing until the next blink or mood.
    public bool AtRest => Mood != Mood.Talking && moodAge > 0.7 && Middle.IsStill(0.02f) && Tips.IsStill(0.025f) && MiddleTwist.IsStill(0.4f) && TipTwist.IsStill(0.6f) && Jelly.IsStill(0.006f) && !WantsBlink;
    public bool WantsBlink => Clock >= nextBlink;
    /// 0 open, 1 shut.
    public double Blink => Clock < nextBlink ? 0 : Math.Sin(Math.PI * Math.Clamp((Clock - nextBlink) / 0.16, 0, 1));

    /// Time that passed without a frame.
    public void Skip(double dt) => Clock += dt;

    /// `speedX` and `speedY`: how fast he crosses the screen, in points a second, y down.
    public void Advance(double dt, Pose pose, double speedX = 0, double speedY = 0)
    {
        Clock += dt;
        moodAge += dt;
        // The mouth opens and closes while he talks.
        var mouthShut = Mood == Mood.Talking && Math.Sin(Clock * 15) + 0.5 * Math.Sin(Clock * 9.3) < 0;
        Face = Face.Towards(Face.Of(mouthShut ? Mood.Happy : Mood), 1 - Math.Exp(-dt * (Mood == Mood.Talking ? 26 : 13)));
        if (Clock > nextBlink + 0.16) nextBlink = Clock + 2.2 + random.NextDouble() * 3.4;

        // Small steps keep the springs steady when a frame comes late.
        var steps = Math.Max(1, (int)Math.Ceiling(Math.Min(dt, 0.1) / 0.006));
        var h = (float)(Math.Min(dt, 0.1) / steps);
        var rate = (float)(1 / Math.Max(dt, 0.001));
        var turned = new Vector3((float)(pose.Pitch - last.Pitch), (float)(pose.Yaw - last.Yaw), (float)(pose.Roll - last.Roll)) * rate;
        var bounce = (float)(pose.Squash - last.Squash) * rate;
        last = pose;
        var wind = new Vector3(-(float)speedX, (float)speedY, 0);
        var push = Limit((wind - lastSpeed) * 0.00012f, 0.2f);
        lastSpeed = wind;
        var breeze = new Vector3((float)(Math.Sin(Clock * 1.3) + 0.4 * Math.Sin(Clock * 2.9)), (float)(0.35 * Math.Sin(Clock * 1.9)), 0) * 0.012f;
        var pull = Limit(wind * 0.00022f + new Vector3(0, bounce * 0.03f, 0), 0.27f) + breeze;
        var drag = Limit(turned * -0.08f, 15);
        var wobble = Limit(new Vector3(wind.X * 0.00005f, bounce * 0.01f, 0), 0.09f);
        Jelly.Speed += push * 6;
        for (var i = 0; i < steps; i++)
        {
            Middle.Step(pull, 130, 10, h);
            Tips.Step(Middle.At * 1.15f, 62, 4.6f, h);
            MiddleTwist.Step(drag, 130, 10, h);
            TipTwist.Step(MiddleTwist.At * 1.1f, 62, 4.6f, h);
            Jelly.Step(wobble, 210, 7, h);
        }
        var stir = Math.Min(1, Tips.Speed.Length() * 0.9 + TipTwist.Speed.Length() * 0.006);
        Ruffle += (stir - Ruffle) * (1 - Math.Exp(-dt * (stir > Ruffle ? 14 : 2.2)));
    }

    private static Vector3 Limit(Vector3 v, float most) => v.Length() > most ? v * (most / v.Length()) : v;
}
