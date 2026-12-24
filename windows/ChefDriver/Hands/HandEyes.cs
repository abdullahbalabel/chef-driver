using System.Text.Json.Nodes;

namespace ChefDriver;

/// What a hand did, in HandCore's words (`HandLine.words` in Swift): a name, and places as parts of the screen.
internal readonly record struct HandEvent(string Name, double A = 0, double B = 0, double C = 0, double D = 0);

/// What one picture showed. Only these numbers leave the thread of the camera.
internal sealed class HandSight
{
    public (double x, double y)?[]? Hand { get; init; }
    public string Shape { get; init; } = "other";
    public bool IsArmed { get; init; }
    public double Progress { get; init; }
    /// What is being held for a moment: point, palm, lips, thumbUp, thumbDown, ear, two, grab, maximize or minimize.
    public string Holding { get; init; } = "";
    public double Width { get; init; }
    public List<HandEvent> Events { get; init; } = [];
    /// Where the ring is drawn, in points of the screen.
    public (double x, double y)? Ring { get; init; }
    public bool? Nod { get; init; }
    /// He is back, after so many seconds.
    public double? Back { get; init; }

    public static HandSight Read(JsonObject said, double width)
    {
        double Number(JsonNode? n) => n is null ? 0 : (double)n;
        return new()
        {
            Hand = said["hand"] is JsonArray hand ? [.. hand.Select(p => p is JsonArray s ? ((double, double)?)(Number(s[0]), Number(s[1])) : null)] : null,
            Shape = (string?)said["shape"] ?? "other", IsArmed = (bool?)said["armed"] == true, Progress = Number(said["progress"]), Holding = (string?)said["holding"] ?? "", Width = width,
            Events = Events_(said), Ring = said["ring"] is JsonArray ring ? (Number(ring[0]), Number(ring[1])) : null, Nod = (bool?)said["nod"], Back = (double?)said["back"],
        };
    }

    internal static List<HandEvent> Events_(JsonObject said) => said["events"] is not JsonArray all ? [] : [.. all.Select(e =>
    {
        var one = e!.AsArray();
        double At(int i) => i < one.Count ? (double)one[i]! : 0;
        return new HandEvent((string)one[0]!, At(1), At(2), At(3), At(4));
    })];
}

/// The camera, the models and HandCore, one after the other for every picture. Everything here happens on the camera's thread; what was seen goes out
/// as numbers.
internal sealed class HandEyes(HandLine line)
{
    /// In the thread of the camera.
    public Action<HandSight> Saw { get; set; } = _ => { };
    /// A small picture for the page, as in a mirror: its width, height and points. Only while somebody looks at it.
    public Action<int, int, byte[]> Showed { get; set; } = (_, _, _) => { };
    public Action Ended { get; set; } = () => { };
    public Func<IHandCamera> Camera { get; init; } = () => new HandCamera();
    /// The keyboard or the mouse is used right now.
    public Func<bool> IsBusy { get; init; } = () => false;
    /// Where the fingers were, in numbers, when that is wanted (`HandTrace`).
    public Func<HandTrace?> Trace { get; init; } = () => null;

    /// While he practises, the keyboard and mouse don't make the hand count for nothing.
    public volatile bool Practises;
    /// There is a question that can be answered with the head.
    public volatile bool AsksHead;
    /// Chef does something that a palm would stop.
    public volatile bool StopsFirst;
    public volatile bool IsWatched;
    /// Whether he left and came back counts.
    public volatile bool LooksWhoIsThere;

    /// Held while a picture is looked at. Never waited for on the thread of the windows.
    private readonly Lock gate = new();
    private IHandCamera? camera;
    /// The camera before this one goes off, and what was seen is forgotten. The next one waits for that.
    private Task ending = Task.CompletedTask;
    private HandModels? models;
    private HandLooker? looker;
    private HandTrace? trace;
    private bool wantsFace;
    private double looked = -9, handSeen = -9, showed = -9;

