using System.Text;

namespace ChefDriver;

/// Follows what the live voice says against the text it was given. Chef's state is the only truth: a sentence that isn't his is
/// stopped before it is heard, and he says his own with the voice of this PC.
internal sealed class SpokenCheck
{
    public enum Verdict { Unknown, Same, Other }

    /// Words that say something happened, or didn't. One of these that Chef didn't write is never let through.
    private static readonly HashSet<string> claims = ["خلصت", "خلص", "خلصنا", "وقفت", "وقفنا", "بدات", "ابتديت", "بعت", "بعتت", "بعته", "بعتها", "مسحت", "حذفت", "دفعت", "حفظت", "عملت", "قفلت", "فتحت", "اتبعت", "اتمسح", "اتحذف", "اتدفع", "اتحفظ", "حجزت", "اتحجز", "اشتريت", "طلبت", "حولت", "تم", "مش", "مفيش", "ماعرفتش", "لم", "لن",
        "done", "finished", "stopped", "started", "sent", "deleted", "paid", "saved", "closed", "opened", "booked", "ordered", "bought", "transferred", "not", "never", "failed", "couldnt", "cant"];

    /// The signs in the name of a file, read aloud.
    private static readonly HashSet<string> signs = ["اندرسكور", "اندر", "سكور", "دوت", "نقطه", "داش", "شرطه", "سلاش", "underscore", "dot", "dash", "slash", "at", "hyphen"];

    private readonly string text;
    private readonly List<string> words;
    /// Names in Latin letters ("Excel") may come back in Arabic ones ("إكسيل"): the sounds of each of them.
    private readonly List<string> latin = [];
    /// The letters of the text, `#` for a number (it can be said in many ways), and where each stands in it.
    private readonly List<(char letter, int at)> wanted = [];
    private readonly StringBuilder said = new();
    private double[] row;
    private int counted;
    /// Letters of numbers and names that are said in another way than they are written. They are checked as words: "75" may be said after
    /// the word that follows it.
    private int inOtherWays;
    /// Up to here he certainly said it; whatever came after it may have been something else.
    private int sure;
    /// A no or a number was said wrongly: all of it has to be said again.
    private bool isMisread, isAllSaid;

    public SpokenCheck(string text)
    {
        this.text = text;
        words = LiveWords.Plainly(text);
        if (words.Any(IsArabic)) latin = [.. words.Where(w => char.IsAsciiLetter(w[0])).Select(Sounds)];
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
        return Now = row[best] <= Math.Max(2, counted * 0.3) + inOtherWays ? Verdict.Same : Verdict.Other;
    }

    /// The sentence is over: the last word is whole now, and nothing more comes that could make it right.
    public Verdict End()
    {
        if (Now == Verdict.Other || IsWrong(Said, isOver: true)) return Now = Verdict.Other;
        // Numbers take many letters, or few: they must not make it look as if the end was missing.
        var spoken = LiveWords.Plainly(Said);
        if (Share < 1 && isAllSaid && spoken.Count > 0 && words.Count > 0 && spoken.Count * 4 >= words.Count * 3 && (spoken[^1] == words[^1] || SpokenNumbers.Is(words[^1]) && SpokenNumbers.Is(spoken[^1]))) (Share, sure) = (1, wanted.Count);
        return Now;
    }

    /// All of it has been said, as far as anybody can tell: Codex doesn't say so before somebody else speaks.
    public bool IsWhole
    {
        get
        {
            if (Now != Verdict.Same || Share <= 0.97 && !(LiveWords.Plainly(Said) is [.., var last] && words.Count > 0 && (last == words[^1] || SpokenNumbers.Is(words[^1])))) return false;
            var (misread, all) = (isMisread, isAllSaid);
            var isRight = !IsWrong(Said, isOver: true) && isAllSaid && LiveWords.Plainly(Said).Count * 4 >= words.Count * 3;
            (isMisread, isAllSaid) = (misread, all);
            return isRight;
        }
    }

    /// The last word is one of the text, or the beginning of one: nothing says yet that it goes another way.
    public bool MayGoOn => LiveWords.Plainly(Said) is [.., var last] && words.Any(w => w.StartsWith(last, StringComparison.Ordinal));

    private static bool IsArabic(string word) => word[0] is >= '\u0621' and <= '\u064A';

