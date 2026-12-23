using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

namespace ChefDriver;

/// Which app a window belongs to, and starting apps by name.
internal static class Apps
{
    public readonly record struct Info(string Name, string Bundle, int Pid);

    private static readonly ConcurrentDictionary<string, string> names = new(StringComparer.OrdinalIgnoreCase);
    private static readonly Dictionary<string, string> friendly = new(StringComparer.OrdinalIgnoreCase)
    {
        ["explorer"] = "File Explorer", ["msedge"] = "Microsoft Edge", ["windowsterminal"] = "Terminal", ["applicationframehost"] = "App",
        ["systemsettings"] = "Settings", ["calculatorapp"] = "Calculator", ["cmd"] = "Command Prompt", ["conhost"] = "Command Prompt",
        ["mspaint"] = "Paint",
    };

    public static Info Of(nint window)
    {
        var pid = Native.Pid(window);
        if (Native.Class(window) == "ApplicationFrameWindow")
        {
            // Store apps: the frame belongs to a system process, the content window to the app.
            Native.EnumChildWindows(window, (h, _) =>
            {
                var child = Native.Pid(h);
                if (child == pid) return true;
                pid = child;
                return false;
            }, 0);
        }
        return OfProcess(pid);
    }

    public static Info OfProcess(int pid)
    {
        try
        {
            using var process = Process.GetProcessById(pid);
            var exe = process.ProcessName;
            return new Info(FriendlyName(exe, process), "win." + exe.ToLowerInvariant(), pid);
        }
        catch (ArgumentException) { return new Info("Unknown", "win.unknown", pid); }
    }

    private static string FriendlyName(string exe, Process process) => friendly.TryGetValue(exe, out var known) ? known : names.GetOrAdd(exe, _ =>
    {
        try
        {
            var description = process.MainModule?.FileVersionInfo.FileDescription?.Trim();
            if (!string.IsNullOrEmpty(description) && description.Length <= 50) return description;
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException or FileNotFoundException) { }
        return exe;
    });

    /// Windows a person would call open: visible, titled, not a tool window, not ours. Front to back.
    public static List<nint> Windows()
    {
        var found = new List<nint>();
        Native.EnumWindows((h, _) =>
        {
            if (Native.IsWindowVisible(h) && !Native.IsCloaked(h) && Native.Pid(h) != Environment.ProcessId
                && (Native.GetWindowLongPtr(h, Native.GWL_EXSTYLE) & Native.WS_EX_TOOLWINDOW) == 0
                && Native.Text(h).Length > 0 && Native.Class(h) is not ("Progman" or "WorkerW" or "Shell_TrayWnd")) found.Add(h);
            return true;
        }, 0);
        return found;
    }

    public static List<string> Running() => Windows().Select(h => Of(h).Name).Distinct().Take(25).ToList();

    // Opening

    private static readonly Dictionary<string, string> folders = new(StringComparer.OrdinalIgnoreCase)
    {
        ["downloads"] = "shell:Downloads", ["documents"] = "shell:Personal", ["my documents"] = "shell:Personal", ["desktop"] = "shell:Desktop",
        ["pictures"] = "shell:My Pictures", ["music"] = "shell:My Music", ["videos"] = "shell:My Video", ["recycle bin"] = "shell:RecycleBinFolder",
        ["home"] = "shell:Profile", ["this pc"] = "shell:MyComputerFolder",
    };

    /// Common names whose Start menu entry is called something else.
    private static readonly Dictionary<string, string> aliases = new(StringComparer.OrdinalIgnoreCase)
    {
        ["explorer"] = "file explorer", ["edge"] = "microsoft edge", ["chrome"] = "google chrome", ["vscode"] = "visual studio code", ["vs code"] = "visual studio code",
        ["windows terminal"] = "terminal", ["powershell"] = "windows powershell", ["cmd"] = "command prompt", ["system settings"] = "settings",
        ["teams"] = "microsoft teams", ["calc"] = "calculator", ["microsoft word"] = "word",
        ["microsoft excel"] = "excel", ["microsoft powerpoint"] = "powerpoint",
    };