    /// Turns the camera on. Ends early, without one, when `Stop` came in between.
    public async Task Start()
    {
        Stop();
        var mine = Camera();
        Volatile.Write(ref camera, mine);
        mine.Took = (frame, at) => { if (IsStill(mine)) Take(mine, frame, at); };
        mine.Ended = () => { if (IsStill(mine)) Ended(); };
        try
        {
            await ending;
            if (!IsStill(mine)) { mine.Dispose(); return; }
            // The models take a moment, and the camera too: both at once.
            var ready = Task.Run(() => { lock (gate) { if (!IsStill(mine)) return; models ??= new HandModels(); looker ??= new HandLooker(models); looker.Reset(); (looked, handSeen, showed) = (-9, -9, -9); trace = Practises ? null : Trace(); } });
            await mine.Start();
            await ready;
        }
        catch { Interlocked.CompareExchange(ref camera, null, mine); mine.Dispose(); throw; }
        if (!IsStill(mine)) mine.Dispose();
    }
    private bool IsStill(IHandCamera one) => Volatile.Read(ref camera) == one;

    /// Whoever calls this puts everything away himself: no more events come.
    public void Stop()
    {
        var old = Interlocked.Exchange(ref camera, null);
        ending = ending.ContinueWith(_ =>
        {
            try { old?.Dispose(); } catch (Exception) { } // a camera that was pulled out
            lock (gate) { looker?.Reset(); trace?.Dispose(); trace = null; }
        }, TaskScheduler.Default);
        line.Tell("reset");
    }

    /// Gives the memory of the models back. Not on the thread of the windows.
    public void Release() { lock (gate) { models?.Dispose(); (models, looker) = (null, null); } }

    public bool IsAlone => Volatile.Read(ref camera)?.IsAlone == true;

    /// The app ends: the camera is off when this returns, unless it hangs.
    public void End() { Stop(); ending.Wait(3000); Task.Run(Release).Wait(3000); }
    /// Tests.
    internal bool IsOff => ending.IsCompleted;

    private void Take(IHandCamera mine, HandFrame frame, double now)
    {
        if (IsWatched && now - showed >= 1 / 31.0) { showed = now; Show(frame); }
        // Nobody there: a look now and then is enough, and the PC stays cool. A little less than the time between two pictures, which is never even.
        if (now - looked < (now - handSeen < 2 ? 1 / 45.0 : AsksHead ? 1 / 18.0 : 1 / 9.0)) return;
        looked = now;
        lock (gate)
        {
            if (looker is null || !IsStill(mine)) return;
            var seen = looker.Look(frame, now, wantsFace, AsksHead);
            if (seen.Hands.Count > 0) handSeen = now;
            if (!LooksWhoIsThere) seen.There = null;
            var (width, isBusy, stops) = ((double)frame.Width / frame.Height, !Practises && IsBusy(), !Practises && StopsFirst);
            if (line.See(seen, width, isBusy, stops, now, Environment.TickCount64 / 1000.0) is not { } said) { if (line.IsOver) Ended(); return; }
            wantsFace = (bool?)said["wantsFace"] == true;
            var sight = HandSight.Read(said, width);
            trace?.Add(seen, sight, isBusy, stops, now);
            // It was turned off meanwhile: nothing more comes from it.
            if (IsStill(mine)) Saw(sight);
        }
    }

    private void Show(HandFrame frame)
    {
        // About 640 wide, one point of several, and turned like a mirror.
        var step = Math.Max(1, frame.Width / 640);
        int width = frame.Width / step, height = frame.Height / step;
        var small = new byte[width * height * 4];
        for (var y = 0; y < height; y++)
            for (var x = 0; x < width; x++)
            {
                int from = (y * step * frame.Width + (frame.Width - 1 - x * step)) * 4, to = (y * width + x) * 4;
                (small[to], small[to + 1], small[to + 2], small[to + 3]) = (frame.Points[from], frame.Points[from + 1], frame.Points[from + 2], 255);
            }
        Showed(width, height, small);
    }
}
