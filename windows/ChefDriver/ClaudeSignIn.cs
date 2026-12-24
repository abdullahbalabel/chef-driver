using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;

namespace ChefDriver;

/// Signs in to Claude without a terminal: Claude Code opens its own page in the browser, the user agrees there, and Claude Code
/// keeps the sign-in. Chef sees neither a password nor a token.
internal static class ClaudeSignIn
{
    private static Process? running;
    public static bool Busy => running is not null;
    private static bool failed;
    /// The user has so long to agree in the browser.
    internal static TimeSpan Patience { get; set; } = TimeSpan.FromMinutes(10);

    /// What a Claude Code session around Chef has set must not lead the sign-in elsewhere than where Chef looks for it afterwards.
    internal static ProcessStartInfo Command(string claude)
    {
        var info = new ProcessStartInfo(claude) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true };
        info.ArgumentList.Add("auth");
        info.ArgumentList.Add("login");
        foreach (var name in info.Environment.Keys.Where(k => k.Equals("CLAUDECODE", StringComparison.OrdinalIgnoreCase) || k.StartsWith("CLAUDE_CODE_", StringComparison.OrdinalIgnoreCase)).ToList()) info.Environment.Remove(name);
        return info;
    }

    /// Opens the page; a second time opens it again. True once Claude Code says that it worked. Null when another try took its place.
    public static async Task<bool?> Start(string claude)
    {
        Stop();
        failed = false;
        Process mine;
        try { mine = Process.Start(Command(claude))!; }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { return !(failed = true); }
        using var held = mine;
        running = mine;
        // Nobody reads it, but a full pipe would stop it.
        mine.OutputDataReceived += (_, _) => { };
        mine.ErrorDataReceived += (_, _) => { };
        mine.BeginOutputReadLine();
        mine.BeginErrorReadLine();
        using var limit = new CancellationTokenSource(Patience);
        try { await mine.WaitForExitAsync(limit.Token); }
        catch (OperationCanceledException) { }
        if (running != mine) return null;
        var worked = mine.HasExited && mine.ExitCode == 0;
        Stop();
        failed = !worked;
        return worked;
    }

    public static void Stop()
    {
        if (running is not { } old) return;
        running = null;
        try { if (!old.HasExited) old.Kill(entireProcessTree: true); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
    }

    /// The button and the line under it, for Settings and Setup. `ask`: look again whether he is signed in.
    public static FrameworkElement Row(string claude, Action ask)
    {
        string first = L("Opens Claude's page in your browser. Agree there, and Chef goes on by himself.", "بيفتح صفحة Claude في المتصفح. وافق هناك، وشيف بيكمّل لوحده."), waits = L("Waiting for you in the browser. Nothing there? Press the button again.", "مستنيك في المتصفح. مفيش حاجة هناك؟ دوس على الزرار تاني."), again = L("That didn't work. Press the button to try again.", "ما نفعتش. دوس على الزرار وجرّب تاني.");
        var line = Glow.Text(Busy ? waits : failed ? again : first, 12, opacity: 0.6);
        line.Margin = new(0, 8, 0, 0);
        var button = Glow.Button(L("Sign in", "سجّل الدخول"), async () =>
        {
            line.Text = waits;
            if (await Start(claude) is null) return;
            if (failed) line.Text = again;
            ask(); // it draws the page again, too
        }, filled: true);
        button.HorizontalAlignment = HorizontalAlignment.Left;
        return new StackPanel { Children = { button, line } };
    }
}