    /// The same word, written a little differently at its end or with "and" before it: never another name ("محمد", "محمود") or month.
    private static bool IsNear(string a, string b)
    {
        static bool Soft(char c) => c is 'ا' or 'ه' or 'و' or 'ي';
        if (!IsArabic(a) || !IsArabic(b)) return false;
        if (a.Length == b.Length && a.Length > 2 && a[..^1] == b[..^1] && Soft(a[^1]) && Soft(b[^1])) return true;
        if (a.Length > 4 && b == "ا" + a || b.Length > 4 && a == "ا" + b) return true;
        if (Stem(a) is { Length: > 4 } stem && stem == Stem(b) && !(a.EndsWith('ا') && b.EndsWith('ه') || a.EndsWith('ه') && b.EndsWith('ا'))) return true;
        var (less, more) = a.Length < b.Length ? (a, b) : (b, a);
        return less.Length > 2 && more.EndsWith(less, StringComparison.Ordinal) && more[..^less.Length] is "و" or "ف" or "ب" or "ل" or "ال" or "وال" or "بال" or "لل" or "عبد" || more == less + "الله";
    }

    private static readonly HashSet<string> facts = ["الصبح", "الظهر", "العصر", "المغرب", "العشا", "بالليل", "الليل", "بكره", "امبارح", "النهارده", "ريال", "جنيه", "دولار", "درهم", "يورو", "دينار", "am", "pm", "today", "tomorrow", "yesterday", "dollars", "riyals", "pounds", "euros", "permanently"];
    private static readonly string[] done = ["حذف", "مسح", "لغي", "لغا", "حجز", "دفع", "بعت", "ارسل", "نقل", "delet", "cancel", "remov", "book", "paid", "sent", "mov"];

    private bool AreNeighbours(string first, string second)
    {
        static bool Same(string a, string b) => a == b || IsNear(a, b) || SpokenNumbers.IsNumber(a) && SpokenNumbers.IsNumber(b);
        return words.Zip(words.Skip(1)).Any(p => Same(p.First, first) && Same(p.Second, second));
    }

    /// "وتقييمه" is "تقييم". Never one for many ("المستند", "المستندات"), and no other name ("محمود", "محمودي").
    private static string Stem(string word)
    {
        foreach (var start in new[] { "وال", "بال", "لل", "ال", "و", "ف", "ب", "ل" }) if (word.Length > start.Length + 4 && word.StartsWith(start, StringComparison.Ordinal)) { word = word[start.Length..]; break; }
        foreach (var end in new[] { "ها", "ه" }) if (word.Length > end.Length + 4 && word.EndsWith(end, StringComparison.Ordinal)) return word[..^end.Length];
        return word;
    }

    /// The consonants of a word, the same for both kinds of letters.
    private static string Sounds(string word) => string.Concat(word.Replace("ph", "f").Replace("x", "ks").Select(c => c switch
    {
        'b' or 'p' or 'ب' => "b", 't' or 'ت' or 'ط' or 'ث' => "t", 'g' or 'j' or 'ج' or 'غ' => "g", 'd' or 'د' or 'ض' or 'ذ' => "d", 'r' or 'ر' => "r", 's' or 'c' or 'z' or 'س' or 'ص' or 'ز' or 'ش' => "s",
        'f' or 'v' or 'ف' => "f", 'k' or 'q' or 'ك' or 'ق' => "k", 'l' or 'ل' => "l", 'm' or 'م' => "m", 'n' or 'ن' => "n", _ => "",
    }));

    private bool IsLatinName(string word) => IsNamed(word) || new[] { "ال", "بال", "لل", "وال", "و", "ب", "ل" }.Any(b => word.Length > b.Length + 1 && word.StartsWith(b, StringComparison.Ordinal) && IsNamed(word[b.Length..]));

    private bool IsNamed(string word)
    {
        var said = Sounds(word);
        return latin.Any(name =>
        {
            if (said.Length == 0) return name.Length <= 1 || word.Length <= 2;
            var row = new int[name.Length + 1];
            foreach (var c in said) { var corner = 0; for (var j = 1; j <= name.Length; j++) (corner, row[j]) = (row[j], c == name[j - 1] || c == 'k' && name[j - 1] == 's' ? corner + 1 : Math.Max(row[j], row[j - 1])); }
            return row[^1] * 10 >= Math.Max(said.Length, Math.Min(name.Length, said.Length + 2)) * 7 || word.Length <= 4 && said.Length <= 2 && name.Contains(said, StringComparison.Ordinal); // letter by letter: "إكس إل إس إكس"
        });
    }

