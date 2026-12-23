using System.Text.RegularExpressions;

namespace ChefDriver;

/// The numbers of a text, and whether a number that was said in words is the one that stands there: 250 may be said as "متين وخمسين",
/// 10:30 as "عشرة ونص", 2026 as "twenty twenty-six" and a telephone number figure by figure.
internal sealed partial class SpokenNumbers
{
    [GeneratedRegex(@"\d+(?:[.,:/٫٬-]\d+)*|[^\W\d_]+")] private static partial Regex Written();

    private static readonly Dictionary<string, long> values = new()
    {
        ["صفر"] = 0, ["واحد"] = 1, ["واحده"] = 1, ["احد"] = 1, ["احدي"] = 1, ["اتنين"] = 2, ["اثنين"] = 2, ["اثنان"] = 2, ["اثنا"] = 2, ["اثني"] = 2, ["تلاته"] = 3, ["تلات"] = 3, ["تلت"] = 3, ["ثلاثه"] = 3, ["ثلاث"] = 3, ["اربعه"] = 4, ["اربع"] = 4, ["خمسه"] = 5, ["خمس"] = 5,
        ["سته"] = 6, ["ست"] = 6, ["سبعه"] = 7, ["سبع"] = 7, ["تمانيه"] = 8, ["تمن"] = 8, ["تمان"] = 8, ["ثمانيه"] = 8, ["ثماني"] = 8, ["ثمان"] = 8, ["تسعه"] = 9, ["تسع"] = 9, ["عشره"] = 10, ["عشر"] = 10, ["حداشر"] = 11, ["اتناشر"] = 12, ["تلتاشر"] = 13, ["تلاتاشر"] = 13,
        ["اربعتاشر"] = 14, ["خمستاشر"] = 15, ["ستاشر"] = 16, ["سبعتاشر"] = 17, ["تمنتاشر"] = 18, ["تسعتاشر"] = 19, ["عشرين"] = 20, ["عشرون"] = 20, ["تلاتين"] = 30, ["ثلاثين"] = 30, ["اربعين"] = 40, ["خمسين"] = 50, ["ستين"] = 60, ["سبعين"] = 70, ["تمانين"] = 80, ["ثمانين"] = 80, ["تسعين"] = 90,
        ["ميه"] = 100, ["مايه"] = 100, ["ميت"] = 100, ["متين"] = 200, ["ميتين"] = 200, ["مايتين"] = 200, ["الف"] = 1000, ["الفين"] = 2000, ["الاف"] = 1000, ["تلاف"] = 1000, ["مليون"] = 1000000, ["مليونين"] = 2000000, ["ملايين"] = 1000000,
        ["first"] = 1, ["second"] = 2, ["third"] = 3, ["fourth"] = 4, ["fifth"] = 5, ["sixth"] = 6, ["seventh"] = 7, ["eighth"] = 8, ["ninth"] = 9, ["tenth"] = 10, ["eleventh"] = 11, ["twelfth"] = 12, ["thirteenth"] = 13, ["fourteenth"] = 14, ["fifteenth"] = 15,
        ["sixteenth"] = 16, ["seventeenth"] = 17, ["eighteenth"] = 18, ["nineteenth"] = 19, ["twentieth"] = 20, ["thirtieth"] = 30, ["زيرو"] = 0, ["zero"] = 0, ["oh"] = 0, ["one"] = 1, ["two"] = 2, ["three"] = 3, ["four"] = 4, ["five"] = 5, ["six"] = 6, ["seven"] = 7, ["eight"] = 8, ["nine"] = 9, ["ten"] = 10, ["eleven"] = 11, ["twelve"] = 12, ["thirteen"] = 13, ["fourteen"] = 14, ["fifteen"] = 15,
        ["sixteen"] = 16, ["seventeen"] = 17, ["eighteen"] = 18, ["nineteen"] = 19, ["twenty"] = 20, ["thirty"] = 30, ["forty"] = 40, ["fifty"] = 50, ["sixty"] = 60, ["seventy"] = 70, ["eighty"] = 80, ["ninety"] = 90, ["hundred"] = 100, ["thousand"] = 1000, ["million"] = 1000000,
    };
    /// Part of an hour, or of one: what it can stand for behind the point or the colon.
    private static readonly Dictionary<string, string[]> parts = new() { ["نص"] = ["30", "5", "50"], ["نصف"] = ["30", "5", "50"], ["half"] = ["30", "5", "50"], ["ربع"] = ["15", "25"], ["الربع"] = ["15", "25"], ["quarter"] = ["15", "25"], ["تلت"] = ["20"], ["ثلث"] = ["20"] };
    private static readonly HashSet<string> units = ["في", "بالميه", "الميه", "المايه", "بالمايه", "percent", "دولار", "dollar", "dollars", "يورو", "euro", "euros", "سنت", "cent", "cents", "قرش", "and", "و", "فاصله", "point", "a", "شرطه", "على", "الساعه", "oclock"];
    private static readonly string[] before = ["و", "ف", "ب", "ل", "ال", "وب", "ول", "وال", "بال", "لل"];

