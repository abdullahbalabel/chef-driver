using System.Diagnostics;
using System.IO;
using System.Text.Json.Nodes;
using Xunit;

namespace ChefDriver.Tests;

/// Work on real files in a folder of its own, and with an Excel of its own that nobody sees.
public sealed class DirectFilesTests : IDisposable
{
    private readonly string folder = Directory.CreateTempSubdirectory("chef-direct-").FullName;
    public void Dispose() => Directory.Delete(folder, true);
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
        var before = Process.GetProcessesByName("EXCEL").Length;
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
        await Do("writeCells", Cells("March!D2", "2026-12-22\n+not a formula"));
        Assert.Contains("2026-12-22", (string)(await Do("readCells", new() { ["path"] = file, ["range"] = "" }))["text"]!);
        await Assert.ThrowsAsync<InvalidOperationException>(() => Do("readCells", new() { ["path"] = file, ["range"] = "Nope!A1" }));
        for (var i = 0; i < 40 && Process.GetProcessesByName("EXCEL").Length > before; i++) await Task.Delay(250);
        Assert.Equal(before, Process.GetProcessesByName("EXCEL").Length);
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
        Assert.Equal((28, 28), DirectFiles.Reference("AB28"));
        Assert.Null(DirectFiles.Reference("ABCD1"));
    }
}
