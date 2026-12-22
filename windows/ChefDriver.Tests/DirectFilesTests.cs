using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using Xunit;

namespace ChefDriver.Tests;

/// Work on real files in a folder of its own, and with an Excel of its own that nobody sees.
public sealed class DirectFilesTests : IDisposable
{
    private readonly string folder = Directory.CreateTempSubdirectory("chef-direct-").FullName;
    public void Dispose()
    {
        for (var i = 0; ; i++) try { Directory.Delete(folder, true); return; } catch (IOException) when (i < 20) { Thread.Sleep(100); } // Windows lets go of the files of a killed Excel a moment later
    }
    private static bool HasExcel => Type.GetTypeFromProgID("Excel.Application") is not null;
    private static async Task<JsonObject> Do(string method, JsonObject p) => (await DirectFiles.Handle(method, p))!;

    [Fact]
    public async Task ADeletedFileIsInTheRecycleBin()
    {
        var file = Path.Combine(folder, "chef test ملف.txt");
        File.WriteAllText(file, "x");
        await Do("trash", new() { ["path"] = file.Replace('\\', '/') });
        Assert.False(File.Exists(file));
    }

    [Fact]
    public async Task FillsAnExcelFileAndReadsItBack()
    {
        if (!HasExcel) return;
        var file = Path.Combine(folder, "costs تكاليف.xlsx");
        JsonObject Cells(string at, string text, bool count = false) => new() { ["path"] = file, ["at"] = at, ["text"] = text, ["onlyCount"] = count };
        Assert.Equal(0, (int)(await Do("writeCells", Cells("A1", "x", true)))["filled"]!);
        await Do("writeCells", Cells("March!A1", "Name\tCost\nقلم\t12\nBook\t30.5\nCode\t007\nSum\t=SUM(B2:B3)"));
        Assert.Equal(4, (int)(await Do("writeCells", Cells("March!A1", "a\tb\nc\td", true)))["filled"]!);
        var text = (string)(await Do("readCells", new() { ["path"] = file, ["range"] = "March!A1:B5" }))["text"]!;
        Assert.Contains("قلم\t12", text);
        Assert.Contains("Sum\t42.5", text);
        Assert.Contains("Code\t007", text);
        // A sheet that isn't there yet is added; March stays as it is.
        Assert.Equal(0, (int)(await Do("writeCells", Cells("ملخص!A1", "x", true)))["filled"]!);
        await Do("writeCells", Cells("ملخص!A1", "Total\t=SUM(March!B2:B3)"));
        Assert.Equal(2, (int)(await Do("writeCells", Cells("ملخص!A1", "a\tb", true)))["filled"]!);
        await Do("writeCells", Cells("March!D2", "2026-12-22\n+not a formula\n'05/10/2026\n1/2\nOct 2026\n5%"));
        // A real date, whatever the region of this PC; what isn't clearly one stays what was written.
        var written = (string)(await Do("readCells", new() { ["path"] = file, ["range"] = "March!D2:D7" }))["text"]!;
        foreach (var cell in new[] { "2026-12-22", "+not a formula", "05/10/2026", "1/2", "Oct 2026", "0.05" }) Assert.Contains("\t" + cell + "\r\n", written + "\r\n");
        await Do("writeCells", Cells("Dates!A1", "Day\n2026-10-05\n2026-10-23 14:30\n2026-05-10"));
        await Do("writeCells", Cells("Dates!B2", "=A2+1\n=YEAR(A3)&\"-\"&MONTH(A3)&\"-\"&DAY(A3)\n=ISNUMBER(A4)"));
        written = (string)(await Do("readCells", new() { ["path"] = file, ["range"] = "Dates!A1:B4" }))["text"]!;
        foreach (var cell in new[] { "2026-10-05", "2026-10-23 14:30\t2026-10-23", "2026-05-10\tTRUE" }) Assert.Contains(cell, written);
        Assert.Contains("2026-12-22", (string)(await Do("readCells", new() { ["path"] = file, ["range"] = "" }))["text"]!);
        await Assert.ThrowsAsync<InvalidOperationException>(() => Do("readCells", new() { ["path"] = file, ["range"] = "Nope!A1" }));
        await Gone(OwnExcel.Started);
    }

