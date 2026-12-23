using System.Text;

namespace ChefDriver;

/// From which side a text is read, and which language the user speaks with Chef. The same rules as in the shared core (InArabic.swift).
internal static class Sides
{
    private static bool Right(char c) => c is >= '\u0590' and <= '\u08FF' or >= '\uFB1D' and <= '\uFEFC';
    private static readonly System.Text.RegularExpressions.Regex quoted = new("“[^”]*”|«[^»]*»|\"[^\"]*\"");

    /// Not the first letter decides but the whole text: "Excel اتفتح" is Arabic, "Saved as شقق المدينة on the Desktop" is not. What
    /// stands in quotes, names and files belong to neither side.
    public static bool IsArabic(string text)
    {
        if (!text.Any(c => Right(c) && char.IsLetter(c))) return false;
        var open = quoted.Replace(text, " ");
        var (arabic, english, startsRight) = (0, 0, false);
        foreach (var word in (open.Any(char.IsLetter) ? open : text).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries))
        {
            if (!word.Any(char.IsLetter)) continue;
            var isFirst = arabic + english == 0;
            if (word.Any(Right)) { arabic++; startsRight |= isFirst; continue; }
            // "the", "saved": the words of an English sentence. "Excel", "report.xlsx", "v2" are names in any.
            var from = 0;
            var to = word.Length;
            while (from < to && !char.IsLetterOrDigit(word[from])) from++;
            while (to > from && !char.IsLetterOrDigit(word[to - 1])) to--;
            if (isFirst || word[from..to].All(c => char.IsLower(c) || c is '\'' or '’')) english++;
        }
        return arabic > 0 && (startsRight ? arabic * 2 : arabic) >= english;
    }

    /// The language the user speaks with him after these words. A single foreign word ("OK", "Excel") changes nothing.
    public static bool? Speaks(string text, bool? before) =>
        !text.Any(char.IsLetter) ? before : IsArabic(text) || before == true && text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length < 3;

    /// An Arabic text as it is shown, with marks that aren't seen: "… Desktop. Excel …" stays two sentences, and "C++", "@Basil" and
    /// "/Users" stay together. `copied`: the user can copy it, so its names get no marks.
    public static string Shown(string text, bool copied = false) => IsArabic(text) ? Apart(copied ? text : Joined(text)) : text;

    /// Where a sentence or a part of one ends and the next begins with an English word, both would run together from the left.
    private static string Apart(string text)
    {
        var whole = new StringBuilder();
        for (var i = 0; i < text.Length; i++)
        {
            whole.Append(text[i]);
            if (i + 1 >= text.Length || text[i + 1] is not (' ' or '\t' or '\u00A0') || !".,:;!?…،؛؟·•|".Contains(text[i]) && !(")\"”»".Contains(text[i]) && i > 0 && ".!?…".Contains(text[i - 1]))) continue;
            var next = i + 1;
            while (next < text.Length && char.IsWhiteSpace(text[next])) next++;
            if (next < text.Length && !Right(text[next])) whole.Append('\u200F');
        }
        return whole.ToString();
    }

    private static string Joined(string text)
    {
        var (whole, run) = (new StringBuilder(), new StringBuilder());
        foreach (var c in text)
        {
            if (!Right(c) && c != '\n') { run.Append(c); continue; }
            whole.Append(Kept(run.ToString())).Append(c);
            run.Clear();
        }
        return whole.Append(Kept(run.ToString())).ToString();
    }

    private static string Kept(string run)
    {
        if (!run.Any(char.IsLetter)) return run;
        var (from, to) = (0, run.Length);
        // Signs that stand alone, and what ends the sentence around it, are not of the name.
        while (to > from && run[to - 1] is var last && !char.IsLetterOrDigit(last))
        {
            var start = to;
            while (start > from && !char.IsWhiteSpace(run[start - 1])) start--;
            if (run[start..to].Any(char.IsLetterOrDigit) && !".,:;!?…\"'”»".Contains(last) && !(last == ')' && !run[from..to].Contains('('))) break;
            to--;
        }
        while (from < to && run[from] is var first && !char.IsLetterOrDigit(first))
        {
            var end = from;
            while (end < to && !char.IsWhiteSpace(run[end])) end++;
            if (run[from..end].Any(char.IsLetterOrDigit) && !"\"'“«".Contains(first) && !(first == '(' && !run[from..to].Contains(')'))) break;
            from++;
        }
        return from >= to || char.IsLetterOrDigit(run[from]) && char.IsLetterOrDigit(run[to - 1]) ? run : $"{run[..from]}\u200E{run[from..to]}\u200E{run[to..]}";
    }
}
