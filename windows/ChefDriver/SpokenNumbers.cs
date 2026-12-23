using System.Text.RegularExpressions;

namespace ChefDriver;

/// The numbers of a text, and whether a number that was said in words is the one that stands there: 250 may be said as "متين وخمسين",
/// 10:30 as "عشرة ونص", 2026 as "twenty twenty-six" and a telephone number figure by figure.
internal sealed partial class SpokenNumbers
{
    /// "8.1/10" is two numbers, "3/1/2027" is one.
    [GeneratedRegex(@"\d+[.٫]\d+(?=/\d+(?![\d/]))|\d+(?:[.,:/٫٬-]\d+)*|[^\W\d_]+")] private static partial Regex Written();

    /// The comma in 1,250.75.
    [GeneratedRegex(@"(?<=^\d{1,3}(?:[,٬]\d{3})*)[,٬](?=\d{3}(?:[,٬.٫]|$))")] private static partial Regex Thousands();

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
    /// "15/1" is said as "خمستاشر يناير". A month is a number of its own, never a part of another one.
    private static readonly Dictionary<string, long> months = new()
    {
        ["يناير"] = 1, ["فبراير"] = 2, ["مارس"] = 3, ["ابريل"] = 4, ["مايو"] = 5, ["يونيو"] = 6, ["يونيه"] = 6, ["يوليو"] = 7, ["يوليه"] = 7, ["اغسطس"] = 8, ["سبتمبر"] = 9, ["اكتوبر"] = 10, ["نوفمبر"] = 11, ["ديسمبر"] = 12,
        ["january"] = 1, ["february"] = 2, ["march"] = 3, ["april"] = 4, ["may"] = 5, ["june"] = 6, ["july"] = 7, ["august"] = 8, ["september"] = 9, ["october"] = 10, ["november"] = 11, ["december"] = 12,
    };
    /// Part of an hour, or of one: what it can stand for behind the point or the colon.
    private static readonly Dictionary<string, string[]> parts = new() { ["نص"] = ["30", "5", "50"], ["نصف"] = ["30", "5", "50"], ["half"] = ["30", "5", "50"], ["ربع"] = ["15", "25"], ["الربع"] = ["15", "25"], ["quarter"] = ["15", "25"], ["تلت"] = ["20"], ["ثلث"] = ["20"] };
    private static readonly HashSet<string> units = ["في", "بالميه", "الميه", "المايه", "بالمايه", "percent", "دولار", "dollar", "dollars", "يورو", "euro", "euros", "سنت", "cent", "cents", "قرش", "and", "و", "فاصله", "فاصل", "point", "a", "شرطه", "على", "الساعه", "oclock"];
    private static readonly string[] before = ["و", "ف", "ب", "ل", "ال", "وب", "ول", "وال", "بال", "لل"];

    private readonly List<(string digits, List<string> parts)> written = [];
    /// Up to here they were said, each in its turn: no other number of the text takes its place. `half`: so many parts of the next one,
    /// like the "ten" of 10:30.
    private int at, half;
    public bool Any => written.Count > 0;
    public bool AllSaid => at >= written.Count;

    private static string Digits(string text) => string.Concat(text.Where(char.IsDigit).Select(c => (int)char.GetNumericValue(c)));
    private static string Short(string digits) => digits.TrimStart('0') is { Length: > 0 } n ? n : "0";

    public SpokenNumbers(string text)
    {
        // Written in words ("منهم اتنين") they count, too.
        var group = new List<string>();
        var figure = -1; // where the last one in figures ended
        void Close() { if (group.Count > 0 && One(group) is { } n) written.Add((n.ToString(), [n.ToString()])); group.Clear(); }
        foreach (Match m in Written().Matches(text))
        {
            if (char.IsDigit(m.Value[0])) { Close(); figure = m.Index + m.Length; written.Add((IsDecimal(m.Value) ? $"{Digits(m.Value)}." : Digits(m.Value), [.. Thousands().Replace(m.Value, "").Split('.', ',', ':', '/', '-', '٫', '٬').Select(p => Short(Digits(p)))])); continue; }
            var word = LiveWords.Of(m.Value) is [var one] ? one : "";
            if (Value(word) is null)
            {
                var hour = group.Count > 0 ? One(group) is >= 1 and <= 12 : figure >= 0 && text[figure..m.Index].All(char.IsWhiteSpace) && int.TryParse(written[^1].digits, out var before) && before is >= 1 and <= 12;
                Close();
                // "عشرة ونص", "تلاتة إلا ربع" as they are written: said in the same words, they are the same.
                if (Part(word) is { } part) written.Add((hour ? "½:" : "½", [part[0]])); else if (word == "الا") written.Add((word, [word]));
                continue;
            }
            if (group.Count > 0 && One([.. group, word]) is null) Close();
            group.Add(word);
        }
        Close();
    }

    private static string Bare(string word) => before.Where(b => word.Length > b.Length + 1 && word.StartsWith(b, StringComparison.Ordinal)).Select(b => word[b.Length..]).FirstOrDefault(w => Plain(w) is not null || parts.ContainsKey(w)) ?? word;

