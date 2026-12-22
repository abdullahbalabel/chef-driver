using System.Numerics;

namespace ChefDriver;

/// Chef's body, hair and face as triangles. The same shapes as in Sources/ChefDriver/UI/Chef3D.swift.
internal static class ChefShapes
{
    // Body

    /// A plump rounded triangle, wide on the left and coming to a soft point on the right.
    private static Vector3 Surface(double u, double v)
    {
        double around = u * 2 * Math.PI, up = (v - 0.5) * Math.PI;
        // Radius of a triangle with corners at 0°, 120° and 240°, softened towards a circle.
        var turn = (around + Math.PI / 3 + 2 * Math.PI) % (2 * Math.PI / 3);
        var triangle = 0.62 / Math.Cos(Math.PI / 3 - Math.Abs(turn - Math.PI / 3));
        var radius = 1.02 / Math.Pow(Math.Pow(1 / triangle, 7) + 1, 1.0 / 7);
        var ring = Math.Pow(Math.Max(0, Math.Cos(up)), 0.62) * radius;
        return new((float)(Math.Cos(around) * ring + 0.02), (float)(Math.Sin(around) * ring), (float)((Math.Sin(up) < 0 ? -1 : 1) * Math.Pow(Math.Abs(Math.Sin(up)), 0.85) * 0.5));
    }

    /// How long the fur is at a point: short around the face, with a tuft at the top corner.
    private static double Length(Vector3 p)
    {
        var face = 1.0;
        if (p.Z > 0)
        {
            var t = Math.Clamp((Math.Sqrt(Math.Pow((p.X + 0.08) / 1.2, 2) + Math.Pow((p.Y - 0.22) / 1.05, 2)) - 0.36) / 0.36, 0, 1);
            face = t * t * (3 - 2 * t);
        }
        var tuft = Math.Exp(-(Math.Pow(p.X + 0.45, 2) + Math.Pow(p.Y - 0.85, 2)) / 0.09);
        return 0.16 + 0.84 * face + 0.55 * tuft;
    }

    /// One row of nine numbers per point: root, direction, length and place in the coat. The shader grows the layers.
    public static (float[] points, ushort[] order) Hair()
    {
        const int columns = 60, rows = 26;
        const double e = 0.004;
        var points = new List<float>();
        for (var j = 0; j <= rows; j++)
            for (var i = 0; i <= columns; i++)
            {
                double u = (double)i / columns, v = Math.Clamp((double)j / rows, 0.00001, 0.99999);
                var n = Vector3.Cross(Surface(u + e, v) - Surface(u - e, v), Surface(u, Math.Min(0.999, v + e)) - Surface(u, Math.Max(0.001, v - e)));
                n = Math.Abs(v - 0.5) > 0.45 ? new(0, 0, v > 0.5 ? 1 : -1) : Vector3.Normalize(n);
                var root = Surface(u, v);
                points.AddRange([root.X, root.Y, root.Z, n.X, n.Y, n.Z, (float)Length(root), root.X * 0.75f + (n.Z > 0 ? 0 : 0.37f), root.Y * 0.75f]);
            }
        return ([.. points], Grid(rows, columns));
    }

    private static ushort[] Grid(int rows, int columns, bool reversed = false)
    {
        var order = new List<ushort>();
        for (var j = 0; j < rows; j++)
            for (var i = 0; i < columns; i++)
            {
                int a = j * (columns + 1) + i, c = a + columns + 1;
                int[] quad = [a, a + 1, c + 1, a, c + 1, c];
                foreach (var n in reversed ? quad.Reverse() : quad) order.Add((ushort)n);
            }
        return [.. order];
    }

    // Coat

    private struct SplitMix(ulong state)
    {
        public double Next()
        {
            state += 0x9E37_79B9_7F4A_7C15;
            var z = state;
            z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9;
            z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EB;
            return ((z ^ (z >> 31)) >> 11) / (double)(1UL << 53);
        }
    }

