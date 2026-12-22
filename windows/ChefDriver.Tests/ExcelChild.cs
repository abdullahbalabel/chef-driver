using System.IO;
using System.Runtime.CompilerServices;

namespace ChefDriver.Tests;

/// The tests started again as a program of their own, which writes into Excel and then ends or is killed.
internal static class ExcelChild
{
    internal const string Name = "CHEF_EXCEL_CHILD", How = "CHEF_EXCEL_CHILD_HOW";

#pragma warning disable CA2255 // the only way to do something in a test assembly that is started as a program
    [ModuleInitializer]
    internal static void Run()
    {
        if (Environment.GetEnvironmentVariable(Name) is not { Length: > 0 } folder) return;
        void Tell() { File.WriteAllLines(Path.Combine(folder, "started.new"), OwnExcel.Started.Select(p => p.ToString())); File.Move(Path.Combine(folder, "started.new"), Path.Combine(folder, "started.txt")); }
        Task Write(int i, string text) => DirectFiles.Handle("writeCells", new() { ["path"] = Path.Combine(folder, $"{i}.xlsx"), ["at"] = "A1", ["text"] = text });
        if (Environment.GetEnvironmentVariable(How) == "killed")
        {
            _ = Write(1, string.Join("\n", Enumerable.Range(1, 5000).Select(i => string.Join("\t", Enumerable.Repeat($"text {i}", 10)))));
            while (OwnExcel.Started.IsEmpty) Thread.Sleep(20);
            Thread.Sleep(150);
            Tell();
            Thread.Sleep(Timeout.Infinite);
        }
        Task.WaitAll(Write(1, "a\tb"), Write(2, "a\tb"));
        Tell();
        Environment.Exit(0);
    }
}