    private static async Task Gone(IEnumerable<int> processes, int seconds = 10)
    {
        static bool Runs(int id) { try { using var p = Process.GetProcessById(id); return p.ProcessName == "EXCEL"; } catch (ArgumentException) { return false; } }
        for (var i = 0; i < seconds * 5 && processes.Any(Runs); i++) await Task.Delay(200);
        Assert.DoesNotContain(processes, Runs);
    }

    /// Stands for an Excel that says no to everything, as one does while it is still busy with a cloud folder.
    public sealed class Stubborn { public void Quit() => throw new COMException("busy", unchecked((int)0x80010001)); }

    [Fact]
    public async Task AnExcelThatWontCloseIsClosed()
    {
        if (!HasExcel) return;
        var own = new OwnExcel();
        var id = OwnExcel.Started.Last();
        object real = own.App;
        own.App = new Stubborn();
        own.Dispose();
        await Gone([id]);
        GC.KeepAlive(real);
    }

    [Fact]
    public async Task AnExcelThatNeverAnswersIsClosed()
    {
        if (!HasExcel) return;
        var own = new OwnExcel(TimeSpan.FromSeconds(1));
        await Gone([OwnExcel.Started.Last()], 5);
        Assert.True(own.TookTooLong);
        own.Dispose();
    }

    [Fact]
    public async Task ALockedWorkbookIsAnErrorNotAWait()
    {
        if (!HasExcel) return;
        var file = UsersBook(book => book.Password = "secret");
        var writing = Do("writeCells", new() { ["path"] = file, ["at"] = "A1", ["text"] = "x" });
        Assert.Same(writing, await Task.WhenAny(writing, Task.Delay(20000)));
        await Assert.ThrowsAsync<InvalidOperationException>(() => writing);
        await Gone(OwnExcel.Started);
    }

    /// The app ends right after writing, or is killed in the middle of it: Excel goes with it.
    [Theory]
    [InlineData("ends")]
    [InlineData("killed")]
    public async Task ExcelEndsWithTheApp(string how)
    {
        if (!HasExcel) return;
        var dotnet = Environment.GetEnvironmentVariable("DOTNET_HOST_PATH") ?? Path.Combine(Environment.GetEnvironmentVariable("DOTNET_ROOT") ?? "", "dotnet.exe");
        using var app = Process.Start(new ProcessStartInfo(File.Exists(dotnet) ? dotnet : "dotnet", [typeof(DirectFilesTests).Assembly.Location]) { UseShellExecute = false, CreateNoWindow = true, Environment = { [ExcelChild.Name] = folder, [ExcelChild.How] = how } })!;
        var list = Path.Combine(folder, "started.txt");
        for (var i = 0; i < 300 && !File.Exists(list); i++) await Task.Delay(100);
        if (how == "killed") app.Kill();
        Assert.True(app.WaitForExit(30000));
        var started = File.ReadAllLines(list).Select(int.Parse).ToList();
        Assert.NotEmpty(started);
        await Gone(started, 2);
    }

    /// Writes into a new workbook and reads it back.
    private async Task<(string note, string text)> Written(string cells, string? first = null, string at = "A1")
    {
        var file = Path.Combine(folder, Guid.NewGuid().ToString("N")[..6] + " فواتير.xlsx");
        if (first is not null) await Do("writeCells", new() { ["path"] = file, ["at"] = "A1", ["text"] = first });
        var note = (string)(await Do("writeCells", new() { ["path"] = file, ["at"] = at, ["text"] = cells }))["note"]!;
        return (note, ((string)(await Do("readCells", new() { ["path"] = file, ["range"] = "" }))["text"]!).Replace("\r", ""));
    }

