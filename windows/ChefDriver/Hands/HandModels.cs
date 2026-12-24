using System.IO;
using Microsoft.ML.OnnxRuntime;
using Microsoft.ML.OnnxRuntime.Tensors;

namespace ChefDriver;

/// One picture of the camera, in memory: four bytes a point (blue, green, red, nothing), from the upper left. It is looked at and dropped.
internal sealed class HandFrame(int width, int height, byte[] points)
{
    public int Width => width;
    public int Height => height;
    public byte[] Points => points;
}

/// Where the models look: a square of the picture, turned. In points of the picture.
internal readonly record struct HandSquare(double X, double Y, double Side, double Turn);

/// The models that find a palm, the 21 places of a hand and a face. They run on the processor of this PC (ONNX Runtime): nothing is sent, and
/// the graphics card stays free. Where they come from and under which licence: Hands/models/CREDITS.txt.
internal sealed class HandModels : IDisposable
{
    public static string Folder { get; set; } = Path.Combine(AppContext.BaseDirectory, "Hands", "models");
    private static readonly string[] files = ["palm.onnx", "hand.onnx", "face.onnx", "mesh.onnx"];
    public static bool AreHere => files.All(f => File.Exists(Path.Combine(Folder, f)));

    private readonly InferenceSession palm, hand, face, mesh;
    private readonly float[] palmIn = new float[Palm * Palm * 3], handIn = new float[Side * Side * 3], meshIn = new float[Mesh * Mesh * 3];
    private const int Palm = 192, Side = 224, Mesh = 256;

    public HandModels()
    {
        using var options = new SessionOptions { GraphOptimizationLevel = GraphOptimizationLevel.ORT_ENABLE_ALL, IntraOpNumThreads = Math.Clamp(Environment.ProcessorCount / 4, 1, 4), ExecutionMode = ExecutionMode.ORT_SEQUENTIAL };
        // Threads that wait in a loop for the next picture would keep the processor hot.
        options.AddSessionConfigEntry("session.intra_op.allow_spinning", "0");
        InferenceSession Open(string name) => new(Path.Combine(Folder, name), options);
        (palm, hand, face, mesh) = (Open(files[0]), Open(files[1]), Open(files[2]), Open(files[3]));
    }

    public void Dispose() { palm.Dispose(); hand.Dispose(); face.Dispose(); mesh.Dispose(); }

    // Palms

    /// The small squares a palm is looked for in: 24 by 24 with two each, and 12 by 12 with six.
    private static readonly (float x, float y)[] anchors = [.. Anchors()];
    private static IEnumerable<(float, float)> Anchors()
    {
        foreach (var (count, each) in new[] { (24, 2), (12, 6) })
            for (var y = 0; y < count; y++) for (var x = 0; x < count; x++) for (var i = 0; i < each; i++) yield return ((x + 0.5f) / count, (y + 0.5f) / count);
    }

