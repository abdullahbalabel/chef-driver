using System.Text;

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
    /// Names in Latin letters ("Excel") may come back in Arabic ones ("إكسيل"): so many words may be those.
    private readonly int foreign;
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
        words = LiveWords.Plainly(text);
        foreign = words.Any(IsArabic) ? words.Count(w => char.IsAsciiLetter(w[0])) * 2 : 0;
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
        var whole = Said.Length > 0 && !char.IsWhiteSpace(Said[^1]) ? Said[..(Said.LastIndexOf(' ') + 1)] : Said;
        if (IsWrong(whole, isOver: false)) { sure = before; return Now = Verdict.Other; }
        // "تم." is all of it: then it has to be exactly that.
        if (counted < Math.Min(4, wanted.Count)) return Now;
        if (wanted.Count < 4) return Now = row[best] < 1 ? Verdict.Same : Verdict.Other;
        return Now = row[best] <= Math.Max(1.5, counted * 0.3) ? Verdict.Same : Verdict.Other;
    }

    /// The sentence is over: the last word is whole now, and nothing more comes that could make it right.
    public Verdict End()
    {
        // A number said in another order ("99 dollars and 99 cents") must not look as if the end was missing.
        if (words.Count > 0 && LiveWords.Plainly(Said) is [.., var last] && last == words[^1] && Share < 1 && counted >= wanted.Count) (Share, sure) = (1, wanted.Count);
        return Now != Verdict.Other && IsWrong(Said, isOver: true) ? Now = Verdict.Other : Now;
    }

    private static bool IsArabic(string word) => word[0] is >= '\u0621' and <= '\u064A';

    /// The same word, written a little differently: never another name ("لأحمد", "لمحمد").
    private static bool IsNear(string a, string b) => LiveWords.Near(a, b) && a[0] == b[0] && a[1] == b[1] && a[^1] == b[^1];

    private bool IsWrong(string spokenText, bool isOver)
    {
        var spoken = LiveWords.Plainly(spokenText);
        var numbers = new SpokenNumbers(text);
        var number = new List<string>();
        var (strange, latin) = (0, 0);
        bool Fits() { if (numbers.Fit(number)) { number.Clear(); return true; } return false; }
        foreach (var word in spoken)
        {
            if (numbers.Any && (number.Count > 0 && SpokenNumbers.IsUnit(word) || SpokenNumbers.Is(word) && !words.Contains(word) || word.All(char.IsDigit))) { number.Add(word); continue; }
            if (!Fits()) return isMisread = true;
            if (words.Contains(word)) continue;
            if (claims.Contains(word) || word.Length > 3 && word[0] is 'و' or 'ف' && claims.Contains(word[1..]) && !words.Contains(word[1..])) return true;
            if (words.Any(w => IsNear(w, word))) continue;
            // Names in other letters; and now and then a tiny word or a joined one ("عبد الله").
            if (IsArabic(word) ? latin < foreign : words.Any(IsArabic) && latin < 3) { latin++; continue; }
            if (words.Any(w => w.Length > word.Length && word.Length > 2 && (w.StartsWith(word, StringComparison.Ordinal) || w.EndsWith(word, StringComparison.Ordinal)))) continue;
            if (word.Length > 3 || ++strange > 1 + spoken.Count / 15) return true;
        }
        if (isOver && !Fits()) return isMisread = true;
        // Every "not" of the text has to be said, and no other one.
        var nots = LiveWords.Negations(spokenText);
        var to = isOver && Share > 0.97 ? text.Length : sure > 12 ? wanted[sure - 12].at : 0;
        while (to < text.Length && to > 0 && !char.IsWhiteSpace(text[to - 1])) to--;
        return isMisread = nots > LiveWords.Negations(text) || nots < LiveWords.Negations(text[..to]);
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