    /// A hair is a soft round dot that gets thinner and paler on every layer up to its end. Two bytes per dot:
    /// brightness times cover, and cover.
    public static (int side, byte[][] layers) Coat(int shells, int solidShells)
    {
        const int hairs = 104, dot = 4, side = hairs * dot;
        var random = new SplitMix(7);
        // Gentle patches of light and length, without edges between them.
        double[] Patches(int cells)
        {
            var grid = new double[cells * cells];
            for (var i = 0; i < grid.Length; i++) grid[i] = random.Next();
            var made = new double[hairs * hairs];
            for (var at = 0; at < made.Length; at++)
            {
                double x = (double)(at % hairs) * cells / hairs, y = (double)(at / hairs) * cells / hairs, fx = x - Math.Floor(x), fy = y - Math.Floor(y);
                double sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy);
                double G(int i, int j) => grid[((int)y + j) % cells * cells + ((int)x + i) % cells];
                made[at] = (G(0, 0) * (1 - sx) + G(1, 0) * sx) * (1 - sy) + (G(0, 1) * (1 - sx) + G(1, 1) * sx) * sy;
            }
            return made;
        }
        double[] longer = Patches(9), lighter = Patches(13);
        var coat = new (double x, double y, double end, double light)[hairs * hairs];
        for (var at = 0; at < coat.Length; at++)
        {
            double x = 0.3 + 0.4 * random.Next(), y = 0.3 + 0.4 * random.Next();
            var end = (0.72 + 0.28 * longer[at]) * (0.7 + 0.32 * random.Next());
            coat[at] = (x, y, end, (0.88 + 0.2 * lighter[at]) * (0.93 + 0.14 * random.Next()));
        }
        var layers = new byte[shells][];
        Parallel.For(0, shells, layer =>
        {
            var height = (double)(layer + 1) / shells;
            var pixels = layers[layer] = new byte[side * side * 2];
            for (var y = 0; y < side; y++)
                for (var x = 0; x < side; x++)
                {
                    var hair = coat[y / dot * hairs + x / dot];
                    var left = (hair.end - height) / hair.end;
                    if (left <= 0) continue;
                    double dx = (x % dot + 0.5) / dot - hair.x, dy = (y % dot + 0.5) / dot - hair.y;
                    var radius = 0.2 + 0.36 * Math.Sqrt(left);
                    var dense = layer < solidShells ? 1 : 0.4 + 0.6 * Math.Min(1, left * 2);
                    var alpha = Math.Clamp((radius - Math.Sqrt(dx * dx + dy * dy)) * 5, 0, 1) * dense;
                    if (alpha <= 0) continue;
                    var at = (y * side + x) * 2;
                    pixels[at] = (byte)(Math.Clamp((0.46 + 0.62 * height) * hair.light, 0, 1) * alpha * 255);
                    pixels[at + 1] = (byte)(alpha * 255);
                }
        });
        return (side, layers);
    }

    // Face

    private static readonly List<Func<(float[], ushort[])>> makers = [];
    private static int Add(Func<(float[], ushort[])> make) { makers.Add(make); return makers.Count - 1; }

    /// `half`: -1 keeps the lower half and closes it with a flat top, 1 keeps the upper half.
    private static int Ball(double rx, double ry, double rz, int half = 0) => Add(() =>
    {
        const int columns = 24, rows = 14;
        var points = new List<float>();
        for (var j = 0; j <= rows; j++)
            for (var i = 0; i <= columns; i++)
            {
                double a = i * 2 * Math.PI / columns, b = (j / (double)rows - 0.5) * Math.PI;
                double x = Math.Cos(a) * Math.Cos(b), y = Math.Sin(b), z = -Math.Sin(a) * Math.Cos(b);
                var cut = half < 0 && y > 0 || half > 0 && y < 0; // closed with a flat side
                var n = cut ? new Vector3(0, -half, 0) : Vector3.Normalize(new((float)(x / rx), (float)(y / ry), (float)(z / rz)));
                points.AddRange([(float)(x * rx), cut ? 0 : (float)(y * ry), (float)(z * rz), n.X, n.Y, n.Z]);
            }
        return ([.. points], Grid(rows, columns));
    });

    /// A round stroke along a flat curve: `bow` above 0 arches up, below 0 hangs down. Lit from its inside, so it stays dark.
    private static int Stroke(double width, double bow, double thick) => Add(() =>
    {
        const int steps = 18, around = 10;
        var points = new List<float>();
        for (var i = 0; i <= steps; i++)
        {
            double t = (double)i / steps * 2 - 1, length = Math.Sqrt(width * width / 4 + 4 * bow * bow * t * t);
            double sideX = 2 * bow * t / length, sideY = width / 2 / length, radius = thick * Math.Sqrt(Math.Max(0, 1 - Math.Pow(t, 6)));
            for (var j = 0; j <= around; j++)
            {
                var a = j * 2 * Math.PI / around;
                double x = sideX * Math.Cos(a), y = sideY * Math.Cos(a), z = Math.Sin(a);
                points.AddRange([(float)(t * width / 2 + x * radius), (float)(bow * (1 - t * t) + y * radius), (float)(z * radius), (float)-x, (float)-y, (float)-z]);
            }
        }
        return ([.. points], Grid(steps, around, reversed: true));
    });

    public static (float[] points, ushort[] order) Mesh(int id) => makers[id]();

    public static readonly int EyeBall = Ball(0.195, 0.195, 0.125), Pupil = Ball(0.1, 0.1, 0.05), Shine = Ball(0.026, 0.026, 0.02),
        UpperLid = Ball(0.212, 0.212, 0.212, 1), LowerLid = Ball(0.212, 0.212, 0.212, -1), HappyEye = Stroke(0.34, 0.15, 0.042), Brow = Stroke(0.33, 0.045, 0.045),
        Smile = Ball(0.21, 0.19, 0.09, -1), SmileTongue = Ball(0.12, 0.07, 0.05, -1),
        Grin = Ball(0.29, 0.31, 0.1, -1), Teeth = Ball(0.25, 0.06, 0.06, -1), GrinTongue = Ball(0.16, 0.1, 0.05, -1),
        Smirk = Stroke(0.2, -0.035, 0.036), Line = Stroke(0.25, -0.03, 0.036), Round = Ball(0.1, 0.125, 0.08), RoundTongue = Ball(0.06, 0.045, 0.04), Frown = Stroke(0.29, 0.09, 0.038);
}