    /// Palms at any angle, the surest first: the square that has the whole hand in it. `part`: null for the whole picture, or 0 to 1 for a square
    /// of its height, from its left to its right: a small hand is larger in there.
    public List<(HandSquare square, double sure)> FindPalms(HandFrame frame, double? part = null, double least = 0.4)
    {
        // The whole picture has bars above and below.
        var scale = (double)Palm / (part is null ? Math.Max(frame.Width, frame.Height) : Math.Min(frame.Width, frame.Height));
        double left = part is { } at ? -(frame.Width * scale - Palm) * at : (Palm - frame.Width * scale) / 2, top = (Palm - frame.Height * scale) / 2;
        Shrink(frame, palmIn, Palm, scale, left, top);
        using var results = palm.Run([NamedOnnxValue.CreateFromTensor(palm.InputNames[0], new DenseTensor<float>(palmIn, [1, Palm, Palm, 3]))]);
        var boxes = Values(results[0]);
        var scores = Values(results[1]);
        if (boxes.Length < scores.Length) (boxes, scores) = (scores, boxes);
        var found = new List<(double sure, double[] v)>();
        for (var i = 0; i < anchors.Length; i++)
        {
            var sure = 1 / (1 + Math.Exp(-Math.Clamp(scores.Span[i], -100, 100)));
            if (sure < least) continue;
            var raw = boxes.Span.Slice(i * 18, 18);
            // Middle, width and height, then seven places of the palm.
            var v = new double[18];
            for (var k = 0; k < 18; k++) v[k] = raw[k] / Palm + (k is 2 or 3 ? 0 : k % 2 == 0 ? anchors[i].x : anchors[i].y);
            found.Add((sure, v));
        }
        found.Sort((a, b) => b.sure.CompareTo(a.sure));
        var all = new List<(HandSquare, double)>();
        // Those that lie over each other are one palm: their middle, each as much as it is sure.
        while (found.Count > 0)
        {
            var best = found[0];
            var same = found.Where(f => Overlap(f.v, best.v) > 0.3).ToList();
            found.RemoveAll(f => same.Contains(f) || f == best);
            var sum = same.Sum(s => s.sure);
            var v = new double[18];
            foreach (var one in same) for (var k = 0; k < 18; k++) v[k] += one.v[k] * one.sure / sum;
            for (var k = 0; k < 18; k++) v[k] = k is 2 or 3 ? v[k] * Palm / scale : k % 2 == 0 ? (v[k] * Palm - left) / scale : (v[k] * Palm - top) / scale;
            // From the wrist to the knuckle of the middle finger is up.
            var turn = Math.PI / 2 - Math.Atan2(-(v[9] - v[5]), v[8] - v[4]);
            var longer = Math.Max(v[2], v[3]);
            // The fingers are above the palm.
            all.Add((new(v[0] + v[3] * 0.5 * Math.Sin(turn), v[1] - v[3] * 0.5 * Math.Cos(turn), longer * 2.6, turn), best.sure));
        }
        return all;
    }

    private static double Overlap(double[] a, double[] b)
    {
        double w = Math.Min(a[0] + a[2] / 2, b[0] + b[2] / 2) - Math.Max(a[0] - a[2] / 2, b[0] - b[2] / 2), h = Math.Min(a[1] + a[3] / 2, b[1] + b[3] / 2) - Math.Max(a[1] - a[3] / 2, b[1] - b[3] / 2);
        return w <= 0 || h <= 0 ? 0 : w * h / (a[2] * a[3] + b[2] * b[3] - w * h);
    }

    // The places of a hand

    /// The 21 places in points of the picture, and how sure it is that there is a hand at all.
    public ((double x, double y)[] spots, double sure) Read(HandFrame frame, HandSquare at)
    {
        Cut(frame, at, handIn, Side);
        using var results = hand.Run([NamedOnnxValue.CreateFromTensor(hand.InputNames[0], new DenseTensor<float>(handIn, [1, Side, Side, 3]))]);
        var raw = Values(results.First(r => r.Name == "Identity")).Span;
        var sure = Values(results.First(r => r.Name == "Identity_1")).Span[0];
        var spots = new (double, double)[21];
        double c = Math.Cos(at.Turn) * at.Side, s = Math.Sin(at.Turn) * at.Side;
        for (var i = 0; i < 21; i++)
        {
            double x = raw[i * 3] / Side - 0.5, y = raw[i * 3 + 1] / Side - 0.5;
            spots[i] = (at.X + x * c - y * s, at.Y + x * s + y * c);
        }
        return (spots, sure);
    }

    private static readonly int[] palmOnly = [0, 1, 2, 3, 5, 6, 9, 10, 13, 14, 17, 18];

    /// Where the hand is looked for in the next picture.
    public static HandSquare Next((double x, double y)[] spots)
    {
        double x = ((spots[5].x + spots[13].x) / 2 + spots[9].x) / 2, y = ((spots[5].y + spots[13].y) / 2 + spots[9].y) / 2;
        var turn = Math.PI / 2 - Math.Atan2(-(y - spots[0].y), x - spots[0].x);
        double c = Math.Cos(turn), s = Math.Sin(turn), left = 1e9, right = -1e9, top = 1e9, bottom = -1e9;
        foreach (var i in palmOnly)
        {
            double a = spots[i].x * c + spots[i].y * s, b = -spots[i].x * s + spots[i].y * c;
            (left, right, top, bottom) = (Math.Min(left, a), Math.Max(right, a), Math.Min(top, b), Math.Max(bottom, b));
        }
        double u = (left + right) / 2, v = (top + bottom) / 2 - 0.1 * (bottom - top);
        return new(u * c - v * s, u * s + v * c, Math.Max(right - left, bottom - top) * 2, turn);
    }

