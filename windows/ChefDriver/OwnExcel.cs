using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace ChefDriver;

/// An Excel out of sight, started for one job. It is gone afterwards: when Excel doesn't close by itself, when something went
/// wrong, and when this app ends in the middle of it, however it ends (Windows closes it then). One that the user has taken over,
/// because a file they opened landed in it, is let go instead.
internal sealed class OwnExcel : IDisposable
{
    [StructLayout(LayoutKind.Sequential)] private struct Limits { public long processTime, jobTime; public uint flags; public nuint least, most; public uint processes; public nuint affinity; public uint priority, scheduling; public ulong a, b, c, d, e, f; public nuint memory, jobMemory, peak, jobPeak; }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern SafeFileHandle CreateJobObjectW(nint security, string? name);
    [DllImport("kernel32.dll")] private static extern bool SetInformationJobObject(SafeFileHandle job, int kind, in Limits limits, int size);
    [DllImport("kernel32.dll")] private static extern bool AssignProcessToJobObject(SafeFileHandle job, SafeProcessHandle process);
    private const uint EndsWithUs = 0x2000;

    /// The ones that were started, for the tests.
    internal static readonly ConcurrentQueue<int> Started = [];

    public dynamic App { get; internal set; }
    /// It didn't answer for so long that it was closed.
    public bool TookTooLong { get; private set; }

    private readonly SafeFileHandle job = CreateJobObjectW(0, null);
    private readonly Process process;
    private readonly Timer limit;

    /// `most` is how long the whole job may take: a question nobody can see would keep it waiting for ever.
    public OwnExcel(TimeSpan? most = null)
    {
        var type = Type.GetTypeFromProgID("Excel.Application") ?? throw new InvalidOperationException("Excel isn't installed on this PC");
        App = Activator.CreateInstance(type)!;
        try
        {
            process = Process.GetProcessById(Native.Pid(DirectFiles.Busy(() => (nint)(int)App.Hwnd)));
            Started.Enqueue(process.Id);
            Bind(EndsWithUs);
            AssignProcessToJobObject(job, process.SafeHandle);
        }
        catch { try { App.Quit(); } catch (COMException) { } job.Dispose(); throw; }
        limit = new(_ => { TookTooLong = true; Close(); }, null, most ?? TimeSpan.FromMinutes(3), Timeout.InfiniteTimeSpan);
    }

    private void Bind(uint flags) => SetInformationJobObject(job, 9, new Limits { flags = flags }, Marshal.SizeOf<Limits>());

    private bool IsSeen { get { process.Refresh(); return !process.HasExited && process.MainWindowHandle != 0; } }

    public void Dispose()
    {
        limit.Dispose();
        try
        {
            if (IsSeen) (App.DisplayAlerts, App.ScreenUpdating) = (true, true); // the user's now
            else DirectFiles.Busy<object?>(() => { App.Quit(); return null; });
        }
        catch (Exception e) when (e is COMException or InvalidOperationException) { } // it is closed below
        if (Marshal.IsComObject(App)) Marshal.FinalReleaseComObject(App);
        _ = Task.Run(async () =>
        {
            // Closing takes it a moment. If the app ends before that, Windows closes it.
            try { await process.WaitForExitAsync(new CancellationTokenSource(3000).Token); } catch (OperationCanceledException) { }
            Close();
            job.Dispose();
            process.Dispose();
        });
    }

    private void Close()
    {
        try { if (IsSeen) Bind(0); else if (!process.HasExited) process.Kill(); }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { } // gone already
    }
}