    // Excel reads 05/10/2026 as May 10 and leaves 13/10/2026 as text, without a word about it.
    [Fact]
    public async Task ADateIsNeverTurnedAround()
    {
        if (!HasExcel) return;
        var (note, text) = await Written("رقم\tالتاريخ\n1001\t05/10/2026\n1002\t13/10/2026\n1003\t2/10/2026\n1004\t2026-10-06\n1005\t2026/10/07\n1006\t٠٨/١٠/٢٠٢٦\n1007\t09-10-2026 14:30\n1008\t10 Oct 2026");
        foreach (var row in new[] { "1001\t2026-10-05\n", "1002\t2026-10-13\n", "1003\t2026-10-02\n", "1004\t2026-10-06\n", "1005\t2026-10-07\n", "1006\t2026-10-08\n", "1007\t2026-10-09 14:30\n", "1008\t2026-10-10\n" }) Assert.Contains(row, text);
        Assert.Contains("B2 and 3 more below it read as day/month, as another date in this column shows", note);
    }

    [Fact]
    public async Task OnlyRealDatesAreWrittenAsDates()
    {
        if (!HasExcel) return;
        // Excel itself counts on from them and spells them out.
        var (_, text) = await Written("05/10/2026\t=A1+1\t=TEXT(A1,\"yyyy-mm-dd\")\n25/10/2026\t=A2+1\t=TEXT(A2,\"yyyy-mm-dd\")\n31/02/2026\t=ISTEXT(A3)\tx");
        Assert.Contains("2026-10-05\t2026-10-06\t2026-10-05", text);
        Assert.Contains("2026-10-25\t2026-10-26\t2026-10-25", text);
        Assert.Contains("31/02/2026\tTRUE", text);
    }

    [Fact]
    public async Task ADayAboveTwelveDecidesForItsColumn()
    {
        if (!HasExcel) return;
        var (note, text) = await Written("10/05/2026\n10/25/2026\n11/06/2026");
        Assert.Contains("1\t2026-10-05\n2\t2026-10-25\n3\t2026-11-06", text);
        Assert.Contains("month/day", note);
        // What is in the column already counts too.
        (_, text) = await Written("11/06/2026", first: "=\"10/25/2026\"", at: "A2");
        Assert.Contains("2\t2026-11-06", text);
    }

    [Fact]
    public async Task WhatCannotBeKnownIsSaid()
    {
        if (!HasExcel) return;
        // Nothing shows which number is the day: refused before anybody is asked, and nothing is made.
        foreach (var count in new[] { true, false }) Assert.Contains("nothing was written", (await Assert.ThrowsAsync<InvalidOperationException>(() => Do("writeCells", new() { ["path"] = Path.Combine(folder, "unknown.xlsx"), ["at"] = "A1", ["text"] = "Date\n05/10/2026", ["onlyCount"] = count }))).Message);
        Assert.False(File.Exists(Path.Combine(folder, "unknown.xlsx")));
        // Both orders in one column: no guess.
        var (note, text) = await Written("25/10/2026\n10/26/2026\n05/10/2026");
        Assert.Contains("1\t2026-10-25\n2\t2026-10-26\n3\t05/10/2026", text);
        Assert.Contains("A3", note);
        Assert.Contains("yyyy-MM-dd", note);
        (note, text) = await Written("05/10/26");
        Assert.Contains("1\t05/10/26", text);
        Assert.Contains("yyyy-MM-dd", note);
    }

    /// A workbook made by the user, with an Excel of the test's own.
    private string UsersBook(Action<dynamic> fill)
    {
        var file = Path.Combine(folder, Guid.NewGuid().ToString("N")[..6] + ".xlsx");
        dynamic excel = Activator.CreateInstance(Type.GetTypeFromProgID("Excel.Application")!)!;
        using var process = Process.GetProcessById(Native.Pid((nint)(int)excel.Hwnd));
        try
        {
            dynamic book = excel.Workbooks.Add();
            fill(book);
            book.SaveAs(file, 51);
            book.Close(false);
        }
        finally { excel.Quit(); if (!process.WaitForExit(1000)) process.Kill(); }
        return file;
    }

