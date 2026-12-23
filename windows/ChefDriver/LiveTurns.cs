namespace ChefDriver;

/// Two readings of everything the user says: the ears on this PC, which decide whether it was for Chef and what kind of thing it
/// was, and the live voice, which usually has the words better but comes later, in pieces, or not at all. The words from here are
/// always enough: the live ones only take their place when they are the same thing as a whole. Nothing is lost and nothing is done
/// twice. Times are milliseconds.
internal sealed class LiveTurns
{
    /// How long the local words wait for the live ones; how long what was only heard live waits for silence; how long after local
    /// words the live reading of the same may still come.
    internal const int Patience = 3500, Quiet = 2500, Late = 6000;
    private const int Useful = 10000, Kept = 30000, Remembered = 12000;

    /// `alone`: it may be a wish of its own that the ears here missed.
    private readonly List<(string text, long at, bool alone)> live = [];
    /// What was done, or was no wish, a moment ago.
    private readonly List<(string text, long at)> past = [];
    private (string text, long until)? local;
    private long deafTo;

    public bool Waits => local is not null;

    /// The ears here heard a wish. `heardLive`: the live voice was listening when it was said. Returns it when it can be worked on now.
    public string? Local(string text, long now, bool heardLive)
    {
        if (local is { } before) local = ($"{before.text} {text}", now + Patience);
        else if (!heardLive && !live.Any(l => now - l.at < Useful)) return Take(text, text, now, Late);
        else local = (text, heardLive ? now + Patience : now);
        return Best(now);
    }

    /// The live voice handed something over.
    public string? Live(string text, long now)
    {
        past.RemoveAll(p => now - p.at > Remembered);
        foreach (var (done, _) in past) if (LiveWords.Of(text).Count > 0) text = LiveWords.Without(text, done);
        if (LiveWords.Of(text).Count == 0) return null;
        live.Add((text, now, now >= deafTo));
        if (Best(now) is { } ready) return ready;
        // A part of it, or not as good: the rest may follow at once.
        if (local is { } mine && LiveWords.Share(text, mine.text) >= 0.5) local = (mine.text, Math.Min(mine.until, now + 1500));
        return null;
    }

    /// The live reading of what waits, in one piece or in several.
    private string? Best(long now)
    {
        if (local is not { } mine) return null;
        var known = live.Where(l => now - l.at < Useful).Select(l => l.text).ToList();
        for (var count = known.Count; count > 0; count--)
            for (var from = 0; from + count <= known.Count; from++)
                if (LiveWords.Better(mine.text, string.Join(" ", known.Skip(from).Take(count))) is { } better) return Take(better, mine.text, now, 1500);
        return null;
    }

    private string Take(string text, string heard, long now, int late)
    {
        local = null;
        past.Add((text, now));
        if (heard != text) past.Add((heard, now));
        live.RemoveAll(l => LiveWords.Share(l.text, heard) >= 0.5 || LiveWords.Share(l.text, text) >= 0.5);
        deafTo = Math.Max(deafTo, now + late);
        return text;
    }

    /// What has waited long enough: the local words when no better ones came (`orphan` false), or live ones that the ears here never
    /// heard (`orphan` true). Nothing goes while somebody is still speaking: it may be the rest of the same.
    /// `early`: the user talks on, and wants him to begin meanwhile. The live words would only come once they are done, so the ones from
    /// here count; and as long as they talk, what he has begun with stays known, or the live voice would hand it over once more.
    public (string text, bool orphan)? Due(long now, bool stillSpeaking, bool early = false)
    {
        if (early)
        {
            if (local is { } begun) return (Take(begun.text, begun.text, now, Late), false);
            past.RemoveAll(p => now - p.at > Remembered);
            for (var i = 0; i < past.Count; i++) past[i] = past[i] with { at = now };
            if (past.Count > 0) deafTo = Math.Max(deafTo, now + Patience);
        }
        if (local is { } mine) return now > mine.until && (!stillSpeaking || now > mine.until + Late) ? (Take(mine.text, mine.text, now, Late), false) : null;
        live.RemoveAll(l => now - l.at > (l.alone ? Kept : Useful));
        var left = live.Where(l => l.alone).ToList();
        if (stillSpeaking || left.Count == 0 || now - left[^1].at < Quiet) return null;
        live.Clear();
        var text = string.Join(" ", left.Select(l => l.text));
        past.Add((text, now));
        return (text, true);
    }

    /// It was an order, or not for Chef: what the live voice makes of the same words, now or in a moment, doesn't count. A wish that
    /// still waits for its better words goes on waiting, except when everything is to stop.
    public void Drop(long now, string said = "", bool everything = false)
    {
        if (LiveWords.Of(said).Count > 0) past.Add((said, now));
        // What was stopped before it began is heard live a little later: that is no new wish.
        if (everything && local is { } mine) past.Add((mine.text, now));
        live.RemoveAll(l => everything || LiveWords.Share(l.text, said) >= 0.5);
        for (var i = 0; i < live.Count; i++) if (now - live[i].at < Patience) live[i] = live[i] with { alone = false };
        if (everything) local = null;
        deafTo = Math.Max(deafTo, now + (everything ? Late : Patience));
    }

    /// The live voice is gone, or a question is about to open: what waits for better words goes on without.
    public string? Alone(long now) => local is { } mine ? Take(mine.text, mine.text, now, Late) : null;
}
