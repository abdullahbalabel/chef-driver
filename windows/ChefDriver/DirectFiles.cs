using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;

namespace ChefDriver;

/// The parts of the short way that need Windows: the Recycle Bin, the text of Office files, and cells in Excel. Where it may
/// work, and when the user is asked, is decided in the engine (`DirectWork`).
internal static partial class DirectFiles
{
    public static async Task<JsonObject?> Handle(string method, JsonObject p) => method switch
    {
        "trash" => await Task.Run(() => { Trash((string)p["path"]!); return new JsonObject(); }),
        "documentText" => await Task.Run(() => new JsonObject { ["text"] = DocumentText((string)p["path"]!) }),
        "readCells" => new() { ["text"] = await OnSta(() => ReadCells((string)p["path"]!, (string?)p["range"] ?? "")) },
        "writeCells" => await OnSta(() => WriteCells((string)p["path"]!, (string)p["at"]!, (string)p["text"]!, (bool?)p["onlyCount"] ?? false, (string?)p["task"] ?? "")),
        _ => null,
    };

    // The Recycle Bin

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] private struct Operation { public nint owner; public uint what; public string from; public string? to; public ushort flags; public int aborted; public nint names; public string? title; }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, EntryPoint = "SHFileOperationW")] private static extern int SHFileOperation(ref Operation operation);

    private static void Trash(string path)
    {
        path = Path.GetFullPath(path);
        // Sticks and network drives have no bin: there it would be gone for good.
        if (new DriveInfo(Path.GetPathRoot(path)!).DriveType != DriveType.Fixed) throw new InvalidOperationException("that drive has no Recycle Bin, so nothing was deleted; the user has to do it");
        // Undoable, no progress window, and a warning from Windows if it would be destroyed after all.
        var operation = new Operation { what = 3, from = path + "\0", flags = 0x40 | 0x10 | 0x4 | 0x400 | 0x4000 };
        var problem = SHFileOperation(ref operation);
        if (problem != 0 || operation.aborted != 0 || File.Exists(path) || Directory.Exists(path)) throw new InvalidOperationException($"Windows didn't move it to the Recycle Bin ({problem}); it may be open in an app");
    }

    // The text of Office files, read from the file itself

    private static readonly XNamespace word = "http://schemas.openxmlformats.org/wordprocessingml/2006/main", sheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main",
        drawing = "http://schemas.openxmlformats.org/drawingml/2006/main", links = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    private const long MostXml = 60_000_000;

    public static string DocumentText(string path)
    {
        switch (Path.GetExtension(path).ToLowerInvariant())
        {
            case ".docx" or ".docm":
            {
                using var zip = Open(path);
                var body = Part(zip, "word/document.xml")?.Root?.Element(word + "body") ?? throw new InvalidOperationException("this Word file can't be read");
                var text = new StringBuilder();
                foreach (var part in body.Elements())
                    if (part.Name == word + "tbl") foreach (var row in part.Elements(word + "tr")) text.AppendLine(string.Join("\t", row.Elements(word + "tc").Select(c => string.Join(" ", c.Descendants(word + "p").Select(Line)))));
                    else foreach (var line in part.DescendantsAndSelf(word + "p")) text.AppendLine(Line(line));
                return text.ToString();
                static string Line(XElement p) => string.Concat(p.Descendants().Select(e => e.Name == word + "t" ? e.Value : e.Name == word + "tab" ? "\t" : e.Name == word + "br" ? " " : ""));
            }
            case ".pptx" or ".pptm":
            {
                using var zip = Open(path);
                var slides = zip.Entries.Select(e => (e, SlideName().Match(e.FullName))).Where(s => s.Item2.Success).OrderBy(s => int.Parse(s.Item2.Groups[1].Value)).ToList();
                return string.Join("\n", slides.Select((s, i) => $"Slide {i + 1}\n" + string.Join("\n", Part(zip, s.e.FullName)!.Descendants(drawing + "p").Select(p => string.Concat(p.Descendants(drawing + "t").Select(t => t.Value))).Where(t => t.Length > 0))));
            }
            case ".xlsx" or ".xlsm":
            {
                var book = new Book(path);
                return string.Join("\n", book.Sheets.Select(s => $"Sheet {s}\n" + Table(book.Cells(s), 1, 1, int.MaxValue, int.MaxValue)));
            }
            default: throw new InvalidOperationException($"{Path.GetExtension(path)} files can't be read directly; open it in its app");
        }
    }

    [GeneratedRegex(@"^ppt/slides/slide(\d+)\.xml$")] private static partial Regex SlideName();

    private static ZipArchive Open(string path) => new(new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete), ZipArchiveMode.Read);

    private static XDocument? Part(ZipArchive zip, string name)
    {
        if (zip.GetEntry(name) is not { } entry) return null;
        if (entry.Length > MostXml) throw new InvalidOperationException("this file is too big to read directly");
        using var reader = XmlReader.Create(entry.Open(), new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = MostXml });
        return XDocument.Load(reader);
    }

    /// An Excel file as it was last saved.
    private sealed class Book
    {
        private readonly List<string> shared = [];
        private readonly HashSet<int> dates = [];
        private readonly List<(string name, string part)> sheets = [];
        private readonly string path;
        private readonly int early; // days, in a workbook that counts from 1904

        public IEnumerable<string> Sheets => sheets.Select(s => s.name);

        public Book(string path)
        {
            this.path = path;
            using var zip = Open(path);
            foreach (var item in Part(zip, "xl/sharedStrings.xml")?.Root?.Elements(sheet + "si") ?? []) shared.Add(string.Concat(item.Descendants(sheet + "t").Where(t => t.Parent!.Name != sheet + "rPh").Select(t => t.Value)));
            if (Part(zip, "xl/styles.xml")?.Root is { } styles)
            {
                var own = styles.Element(sheet + "numFmts")?.Elements().Where(f => Regex.IsMatch(Regex.Replace((string?)f.Attribute("formatCode") ?? "", "\"[^\"]*\"|\\[[^\\]]*\\]", ""), "[ymdh]", RegexOptions.IgnoreCase)).Select(f => (int)f.Attribute("numFmtId")!).ToHashSet() ?? [];
                var i = 0;
                foreach (var style in styles.Element(sheet + "cellXfs")?.Elements() ?? []) { if ((int?)style.Attribute("numFmtId") is { } id && (id is >= 14 and <= 22 or >= 45 and <= 47 || own.Contains(id))) dates.Add(i); i++; }
            }
            var targets = Part(zip, "xl/_rels/workbook.xml.rels")?.Root?.Elements().ToDictionary(r => (string)r.Attribute("Id")!, r => (string)r.Attribute("Target")!) ?? [];
            var root = Part(zip, "xl/workbook.xml")?.Root;
            early = (string?)root?.Element(sheet + "workbookPr")?.Attribute("date1904") is "1" or "true" ? 1462 : 0;
            foreach (var s in root?.Element(sheet + "sheets")?.Elements() ?? [])
                if (targets.TryGetValue((string?)s.Attribute(links + "id") ?? "", out var target)) sheets.Add(((string)s.Attribute("name")!, target.StartsWith('/') ? target[1..] : "xl/" + target));
        }

        public bool Has(string name) => sheets.Any(s => s.name.Equals(name, StringComparison.OrdinalIgnoreCase));

        public string Named(string name) => sheets.FirstOrDefault(s => s.name.Equals(name, StringComparison.OrdinalIgnoreCase)).name ?? sheets[0].name;

        /// What the cells show, or with `asWritten` what was put into them: formulas, and dates as numbers.
        public SortedDictionary<(int row, int column), string> Cells(string name, bool asWritten = false)
        {
            var part = name.Length == 0 ? sheets[0].part : sheets.FirstOrDefault(s => s.name.Equals(name, StringComparison.OrdinalIgnoreCase)).part ?? throw new InvalidOperationException($"there is no sheet “{name}”; there are: {string.Join(", ", Sheets)}");
            var cells = new SortedDictionary<(int, int), string>();
            using var zip = Open(path);
            foreach (var cell in Part(zip, part)!.Descendants(sheet + "c"))
            {
                var value = (string?)cell.Element(sheet + "v") ?? "";
                var kind = (string?)cell.Attribute("t");
                if (kind == "s" && int.TryParse(value, out var at) && at < shared.Count) value = shared[at];
                else if (kind == "inlineStr") value = string.Concat(cell.Descendants(sheet + "t").Select(t => t.Value));
                else if (kind == "b") value = value == "1" ? "TRUE" : "FALSE";
                else if (!asWritten && kind is null or "n" && dates.Contains((int?)cell.Attribute("s") ?? -1) && double.TryParse(value, CultureInfo.InvariantCulture, out var day) && day is > 0 and < 2_900_000) value = Show(DateTime.FromOADate(day + early));
                if (asWritten && cell.Element(sheet + "f") is { } formula) value = "=" + formula.Value;
                if (value.Length > 0 && Reference((string?)cell.Attribute("r") ?? "") is { } where) cells[where] = value;
            }
            return cells;
        }
    }

    private static string Show(object? value) => value switch
    {
        null => "", DateTime d => d.TimeOfDay == TimeSpan.Zero ? d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : d.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture),
        IFormattable f => f.ToString(null, CultureInfo.InvariantCulture), _ => value.ToString() ?? "",
    };

    [GeneratedRegex(@"^\$?([A-Za-z]{1,3})\$?(\d{1,7})$")] private static partial Regex CellName();
    internal static (int row, int column)? Reference(string name)
    {
        var m = CellName().Match(name.Trim());
        if (!m.Success) return null;
        var column = m.Groups[1].Value.ToUpperInvariant().Aggregate(0, (sum, c) => sum * 26 + c - 'A' + 1);
        var row = int.Parse(m.Groups[2].Value);
        return row is >= 1 and <= 1048576 && column <= 16384 ? (row, column) : null;
    }

    private static string Name(int row, int column) { var s = ""; for (; column > 0; column = (column - 1) / 26) s = (char)('A' + (column - 1) % 26) + s; return s + row; }

    /// "Sheet2!B2:D9" → the sheet (empty: the first) and its corners.
    private static (string sheet, (int row, int column) from, (int row, int column)? to) Area(string text)
    {
        var at = text.LastIndexOf('!');
        var name = at < 0 ? "" : text[..at].Trim().Trim('\'').Replace("''", "'");
        var ends = (at < 0 ? text : text[(at + 1)..]).Split(':');
        var from = Reference(ends[0]) ?? throw new InvalidOperationException($"“{text}” is not a cell like B2 or Sheet1!A1:C9");
        return (name, from, ends.Length > 1 ? Reference(ends[1]) ?? throw new InvalidOperationException($"“{text}” is not a range like A1:C9") : null);
    }

    /// Rows with their number, cells with tabs between them.
    private static string Table(SortedDictionary<(int row, int column), string> cells, int top, int left, int bottom, int right)
    {
        var inside = cells.Where(c => c.Key.row >= top && c.Key.row <= bottom && c.Key.column >= left && c.Key.column <= right).ToList();
        if (inside.Count == 0) return "(no filled cells)";
        var first = inside.Min(c => c.Key.column);
        var lines = new StringBuilder($"columns from {Regex.Replace(Name(1, first), @"\d", "")}, each line starts with its row number\n");
        foreach (var row in inside.GroupBy(c => c.Key.row).Take(400))
        {
            var byColumn = row.ToDictionary(c => c.Key.column, c => c.Value);
            lines.Append(row.Key).Append('\t').AppendLine(string.Join("\t", Enumerable.Range(first, Math.Min(60, byColumn.Keys.Max() - first + 1)).Select(c => byColumn.GetValueOrDefault(c, ""))));
        }
        return lines.ToString();
    }

    // Excel itself: for writing, and for a workbook that is open now

    [DllImport("ole32.dll")] private static extern int GetRunningObjectTable(int reserved, out IRunningObjectTable table);
    [DllImport("ole32.dll")] private static extern int CreateBindCtx(int reserved, out IBindCtx context);

    /// The workbook as it is open in Excel right now, or null.
    internal static object? OpenNow(string path)
    {
        if (GetRunningObjectTable(0, out var table) != 0 || CreateBindCtx(0, out var context) != 0) return null;
        table.EnumRunning(out var all);
        var one = new IMoniker[1];
        var synced = Synced();
        while (all.Next(1, one, 0) == 0)
        {
            string name;
            try { one[0].GetDisplayName(context, null, out name); } catch (Exception e) when (e is COMException or UnauthorizedAccessException) { continue; }
            if (IsSame(name, path, synced) && table.GetObject(one[0], out var found) == 0) return found;
        }
        return null;
    }

    /// Whether Excel's name for an open workbook means this file. In a folder that OneDrive keeps, it is the file's address on the web.
    internal static bool IsSame(string name, string path, IEnumerable<(string folder, string web, string? id)> synced)
    {
        if (name.Equals(path, StringComparison.OrdinalIgnoreCase)) return true;
        if (!name.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return false;
        name = Uri.UnescapeDataString(name);
        return synced.Any(s =>
        {
            var folder = s.folder.TrimEnd('\\') + '\\';
            if (!path.StartsWith(folder, StringComparison.OrdinalIgnoreCase)) return false;
            string web = s.web.TrimEnd('/'), rest = "/" + path[folder.Length..].Replace('\\', '/');
            return name.Equals(web + rest, StringComparison.OrdinalIgnoreCase) || s.id is { Length: > 0 } && name.Equals($"{web}/{s.id}{rest}", StringComparison.OrdinalIgnoreCase);
        });
    }

    /// The folders OneDrive keeps on this PC, and where they are on the web.
    private static List<(string folder, string web, string? id)> Synced()
    {
        var found = new List<(string, string, string?)>();
        using var all = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\SyncEngines\Providers\OneDrive");
        foreach (var name in all?.GetSubKeyNames() ?? [])
        {
            using var one = all!.OpenSubKey(name);
            if (one?.GetValue("MountPoint") is string { Length: > 3 } folder && one.GetValue("UrlNamespace") is string { Length: > 0 } web) found.Add((folder, web, one.GetValue("CID") as string));
        }
        return found;
    }

    /// One at a time in each file: a team may write into the same one.
    private static readonly System.Collections.Concurrent.ConcurrentDictionary<string, object> turns = new(StringComparer.OrdinalIgnoreCase);
    private static JsonObject WriteCells(string path, string at, string text, bool onlyCount, string task) { lock (turns.GetOrAdd(Path.GetFullPath(path), _ => new())) return WriteNow(path, at, text, onlyCount, task); }

    private static string ReadCells(string path, string range)
    {
        path = Path.GetFullPath(path);
        var area = range.Length == 0 ? default : Area(range);
        if (OpenNow(path) is { } book)
            return Busy(() =>
            {
                dynamic open = book, page = area.sheet is { Length: > 0 } name ? open.Worksheets[name] : range.Length == 0 ? open.ActiveSheet : open.Worksheets[1];
                dynamic part = range.Length == 0 ? page.UsedRange : page.Range[range[(range.LastIndexOf('!') + 1)..]];
                if ((double)part.CountLarge > 40000) part = part.Resize[Math.Min(400, (int)part.Rows.Count), Math.Min(60, (int)part.Columns.Count)];
                int top = part.Row, left = part.Column;
                object? values = part.Value;
                var cells = new SortedDictionary<(int, int), string>();
                if (values is object?[,] grid) { for (var r = 1; r <= grid.GetLength(0); r++) for (var c = 1; c <= grid.GetLength(1); c++) if (Show(grid[r, c]) is { Length: > 0 } v) cells[(top + r - 1, left + c - 1)] = v; }
                else if (Show(values) is { Length: > 0 } v) cells[(top, left)] = v;
                return Table(cells, 1, 1, int.MaxValue, int.MaxValue);
            });
        if (Path.GetExtension(path).ToLowerInvariant() is not (".xlsx" or ".xlsm")) throw new InvalidOperationException("only .xlsx files can be read this way; use file read for csv");
        var saved = new Book(path);
        if (range.Length > 0) { var end = area.to ?? area.from; return Table(saved.Cells(area.sheet), area.from.row, area.from.column, end.row, end.column); }
        return string.Join("\n", saved.Sheets.Select(s => $"Sheet {s}\n" + Table(saved.Cells(s), 1, 1, int.MaxValue, int.MaxValue)));
    }

    /// What goes into a cell: a number, a formula, or text that Excel must not turn into something else.
    internal static object Value(string text)
    {
        if (text.StartsWith('=')) return text;
        if (text.Length > 1 && text[0] == '\'' && text.Any(char.IsDigit)) return text; // meant to stay text already
        var isPlain = Regex.IsMatch(text, @"^-?(0|[1-9]\d{0,14})(\.\d+)?$");
        if (isPlain && double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var number)) return number;
        return text.Length > 0 && ("+-@'".Contains(text[0]) || CellDates.WouldTurn(text) || char.IsDigit(text[0]) && text.All(c => char.IsDigit(c) || c is '.' or ',')) ? "'" + text : text;
    }

    private static JsonObject WriteNow(string path, string at, string text, bool onlyCount, string task)
    {
        path = Path.GetFullPath(path);
        var (name, from, _) = Area(at);
        var rows = text.Replace("\r", "").TrimEnd('\n').Split('\n').Select(r => r.Split('\t')).ToArray();
        int height = rows.Length, width = rows.Max(r => r.Length);
        if ((long)height * width > 50000) throw new InvalidOperationException("that is too much for one go; write fewer rows at a time");
        if (Path.GetExtension(path).ToLowerInvariant() is not (".xlsx" or ".xlsm")) throw new InvalidOperationException("only .xlsx files can be filled in this way");
        var open = OpenNow(path);
        var area = $"{Name(from.row, from.column)}:{Name(from.row + height - 1, from.column + width - 1)}";
        // A sheet that isn't there yet is added at the end when it is written to.
        dynamic? Existing(dynamic book) { try { return name.Length > 0 ? book.Worksheets[name] : book.Worksheets[1]; } catch (COMException) { return null; } }
        dynamic Page(dynamic book)
        {
            if (Existing(book) is { } there) return there;
            var added = book.Worksheets.Add(After: book.Worksheets[book.Worksheets.Count]);
            try { added.Name = name; } catch (COMException) { added.Delete(); throw new InvalidOperationException($"“{name}” can't be the name of a sheet"); }
            return added;
        }
        // Before anything changes, and before anybody is asked: it throws when a date can't be known.
        (CellDates.Cell[,] cells, List<string> notes) Dates(Func<int, IEnumerable<string>> there) => CellDates.Find(rows, (r, c) => Name(from.row + r, from.column + c), c => there(from.column + c));
        (CellDates.Cell[,] cells, List<string> notes) DatesOn(dynamic? page) => Dates(c => page is null ? [] : Texts(page, c));
        // Cells this task filled in itself don't count, as long as nobody changed them.
        if (onlyCount)
        {
            if (open is null && !File.Exists(path)) { Dates(_ => []); return new() { ["filled"] = 0 }; }
            if (open is not null) return new() { ["filled"] = Busy(() => { dynamic? page = Existing(open); DatesOn(page); return page is null ? 0 : OwnCells.OfOthers(task, path, (string)page.Name, OwnCells.Filled(from, (object?)page.Range[area].Formula)); }) };
            var closed = new Book(path);
            if (name.Length > 0 && !closed.Has(name)) { Dates(_ => []); return new() { ["filled"] = 0 }; }
            var there = closed.Cells(name, asWritten: true);
            Dates(column => there.Where(c => c.Key.column == column).Select(c => c.Value));
            return new() { ["filled"] = OwnCells.OfOthers(task, path, closed.Named(name), there.Where(c => c.Key.row >= from.row && c.Key.row < from.row + height && c.Key.column >= from.column && c.Key.column < from.column + width).Select(c => (c.Key.row, c.Key.column, c.Value))) };
        }
        var values = new object[height, width];
        for (var r = 0; r < height; r++) for (var c = 0; c < width; c++) values[r, c] = c < rows[r].Length ? Value(rows[r][c]) : "";
        // Fills in the cells and gives what the model has to know about them, on lines of their own.
        string Fill(dynamic book)
        {
            (CellDates.Cell[,] dates, List<string> notes) = DatesOn(Existing(book));
            var page = Page(book);
            Date(book, page, from, dates, values);
            page.Range[area].Formula = values;
            Widen(page, from, dates);
            OwnCells.Wrote(task, path, (string)page.Name, from, (object?)page.Range[area].Formula);
            return string.Concat(notes.Take(12).Select(n => "\n" + n));
        }
        if (open is not null) return Busy(() =>
        {
            var more = Fill(open);
            // Open in an Excel that nobody sees: nobody could save it there either.
            if (!(bool)((dynamic)open).Application.Visible) { ((dynamic)open).Save(); return new JsonObject { ["note"] = $"filled in {area} of {Path.GetFileName(path)} and saved it{more}" }; }
            return new JsonObject { ["note"] = $"filled in {area} in the workbook that is open in Excel; it is not saved yet{more}" };
        });

        // Not open: an Excel of its own, out of sight, that is closed again.
        using var own = new OwnExcel();
        try
        {
            var excel = own.App;
            Busy(() => (excel.Visible, excel.DisplayAlerts, excel.ScreenUpdating) = (false, false, false));
            excel.AutomationSecurity = 3; // macros stay off
            var isNew = !File.Exists(path);
            string more;
            // Without the empty passwords a protected workbook asks for one, where nobody sees it.
            dynamic book = Busy(() => isNew ? excel.Workbooks.Add() : excel.Workbooks.Open(path, 0, Password: "", WriteResPassword: ""));
            try
            {
                if (!isNew && (bool)book.ReadOnly) throw new InvalidOperationException("that workbook is in use or read-only, so nothing was written");
                if (isNew && name.Length > 0) book.Worksheets[1].Name = name;
                more = Busy(() => Fill(book));
                if (isNew) Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                Busy<object?>(() => { if (isNew) book.SaveAs(path, 51); else book.Save(); return null; });
            }
            finally { try { Busy<object?>(() => { book.Close(false); return null; }); } catch (InvalidOperationException) { } } // Excel is closed anyway; what was saved is saved
            return new() { ["note"] = $"filled in {area} of {Path.GetFileName(path)} and saved it{more}" };
        }
        catch (Exception e) when (own.TookTooLong) { throw new InvalidOperationException("Excel didn't answer for minutes and was closed; look at the file before you write again", e); }
        catch (COMException e) { throw new InvalidOperationException("Excel says: " + e.Message); }
    }

    /// The text in a column of a sheet.
    private static IEnumerable<string> Texts(dynamic page, int column)
    {
        dynamic? part = page.Application.Intersect(page.UsedRange, page.Columns[column]);
        object? values = part?.Value;
        return values is object?[,] many ? many.OfType<string>() : values is string one ? [one] : [];
    }

    /// Puts the dates into `values` as the numbers Excel keeps them in, and gives their cells the look of a date. A look for dates that is there already stays.
    private static void Date(dynamic book, dynamic page, (int row, int column) from, CellDates.Cell[,] dates, object[,] values)
    {
        var early = (bool)book.Date1904 ? 1462 : 0;
        foreach (var (top, bottom, c, hasTime) in Runs(dates))
        {
            var isShown = true;
            void Look(int first, int last)
            {
                dynamic part = page.Range[$"{Name(from.row + first, from.column + c)}:{Name(from.row + last, from.column + c)}"];
                if ((object?)part.NumberFormat is string look) { if (!CellDates.Shows(look)) part.NumberFormat = hasTime ? "yyyy-mm-dd hh:mm" : "yyyy-mm-dd"; }
                else { var middle = (first + last) / 2; Look(first, middle); Look(middle + 1, last); }
            }
            try { Look(top, bottom); } catch (COMException e) when ((uint)e.HResult == 0x800A03EC) { isShown = false; } // a protected sheet: Excel gives the look itself
            for (var r = top; r <= bottom; r++) values[r, c] = isShown ? dates[r, c].Date!.Value.ToOADate() - early : Show(dates[r, c].Date);
        }
    }

    /// Dates that would only show as ###.
    private static void Widen(dynamic page, (int row, int column) from, CellDates.Cell[,] dates)
    {
        foreach (var (top, bottom, c, _) in Runs(dates))
            try
            {
                if (((string?)page.Cells[from.row + top, from.column + c].Text)?.StartsWith('#') == true) page.Range[$"{Name(from.row + top, from.column + c)}:{Name(from.row + bottom, from.column + c)}"].Columns.AutoFit();
            }
            catch (COMException e) when ((uint)e.HResult == 0x800A03EC) { } // protected
    }

    private static IEnumerable<(int top, int bottom, int column, bool hasTime)> Runs(CellDates.Cell[,] dates)
    {
        for (var c = 0; c < dates.GetLength(1); c++)
            for (var r = 0; r < dates.GetLength(0); r++)
            {
                if (dates[r, c].Date is null) continue;
                var top = r;
                while (r + 1 < dates.GetLength(0) && dates[r + 1, c].Date is not null && dates[r + 1, c].HasTime == dates[top, c].HasTime) r++;
                yield return (top, r, c, dates[top, c].HasTime);
            }
    }

    /// While somebody edits a cell, Excel takes no orders.
    internal static T Busy<T>(Func<T> work)
    {
        for (var i = 0; ; i++)
            try { return work(); }
            catch (COMException e) when ((uint)e.HResult is 0x80010001 or 0x8001010A or 0x800AC472)
            {
                if (i == 8) throw new InvalidOperationException("Excel is busy; a cell may be being edited. Try again in a moment");
                Thread.Sleep(250);
            }
            catch (COMException e) { throw new InvalidOperationException("Excel says: " + e.Message); }
    }

    private static Task<T> OnSta<T>(Func<T> work)
    {
        var done = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        var thread = new Thread(() =>
        {
            try { done.SetResult(work()); } catch (Exception e) { done.SetException(e); }
            GC.Collect();
            GC.WaitForPendingFinalizers(); // lets go of Excel, so it can close
        }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        return done.Task;
    }
}
