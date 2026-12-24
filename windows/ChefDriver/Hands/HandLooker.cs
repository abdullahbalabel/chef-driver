namespace ChefDriver;

/// What one picture showed, in numbers. Places are as in a mirror and in heights of the picture, as HandCore wants them.
internal sealed class HandSeen
{
    /// Each hand: 21 places, null for one that is out of the picture.
    public List<(double x, double y)?[]> Hands { get; } = [];
    /// The middle of the mouth, and how wide the face is.
    public (double x, double y, double width)? Face { get; set; }
    /// How the head is turned, in degrees, when that was asked for. `another`: not the face from before; `unsure`: there are two that could be his.
    public (double pitch, double yaw, bool another, bool unsure)? Head { get; set; }
    /// Whether anybody is there, when it was looked.
    public bool? There { get; set; }
}

/// Follows up to two hands from picture to picture, and looks for new ones. A hand that is followed is read where it was a moment before, turned
/// with it: so one that lies flat, or that is seen from its edge, is read as well as one that stands.
internal sealed class HandLooker(HandModels models)
{
    private readonly List<(HandSquare at, Calm calm)> hands = [];
    private int looks;
    private double pairAt = -9, faceAt = -9, headAt = -9, thereAt = -9;
    private (double x, double y, double width) face;
    private (double x, double y, double width)? lastHead;
    private int faceTurn;
    private readonly List<(double x, double y, double width, double at)> ways = [];
    /// Less sure than this, and it is no hand.
    private const double Sure = 0.5;
    /// How far out of the picture a place is still believed, in heights of it: the model knows the rest of the finger.
    internal static double Beyond { get; set; } = 0.12;

    public void Reset() { hands.Clear(); ways.Clear(); (pairAt, faceAt, headAt, thereAt, lastHead, faceTurn) = (-9, -9, -9, -9, null, 0); }

    /// `wantsFace`: it helps to know where the mouth is. `asksHead`: a nod counts now.
    public HandSeen Look(HandFrame frame, double now, bool wantsFace, bool asksHead)
    {
        var seen = new HandSeen();
        looks++;
        var found = new List<((double x, double y)[] spots, Calm calm)>();
        foreach (var hand in hands) { var (spots, sure) = Read(frame, hand.at); if (sure >= Sure && !found.Any(f => IsSame(f.spots, spots))) found.Add((spots, hand.calm)); }
        // New ones: always while there is none, or while there were two a moment ago; otherwise now and then.
        if (found.Count == 0 || found.Count == 1 && (now - pairAt < 1 || looks % 4 == 0))
            // The whole picture, and in turn its left, its right and its middle: there a small hand is large enough.
            foreach (var (square, _) in models.FindPalms(frame).Take(3).Concat(Closer(frame)))
            {
                if (found.Count == 2) break;
                if (found.Any(f => IsIn(f.spots, square))) continue;
                var (spots, sure) = models.Read(frame, square);
                if (sure < Sure || found.Any(f => IsSame(f.spots, spots))) continue;
                // Once more, from what it saw: the second look is the better one.
                var (again, surer) = Read(frame, HandModels.Next(spots));
                if (surer >= Sure) found.Add((again, new Calm()));
            }
        if (found.Count == 2) pairAt = now;
        hands.Clear();
        foreach (var (spots, calm) in found)
        {
            hands.Add((HandModels.Next(spots), calm));
            seen.Hands.Add([.. calm.Take(spots, Size(spots), now).Select(s => Mirror(frame, s) is var p && p.x >= -Beyond && p.x <= (double)frame.Width / frame.Height + Beyond && p.y >= -Beyond && p.y <= 1 + Beyond ? p : ((double x, double y)?)null)]);
        }

        faceTurn = wantsFace ? faceTurn + 1 : 0;
        var looksForThere = now - thereAt > 1;
        if (wantsFace && faceTurn % 3 == 1 || asksHead || looksForThere)
        {
            var faces = models.FindFaces(frame);
            if (faces.Count > 0)
            {
                var one = faces[0];
                // Eyes above, turned with the head: then the whole face is read, also under a finger.
                var tilt = Math.Atan2(one.spots[1].y - one.spots[0].y, one.spots[1].x - one.spots[0].x);
                var (mesh, sure) = models.ReadFace(frame, new(one.x, one.y, Math.Max(one.width, one.height) * 1.5, tilt));
                var mouth = Mirror(frame, sure > 0.5 ? ((mesh[13].x + mesh[14].x) / 2, (mesh[13].y + mesh[14].y) / 2) : ((one.spots[3].x + one.spots[4].x) / 2, (one.spots[3].y + one.spots[4].y) / 2));
                (face, faceAt) = ((mouth.x, mouth.y, one.width / frame.Height), now);
                if (asksHead && sure > 0.5)
                {
                    var middle = Mirror(frame, (one.x, one.y));
                    var width = one.width / frame.Height;
                    var (pitch, yaw) = Turn(mesh);
                    // Somebody who gets up or walks away turns the head, too: it is no answer while the head goes somewhere.
                    ways.RemoveAll(w => now - w.at > 0.8);
                    ways.Add((middle.x, middle.y, width, now));
                    var goes = ways.Any(w => Away((w.x, w.y), middle) > width * 0.55 || Math.Abs(w.width / width - 1) > 0.35);
                    var another = lastHead is not { } last || Away((last.x, last.y), middle) > width * 0.6;
                    (lastHead, headAt) = ((middle.x, middle.y, width), now);
                    seen.Head = (pitch, yaw, another || goes, faces.Count > 1 && faces[1].width > one.width * 0.6);
                }
            }
            // One picture without it is still the same face after it: a nod goes on.
            else if (now - headAt > 0.6) lastHead = null;
            if (looksForThere) (thereAt, seen.There) = (now, faces.Count > 0 || found.Count > 0);
        }
        if (now - faceAt <= 0.6) seen.Face = face;
        return seen;
    }