    private readonly List<(string digits, List<string> parts)> written = [];
    /// Up to here they were said, each in its turn: no other number of the text takes its place. `isHalf`: "ten" of 10:30 so far.
    private int at;
    private bool isHalf;
    public bool Any => written.Count > 0;
    public bool AllSaid => at + (isHalf ? 1 : 0) >= written.Count;

    private static string Digits(string text) => string.Concat(text.Where(char.IsDigit).Select(c => (int)char.GetNumericValue(c)));
    private static string Short(string digits) => digits.TrimStart('0') is { Length: > 0 } n ? n : "0";

    public SpokenNumbers(string text)
    {
        // Written in words ("منهم اتنين") they count, too.
        var group = new List<string>();
        void Close() { if (group.Count > 0 && One(group) is { } n) written.Add((n.ToString(), [n.ToString()])); group.Clear(); }
        foreach (Match m in Written().Matches(text))
        {
            if (char.IsDigit(m.Value[0])) { Close(); written.Add((Digits(m.Value), [.. m.Value.Split('.', ',', ':', '/', '-', '٫', '٬').Select(p => Short(Digits(p)))])); continue; }
            var word = LiveWords.Of(m.Value) is [var one] ? one : "";
            if (Value(word) is null) { Close(); continue; }
            if (group.Count > 0 && One([.. group, word]) is null) Close();
            group.Add(word);
        }
        Close();
    }

    private static string Bare(string word) => before.Where(b => word.Length > b.Length + 1 && word.StartsWith(b, StringComparison.Ordinal)).Select(b => word[b.Length..]).FirstOrDefault(w => Plain(w) is not null || parts.ContainsKey(w)) ?? word;

    private static long? Plain(string word)
    {
        if (word.Any(char.IsDigit)) return long.TryParse(Digits(word), out var n) ? n : null; // also "15th"
        if (values.TryGetValue(word, out var value)) return value;
        // "تلتمية", "خمسمائة"
        foreach (var end in new[] { "ميه", "مايه" })
            if (word.Length > end.Length + 1 && word.EndsWith(end, StringComparison.Ordinal) && (word[..^end.Length] == "ربع" ? 4 : values.GetValueOrDefault(word[..^end.Length])) is >= 3 and <= 9 and var hundreds) return hundreds * 100;
        return null;
    }

    private static long? Value(string word) => Plain(word) ?? Plain(Bare(word));
    private static string[]? Part(string word) => parts.GetValueOrDefault(word) ?? parts.GetValueOrDefault(Bare(word));

    public static bool IsUnit(string word) => units.Contains(word);
    public static bool Is(string word) => Value(word) is not null || Part(word) is not null || word is "الا" || units.Contains(word);