    /// "هفتح لك" is "هفتحلك", and the other way round, as the text has it.
    private List<string> Joined(List<string> spoken)
    {
        var all = new List<string>();
        for (var i = 0; i < spoken.Count; i++)
        {
            if (spoken[i].Any(char.IsDigit)) { all.Add(spoken[i]); continue; }
            if (i + 1 < spoken.Count && !words.Contains(spoken[i]) && words.Contains(spoken[i] + spoken[i + 1])) { all.Add(spoken[i] + spoken[++i]); continue; }
            var at = words.Contains(spoken[i]) ? -1 : Enumerable.Range(0, Math.Max(0, words.Count - 1)).FirstOrDefault(j => words[j] + words[j + 1] == spoken[i], -1);
            if (at < 0) all.Add(spoken[i]); else all.AddRange([words[at], words[at + 1]]);
        }
        return all;
    }

    private bool IsWrong(string spokenText, bool isOver)
    {
        var spoken = Joined(LiveWords.Plainly(spokenText));
        var numbers = new SpokenNumbers(text);
        var number = new List<string>();
        inOtherWays = 0;
        // Word for word what stands there can't be wrong, however its numbers are written.
        if (spoken.Count <= words.Count && spoken.SequenceEqual(words.Take(spoken.Count))) { isAllSaid = spoken.Count == words.Count; return isMisread = false; }
        var (strange, figures, inTurn) = (0, 0, 0);
        bool Fits() { if (numbers.Fit(number)) { number.Clear(); return true; } return false; }
        foreach (var (at, word) in spoken.Index())
        {
            inTurn++;
            if (numbers.Any && (number.Count > 0 && SpokenNumbers.IsUnit(word) || SpokenNumbers.Is(word) && !(words.Contains(word) && SpokenNumbers.IsUnit(word)))) { number.Add(word); inOtherWays += word.Length; continue; }
            if (!Fits()) return isMisread = true;
            if (words.Contains(word)) continue;
            // "فتحت" of "فتحتلك": who it is done for is still to come. Another word after it, and it is judged again.
            if (!isOver && at == spoken.Count - 1 && words.Any(w => w.Length > word.Length && w.Length <= word.Length + 3 && w[word.Length] == 'ل' && w.StartsWith(word, StringComparison.Ordinal))) continue;
            if (claims.Contains(word) || word.Length > 3 && word[0] is 'و' or 'ف' && claims.Contains(word[1..]) && !words.Contains(word[1..])) return true;
            if (words.Any(w => IsNear(w, word))) continue;
            // "هفتح" of "هفتحلك": the rest of it may still come.
            if (!isOver && at == spoken.Count - 1 && word.Length > 2 && words.Any(w => w.Length <= word.Length + 3 && w.StartsWith(word, StringComparison.Ordinal))) continue;
            // Names in other letters; and now and then a tiny word.
            if (IsArabic(word) ? latin.Count > 0 && (signs.Contains(word) || IsLatinName(word)) : words.Any(IsArabic) && ++figures < 4 || latin.Count + signs.Count > 0 && signs.Contains(word) && text.IndexOfAny(['_', '.', '-', '/', '\\', '@']) >= 0) { inOtherWays += word.Length; continue; }
            // One word put in ("من 93 مراجعة، ووضاح") in the middle of what is read right, word after word, is a slip of the tongue. Only put in:
            // the words on both sides of it stand side by side in the text, so it takes the place of none. What was done, a "not", a
            // number, a day and a currency are never slips.
            if (inTurn > 6 && word.Length > 3 && !SpokenNumbers.Is(word) && !facts.Contains(word) && !done.Any(word.Contains) && (at == spoken.Count - 1 ? !isOver : AreNeighbours(spoken[at - 1], spoken[at + 1]))) { inTurn = 0; inOtherWays += word.Length; continue; }
            if (word.Length > 3 || ++strange > 1 + spoken.Count / 15) return true;
        }
        if (isOver && !Fits() || numbers.HasOtherDecimals(spokenText)) return isMisread = true;
        isAllSaid = numbers.AllSaid;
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