    // The face

    /// Eyes, nose and the corners of the mouth, in points of the picture; the largest first. `width` and `height`: of the box around it.
    public List<(double x, double y, double width, double height, (double x, double y)[] spots, double sure)> FindFaces(HandFrame frame, double least = 0.6)
    {
        const int wide = 320;
        var scale = (double)wide / frame.Width;
        var high = Math.Max(32, (int)Math.Round(frame.Height * scale / 32) * 32);
        var small = new float[3 * high * wide];
        ShrinkPlanes(frame, small, wide, high, scale);
        using var results = face.Run([NamedOnnxValue.CreateFromTensor(face.InputNames[0], new DenseTensor<float>(small, [1, 3, high, wide]))]);
        ReadOnlyMemory<float> Get(string name) => Values(results.First(r => r.Name == name));
        var found = new List<(double x, double y, double w, double h, (double, double)[] spots, double sure)>();
        foreach (var step in new[] { 8, 16, 32 })
        {
            ReadOnlySpan<float> cls = Get($"cls_{step}").Span, obj = Get($"obj_{step}").Span, box = Get($"bbox_{step}").Span, kps = Get($"kps_{step}").Span;
            var across = wide / step;
            for (var i = 0; i < cls.Length; i++)
            {
                var sure = Math.Sqrt(Math.Clamp(cls[i], 0, 1) * Math.Clamp(obj[i], 0, 1));
                if (sure < least) continue;
                double column = i % across, row = i / across, Of = step / scale;
                double w = Math.Exp(box[i * 4 + 2]) * Of, h = Math.Exp(box[i * 4 + 3]) * Of, x = (column + box[i * 4]) * Of, y = (row + box[i * 4 + 1]) * Of;
                var spots = new (double, double)[5];
                for (var k = 0; k < 5; k++) spots[k] = ((column + kps[i * 10 + k * 2]) * Of, (row + kps[i * 10 + k * 2 + 1]) * Of);
                found.Add((x, y, w, h, spots, sure));
            }
        }
        found.Sort((a, b) => b.sure.CompareTo(a.sure));
        var all = new List<(double x, double y, double w, double h, (double, double)[] spots, double sure)>();
        foreach (var one in found) if (all.All(o => Overlap([o.x, o.y, o.w, o.h], [one.x, one.y, one.w, one.h]) < 0.3)) all.Add(one);
        return [.. all.OrderByDescending(a => a.w)];
    }

    /// 478 places on a face, in points of the picture; the third number is how far away each is, in the same measure. And how sure it is.
    public ((double x, double y, double z)[] spots, double sure) ReadFace(HandFrame frame, HandSquare at)
    {
        Cut(frame, at, meshIn, Mesh);
        using var results = mesh.Run([NamedOnnxValue.CreateFromTensor(mesh.InputNames[0], new DenseTensor<float>(meshIn, [1, Mesh, Mesh, 3]))]);
        var raw = Values(results.First(r => r.Name == "Identity")).Span;
        var sure = Values(results.First(r => r.Name == "Identity_1")).Span[0];
        var spots = new (double, double, double)[raw.Length / 3];
        double c = Math.Cos(at.Turn) * at.Side, s = Math.Sin(at.Turn) * at.Side;
        for (var i = 0; i < spots.Length; i++)
        {
            double x = raw[i * 3] / Mesh - 0.5, y = raw[i * 3 + 1] / Mesh - 0.5;
            spots[i] = (at.X + x * c - y * s, at.Y + x * s + y * c, raw[i * 3 + 2] / Mesh * at.Side);
        }
        return (spots, sure);
    }