    /// One number out of these, when they are one: "two hundred fifty", "خمسة وعشرين".
    private static long? One(IReadOnlyList<string> said)
    {
        if (said.Count == 1) return Value(said[0]);
        long all = 0, now = 0;
        for (var i = 0; i < said.Count; i++)
        {
            if (Value(said[i]) is not { } n || said[i].Any(char.IsDigit)) return null;
            if (n is 1000 or 1000000) { if (all > 0 && all < n) return null; all += n * Math.Max(now, 1); now = 0; }
            else if (n is 2000 or 2000000) { if (now > 0 || all > 0) return null; all = n; }
            else if (n == 100 && now is > 0 and < 100 && !said[i].StartsWith('و')) now *= 100;
            else if (i == 0 || now == 0 || n < 10 && now % 10 == 0 && now % 100 != 10 || n is >= 10 and < 100 && now % 100 == 0 || n is >= 20 and < 100 && now % 100 is > 0 and < 10 || n == 10 && now % 100 is > 0 and < 10) now += n;
            else return null;
        }
        return all + now;
    }

    /// Whether these words are numbers of the text, where the text has them.
    public bool Fit(List<string> words)
    {
        var said = words.Where(w => !units.Contains(w)).ToList();
        if (said.Count == 0) return true;
        if (said.Count > 14) return at < written.Count && written[at].digits == string.Concat(said.Select(w => Value(w)?.ToString() ?? "?")) && ++at > 0;
        for (var i = at; i <= at + (isHalf ? 1 : 0) && i < written.Count; i++) if (Rest(said, 0, i) is { } next) { (at, isHalf) = next; return true; }
        return false;
    }

    /// The words from \`from\` on are the numbers from \`which\` on. Returns where the text goes on.
    private (int at, bool isHalf)? Rest(List<string> said, int from, int which)
    {
        if (from == said.Count) return (which, false);
        if (which == written.Count) return null;
        for (var to = said.Count; to > from; to--) if (IsRead(said[from..to], written[which]) && Rest(said, to, which + 1) is { } next) return next;
        // Only a part of it so far: "عشرة" of 10:30, before a word in between.
        return written[which].parts.Count > 1 && One(said[from..]) is { } n && written[which].parts.Contains(n.ToString()) ? (which, true) : null;
    }

    private static bool IsRead(List<string> said, (string digits, List<string> parts) number)
    {
        // "سبعة ونص وخمسة", "سبعة ونص إلا خمسة"
        if (said.FindIndex(w => Part(w)?[0] == "30") is > 0 and var half && half < said.Count - 1 && number.parts is [var early, var late] && One(said[..half])?.ToString() == early && One(said[^1..]) is { } more)
            return half == said.Count - 2 && late == (30 + more).ToString() || half == said.Count - 3 && said[half + 1] == "الا" && late == (30 - more).ToString();
        // "تلاتة إلا ربع" is 2:45.
        if (said.IndexOf("الا") is > 0 and var less && less == said.Count - 2)
            return One(said[..less]) is { } hour && number.parts is [var h, var m] && h == (hour == 1 ? 12 : hour - 1).ToString() && (Part(said[^1])?.Any(p => (60 - int.Parse(p)).ToString() == m) == true || Value(said[^1]) is { } minutes && (60 - minutes).ToString() == m);
        if (said.Count > 1 && Part(said[^1]) is { } part && (said[^1].StartsWith('و') || Value(said[^1]) is null))
            if (number.parts is [var whole, var rest] && One(said[..^1]) is { } n && whole == n.ToString() && part.Contains(rest)) return true;
        if (said.Count == 1 && Value(said[0]) is null) return Part(said[0])?.Contains(number.parts[^1]) == true;
        var groups = new List<string>();
        bool Split(int from)
        {
            if (from == said.Count) return groups is [var only] && only == Short(number.digits) || groups.SequenceEqual(number.parts) || string.Concat(groups) == number.digits;
            for (var to = said.Count; to > from; to--)
            {
                if (One(said[from..to]) is not { } value) continue;
                groups.Add(value.ToString());
                if (Split(to)) return true;
                groups.RemoveAt(groups.Count - 1);
            }
            return false;
        }
        return Split(0);
    }

    /// The numbers in what somebody said, in figures or words, each as large as it can be.
    public static List<long> In(List<string> words)
    {
        var found = new List<long>();
        for (var i = 0; i < words.Count; i++)
        {
            if (Value(words[i]) is null) continue;
            var to = i + 1;
            while (to < words.Count && One(words[i..(to + 1)]) is not null) to++;
            found.Add(One(words[i..to])!.Value);
            i = to - 1;
        }
        return found;
    }
}