    [Fact]
    public async Task TheLookOfTheUsersCellsStays()
    {
        if (!HasExcel) return;
        var file = UsersBook(book =>
        {
            book.Date1904 = true; // as an old Mac made them
            book.Worksheets[1].Range["A1:A2"].NumberFormat = "dd/mm/yyyy";
            book.Worksheets[1].Range["A3"].NumberFormat = "@";
            book.Worksheets[1].Range["C1"].ColumnWidth = 3;
        });
        await Do("writeCells", new() { ["path"] = file, ["at"] = "A1", ["text"] = "05/10/2026\t=TEXT(A1,\"yyyy-mm-dd\")\t2026-10-08\n25/10/2026\t=TEXT(A2,\"yyyy-mm-dd\")\n07/10/2026\t=TEXT(A3,\"yyyy-mm-dd\")" });
        var text = (string)(await Do("readCells", new() { ["path"] = file, ["range"] = "" }))["text"]!;
        Assert.Contains("2026-10-05\t2026-10-05\t2026-10-08", text);
        Assert.Contains("2026-10-25\t2026-10-25", text);
        Assert.Contains("2026-10-07\t2026-10-07", text);
        using var zip = System.IO.Compression.ZipFile.OpenRead(file);
        using var styles = new StreamReader(zip.GetEntry("xl/styles.xml")!.Open());
        Assert.Contains("dd/mm/yyyy", styles.ReadToEnd().Replace("\\", ""));
    }

    // How dates are written on this PC changes nothing.
    [Theory]
    [InlineData("en-US")]
    [InlineData("ar-SA")]
    [InlineData("ar-EG")]
    [InlineData("de-DE")]
    public void TheOrderIsTheSameOnEveryPC(string language)
    {
        var before = System.Globalization.CultureInfo.CurrentCulture;
        try
        {
            System.Globalization.CultureInfo.CurrentCulture = new(language);
            string[][] rows = [["05/10/2026", "2026-10-05"], ["\u200F06/10/2026 2:05 PM", "x"]];
            Assert.Throws<InvalidOperationException>(() => CellDates.Find(rows, (r, c) => "", _ => []));
            var (cells, notes) = CellDates.Find(rows, (r, c) => $"{(char)('A' + c)}{r + 1}", _ => ["23/10/2026"]);
            Assert.Equal(new DateTime(2026, 10, 5), cells[0, 0].Date);
            Assert.Equal(new DateTime(2026, 10, 5), cells[0, 1].Date);
            Assert.Equal(new DateTime(2026, 10, 6, 14, 5, 0), cells[1, 0].Date);
            Assert.Null(cells[1, 1].Date);
            Assert.Equal(["A1 and A2 read as day/month, as a date that is in this column already shows: 05/10/2026 is 5 October 2026. Only if that is wrong, write it again as yyyy-MM-dd"], notes);
        }
        finally { System.Globalization.CultureInfo.CurrentCulture = before; }
    }

