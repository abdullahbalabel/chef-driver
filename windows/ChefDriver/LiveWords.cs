using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace ChefDriver;

/// Short orders that are heard and done on this PC, whatever voice is chosen.
internal enum LiveOrder { Stop, Wait, No, GoOn }

/// Comparing words: what the live voice heard with what the ears here heard, and what it says with what Chef gave it to say.
internal static partial class LiveWords
{
    [GeneratedRegex(@"^\W*((يا|ي|هاي|hey|hi)\s+)?(شيف|شف|chef)\b[\s،,.:!؟?-]*", RegexOptions.IgnoreCase)] private static partial Regex Name();

    public static string WithoutName(string text) => Name().Replace(text, "", 1).Trim() is { Length: > 0 } rest ? rest : text.Trim();

    private static char Plain(char c) => c switch { 'آ' or 'أ' or 'إ' or 'ٱ' => 'ا', 'ى' => 'ي', 'ة' => 'ه', 'ؤ' => 'و', 'ئ' => 'ي', _ => char.ToLowerInvariant(c) };
    /// Vowel marks, and signs that only give a direction.
    private static bool IsNothing(char c) => c is >= '\u064B' and <= '\u065F' or '\u0670' or '\u0640' or '\u200E' or '\u200F' or '\'' or '’';

    public static List<string> Of(string text)
    {
        var words = new List<string>();
        var word = new StringBuilder();
        foreach (var c in text + " ")
            if (IsNothing(c)) { } else if (char.IsLetterOrDigit(c)) word.Append(Plain(c)); else if (word.Length > 0) { words.Add(word.ToString()); word.Clear(); }
        return words;
    }

    private static readonly Dictionary<string, LiveOrder> orders = new()
    {
        ["وقف"] = LiveOrder.Stop, ["اقف"] = LiveOrder.Stop, ["ستوب"] = LiveOrder.Stop, ["stop"] = LiveOrder.Stop,
        ["استني"] = LiveOrder.Wait, ["استنا"] = LiveOrder.Wait, ["استن"] = LiveOrder.Wait, ["wait"] = LiveOrder.Wait,
        ["لا"] = LiveOrder.No, ["لاء"] = LiveOrder.No, ["no"] = LiveOrder.No,
        ["كمل"] = LiveOrder.GoOn, ["كملي"] = LiveOrder.GoOn, ["continue"] = LiveOrder.GoOn,
    };
    private static readonly HashSet<string> around = ["يا", "شيف", "chef", "hey", "بقي", "خلاص", "طيب", "بس", "دلوقتي", "شويه", "please", "now", "اسكت", "كفايه"];

    /// An order said over the live voice, which the microphone may hear too: only when nothing else is left once `chefSays`
    /// is taken away, and never a word that he says himself.
    public static LiveOrder? Order(string heard, string chefSays)
    {
        var his = Of(chefSays).ToHashSet();
        LiveOrder? found = null;
        var other = 0;
        foreach (var word in Of(heard))
        {
            if (his.Contains(word)) continue;
            if (orders.TryGetValue(word, out var order)) { if (found is null or LiveOrder.No) found = order; }
            else if (!around.Contains(word)) other++;
        }
        // His own words come back a little wrong; more than one that nobody knows is talk.
        return other <= (Of(heard).Any(his.Contains) ? 1 : 0) ? found : null;
    }

    /// Which reading of the same words to work with. The live one is usually better, but it can lose the beginning, and it can
    /// add an order that nobody gave.
    public static string Pick(string local, string live)
    {
        List<string> here = Of(local), there = Of(live);
        if (there.Count == 0) return local;
        if (here.Count == 0) return WithoutName(live);
        if (there.Count * 10 < here.Count * 6 || Alike(here, there) < 0.3) return local;
        return there.Any(w => orders.ContainsKey(w) && !here.Contains(w)) ? local : WithoutName(live);
    }

    /// 0 to 1: how much of the shorter one is in the other, by pairs of letters.
    internal static double Alike(List<string> a, List<string> b)
    {
        static HashSet<string> Pairs(List<string> words) { var all = string.Concat(words); return [.. Enumerable.Range(0, Math.Max(0, all.Length - 1)).Select(i => all.Substring(i, 2))]; }
        HashSet<string> one = Pairs(a), two = Pairs(b);
        return one.Count == 0 || two.Count == 0 ? (string.Concat(a) == string.Concat(b) ? 1 : 0) : (double)one.Intersect(two).Count() / Math.Min(one.Count, two.Count);
    }

