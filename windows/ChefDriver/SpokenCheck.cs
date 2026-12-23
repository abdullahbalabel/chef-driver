using System.Text;
using System.Text.RegularExpressions;

namespace ChefDriver;

/// Follows what the live voice says against the text it was given. Chef's state is the only truth: a sentence that isn't his is
/// stopped before it is heard, and he says his own with the voice of this PC.
internal sealed class SpokenCheck
{
    public enum Verdict { Unknown, Same, Other }

    /// Words that say something happened, or didn't. One of these that Chef didn't write is never let through.
    private static readonly HashSet<string> claims = ["خلصت", "خلص", "خلصنا", "وقفت", "وقفنا", "بدات", "ابتديت", "بعت", "بعتت", "بعته", "بعتها", "مسحت", "حذفت", "دفعت", "حفظت", "عملت", "قفلت", "فتحت", "اتبعت", "اتمسح", "اتحذف", "اتدفع", "اتحفظ", "تم", "مش", "مفيش", "ماعرفتش", "لم", "لن",
        "done", "finished", "stopped", "started", "sent", "deleted", "paid", "saved", "closed", "opened", "not", "never", "failed", "couldnt", "cant"];

    private readonly string text;
    private readonly List<string> words;
    private readonly SpokenNumbers numbers;
    /// Words in a row that the text doesn't have. A name in other letters ("Excel", "إكسيل") may take one more.
    private readonly int strangers;
    /// The letters of the text, `#` for a number (it can be said in many ways), and where each stands in it.
    private readonly List<(char letter, int at)> wanted = [];
    private readonly StringBuilder said = new();
    private double[] row;
    private int counted;
    /// Up to here he certainly said it; whatever came after it may have been something else.
    private int sure;
    /// A no or a number was said wrongly: all of it has to be said again.
    private bool isMisread;

    public SpokenCheck(string text)
    {
        this.text = text;
        words = LiveWords.Of(text);
        numbers = new(text);
        strangers = text.Any(char.IsAsciiLetter) && text.Any(c => c is >= '\u0621' and <= '\u064A') ? 3 : 2;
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
                // A name in Latin letters is often written down in Arabic ones: the words are compared below.
                var same = known == '#' ? 0.1 : known == one[0] ? 0 : char.IsAsciiLetter(known) != char.IsAsciiLetter(one[0]) ? 0.4 : 1;
                next[j] = Math.Min(Math.Min(row[j - 1] + same, row[j] + (known == '#' ? 0.1 : 1)), next[j - 1] + (known == '#' ? 0.5 : 1));
            }
            row = next;
        }
        counted += letters;
        var best = 0;
        for (var j = 1; j < row.Length; j++) if (row[j] <= row[best]) best = j;
        Share = wanted.Count == 0 ? 1 : (double)best / wanted.Count;
        var before = sure;
        if (row[best] <= Math.Max(1, counted * 0.12)) sure = best;
        // The last word may be only half there.
        var whole = LiveWords.Of(Said);
        if (Said.Length > 0 && char.IsLetterOrDigit(Said[^1]) && whole.Count > 0) whole.RemoveAt(whole.Count - 1);
        if (IsWrong(whole, isOver: false)) { sure = before; return Now = Verdict.Other; }
        if (counted < 4) return Now;
        return Now = row[best] <= Math.Max(1.5, counted * 0.3) ? Verdict.Same : Verdict.Other;
    }

    /// The sentence is over: the last word is whole now, and nothing more comes that could make it right.
    public Verdict End() => Now != Verdict.Other && IsWrong(LiveWords.Of(Said), isOver: true) ? Now = Verdict.Other : Now;

    private bool IsWrong(List<string> spoken, bool isOver)
    {
        var (strange, inRow) = (0, 0);
        var number = new List<string>();
        foreach (var word in spoken)
        {
            if (number.Count > 0 && SpokenNumbers.IsUnit(word)) continue; // "two hundred and fifty"
            if (words.Contains(word)) { if (!numbers.Fit(number)) return isMisread = true; number.Clear(); inRow = 0; continue; }
            if (numbers.Any && SpokenNumbers.Is(word)) { number.Add(word); inRow = 0; continue; }
            if (!numbers.Fit(number)) return isMisread = true;
            number.Clear();
            if (claims.Contains(word) || word.Length > 3 && word[0] is 'و' or 'ف' && claims.Contains(word[1..]) && !words.Contains(word[1..])) return true;
            if (words.Any(w => LiveWords.Near(w, word))) { inRow = 0; continue; }
            strange++;
            if (++inRow >= strangers) return true;
        }
        if (isOver && !numbers.Fit(number)) return isMisread = true;
        if (strange > Math.Max(2, spoken.Count * 0.2)) return true;
        // Every "not" of the text has to be said, and no other one.
        var nots = LiveWords.Negations(spoken);
        var to = isOver && Share > 0.97 ? text.Length : sure > 12 ? wanted[sure - 12].at : 0;
        while (to < text.Length && to > 0 && !char.IsWhiteSpace(text[to - 1])) to--;
        return isMisread = nots > LiveWords.Negations(words) || nots < LiveWords.Negations(LiveWords.Of(text[..to]));
    }

    /// What is left of the text, from the next whole word on.
    public string Rest
    {
        get
        {
            if (isMisread) return text;
            if (sure >= wanted.Count) return "";
            var at = wanted[sure].at;
            while (at > 0 && !char.IsWhiteSpace(text[at - 1])) at--;
            return text[at..].Trim();
        }
    }
}

