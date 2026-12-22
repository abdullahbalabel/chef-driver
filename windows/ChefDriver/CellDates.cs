using System.Globalization;
using System.Text.RegularExpressions;

namespace ChefDriver;

/// Dates on their way into cells. Excel reads 05/10/2026 as May 10 on every PC and leaves 13/10/2026 as text, without a word.
/// Here the order never depends on the PC: yyyy-MM-dd is what it says; with the year last, another date in the same column with a day
/// above 12 shows which number is the day. How that was read is told to the model, and when nothing shows it, nothing is written.
/// (The same rules as `CellDates.swift`, which reads the text first: what comes here open is what only the sheet can show.)
internal static partial class CellDates
{
    internal readonly record struct Cell(DateTime? Date, bool HasTime);

    private enum Order { Unknown, DayFirst, MonthFirst, Mixed }

    [GeneratedRegex(@"^(?<y>[0-9]{4})(?<s>[-/])(?<a>[0-9]{1,2})\k<s>(?<b>[0-9]{1,2})" + Time)] private static partial Regex YearFirst();
    [GeneratedRegex(@"^(?<a>[0-9]{1,2})(?<s>[-/])(?<b>[0-9]{1,2})\k<s>(?<y>[0-9]{4})" + Time)] private static partial Regex YearLast();
    [GeneratedRegex(@"^[0-3]?[0-9]([-/])[0-3]?[0-9]\1[0-9]{2}$")] private static partial Regex ShortYear();
    private const string Time = @"(?:[ T]+(?<h>[0-9]{1,2}):(?<m>[0-9]{2})(?::(?<sec>[0-9]{2}))?(?: ?(?<half>[AaPp])[Mm])?)?$";
    private static readonly string[] named = ["d MMM yyyy", "d MMMM yyyy", "d-MMM-yyyy", "d-MMMM-yyyy", "MMM d, yyyy", "MMMM d, yyyy", "MMM d yyyy", "MMMM d yyyy"];

    /// Arabic digits as 0-9, without the marks for the writing direction.
    private static string Plain(string text) => string.Concat(text.Where(c => c is not ('\u200E' or '\u200F' or '\u061C')).Select(c => char.IsDigit(c) ? (char)('0' + CharUnicodeInfo.GetDecimalDigitValue(c)) : c)).Trim();

    private static DateTime? Date(Match m, bool dayFirst = false)
    {
        int Number(string name) => m.Groups[name].Success ? int.Parse(m.Groups[name].Value, CultureInfo.InvariantCulture) : 0;
        int year = Number("y"), month = Number(dayFirst ? "b" : "a"), day = Number(dayFirst ? "a" : "b"), hour = Number("h"), minute = Number("m"), second = Number("sec");
        if (m.Groups["half"].Success) { if (hour is < 1 or > 12) return null; hour = hour % 12 + (m.Groups["half"].Value is "p" or "P" ? 12 : 0); }
        // Excel knows no days before 1900, and counts one too many in the first weeks. A year like 1447 is another calendar.
        if (year < 1901 || month is < 1 or > 12 || day < 1 || day > DateTime.DaysInMonth(year, month) || hour > 23 || minute > 59 || second > 59) return null;
        return new DateTime(year, month, day, hour, minute, second);
    }

    /// The order these texts show by themselves.
    private static Order Shown(IEnumerable<string> texts)
    {
        var order = Order.Unknown;
        foreach (var text in texts)
        {
            if (YearLast().Match(Plain(text)) is not { Success: true } m) continue;
            bool day = Date(m, true) is not null, month = Date(m) is not null;
            if (day == month) continue; // both could be, or neither
            var own = day ? Order.DayFirst : Order.MonthFirst;
            order = order == Order.Unknown || order == own ? own : Order.Mixed;
        }
        return order;
    }

