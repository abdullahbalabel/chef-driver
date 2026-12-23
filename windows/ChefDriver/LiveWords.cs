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

    private static readonly HashSet<string> nots = ["لا", "لاء", "مش", "مفيش", "لم", "لن", "ليس", "بلاش", "ولا", "بدون", "غير", "no", "not", "never", "without", "nothing", "none"];
    [GeneratedRegex(@"\b(can|won|shan|\w+?)(?:n['’]t|['’]t)\b", RegexOptions.IgnoreCase)] private static partial Regex ShortNot();
    [GeneratedRegex(@"(?<=\w)['’](ll|m|re|ve|d|s)\b", RegexOptions.IgnoreCase)] private static partial Regex ShortVerb();

    private static readonly Dictionary<string, string[]> written = new()
    {
        ["علشان"] = ["عشان"], ["انهارده"] = ["النهارده"], ["برضه"] = ["برضو"], ["دا"] = ["ده"], ["دلوقت"] = ["دلوقتي"], ["dr"] = ["doctor"], ["mr"] = ["mister"], ["gb"] = ["gigabytes"], ["mb"] = ["megabytes"], ["kb"] = ["kilobytes"], ["kg"] = ["kilograms"], ["km"] = ["kilometers"],
        ["egp"] = ["egyptian", "pounds"], ["usd"] = ["us", "dollars"], ["ok"] = ["okay"],
    };

    /// The words in one way of writing: "couldn't" is "could not", "ما فيش" and "مافيش" are "مفيش", "p.m." is "pm".
    internal static List<string> Plainly(string text)
    {
        text = ShortNot().Replace(text, m => m.Groups[1].Value.ToLowerInvariant() switch { "wo" or "won" => "will", "sha" or "shan" => "shall", "ca" => "can", var verb => verb } + " not").Replace("cannot", "can not", StringComparison.OrdinalIgnoreCase);
        text = ShortVerb().Replace(text, m => m.Groups[1].Value.ToLowerInvariant() switch { "ll" => " will", "m" => " am", "re" => " are", "ve" => " have", "d" => " would", _ => " is" });
        text = Regex.Replace(text, @"\b([ap])\.\s?m\b\.?", "$1m", RegexOptions.IgnoreCase);
        static bool EndsSo(string w) => w.Length > 2 && w[^1] == 'ش' && w != "مش";
        var words = new List<string>();
        foreach (var word in Of(text))
            if (words.Count > 0 && words[^1] is "ما" or "وما" && EndsSo(word)) words[^1] = words[^1][..^1] + word;
            else if (written.TryGetValue(word, out var others)) words.AddRange(others);
            else words.Add(word.Length > 5 && word.StartsWith("ما", StringComparison.Ordinal) && EndsSo(word) ? "م" + word[2..] : word);
        return words;
    }

    /// How many times something is denied: "مش", "ما بعتش", "متبعتوش", "couldn't". A reading with one more or one less says the opposite.
    internal static int Negations(string text) => Plainly(text).Count(w =>
    {
        var word = w.Length > 2 && w[0] is 'و' or 'ف' && !nots.Contains(w) ? w[1..] : w;
        return nots.Contains(word) || word.Length > 4 && word[0] == 'م' && word[^1] == 'ش';
    });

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
    /// the words better, but it can lose the beginning, a name or a number, stop before the end ("…but not to Mohamed"), run on, or add an
    /// order that nobody gave.
    public static string? Better(string local, string live)
    {
        var text = WithoutName(live);
        List<string> here = Of(local), there = Of(text);
        if (there.Count == 0) return null;
        if (here.Count == 0) return text;
        int Letters(List<string> words) => words.Sum(w => w.Length);
        if (there.Count < here.Count && Letters(there) * 10 < Letters(here) * 9 || there.Count * 3 > here.Count * 4 + 3) return null;
        if (Share(local, text) < 0.6 && Alike(here, there) < 0.6) return null;
        if (!there.TakeLast(2).Any(w => Near(w, here[^1])) && Alike([.. here.TakeLast(2)], [.. there.TakeLast(3)]) < 0.4) return null;
        // "Only the old one", "all except…": the small words that matter most.
        static int Limits(List<string> words) => words.Count(w => w is "بس" or "فقط" or "الا" or "ماعدا" or "عدا" or "لو" or "قبل" or "بعد" or "only" or "except" or "unless" or "if" or "before" or "after");
        if (Limits(here) != Limits(there)) return null;
        if (Negations(local) != Negations(text) || there.Any(w => orders.ContainsKey(w) && !here.Contains(w))) return null;
        return SpokenNumbers.In(here).SequenceEqual(SpokenNumbers.In(there)) ? text : null;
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
    [GeneratedRegex(@"!?\[([^\]\n]+)\]\((?:https?:|mailto:)(?:[^()\s]|\([^()\s]*\))*\)", RegexOptions.IgnoreCase)] private static partial Regex NamedLink();
    private const string Address = @"\b(?:https?://|www\.)[^\s<>""«»،؛)]*[^\s<>""«»،؛).,:;!?؟|*]";
    /// In brackets, or right after the name of what it leads to: that says enough.
    [GeneratedRegex(@"[(<]" + Address + @"[)>]")] private static partial Regex BracketedLink();
    [GeneratedRegex(@"((?:(?<=[^\s.!?؟][ \t])[A-Z][\w.]*[ \t]*:?|(?:^|(?<=\s))[A-Z][\w.]*[ \t]*:|(?:^|(?<=\s))(?:على|من|في|عن|on|from) (?!https?://|www\.)\S+|(?:^|(?<=\s))(?:ال)?(?:رابط|لينك)[ \t]*:?|(?:^|(?<=\s))link[ \t]*:)[ \t]*)" + Address, RegexOptions.Multiline)] private static partial Regex ToldLink();
    [GeneratedRegex(Address, RegexOptions.IgnoreCase)] private static partial Regex Link();
    [GeneratedRegex(@"\*\*(?=\S)([^*\n]+?)(?<=\S)\*\*")] private static partial Regex Bold();
    [GeneratedRegex(@"`+|^[ \t]*(?:#{1,6}|[-*•])[ \t]+|^[ \t]*\|?[ \t:|-]*-{3}[ \t:|-]*$|^[ \t]*\|[ \t]*|\|[ \t]*$", RegexOptions.Multiline)] private static partial Regex Marks();
    [GeneratedRegex(@"[ \t]*\|[ \t]*")] private static partial Regex Cells();
    [GeneratedRegex(@"[ \t]+(?=[،,؛;:!؟?]|\.(?:\s|$)|[ \t]|$)", RegexOptions.Multiline)] private static partial Regex Gaps();
    [GeneratedRegex(@"\n{2,}")] private static partial Regex Lines();

    /// What is said of a text that was written to be read: no addresses and no signs of its form. They stay on the screen.
    public static string Aloud(string text, bool arabic)
    {
        var plain = Link().Replace(ToldLink().Replace(BracketedLink().Replace(NamedLink().Replace(text, "$1"), ""), "$1"), arabic ? "اللينك" : "the link");
        plain = Cells().Replace(Marks().Replace(Bold().Replace(plain, "$1"), ""), arabic ? "، " : ", ");
        plain = Lines().Replace(Gaps().Replace(plain, ""), "\n").Trim();
        return plain.Any(char.IsLetterOrDigit) || !text.Any(char.IsLetterOrDigit) ? plain : arabic ? "اللينك" : "the link";
    }

    /// Line by line, and each ends like a sentence.
    internal static List<string> Sentences(string text) => [.. text.Split('\n').SelectMany(l => Regex.Split(l.Trim(), @"(?<=[.!?؟…])\s+")).Where(s => s.Any(char.IsLetterOrDigit)).Select(s => ".!?؟…:،,".Contains(s[^1]) ? s : s + ".")];
    [GeneratedRegex(@"[?؟][\s""'»”*)\]]*(?:\([^)]*\))?[\s.""'»”*)\]]*$")] private static partial Regex Asks();

    /// The point of a long answer that is said (`Aloud`): its first sentences, and a question at its end, which waits for the user.
    /// The rest is read.
    public static string Short(string text, bool arabic, int most = 170)
    {
        if (text.Length <= most * 5 / 4) return text;
        var all = Sentences(text);
        var said = all.Count > 0 ? all[0] : "";
        var i = 1;
        for (; i < all.Count && said.Length + all[i].Length < most; i++) said += " " + all[i];
        if (i >= all.Count) return text;
        return said + " " + (all.Skip(i).TakeLast(2).LastOrDefault(s => Asks().IsMatch(s)) ?? (arabic ? "والباقي مكتوب قدامك." : "The rest is on the screen."));
    }

    /// Only the names of his agents: "Not sent: …" is no name.
    [GeneratedRegex(@"^\s*(?:Basil|Pepper|Mango|Olive|Chef):\s+")] private static partial Regex Label();
    /// "Basil: the table is ready": without who says it.
    public static string WithoutLabel(string text) => Label().Replace(text, "");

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

    /// What became of the line, for when something is wrong: when it opened and why it ended, never what was said.
    public void Note(string text)
    {
        if (text.StartsWith("not Chef's words", StringComparison.Ordinal)) text = text.Split(':')[0];
        var diary = Path.Combine(Path.GetDirectoryName(path)!, "live-log.txt");
        try { File.WriteAllLines(diary, [.. (File.Exists(diary) ? File.ReadAllLines(diary) : []).TakeLast(199), $"{clock():yyyy-MM-dd HH:mm:ss} {text}"]); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    private void Save()
    {
        try { Directory.CreateDirectory(Path.GetDirectoryName(path)!); File.WriteAllText(path + ".new", JsonSerializer.Serialize(day)); File.Move(path + ".new", path, true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