    private static ReadOnlyMemory<float> Values(DisposableNamedOnnxValue value) => ((DenseTensor<float>)value.AsTensor<float>()).Buffer;

    // Pictures in the size of a model

    /// The whole picture smaller: every point is the middle of nine in what it covers, or thin fingers would flicker.
    private static void Shrink(HandFrame frame, float[] to, int side, double scale, double left, double top)
    {
        Array.Clear(to);
        var points = frame.Points;
        int width = frame.Width, height = frame.Height;
        Parallel.For(0, side, y =>
        {
            for (var x = 0; x < side; x++)
            {
                int r = 0, g = 0, b = 0, n = 0;
                for (var j = 0; j < 3; j++)
                {
                    var fy = (int)((y - top + (j + 0.5) / 3) / scale);
                    if (y + (j + 0.5) / 3 < top || fy >= height) continue;
                    for (var i = 0; i < 3; i++)
                    {
                        var fx = (int)((x - left + (i + 0.5) / 3) / scale);
                        if (x + (i + 0.5) / 3 < left || fx >= width) continue;
                        var p = (fy * width + fx) * 4;
                        (b, g, r, n) = (b + points[p], g + points[p + 1], r + points[p + 2], n + 1);
                    }
                }
                if (n == 0) continue;
                var at = (y * side + x) * 3;
                var k = 1f / (255f * n);
                (to[at], to[at + 1], to[at + 2]) = (r * k, g * k, b * k);
            }
        });
    }

    /// The same for the face: blue, green and red one after the other, 0 to 255.
    private static void ShrinkPlanes(HandFrame frame, float[] to, int wide, int high, double scale)
    {
        var points = frame.Points;
        int width = frame.Width, height = frame.Height, plane = wide * high;
        Parallel.For(0, high, y =>
        {
            for (var x = 0; x < wide; x++)
            {
                int r = 0, g = 0, b = 0, n = 0;
                for (var j = 0; j < 3; j++)
                {
                    var fy = (int)((y + (j + 0.5) / 3) / scale);
                    if (fy >= height) continue;
                    for (var i = 0; i < 3; i++)
                    {
                        var p = (fy * width + Math.Min(width - 1, (int)((x + (i + 0.5) / 3) / scale))) * 4;
                        (b, g, r, n) = (b + points[p], g + points[p + 1], r + points[p + 2], n + 1);
                    }
                }
                if (n == 0) continue;
                var at = y * wide + x;
                (to[at], to[plane + at], to[2 * plane + at]) = ((float)b / n, (float)g / n, (float)r / n);
            }
        });
    }

    /// A turned square of the picture, upright.
    private static void Cut(HandFrame frame, HandSquare at, float[] to, int side)
    {
        var points = frame.Points;
        int width = frame.Width, height = frame.Height;
        double c = Math.Cos(at.Turn) * at.Side / side, s = Math.Sin(at.Turn) * at.Side / side;
        Parallel.For(0, side, row =>
        {
            for (var column = 0; column < side; column++)
            {
                double x = column + 0.5 - side / 2.0, y = row + 0.5 - side / 2.0;
                double fx = at.X + x * c - y * s - 0.5, fy = at.Y + x * s + y * c - 0.5;
                int left = (int)Math.Floor(fx), top = (int)Math.Floor(fy);
                float kx = (float)(fx - left), ky = (float)(fy - top), r = 0, g = 0, b = 0;
                for (var j = 0; j < 2; j++)
                    for (var i = 0; i < 2; i++)
                    {
                        int px = left + i, py = top + j;
                        if (px < 0 || py < 0 || px >= width || py >= height) continue;
                        var k = (i == 0 ? 1 - kx : kx) * (j == 0 ? 1 - ky : ky);
                        var p = (py * width + px) * 4;
                        b += points[p] * k; g += points[p + 1] * k; r += points[p + 2] * k;
                    }
                var o = (row * side + column) * 3;
                (to[o], to[o + 1], to[o + 2]) = (r / 255f, g / 255f, b / 255f);
            }
        });
    }
}
