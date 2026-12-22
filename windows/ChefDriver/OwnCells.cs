using System.Globalization;

namespace ChefDriver;

/// What was written into cells in one task, so that the user isn't asked about it again. A cell counts as long as it still holds
/// just that: when somebody changed it since, it is theirs.
internal static class OwnCells
{
    private const int MostTasks = 8; // a team works side by side
    private static readonly List<(string task, Dictionary<string, string> cells)> tasks = [];

    private static string Key(string path, string sheet, int row, int column) => $"{path}|{sheet}|{row}|{column}".ToLowerInvariant();

    /// `formulas` as Excel gives them for `area`: one, or a grid that counts from 1.
    internal static void Wrote(string task, string path, string sheet, (int row, int column) from, object? formulas)
    {
        if (task.Length == 0) return;
        lock (tasks)
        {
            if (tasks.FindIndex(t => t.task == task) is var at && at < 0) { tasks.Add((task, [])); at = tasks.Count - 1; }
            foreach (var (row, column, text) in Filled(from, formulas, withEmpty: true)) tasks[at].cells[Key(path, sheet, row, column)] = text;
            if (tasks.Count > MostTasks) tasks.RemoveAt(0);
        }
    }

    /// How many of these filled cells hold something else than what this task wrote there.
    internal static int OfOthers(string task, string path, string sheet, IEnumerable<(int row, int column, string text)> filled)
    {
        lock (tasks)
        {
            var own = tasks.FirstOrDefault(t => t.task == task && task.Length > 0).cells;
            return filled.Count(c => own is null || !own.TryGetValue(Key(path, sheet, c.row, c.column), out var text) || !Same(text, c.text));
        }
    }

    internal static IEnumerable<(int row, int column, string text)> Filled((int row, int column) from, object? formulas, bool withEmpty = false)
    {
        static string Text(object? value) => Convert.ToString(value, CultureInfo.InvariantCulture) ?? "";
        if (formulas is object?[,] grid)
        {
            for (var r = 1; r <= grid.GetLength(0); r++) for (var c = 1; c <= grid.GetLength(1); c++) if (Text(grid[r, c]) is var text && (withEmpty || text.Length > 0)) yield return (from.row + r - 1, from.column + c - 1, text);
        }
        else if (Text(formulas) is var one && (withEmpty || one.Length > 0)) yield return (from.row, from.column, one);
    }

    /// The file spells numbers with more digits, and marks newer functions.
    private static bool Same(string a, string b)
    {
        if (a.StartsWith('=')) (a, b) = (Bare(a), Bare(b));
        return a == b || double.TryParse(a, NumberStyles.Float, CultureInfo.InvariantCulture, out var x) && double.TryParse(b, NumberStyles.Float, CultureInfo.InvariantCulture, out var y) && Math.Abs(x - y) <= Math.Abs(x) * 1e-14;
        static string Bare(string formula) => formula.Replace("_xlfn.", "").Replace("_xlws.", "");
    }
}