    private readonly record struct StartEntry(string Name, string Id);
    private static readonly Lazy<Task<List<StartEntry>>> start = new(() => RunSta(ReadStartMenu));
    /// Reads the Start menu ahead of the first `open`.
    public static void Prewarm() => _ = start.Value;

    private static Task<T> RunSta<T>(Func<T> work)
    {
        var done = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        var thread = new Thread(() => { try { done.SetResult(work()); } catch (Exception e) { done.SetException(e); } }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        return done.Task;
    }

    private static List<StartEntry> ReadStartMenu()
    {
        var found = new List<StartEntry>();
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
        foreach (dynamic item in shell.NameSpace("shell:AppsFolder").Items()) found.Add(new StartEntry((string)item.Name, (string)item.Path));
        return found;
    }

    /// The best match for what the model called an app: the same name, then a name starting with it, then one
    /// containing it as whole words. Uninstallers and help files never match unless named in full.
    internal static int Match(string wanted, IReadOnlyList<string> candidates)
    {
        var name = Simplify(wanted);
        if (name.Length == 0) return -1;
        int best = -1, bestScore = 0;
        for (var i = 0; i < candidates.Count; i++)
        {
            var candidate = Simplify(candidates[i]);
            var score = candidate == name ? 1000
                : candidate.Contains("uninstall") || candidate.Contains("help") || candidate.Contains("readme") ? 0
                : candidate.StartsWith(name + " ") ? 500 - candidate.Length
                : (" " + candidate + " ").Contains(" " + name + " ") ? 300 - candidate.Length
                : name.StartsWith(candidate + " ") && candidate.Length >= 4 ? 100 : 0;
            if (score > bestScore) (best, bestScore) = (i, score);
        }
        return best;
    }

    private static string Simplify(string name)
    {
        var text = name.Trim().Trim('"').ToLowerInvariant();
        if (text.EndsWith(".exe") || text.EndsWith(".app")) text = text[..^4];
        return string.Join(' ', text.Split([' ', '\t', '-', '_'], StringSplitOptions.RemoveEmptyEntries));
    }

    /// `New`: the window wasn't there before.
    public readonly record struct Opened(string Message, Info? App, bool Front, nint Window = 0, bool New = false);

    private static readonly HashSet<string> browsers = new(StringComparer.OrdinalIgnoreCase) { "edge", "msedge", "chrome", "firefox", "brave", "safari", "opera", "arc", "vivaldi", "chromium", "duckduckgo", "browser", "متصفح", "المتصفح" };
    /// Any web browser, by the names people and models use. The same names as `TeamPlan.isBrowser`.
    public static bool IsBrowser(string app) => System.Text.RegularExpressions.Regex.Split(app, @"[^\p{L}\p{Nd}]+").Any(browsers.Contains);
    private static bool IsAnyBrowser(string name) => name.Trim().ToLowerInvariant() is "browser" or "web browser" or "the browser" or "متصفح" or "المتصفح";
    /// A browser's ordinary window.
    private static bool IsBrowserWindow(nint window) => BrowserOf(window) is not null && !IsWebApp(window);

    /// A web app in a window of its own (no address bar): not what "open Edge" means.
    private static bool IsWebApp(nint window)
    {
        var brand = Of(window).Bundle switch { "win.msedge" => "Edge", "win.chrome" => "Chrome", "win.brave" => "Brave", _ => null };
        return brand is not null && !Native.Text(window).Replace("\u200B", "").TrimEnd().EndsWith(brand, StringComparison.OrdinalIgnoreCase);
    }

    public static async Task<Opened> OpenApp(string wanted, CancellationToken cancel)
    {
        var name = wanted.Trim();
        if (folders.TryGetValue(name, out var folder))
            return await Shown(folder, cancel) ?? await Launch(new ProcessStartInfo("explorer.exe", folder) { UseShellExecute = false }, name, "win.explorer", cancel);
        if (aliases.TryGetValue(name, out var alias)) name = alias;

        if (IsAnyBrowser(name))
        {
            if (Windows().FirstOrDefault(IsBrowserWindow) is not 0 and var open)
            {
                Activate(open);
                return new Opened($"switched to {Of(open).Name}, the browser that is open", Of(open), await WaitFor(() => Native.GetForegroundWindow() == open, 1000, cancel), open);
            }
            name = DefaultBrowser() switch { "win.chrome" => "google chrome", "win.firefox" => "firefox", "win.brave" => "brave", _ => "microsoft edge" };
        }

        // Already open: bring its front window forward.
        var windows = Windows();
        var webApps = windows.RemoveAll(IsWebApp);
        var index = Match(name, windows.Select(h => Of(h).Name).ToList());
        if (index >= 0)
        {
            Activate(windows[index]);
            var app = Of(windows[index]);
            var front = await WaitFor(() => Native.GetForegroundWindow() == windows[index], 1000, cancel);
            return new Opened($"switched to {app.Name}", app, front, windows[index]);
        }
        if (webApps > 0 && newWindow.ContainsKey(name)) return await OpenNew(name, cancel);
        if (string.Equals(name, "file explorer", StringComparison.OrdinalIgnoreCase))
            return await Launch(new ProcessStartInfo("explorer.exe") { UseShellExecute = false }, name, "win.explorer", cancel);
        if (string.Equals(name, "settings", StringComparison.OrdinalIgnoreCase))
            return await Launch(new ProcessStartInfo("ms-settings:") { UseShellExecute = true }, "Settings", "win.systemsettings", cancel);

        var entries = await start.Value;
        var entry = Match(name, entries.Select(e => e.Name).ToList());
        if (entry < 0) throw new InvalidOperationException($"no app called \"{wanted}\" on this PC");
        return await Launch(new ProcessStartInfo("explorer.exe", "shell:AppsFolder\\" + entries[entry].Id) { UseShellExecute = false }, entries[entry].Name, null, cancel);
    }

    /// The window that shows this folder already, brought to the front; null when there is none.
    private static async Task<Opened?> Shown(string folder, CancellationToken cancel)
    {
        nint window;
        try
        {
            window = await RunSta(() =>
            {
                dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
                var wanted = shell.NameSpace(folder);
                if (wanted is null) return 0;
                string path = wanted.Self.Path, title = wanted.Title;
                foreach (dynamic open in shell.Windows())
                    try
                    {
                        // A window with tabs is there once for each of them: only the tab in front counts.
                        var h = (nint)(long)open.HWND;
                        if (string.Equals((string)open.Document.Folder.Self.Path, path, StringComparison.OrdinalIgnoreCase) && Native.Text(h).StartsWith(title, StringComparison.OrdinalIgnoreCase) && Native.IsWindowVisible(h)) return h;
                    }
                    catch (Exception) { } // a web page, or just closing: Explorer says so in many ways
                return (nint)0;
            }).WaitAsync(TimeSpan.FromSeconds(2), cancel);
        }
        catch (Exception e) when (e is not OperationCanceledException) { return null; }
        if (window == 0) return null;
        Activate(window);
        var front = await WaitFor(() => Native.GetForegroundWindow() == window, 1000, cancel);
        return new Opened($"switched to the window that shows {Native.Text(window)}", Of(window), front, window);
    }

    /// Whether an agent can take this window for its work: a program's ordinary one, and no question of it waits for an answer.
    public static bool CanWorkIn(nint window) => !IsWebApp(window) && Native.GetWindow(window, 4) == 0 && Native.IsWindowEnabled(window) && !Native.IsHungAppWindow(window) && !IsFullScreen(window)
        && (Of(window).Bundle != "win.explorer" || Native.Class(window) == "CabinetWClass"); // not the progress of copying

    /// The desktop, the taskbar and the Start menu: places everybody passes through.
    public static bool IsShell(nint window) => Native.Class(window) is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd" or "XamlExplorerHostIslandWindow" or "Windows.UI.Core.CoreWindow" or "ForegroundStaging";

    public static bool Is(nint window, string app) => Of(window) is var info && (Match(app, [info.Name]) >= 0 || Match(info.Name, [aliases.GetValueOrDefault(app, app)]) >= 0);
    public static bool SameApp(nint a, nint b) => Of(a).Bundle == Of(b).Bundle;

    /// How a second window of a program is asked for.
    private static readonly Dictionary<string, (string exe, string arguments)> newWindow = new(StringComparer.OrdinalIgnoreCase)
    {
        ["microsoft edge"] = ("msedge.exe", "--new-window"), ["google chrome"] = ("chrome.exe", "--new-window"), ["firefox"] = ("firefox.exe", "-new-window about:home"),
        ["word"] = ("winword.exe", "/w"), ["excel"] = ("excel.exe", "/x"), ["powerpoint"] = ("powerpnt.exe", "/B"), ["file explorer"] = ("explorer.exe", ""), ["paint"] = ("mspaint.exe", ""),
    };

    /// Opens a window of its own for an agent of a team, so nothing the user has open is touched.
    public static async Task<Opened> OpenNew(string wanted, CancellationToken cancel)
    {
        var name = aliases.GetValueOrDefault(wanted.Trim(), wanted.Trim());
        if (!newWindow.TryGetValue(name, out var how)) return await OpenApp(wanted, cancel);
        try { return await Launch(new ProcessStartInfo(how.exe, how.arguments) { UseShellExecute = true }, name, null, cancel, isApp: h => Is(h, name)); }
        catch (System.ComponentModel.Win32Exception) when (!Windows().Any(IsWebApp)) { return await OpenApp(wanted, cancel); }
    }

    /// What is seen of a window, without its invisible borders.
    public static Native.RECT Seen(nint window)
    {
        if (Native.DwmGetWindowAttribute(window, 9, out Native.RECT real, 16) == 0 && real.Width > 0) return real;
        Native.GetWindowRect(window, out var full);
        return full;
    }

    /// The whole screen without a frame: a browser after F11, or a film. Its own keys end that, nothing else does.
    public static bool IsFullScreen(nint window)
    {
        if (Native.IsZoomed(window) || Native.IsIconic(window) || (Native.GetWindowLongPtr(window, -16) & 0xC00000) == 0xC00000) return false;
        var (seen, screen) = (Seen(window), Native.MonitorRect(Native.MonitorFromWindow(window, 2)));
        return seen.Left <= screen.Left && seen.Top <= screen.Top && seen.Right >= screen.Right && seen.Bottom >= screen.Bottom;
    }

    /// Puts a window into a part of the screen, whatever it was before: this is its normal position now, so it doesn't jump
    /// back to an old one. Its invisible borders stick out, so that what is seen fills the part. Doesn't wait for the window.
    public static void Put(nint window, Native.RECT place)
    {
        var (left, top, right, bottom) = (0, 0, 0, 0);
        // Maximized or minimized it has other borders: those are counted in the next time (see `Place`).
        if (!Native.IsIconic(window) && !Native.IsZoomed(window) && Native.GetWindowRect(window, out var full) && Seen(window) is var seen)
            (left, top, right, bottom) = (seen.Left - full.Left, seen.Top - full.Top, full.Right - seen.Right, full.Bottom - seen.Bottom);
        var monitor = Native.MonitorFromPoint(new() { X = (place.Left + place.Right) / 2, Y = (place.Top + place.Bottom) / 2 }, 2);
        // A normal position is counted from the corner that the taskbar leaves free.
        var (work, screen) = (Native.WorkArea(monitor), Native.MonitorRect(monitor));
        var isTool = (Native.GetWindowLongPtr(window, Native.GWL_EXSTYLE) & Native.WS_EX_TOOLWINDOW) != 0;
        var (dx, dy) = isTool ? (0, 0) : (work.Left - screen.Left, work.Top - screen.Top);
        var to = new Native.WINDOWPLACEMENT { length = System.Runtime.InteropServices.Marshal.SizeOf<Native.WINDOWPLACEMENT>() };
        if (!Native.GetWindowPlacement(window, ref to)) return;
        (to.flags, to.showCmd) = (4, 4); // without waiting, without taking the keyboard
        to.rcNormalPosition = new() { Left = place.Left - left - dx, Top = place.Top - top - dy, Right = place.Right + right - dx, Bottom = place.Bottom + bottom - dy };
        Native.SetWindowPlacement(window, ref to);
    }

    /// The program behind a browser's window, or null when it isn't one.
    public static string? BrowserOf(nint window) => window != 0 && Of(window).Bundle is "win.msedge" or "win.chrome" or "win.brave" or "win.firefox" or "win.opera" or "win.vivaldi" or "win.arc" or "win.chromium" ? Of(window).Bundle[4..] + ".exe" : null;

    /// A web page in the browser that is there already, as a new tab: the one in `own`, or (without `agent`) the one the
    /// user used last. An agent of a team never leaves his own browser. Only when none is open Windows chooses one.
    public static async Task<Opened> OpenLink(string url, nint own, string? agent, CancellationToken cancel)
    {
        // Only a web address goes on a browser's command line.
        if (!Uri.TryCreate(url, UriKind.Absolute, out var address) || address.Scheme is not ("http" or "https"))
            return agent is null ? await OpenUrl(url, cancel) : throw new InvalidOperationException($"you work in {agent} only; that would open another program"); // "mailto:", "whatsapp:"…
        if (agent is not null && !IsBrowser(agent)) throw new InvalidOperationException($"you work in {agent} only; a teammate does the web");
        var window = own != 0 && IsBrowserWindow(own) ? own : agent is null ? Windows().FirstOrDefault(IsBrowserWindow) : 0;
        if (window == 0)
        {
            if (agent is null) return await OpenUrl(url, cancel);
            var name = aliases.GetValueOrDefault(agent.Trim(), agent.Trim());
            if (!newWindow.TryGetValue(name, out var how)) return await OpenApp(agent, cancel);
            return await Launch(new ProcessStartInfo(how.exe) { UseShellExecute = true, ArgumentList = { how.arguments.Split(' ')[0], url } }, url, null, cancel, isApp: h => Is(h, name));
        }
        var app = Of(window);
        string exe;
        try { using var process = Process.GetProcessById(app.Pid); exe = process.MainModule!.FileName; }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception) { return agent is null ? await OpenUrl(url, cancel) : throw new InvalidOperationException($"couldn't open the link in {app.Name}"); }
        // A browser adds the tab to the window that was used last: make that this one.
        Activate(window);
        await WaitFor(() => Native.GetForegroundWindow() == window, 600, cancel);
        var before = Windows().ToHashSet();
        var title = Native.Text(window);
        Start(new ProcessStartInfo(exe) { UseShellExecute = false, ArgumentList = { url } });
        nint other = 0;
        await WaitFor(() => Native.Text(window) != title || (other = Windows().FirstOrDefault(h => !before.Contains(h) && Of(h).Bundle == app.Bundle)) != 0, 2500, cancel);
        if (other != 0 && Native.Text(window) == title) window = other;
        Activate(window);
        await Task.Delay(250, cancel); // first paint
        return new Opened($"opened {url} in a tab of {app.Name}", app, Native.GetForegroundWindow() == window, window, window == other);
    }

