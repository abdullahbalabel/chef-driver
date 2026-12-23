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

    private static readonly HashSet<string> nots = ["لا", "لاء", "مش", "مفيش", "لم", "لن", "ليس", "بلاش", "ولا", "بدون", "no", "not", "never", "cannot", "without", "nothing", "none",
        "dont", "cant", "wont", "didnt", "doesnt", "isnt", "arent", "wasnt", "werent", "couldnt", "wouldnt", "shouldnt", "hasnt", "havent", "hadnt"];

    /// How many times something is denied: "مش", "ما بعتش", "متبعتوش", "couldn't". A reading with one more or one less says the opposite.
    internal static int Negations(List<string> words)
    {
        static bool EndsSo(string w) => w.Length > 3 && w[^1] == 'ش';
        var count = 0;
        for (var i = 0; i < words.Count; i++)
        {
            var word = words[i].Length > 2 && words[i][0] is 'و' or 'ف' && !nots.Contains(words[i]) ? words[i][1..] : words[i];
            if (nots.Contains(word) || word.Length > 4 && word[0] == 'م' && EndsSo(word)) count++;
            else if (word == "ما" && i + 1 < words.Count && EndsSo(words[i + 1])) { count++; i++; }
        }
        return count;
    }

    /// The same word, or one that was heard or written a little differently.
    internal static bool Near(string a, string b)
    {
        if (a == b) return true;
        var most = Math.Min(a.Length, b.Length) switch { < 4 => 0, < 6 => 1, _ => 2 };
        if (most == 0 || Math.Abs(a.Length - b.Length) > most) return false;
        var row = Enumerable.Range(0, b.Length + 1).ToArray();
        for (var i = 1; i <= a.Length; i++)
        {
            var corner = row[0];
            row[0] = i;
            for (var j = 1; j <= b.Length; j++) (corner, row[j]) = (row[j], Math.Min(Math.Min(row[j], row[j - 1]) + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1)));
        }
        return row[^1] <= most;
    }

    /// 0 to 1: how many words of `text` are in `other`, too.
    internal static double Share(string text, string other)
    {
        List<string> words = Of(text), known = Of(other);
        return words.Count == 0 ? 0 : (double)words.Count(w => known.Any(k => Near(w, k))) / words.Count;
    }

    /// The live reading of the same words, when it can be worked with; null when the one from here is safer. The live one usually has
    /// the words better, but it can lose the beginning, stop before the end ("…but not to Mohamed"), run on, or add an order that nobody gave.
    public static string? Better(string local, string live)
    {
        var text = WithoutName(live);
        List<string> here = Of(local), there = Of(text);
        if (there.Count == 0) return null;
        if (here.Count == 0) return text;
        if (there.Count * 4 < here.Count * 3 || there.Count * 3 > here.Count * 4 + 3) return null;
        if (Share(local, text) < 0.6 && Alike(here, there) < 0.6) return null;
        if (!there.TakeLast(2).Any(w => Near(w, here[^1])) && Alike([.. here.TakeLast(2)], [.. there.TakeLast(3)]) < 0.4) return null;
        if (Negations(here) != Negations(there) || there.Any(w => orders.ContainsKey(w) && !here.Contains(w))) return null;
        static List<string> Numbers(List<string> words) => [.. words.Where(w => w.All(char.IsDigit)).Order()];
        return Numbers(here) is { Count: > 0 } one && Numbers(there) is { Count: > 0 } two && !one.SequenceEqual(two) ? null : text;
    }

    /// `text` without what was already done of it: nothing of it left, or the part that came after.
    internal static string Without(string text, string done)
    {
        var parts = WithoutName(text).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        var known = Of(done);
        if (known.Count == 0) return text;
        var met = new HashSet<string>();
        var (seen, same, cut) = (0, 0, 0);
        for (var i = 0; i < parts.Length; i++)
        {
            var here = Of(parts[i]);
            seen += here.Count;
            var ofIt = here.Where(w => known.Any(k => Near(w, k))).ToList();
            same += ofIt.Count;
            foreach (var word in ofIt) met.Add(known.First(k => Near(word, k)));
            if (ofIt.Count > 0 && same >= seen * 0.7 && met.Count >= known.Distinct().Count() * 0.6) cut = i + 1;
        }
        var rest = string.Join(" ", parts.Skip(cut));
        if (cut > 0 && Of(rest).Count >= 2) return rest;
        return cut > 0 || Share(text, done) >= 0.7 ? "" : text;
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