    private static long? Plain(string word)
    {
        if (word.Any(char.IsDigit)) return long.TryParse(Digits(word), out var n) ? n : null; // also "15th"
        if (values.TryGetValue(word, out var value) || months.TryGetValue(word, out value)) return value;
        // "تلتمية", "خمسمائة"
        foreach (var end in new[] { "ميه", "مايه" })
            if (word.Length > end.Length + 1 && word.EndsWith(end, StringComparison.Ordinal) && (word[..^end.Length] == "ربع" ? 4 : values.GetValueOrDefault(word[..^end.Length])) is >= 3 and <= 9 and var hundreds) return hundreds * 100;
        return null;
    }

    private static long? Value(string word) => Plain(word) ?? Plain(Bare(word));
    private static bool IsMonth(string word) => months.ContainsKey(word) || !values.ContainsKey(word) && months.ContainsKey(Bare(word));
    private static string[]? Part(string word) => parts.GetValueOrDefault(word) ?? parts.GetValueOrDefault(Bare(word));

    [GeneratedRegex(@"^\d+[.٫]\d+$")] private static partial Regex Decimal();
    private static bool IsDecimal(string number) => Decimal().IsMatch(Thousands().Replace(number, ""));

    /// "1.5" was said, and the text has no such number: "15" in it is another one.
    public bool HasOtherDecimals(string saidText) => Written().Matches(saidText).Where(m => char.IsDigit(m.Value[0]) && IsDecimal(m.Value)).Any(m => { var said = Thousands().Replace(m.Value, "").Split('.', '٫').Select(p => Short(Digits(p))).ToList(); return !written.Any(w => w.parts.SequenceEqual(said)); });

    public static bool IsNumber(string word) => Value(word) is not null;
    public static bool IsUnit(string word) => units.Contains(word);
    public static bool Is(string word) => Value(word) is not null || Part(word) is not null || word is "الا" || units.Contains(word);

    /// One number out of these, when they are one: "two hundred fifty", "خمسة وعشرين".
    private static long? One(IReadOnlyList<string> said)
    {
        if (said.Count == 1) return Value(said[0]);
        long all = 0, now = 0;
        for (var i = 0; i < said.Count; i++)
        {
            if (Value(said[i]) is not { } n || IsMonth(said[i])) return null;
            // Figures are a number of their own, but for "12 ألف و430".
            if (said[i].Any(char.IsDigit) && !(n is > 0 and < 1000 && now == 0 && (all > 0 && said[i][0] == 'و' || i + 1 < said.Count && Value(said[i + 1]) is 1000 or 1000000))) return null;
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
        if (Rest(said, 0, at, half) is not { } next) return false;
        (at, half) = next;
        return true;
    }

    /// The words from `from` on are the numbers from `which` on, of which `begun` parts were said before. Returns where the text goes on.
    private (int at, int half)? Rest(List<string> said, int from, int which, int begun)
    {
        if (from == said.Count) return (which, begun);
        if (which == written.Count) return null;
        for (var to = said.Count; to > from; to--) if (begun == 0 && IsRead(said[from..to], written[which]) && Rest(said, to, which + 1, 0) is { } next) return next;
        // Only a part of it so far: "عشرة" of 10:30, before a word in between.
        var parts = written[which].parts;
        for (var to = said.Count; to > from; to--)
            if (parts.Count > 1 && begun < parts.Count && One(said[from..to])?.ToString() == parts[begun] && (begun + 1 == parts.Count ? Rest(said, to, which + 1, 0) : Rest(said, to, which, begun + 1)) is { } more) return more;
        return null;
    }

    private static bool IsRead(List<string> said, (string digits, List<string> parts) number)
    {
        if (number.digits == "الا") return said is ["الا"];
        // A half is only said as a half; behind an hour also as its minutes in figures ("10:30"). In words, "خمسة وتلاتين" is another number.
        if (number.digits.StartsWith('½')) return said is [var share] && (Value(share) is null ? Part(share)?[0] == number.parts[0] : number.digits == "½:" && share.All(char.IsDigit) && Short(share) == number.parts[0]);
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
        var raw = new List<string>(); // "000" of 1,250,000 is more than nothing
        // The month may come first, and the year in two pieces.
        bool IsDate(List<string> all) => all.Count > 1 && said.Any(IsMonth) && (all.Count == number.parts.Count && all.Order().SequenceEqual(number.parts.Order()) || all.Count == number.parts.Count + 1 && all.Count > 2 && IsDate([.. all.SkipLast(2), string.Concat(all.TakeLast(2))]));
        var isDecimal = number.digits.Contains('.');
        bool Split(int from)
        {
            // 1.5 is never 15.
            if (from == said.Count) return !isDecimal && groups is [var only] && only == Short(number.digits) || groups.SequenceEqual(number.parts.SkipLast(1)) && number.parts[^1] == "0" /* five o'clock */ || groups.SequenceEqual(number.parts) || IsDate(groups) || !isDecimal && string.Concat(raw) == number.digits;
            for (var to = said.Count; to > from; to--)
            {
                if (One(said[from..to]) is not { } value) continue;
                groups.Add(value.ToString());
                raw.Add(to == from + 1 && said[from].All(char.IsDigit) ? Digits(said[from]) : value.ToString());
                if (Split(to)) return true;
                groups.RemoveAt(groups.Count - 1);
                raw.RemoveAt(raw.Count - 1);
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