    /// Long texts in parts of a few sentences, so that each can be checked and nothing long hangs on one answer.
    public static List<string> Parts(string text, int most = 320)
    {
        var parts = new List<string>();
        var now = "";
        foreach (var sentence in Regex.Split(text.Trim(), @"(?<=[.!?؟…\n])\s+"))
            foreach (var piece in sentence.Length <= most ? [sentence] : Regex.Split(sentence, @"(?<=[،,;:])\s+").SelectMany(p => p.Length <= most ? [p] : p.Chunk(most).Select(c => new string(c))))
            {
                if (now.Length > 0 && now.Length + piece.Length + 1 > most) { parts.Add(now); now = ""; }
                now = now.Length == 0 ? piece : now + " " + piece;
            }
        if (now.Any(char.IsLetterOrDigit)) parts.Add(now);
        return parts;
    }
}

/// Follows what the live voice says against the text it was given. Chef's state is the only truth: a sentence that isn't his is
/// stopped before it is heard, and he says his own with the voice of this PC.
internal sealed class SpokenCheck
{
    public enum Verdict { Unknown, Same, Other }

    /// Words that say something happened, or didn't. One of these that Chef didn't write is never let through.
    private static readonly HashSet<string> claims = ["خلصت", "خلص", "خلصنا", "وقفت", "وقفنا", "بدات", "ابتديت", "بعت", "بعتت", "بعته", "بعتها", "مسحت", "حذفت", "دفعت", "حفظت", "عملت", "اتبعت", "اتمسح", "اتحذف", "اتدفع", "اتحفظ", "تم", "مش", "مفيش", "ماعرفتش", "لم", "لن",
        "done", "finished", "stopped", "started", "sent", "deleted", "paid", "saved", "not", "never", "failed", "couldnt", "cant"];

    private readonly string text;
    private readonly HashSet<string> words;
    /// The letters of the text, `#` for a number (it can be said in many ways), and where each stands in it.
    private readonly List<(char letter, int at)> wanted = [];
    private readonly StringBuilder said = new();
    private double[] row;
    private int counted;
    /// Up to here he certainly said it; whatever came after it may have been something else.
    private int sure;

    public SpokenCheck(string text)
    {
        this.text = text;
        words = [.. LiveWords.Of(text)];
        for (var i = 0; i < text.Length; i++)
        {
            var c = text[i];
            if (char.IsDigit(c) || c is '%' or '$' or '€') { if (wanted.Count == 0 || wanted[^1].letter != '#') wanted.Add(('#', i)); else wanted[^1] = ('#', i); }
            else if (LiveWords.Of(c.ToString()) is [{ Length: 1 } one]) wanted.Add((one[0], i));
        }
        row = new double[wanted.Count + 1];
        for (var j = 1; j <= wanted.Count; j++) row[j] = row[j - 1] + (wanted[j - 1].letter == '#' ? 0.5 : 1);
    }

    public string Said => said.ToString();
    public Verdict Now { get; private set; }
    /// How much of the text has been said, 0 to 1.
    public double Share { get; private set; }

    public Verdict Hear(string more)
    {
        if (Now == Verdict.Other) return Now;
        said.Append(more);
        var letters = 0;
        foreach (var c in more)
        {
            if (LiveWords.Of(c.ToString()) is not [{ Length: 1 } one]) continue;
            letters++;
            var next = new double[row.Length];
            next[0] = row[0] + 1;
            for (var j = 1; j < row.Length; j++)
            {
                var known = wanted[j - 1].letter;
                var same = known == '#' ? 0.1 : known == one[0] ? 0 : 1;
                next[j] = Math.Min(Math.Min(row[j - 1] + same, row[j] + (known == '#' ? 0.1 : 1)), next[j - 1] + (known == '#' ? 0.5 : 1));
            }
            row = next;
        }
        counted += letters;
        // The last word may be only half there.
        var whole = Said.Length > 0 && char.IsLetterOrDigit(Said[^1]) ? LiveWords.Of(Said).SkipLast(1) : LiveWords.Of(Said);
        if (whole.Any(w => !words.Contains(w) && (claims.Contains(w) || w.Length > 3 && w[0] is 'و' or 'ف' && claims.Contains(w[1..]) && !words.Contains(w[1..])))) return Now = Verdict.Other;
        var best = 0;
        for (var j = 1; j < row.Length; j++) if (row[j] <= row[best]) best = j;
        Share = wanted.Count == 0 ? 1 : (double)best / wanted.Count;
        if (row[best] <= Math.Max(1, counted * 0.12)) sure = best;
        if (counted < 4) return Now;
        return Now = row[best] <= Math.Max(1.5, counted * 0.3) ? Verdict.Same : Verdict.Other;
    }