    /// One look, and for a hand that seems to be closed a second one from further away. The square is as large as the palm wants it, so the finger that
    /// points out of a fist ends near its edge, and is taken for one of the rolled in ones in every other picture. Only a finger that is
    /// clearly straight and alone counts from there: for everything else the closer look is the better one.
    internal static bool LooksTwice { get; set; } = true; // only the measurements turn it off
    private ((double x, double y)[] spots, double sure) Read(HandFrame frame, HandSquare at)
    {
        var (spots, sure) = models.Read(frame, at);
        if (!LooksTwice || sure < Sure || !IsClosed(spots)) return (spots, sure);
        var up = at.Side * 0.1;
        var (wide, surer) = models.Read(frame, new(at.X + up * Math.Sin(at.Turn), at.Y - up * Math.Cos(at.Turn), at.Side * 1.35, at.Turn));
        return surer >= Sure && IsSame(spots, wide) && Points(wide) ? (wide, surer) : (spots, sure);
    }
    private static bool IsClosed((double x, double y)[] s) => Enumerable.Range(2, 4).All(f => Away(s[0], s[f * 4]) < Size(s) * 1.5);
    private static bool Points((double x, double y)[] s)
    {
        var size = Size(s);
        // The finger is straight from its root to its tip, the thumb isn't at it, and the other three are rolled in.
        return Away(s[0], s[8]) > size * 1.6 && Away(s[5], s[8]) > (Away(s[5], s[6]) + Away(s[6], s[7]) + Away(s[7], s[8])) * 0.96 && Away(s[4], s[8]) > size * 0.6
            && Enumerable.Range(3, 3).All(f => Away(s[0], s[f * 4]) < size * 1.35);
    }

    private IEnumerable<(HandSquare, double)> Closer(HandFrame frame)
    {
        // Only asked for when the whole picture had none or one.
        foreach (var one in models.FindPalms(frame, part++ % 3 switch { 0 => 0, 1 => 1, _ => 0.5 }).Take(3)) yield return one;
    }
    private int part;

    private static (double x, double y) Mirror(HandFrame frame, (double x, double y) p) => ((frame.Width - p.x) / frame.Height, p.y / frame.Height);

    private static double Away((double x, double y) a, (double x, double y) b) => Math.Sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
    private static (double x, double y) Palm((double x, double y)[] s) => ((s[0].x + s[5].x + s[17].x) / 3, (s[0].y + s[5].y + s[17].y) / 3);
    private static double Size((double x, double y)[] s) => Math.Max(Away(s[0], s[9]), Away(s[5], s[17]));
    /// Two that were found in the same place are one hand.
    private static bool IsSame((double x, double y)[] a, (double x, double y)[] b) => Away(Palm(a), Palm(b)) < Math.Max(Size(a), Size(b)) * 0.45;
    private static bool IsIn((double x, double y)[] a, HandSquare b) => Away(Palm(a), (b.X, b.Y)) < Math.Max(Size(a), b.Side * 0.35);

    /// What the model says of a hand that rests goes to and fro a little from picture to picture. The slower a place goes, the more it is held;
    /// one that really moves goes at once (the "one euro" filter, with the numbers that MediaPipe itself uses for hands).
    internal sealed class Calm
    {
        private const double Least = 0.05, Opens = 80, Follows = 1;
        private readonly (double x, double y, double vx, double vy)[] held = new (double, double, double, double)[21];
        private double last = -1;
        public (double x, double y)[] Take((double x, double y)[] spots, double size, double now)
        {
            var step = now - last;
            if (last < 0 || step <= 0 || step > 0.5 || size <= 0) { for (var i = 0; i < 21; i++) held[i] = (spots[i].x, spots[i].y, 0, 0); last = now; return spots; }
            last = now;
            double Part(double cutoff) => 1 / (1 + 1 / (2 * Math.PI * cutoff * step));
            var made = new (double, double)[21];
            for (var i = 0; i < 21; i++)
            {
                var (x, y, vx, vy) = held[i];
                var d = Part(Follows);
                (vx, vy) = (vx + ((spots[i].x - x) / size / step - vx) * d, vy + ((spots[i].y - y) / size / step - vy) * d);
                var k = Part(Least + Opens * Math.Sqrt(vx * vx + vy * vy));
                (x, y) = (x + (spots[i].x - x) * k, y + (spots[i].y - y) * k);
                (held[i], made[i]) = ((x, y, vx, vy), (x, y));
            }
            return made;
        }
    }

    /// How the head is turned, in degrees, from where the edges of the face, the forehead and the chin are, near or far.
    internal static (double pitch, double yaw) Turn((double x, double y, double z)[] face)
    {
        double Out((double x, double y, double z) a, (double x, double y, double z) b) => Math.Atan2(b.z - a.z, Math.Sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y))) * 180 / Math.PI;
        // Two lines across and two down: one alone shakes more.
        return ((Out(face[10], face[152]) + Out(face[151], face[200])) / 2, (Out(face[234], face[454]) + Out(face[33], face[263])) / 2);
    }
}