    /// The dates among `rows`, and what the model has to know about them. `name` gives a cell its name; `there` is the text that is in a column of the sheet already.
    internal static (Cell[,] cells, List<string> notes) Find(string[][] rows, Func<int, int, string> name, Func<int, IEnumerable<string>> there)
    {
        var cells = new Cell[rows.Length, rows.Max(r => r.Length)];
        var notes = new List<string>();
        for (var c = 0; c < cells.GetLength(1); c++)
        {
            var order = Order.Unknown;
            List<(int row, string text)> open = [], bad = [], twoDigits = [];
            for (var r = 0; r < rows.Length; r++)
            {
                if (c >= rows[r].Length || Plain(rows[r][c]) is not { Length: >= 6 and < 40 } text) continue;
                if (YearFirst().Match(text) is { Success: true } iso)
                {
                    if (Date(iso) is { } date) cells[r, c] = new(date, iso.Groups["h"].Success); else bad.Add((r, text));
                }
                else if (YearLast().Match(text) is { Success: true } m)
                {
                    DateTime? day = Date(m, true), month = Date(m);
                    if (day is null && month is null) { if (int.Parse(m.Groups["y"].Value, CultureInfo.InvariantCulture) >= 1901) bad.Add((r, text)); }
                    else if (day is null || month is null || day == month) cells[r, c] = new(day ?? month, m.Groups["h"].Success);
                    else open.Add((r, text));
                }
                else if (ShortYear().IsMatch(text)) twoDigits.Add((r, text));
                else if (DateTime.TryParseExact(text, named, CultureInfo.InvariantCulture, DateTimeStyles.None, out var spelled) && spelled.Year >= 1901) cells[r, c] = new(spelled, false);
            }
            string Where(List<(int row, string text)> some) => name(some[0].row, c) + (some.Count == 1 ? "" : some.Count == 2 ? " and " + name(some[1].row, c) : $" and {some.Count - 1} more below it");
            if (bad.Count > 0) notes.Add($"{Where(bad)} left as text: {bad[0].text} is not a date");
            if (twoDigits.Count > 0) notes.Add($"{Where(twoDigits)} left as text: {twoDigits[0].text} doesn't say which part is the year. Write dates as yyyy-MM-dd");
            if (open.Count == 0) continue;
            order = Shown(rows.Where(r => c < r.Length).Select(r => r[c]));
            var proof = "another date in this column shows";
            if (order == Order.Unknown && Shown(there(c)) is Order.DayFirst or Order.MonthFirst) (order, proof) = (Shown(there(c)), "a date that is in this column already shows");
            if (order == Order.Unknown) throw new InvalidOperationException($"“{open[0].text}” ({name(open[0].row, c)}) can be read as {Said(open[0].text, true)} or as {Said(open[0].text, false)}, so nothing was written. Write every date as yyyy-MM-dd. Other dates where it comes from often show which number is the day; when nothing shows it, ask the user. To keep it as plain text, write '{open[0].text}");
            if (order == Order.Mixed)
            {
                notes.Add($"{Where(open)} left as text: {open[0].text} can be {Said(open[0].text, true)} or {Said(open[0].text, false)}, and this column has both orders. Find out which it is and write it again as yyyy-MM-dd");
                continue;
            }
            var dayFirst = order == Order.DayFirst;
            foreach (var (r, text) in open) { var m = YearLast().Match(text); cells[r, c] = new(Date(m, dayFirst), m.Groups["h"].Success); }
            notes.Add($"{Where(open)} read as {(dayFirst ? "day/month" : "month/day")}, as {proof}: {open[0].text} is {Said(open[0].text, dayFirst)}. Only if that is wrong, write it again as yyyy-MM-dd");
        }
        return (cells, notes);
        static string Said(string text, bool dayFirst) => Date(YearLast().Match(text), dayFirst)!.Value.ToString("d MMMM yyyy", CultureInfo.InvariantCulture);
    }

    /// Whether Excel would make a date or another number of a text that isn't one: 3-4, 1/2, Oct 26, 12E5.
    internal static bool WouldTurn(string text)
    {
        text = text.Trim();
        return text.Length > 0 && (char.IsAsciiDigit(text[0]) && text.AsSpan().IndexOfAny('/', '-') > 0 || Code().IsMatch(text));
    }
    [GeneratedRegex(@"^([0-9]{1,4}[ ,]*)?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[ ,./-]*([0-9]{1,4})?([ ,]+[0-9]{1,4})?$|^[0-9]+e[0-9]+$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Code();

    /// Whether a number format shows a day or a year.
    internal static bool Shows(string format) => Regex.IsMatch(Regex.Replace(format, "\"[^\"]*\"|\\[[^\\]]*\\]|\\\\.", ""), "[yd]", RegexOptions.IgnoreCase);
}