    public static Task<Opened> OpenUrl(string url, CancellationToken cancel) =>
        Launch(new ProcessStartInfo(url) { UseShellExecute = true }, url, null, cancel, url.StartsWith("http", StringComparison.OrdinalIgnoreCase) ? DefaultBrowser() : null);

    /// The browser a team shares: the one that opens the user's links, when a second window of it can be asked for.
    public static string UsualBrowser() => DefaultBrowser() switch { "win.chrome" => "Google Chrome", "win.firefox" => "Firefox", _ => "Microsoft Edge" };

    /// The bundle id of the browser that opens web links, or null when Windows doesn't say.
    private static string? DefaultBrowser()
    {
        using var choice = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice");
        if (choice?.GetValue("ProgId") is not string id) return null;
        using var command = Microsoft.Win32.Registry.ClassesRoot.OpenSubKey(id + @"\shell\open\command");
        if (command?.GetValue(null) is not string line) return null;
        var exe = line.StartsWith('"') ? line[1..].Split('"')[0] : line.Split(' ')[0];
        return "win." + Path.GetFileNameWithoutExtension(exe).ToLowerInvariant();
    }

    public static async Task<Opened> OpenPath(string path, CancellationToken cancel)
    {
        var full = Environment.ExpandEnvironmentVariables(path);
        if (full.StartsWith('~')) full = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) + full[1..];
        full = Path.GetFullPath(full);
        if (!File.Exists(full) && !Directory.Exists(full)) throw new InvalidOperationException($"{path} doesn't exist");
        if (Directory.Exists(full) && await Shown(full.TrimEnd('\\') is { Length: > 2 } plain ? plain : full, cancel) is { } shown) return shown;
        return await Launch(new ProcessStartInfo(full) { UseShellExecute = true }, Path.GetFileName(full.TrimEnd('\\')) is { Length: > 0 } n ? n : full,
                      Directory.Exists(full) ? "win.explorer" : null, cancel);
    }

    /// Starts a program. Tests give a browser a folder of its own here, so the user's is never touched.
    internal static Action<ProcessStartInfo> Start { get; set; } = info => { using (Process.Start(info)) { } };

    /// Starts something and waits for a new or different front window.
    private static async Task<Opened> Launch(ProcessStartInfo info, string name, string? bundle, CancellationToken cancel, string? tabOf = null, Func<nint, bool>? isApp = null)
    {
        var before = Windows().ToHashSet();
        // With `isApp` only a window that wasn't there before counts.
        bool Fits(nint h) => isApp is null ? bundle is null || Of(h).Bundle == bundle : !before.Contains(h) && isApp(h);
        var frontBefore = Native.GetForegroundWindow();
        Start(info);
        nint window = 0;
        var clock = Stopwatch.StartNew();
        await WaitFor(() =>
        {
            var front = Native.GetForegroundWindow();
            if (front != 0 && front != frontBefore && Native.Pid(front) != Environment.ProcessId && Native.Text(front).Length > 0
                && Fits(front)) { window = front; return true; }
            // Windows sometimes opens it behind: take the new window and bring it forward.
            window = Windows().FirstOrDefault(h => !before.Contains(h) && Fits(h));
            // A link that became a tab in a browser that was already open.
            if (window == 0 && tabOf is not null && clock.ElapsedMilliseconds > 900) window = Windows().FirstOrDefault(h => Of(h).Bundle == tabOf);
            if (window == 0) return false;
            Activate(window);
            return Native.GetForegroundWindow() == window;
        }, 8000, cancel);
        if (window == 0) return new Opened($"started {name}; its window hasn't appeared yet", null, true);
        await Task.Delay(250, cancel); // first paint
        var app = Of(window);
        return new Opened($"opened {name}" + (app.Name == name ? "" : $" ({app.Name})"), app, Native.GetForegroundWindow() == window, window, !before.Contains(window));
    }

    private static async Task<bool> WaitFor(Func<bool> condition, int timeoutMs, CancellationToken cancel)
    {
        var clock = Stopwatch.StartNew();
        while (true)
        {
            cancel.ThrowIfCancellationRequested();
            if (condition()) return true;
            if (clock.ElapsedMilliseconds > timeoutMs) return false;
            await Task.Delay(60, cancel);
        }
    }

    /// Brings another app's window to the front. Windows only lets the foreground app do that, so this briefly
    /// joins the input queue of the window that is in front now.
    public static void Activate(nint window)
    {
        if (Native.IsIconic(window)) Native.ShowWindow(window, 9);
        var front = Native.GetForegroundWindow();
        if (front == window) return;
        var ours = Native.GetCurrentThreadId();
        var theirs = front == 0 ? 0 : Native.GetWindowThreadProcessId(front, out _);
        var joined = theirs != 0 && theirs != ours && Native.AttachThreadInput(ours, theirs, true);
        Native.BringWindowToTop(window);
        Native.SetForegroundWindow(window);
        if (joined) Native.AttachThreadInput(ours, theirs, false);
        if (Native.GetForegroundWindow() == window) return;
        // The process that sent the last input may take the foreground: press a key code no keyboard has.
        InputSender.Nudge();
        Native.SetForegroundWindow(window);
    }
}