    /// What is left of the text, from the next whole word on.
    public string Rest
    {
        get
        {
            if (sure >= wanted.Count) return "";
            var at = wanted[sure].at;
            while (at > 0 && !char.IsWhiteSpace(text[at - 1])) at--;
            return text[at..].Trim();
        }
    }
}

/// Two readings of everything the user says: the ears on this PC, which decide whether it was for Chef and what kind of thing it
/// was, and the live voice, which usually has the words better but comes later, or not at all. Nothing is lost and nothing is
/// done twice. Times are milliseconds.
internal sealed class LiveTurns
{
    /// How long the local words wait for the live ones; how long live ones wait for the local ones.
    internal const int Patience = 3500, Early = 5000, Late = 6000;
    private (string text, long until)? local;
    private (string text, long until)? live;
    private long deafUntil;

    public bool Waits => local is not null;

    /// The ears here heard a wish. `heardLive`: the live voice was listening when it was said. Returns it when it can be worked on now.
    public string? Local(string text, long now, bool heardLive)
    {
        if (local is { } before) { local = ($"{before.text} {text}", now + Patience); return null; }
        if (live is { } known && now <= known.until) { live = null; deafUntil = now + 1500; return LiveWords.Pick(text, known.text); }
        live = null;
        if (!heardLive) { deafUntil = now + Late; return text; }
        local = (text, now + Patience);
        return null;
    }

    /// The live voice handed something over.
    public string? Live(string text, long now)
    {
        if (LiveWords.Of(text).Count == 0) return null;
        if (local is { } mine) { local = null; deafUntil = now + 1500; return LiveWords.Pick(mine.text, text); }
        if (now < deafUntil) return null;
        live = (live is { } before && now <= before.until ? before.text + " " + text : text, now + Early);
        return null;
    }

    /// What has waited long enough: the local words when no live ones came (`orphan` false), or live ones that the ears here never
    /// heard (`orphan` true).
    public (string text, bool orphan)? Due(long now, bool stillSpeaking)
    {
        if (local is { } mine && now > mine.until) { local = null; deafUntil = now + Late; return (mine.text, false); }
        if (live is { } known && now > known.until - Early + 2500 && !stillSpeaking) { live = null; return (known.text, true); }
        return null;
    }

    /// It was an order, or not for Chef: what the live voice makes of the same words doesn't count. A wish that still waits for its
    /// better words goes on waiting, except when everything is to stop.
    public void Drop(long now, bool everything = false)
    {
        live = null;
        if (everything) local = null;
        if (local is null) deafUntil = now + Patience;
    }

    /// The live voice is gone: what waits for it goes on without.
    public string? Alone() { var mine = local?.text; (local, live) = (null, null); return mine; }
}

/// How long the live voice was open today, in a file of its own, so that a restart doesn't begin again at nothing.
internal sealed class LiveUse
{
    private sealed record Day(string Date, double Seconds, string? VoiceBefore);
    private readonly string path;
    private readonly Func<DateTime> clock;
    private Day day;

    public LiveUse(string folder, Func<DateTime>? clock = null)
    {
        path = Path.Combine(folder, "live-use.json");
        this.clock = clock ?? (() => DateTime.Now);
        try { day = JsonSerializer.Deserialize<Day>(File.ReadAllText(path)) ?? new("", 0, null); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { day = new("", 0, null); }
    }

    private string Today => clock().ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture);
    public double Seconds => day.Date == Today ? day.Seconds : 0;
    public int Minutes => (int)Math.Ceiling(Seconds / 60 - 0.01);
    public bool IsOver(int limitMinutes) => limitMinutes > 0 && Seconds >= limitMinutes * 60;

    public void Add(double seconds) { day = day with { Date = Today, Seconds = Seconds + Math.Max(0, seconds) }; Save(); }

    /// The voice that ChatGPT had before Chef asked for another one for a moment; kept here in case Chef ends in that moment.
    public string? VoiceBefore { get => day.VoiceBefore; set { day = day with { VoiceBefore = value }; Save(); } }

    private void Save()
    {
        try { Directory.CreateDirectory(Path.GetDirectoryName(path)!); File.WriteAllText(path + ".new", JsonSerializer.Serialize(day)); File.Move(path + ".new", path, true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