    // OneDrive folders, as the Desktop often is: Excel calls the open file by its address on the web.
    [Theory]
    [InlineData("https://d.docs.live.net/12ab/Desktop/%D8%B4%D9%82%D9%82%20March.xlsx", @"C:\Users\me\OneDrive\Desktop\شقق March.xlsx", true)]
    [InlineData("https://d.docs.live.net/12ab/Desktop/شقق%20March.xlsx", @"c:\users\me\onedrive\desktop\شقق march.xlsx", true)]
    [InlineData("https://firm-my.sharepoint.com/personal/me/Documents/Plans/a.xlsx", @"C:\Users\me\OneDrive - Firm\Plans\a.xlsx", true)]
    [InlineData("https://d.docs.live.net/12ab/Desktop/a.xlsx", @"C:\Users\me\OneDrive\a.xlsx", false)]
    [InlineData("https://d.docs.live.net/99ff/Desktop/a.xlsx", @"C:\Users\me\OneDrive\Desktop\a.xlsx", false)]
    [InlineData("https://d.docs.live.net/12ab/Desktop/a.xlsx", @"C:\Users\me\OneDriveOld\Desktop\a.xlsx", false)]
    [InlineData(@"C:\work\a.xlsx", @"C:\Work\A.xlsx", true)]
    public void AnOpenWorkbookInACloudFolderIsFound(string name, string path, bool isSame) =>
        Assert.Equal(isSame, DirectFiles.IsSame(name, path, [(@"C:\Users\me\OneDrive", "https://d.docs.live.net", "12ab"), (@"C:\Users\me\OneDrive - Firm\", "https://firm-my.sharepoint.com/personal/me/Documents/", null)]));

    /// Nobody could save what is written into a workbook that a hidden Excel holds open.
    [Fact]
    public async Task AWorkbookOpenWhereNobodySeesItIsSaved()
    {
        if (!HasExcel) return;
        var file = UsersBook(_ => { });
        using var hidden = new OwnExcel();
        var book = hidden.App.Workbooks.Open(file);
        var note = (string)(await Do("writeCells", new() { ["path"] = file, ["at"] = "A1", ["text"] = "2026-10-05" }))["note"]!;
        Assert.DoesNotContain("not saved", note);
        book.Close(false);
        Assert.Contains("2026-10-05", (string)(await Do("readCells", new() { ["path"] = file, ["range"] = "" }))["text"]!);
    }

    /// What he wrote himself in this task isn't counted: only the user's cells are asked about.
    [Fact]
    public async Task HisOwnCellsAreNotAskedAbout()
    {
        if (!HasExcel) return;
        var file = UsersBook(book => book.Worksheets[1].Range["A1:B1"].Value = "mine");
        string task = Guid.NewGuid().ToString();
        JsonObject Cells(string at, string text, bool count, string? of = null) => new() { ["path"] = file, ["at"] = at, ["text"] = text, ["onlyCount"] = count, ["task"] = of ?? task };
        async Task<int> Filled(string at, string text, string? of = null) => (int)(await Do("writeCells", Cells(at, text, true, of)))["filled"]!;
        const string rows = "Date\tAmount\n05/10/2026\t12.5\n25/10/2026\t0.1\nقلم\t007\nSum\t=SUM(B3:B4)\nMore\t=SUM(B4:B5)";
        Assert.Equal(2, await Filled("A1", "x\ty"));
        await Do("writeCells", Cells("A2", rows, false));
        Assert.Equal(0, await Filled("A2", rows));
        Assert.Equal(2, await Filled("A1", "x\ty\nz\tz")); // the user's row above it
        Assert.Equal(12, await Filled("A2", rows, of: "another task"));
        // Numbers under a sum change what it shows, not who wrote it.
        await Do("writeCells", Cells("B3", "100", false));
        Assert.Equal(0, await Filled("A2", rows));
        // The user changes one of them.
        await Do("writeCells", Cells("B5", "8", false, of: "the user"));
        Assert.Equal(1, await Filled("A2", rows));
        // Asked and answered: his from now on.
        await Do("writeCells", Cells("A1", "x\ty", false));
        Assert.Equal(0, await Filled("A1", "x\ty"));
        // A workbook he made.
        file = Path.Combine(folder, "new.xlsx");
        await Do("writeCells", Cells("ملخص!A1", rows, false));
        Assert.Equal(0, await Filled("ملخص!A1", rows));
        Assert.Equal(12, await Filled("ملخص!A1", rows, of: "another task"));
    }

    [Fact]
    public async Task WhatIsNoDateStaysAsItIs()
    {
        if (!HasExcel) return;
        var cells = new[] { "007", "1234567890123456", "3-4", "1/2", "12E5", "Oct 26", "MAR1", "+966 5", "05/10/1447", "1.2.2026", "فاتورة 05/10/2026", "INV-05-10-2026" };
        var (note, text) = await Written(string.Join("\n", cells) + "\n12.5\n=DATE(2026,10,5)\n=\"05/10/\"&2026\n10%\n-3");
        for (var i = 0; i < cells.Length; i++) Assert.Contains($"\n{i + 1}\t{cells[i]}\n", text);
        Assert.Contains("\n13\t12.5\n14\t2026-10-05\n15\t05/10/2026\n16\t0.1\n17\t-3\n", text);
        Assert.DoesNotContain("\n", note);
    }

    /// The engine, the desktop and Excel together: the model hears how its dates were read, and only another task asks before it replaces them.
    [Fact]
    public async Task TheModelHearsAboutItsDatesAndTheUserIsNotAskedTwice()
    {
        if (!HasExcel) return;
        var place = Directory.CreateDirectory(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "chef-direct-" + Guid.NewGuid().ToString("N")[..8])).FullName;
        try
        {
            using var rig = new Rig();
            rig.Answer = (method, p) => method == "confirm" ? new() { ["approved"] = true } : method is "writeCells" ? DirectFiles.Handle(method, p).GetAwaiter().GetResult() : null;
            var write = $"excel write \"{place.Replace('\\', '/')}/فواتير.xlsx\" \"A1\" \"رقم\\tالتاريخ\\n1001\\t05/10/2026\\n1002\\t26/10/2026\"\n";
            foreach (var reply in new[] { write, write, "done\n" }) rig.Model.Replies.Enqueue(reply);
            await rig.Run("put the invoices in a sheet", 40);
            Assert.DoesNotContain("confirm", rig.Methods);
            Assert.Contains(rig.Model.Requests, r => r.body.Contains("05/10/2026 is 5 October 2026"));
            foreach (var reply in new[] { write, "done\n" }) rig.Model.Replies.Enqueue(reply);
            await rig.Run("do it again", 40);
            Assert.Single(rig.Methods, "confirm");
            await Gone(OwnExcel.Started);
        }
        finally { Directory.Delete(place, true); }
    }

    [Fact]
    public async Task ReadsAWordFileWithoutWord()
    {
        var file = Path.Combine(folder, "plan.docx");
        using (var zip = System.IO.Compression.ZipFile.Open(file, System.IO.Compression.ZipArchiveMode.Create))
        using (var part = new StreamWriter(zip.CreateEntry("word/document.xml").Open()))
            part.Write("""<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>الخطة</w:t></w:r></w:p><w:tbl><w:tr><w:tc><w:p><w:r><w:t>A</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>B</w:t></w:r></w:p></w:tc></w:tr></w:tbl></w:body></w:document>""");
        Assert.Equal(["الخطة", "A\tB"], ((string)(await Do("documentText", new() { ["path"] = file }))["text"]!).Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries));
        await Assert.ThrowsAsync<InvalidOperationException>(() => Do("documentText", new() { ["path"] = Path.Combine(folder, "a.pdf") }));
    }

    [Fact]
    public void ExcelKeepsCodesAsText()
    {
        Assert.Equal(12.5, DirectFiles.Value("12.5"));
        Assert.Equal("'007", DirectFiles.Value("007"));
        Assert.Equal("'1234567890123456", DirectFiles.Value("1234567890123456"));
        Assert.Equal("'+966 5", DirectFiles.Value("+966 5"));
        Assert.Equal("=A1", DirectFiles.Value("=A1"));
        foreach (var text in new[] { "05/10/2026", "5-10", "1/2", "Oct 2026", "2026-13-05" }) Assert.Equal("'" + text, DirectFiles.Value(text));
        foreach (var text in new[] { "'05/10/2026", "5%", "14:30", "قلم" }) Assert.Equal(text, DirectFiles.Value(text));
        Assert.Equal((28, 28), DirectFiles.Reference("AB28"));
        Assert.Null(DirectFiles.Reference("ABCD1"));
    }
}