/// The numbers of a text, and whether a number that was said in words is one of them.
internal sealed partial class SpokenNumbers
{
    [GeneratedRegex(@"\d+(?:[.,:/٫٬-]\d+)*")] private static partial Regex Written();

    private static readonly Dictionary<string, long> values = new()
    {
        ["صفر"] = 0, ["واحد"] = 1, ["واحده"] = 1, ["اتنين"] = 2, ["اثنين"] = 2, ["اثنان"] = 2, ["تلاته"] = 3, ["تلات"] = 3, ["تلت"] = 3, ["ثلاثه"] = 3, ["ثلاث"] = 3, ["اربعه"] = 4, ["اربع"] = 4, ["خمسه"] = 5, ["خمس"] = 5, ["سته"] = 6, ["ست"] = 6,
        ["سبعه"] = 7, ["سبع"] = 7, ["تمانيه"] = 8, ["تمن"] = 8, ["ثمانيه"] = 8, ["ثماني"] = 8, ["تسعه"] = 9, ["تسع"] = 9, ["عشره"] = 10, ["عشر"] = 10, ["حداشر"] = 11, ["اتناشر"] = 12, ["تلتاشر"] = 13, ["تلاتاشر"] = 13, ["اربعتاشر"] = 14, ["خمستاشر"] = 15,
        ["ستاشر"] = 16, ["سبعتاشر"] = 17, ["تمنتاشر"] = 18, ["تسعتاشر"] = 19, ["عشرين"] = 20, ["تلاتين"] = 30, ["ثلاثين"] = 30, ["اربعين"] = 40, ["خمسين"] = 50, ["ستين"] = 60, ["سبعين"] = 70, ["تمانين"] = 80, ["ثمانين"] = 80, ["تسعين"] = 90,
        ["ميه"] = 100, ["مايه"] = 100, ["ميت"] = 100, ["متين"] = 200, ["ميتين"] = 200, ["مايتين"] = 200, ["الف"] = 1000, ["الفين"] = 2000, ["الاف"] = 1000, ["تلاف"] = 1000, ["مليون"] = 1000000, ["مليونين"] = 2000000, ["ملايين"] = 1000000,
        ["zero"] = 0, ["one"] = 1, ["two"] = 2, ["three"] = 3, ["four"] = 4, ["five"] = 5, ["six"] = 6, ["seven"] = 7, ["eight"] = 8, ["nine"] = 9, ["ten"] = 10, ["eleven"] = 11, ["twelve"] = 12, ["thirteen"] = 13, ["fourteen"] = 14, ["fifteen"] = 15,
        ["sixteen"] = 16, ["seventeen"] = 17, ["eighteen"] = 18, ["nineteen"] = 19, ["twenty"] = 20, ["thirty"] = 30, ["forty"] = 40, ["fifty"] = 50, ["sixty"] = 60, ["seventy"] = 70, ["eighty"] = 80, ["ninety"] = 90, ["hundred"] = 100, ["thousand"] = 1000, ["million"] = 1000000,
    };
    private static readonly HashSet<string> parts = ["نص", "نصف", "ربع", "الا", "فاصله", "half", "quarter", "point"], units = ["في", "بالميه", "الميه", "المايه", "percent", "دولار", "dollar", "dollars", "يورو", "euro", "euros", "and", "و"];

    private readonly HashSet<string> written = [];
    public bool Any => written.Count > 0;

    public SpokenNumbers(string text)
    {
        foreach (Match m in Written().Matches(text))
        {
            string Plain(string part) => string.Concat(part.Where(char.IsDigit).Select(c => (int)char.GetNumericValue(c))).TrimStart('0') is { Length: > 0 } n ? n : "0";
            written.Add(Plain(m.Value));
            foreach (var part in m.Value.Split('.', ',', ':', '/', '-', '٫', '٬')) written.Add(Plain(part));
        }
    }

    private static long? Value(string word)
    {
        if (word.All(char.IsDigit)) return long.TryParse(string.Concat(word.Select(c => (int)char.GetNumericValue(c))), out var n) ? n : null;
        if (values.TryGetValue(word, out var value)) return value;
        if (word.Length > 2 && word[0] == 'و' && Value(word[1..]) is { } more) return more;
        // "تلتمية", "خمسميه"
        return word.EndsWith("ميه", StringComparison.Ordinal) && word.Length > 4 && (word[..^3] == "ربع" ? 4 : values.GetValueOrDefault(word[..^3])) is >= 3 and <= 9 and var hundreds ? hundreds * 100 : null;
    }

    public static bool IsUnit(string word) => units.Contains(word);
    public static bool Is(string word) => Value(word) is not null || parts.Contains(word) || units.Contains(word) || word.Length > 2 && word[0] == 'و' && parts.Contains(word[1..]);

    /// Whether these words are numbers of the text. Halves and quarters are left as they are.
    public bool Fit(List<string> said)
    {
        if (said.Count == 0 || said.Any(w => parts.Contains(w) || parts.Contains(w.TrimStart('و')))) return true;
        var groups = new List<long>();
        long all = 0, now = 0;
        var open = false;
        foreach (var word in said)
        {
            if (units.Contains(word) || Value(word) is not { } n) continue;
            if (n >= 1000 && n % 1000 == 0 && !word.All(char.IsDigit)) { if (n is 1000 or 1000000) n *= Math.Max(now, 1); else n += now; (all, now, open) = (all + n, 0, true); continue; }
            if (n == 100 && now is > 0 and < 100 && !word.StartsWith('و')) { now *= 100; continue; }
            var fits = !open || n < 10 && now % 10 == 0 && now % 100 != 10 || n is >= 10 and < 100 && now % 100 == 0 || n is >= 20 and < 100 && now % 100 is > 0 and < 10 || n >= 100 && now == 0;
            if (!fits) { groups.Add(all + now); (all, now) = (0, 0); }
            (now, open) = (now + n, true);
        }
        if (open) groups.Add(all + now);
        return groups.Count == 0 || groups.All(g => written.Contains(g.ToString())) || written.Contains(string.Concat(groups));
    }
}
