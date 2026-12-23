using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;

namespace ChefDriver;

/// The sound of a live conversation. Tests put a pretend one here. Everything is called and answered on the app's thread,
/// except `Heard`.
internal interface ILiveSound : IDisposable
{
    Action Connected { get; set; }
    Action<string> Lost { get; set; }
    /// Chef's answer can be heard in the room, or it is quiet again.
    Action<bool> Speaks { get; set; }
    /// What the microphone hears without Chef's own voice in it, 16,000 numbers a second. Only when it opened the microphone itself.
    Action<float[]> Heard { get; set; }
    /// Gets ready and returns the offer for the other side. `fed`: the sound is handed in with `Feed`.
    Task<string> Open(bool fed);
    void Answer(string sdp);
    /// Whether the user's voice leaves this PC.
    void Mic(bool on);
    /// Whether the answer is let into the room.
    void Gate(bool on);
    void Feed(ReadOnlySpan<float> sound);
    void Shut();
}

/// The same with the web engine of Windows (WebView2), without any window: it has the live connection (WebRTC) and takes
/// Chef's own voice out of the microphone.
internal sealed class LiveSound : ILiveSound
{
    private const string Home = "https://chef.live/";
    public Action Connected { get; set; } = () => { };
    public Action<string> Lost { get; set; } = _ => { };
    public Action<bool> Speaks { get; set; } = _ => { };
    public Action<float[]> Heard { get; set; } = _ => { };

    private CoreWebView2Controller? view;
    private Task? starting;
    private TaskCompletionSource<string>? offer;
    private TaskCompletionSource here = new(TaskCreationOptions.RunContinuationsAsynchronously);
    /// Which opening it is: what still comes from an earlier one, or was closed while it began, doesn't count.
    private int turn;
    private readonly System.Windows.Threading.Dispatcher dispatcher = System.Windows.Threading.Dispatcher.CurrentDispatcher;
    private bool disposed;
    private volatile bool isFed, isOpen, micOn;

    /// Tests: a recording that the web engine takes for the microphone.
    internal static string? Recording { get; set; }

    private async Task Start()
    {
        CoreWebView2Controller? mine = null;
        try
        {
            here = new(TaskCreationOptions.RunContinuationsAsynchronously);
            var arguments = "--autoplay-policy=no-user-gesture-required --disable-background-timer-throttling --disable-renderer-backgrounding";
            if (Environment.GetEnvironmentVariable("CHEF_MUTE") == "1") arguments += " --mute-audio";
            if (Recording is { } file) arguments += $" --use-fake-device-for-media-stream --use-fake-ui-for-media-stream --use-file-for-fake-audio-capture=\"{file}%noloop\"";
            var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Chef Driver", (Environment.GetEnvironmentVariable("CHEF_MUTE") == "1" ? "live-check" : "live") + (SettingsStore.Trial ? "-trial" : "") + (Recording is null ? "" : "-test"));
            var engine = await CoreWebView2Environment.CreateAsync(null, folder, new CoreWebView2EnvironmentOptions(arguments)).WaitAsync(TimeSpan.FromSeconds(20));
            var making = engine.CreateCoreWebView2ControllerAsync(new nint(-3)); // no window: a parent for messages only
            if (await Task.WhenAny(making, Task.Delay(20000)) != making) { CloseLater(making); throw new TimeoutException("the web engine didn't start"); }
            var made = mine = await making;
            if (disposed) { made.Close(); return; }
            view = made;
            var web = made.CoreWebView2;
            (web.Settings.AreDevToolsEnabled, web.Settings.AreDefaultContextMenusEnabled, web.Settings.IsStatusBarEnabled, web.Settings.AreHostObjectsAllowed) = (false, false, false, false);
            web.SetVirtualHostNameToFolderMapping("chef.live", Path.Combine(AppContext.BaseDirectory, "Live"), CoreWebView2HostResourceAccessKind.Deny);
            web.PermissionRequested += (_, e) => (e.State, e.Handled, e.SavesInProfile) = (e.PermissionKind == CoreWebView2PermissionKind.Microphone && e.Uri.StartsWith(Home, StringComparison.OrdinalIgnoreCase) ? CoreWebView2PermissionState.Allow : CoreWebView2PermissionState.Deny, true, false);
            web.NavigationStarting += (_, e) => e.Cancel = !e.Uri.StartsWith(Home, StringComparison.OrdinalIgnoreCase);
            web.NewWindowRequested += (_, e) => e.Handled = true;
            web.ProcessFailed += (_, e) => Failed(made, e.ProcessFailedKind);
            web.WebMessageReceived += (_, e) => Hear(e.WebMessageAsJson);
            web.Navigate(Home + "live.html");
            await here.Task.WaitAsync(TimeSpan.FromSeconds(15));
        }
        catch (Exception e) // no web engine here, or one that can't be used: the reason makes no difference
        {
            if (mine is not null) Drop(mine);
            starting = null;
            throw new LiveProblem(LiveTrouble.Sound, $"{e.GetType().Name}: {e.Message}");
        }
    }

    private static async void CloseLater(Task<CoreWebView2Controller> making) { try { (await making).Close(); } catch (Exception e) when (e is COMException or InvalidOperationException) { } }

    /// Closes the page with everything in it: also its microphone.
    private void Drop(CoreWebView2Controller which)
    {
        if (view == which) view = null;
        try { which.Close(); } catch (Exception e) when (e is COMException or InvalidOperationException) { }
    }

    /// Part of the web engine ended. Some parts it starts again by itself, and the page lives on.
    private void Failed(CoreWebView2Controller which, CoreWebView2ProcessFailedKind kind)
    {
        if (view != which) return;
        var isGone = kind is CoreWebView2ProcessFailedKind.BrowserProcessExited or CoreWebView2ProcessFailedKind.RenderProcessExited or CoreWebView2ProcessFailedKind.RenderProcessUnresponsive;
        // Its sound and its network are helpers, too.
        if (!isGone && kind != CoreWebView2ProcessFailedKind.UtilityProcessExited) return;
        if (isGone) { Drop(which); starting = null; }
        var problem = new LiveProblem(LiveTrouble.Sound, "the web engine: " + kind);
        here.TrySetException(problem);
        _ = here.Task.Exception;
        if (offer?.TrySetException(problem) != true && isOpen) Lost(problem.Message);
    }

    private void Hear(string json)
    {
        if (disposed || JsonNode.Parse(json) is not JsonObject message) return;
        if ((string?)message["what"] != "here" && (int?)message["turn"] != turn) return;
        switch ((string?)message["what"])
        {
            case "here": here.TrySetResult(); break;
            case "offer": offer?.TrySetResult((string?)message["sdp"] ?? ""); break;
            case "connected": if (isOpen) Connected(); break;
            case "lost": if (isOpen) Lost((string?)message["why"] ?? ""); break;
            case "speaks": Speaks((bool?)message["on"] == true); break;
            case "failed":
            {
                var why = $"{(string?)message["step"]}: {(string?)message["why"]}";
                var problem = new LiveProblem((string?)message["step"] == "open" && !isFed ? LiveTrouble.Microphone : LiveTrouble.Sound, why);
                if (offer?.TrySetException(problem) != true && isOpen) Lost(why);
                break;
            }
            case "heard":
            {
                var bytes = Convert.FromBase64String((string?)message["sound"] ?? "");
                var sound = new float[bytes.Length / 2];
                for (var i = 0; i < sound.Length; i++) sound[i] = BitConverter.ToInt16(bytes, i * 2) / 32768f;
                if (isOpen) Heard(sound);
                break;
            }
        }
    }

    private void Tell(string what, Action<JsonObject>? more = null)
    {
        if (view is not { } to || disposed) return;
        var message = new JsonObject { ["what"] = what, ["turn"] = turn };
        more?.Invoke(message);
        try { to.CoreWebView2.PostWebMessageAsJson(message.ToJsonString()); } catch (Exception e) when (e is COMException or InvalidOperationException) { }
    }

    public async Task<string> Open(bool fed)
    {
        var mine = ++turn;
        await (starting ??= Start());
        if (disposed || mine != turn) throw new LiveProblem(LiveTrouble.Sound, "closed");
        (isFed, isOpen, micOn) = (fed, true, false);
        offer = new(TaskCreationOptions.RunContinuationsAsynchronously);
        Tell("open", m => m["microphone"] = !fed);
        try { return await offer.Task.WaitAsync(TimeSpan.FromSeconds(12)); }
        catch (TimeoutException) { throw new LiveProblem(fed ? LiveTrouble.Sound : LiveTrouble.Microphone, "no offer"); }
    }

    public void Answer(string sdp) => Tell("answer", m => m["sdp"] = sdp);
    public void Mic(bool on) { micOn = on; Tell("mic", m => m["on"] = on); }
    public void Gate(bool on) => Tell("gate", m => m["on"] = on);

    /// Any thread.
    public void Feed(ReadOnlySpan<float> sound)
    {
        if (!isFed || !isOpen || !micOn) return;
        var bytes = new byte[sound.Length * 2];
        for (var i = 0; i < sound.Length; i++) BitConverter.TryWriteBytes(bytes.AsSpan(i * 2), (short)(Math.Clamp(sound[i], -1f, 1f) * 32767));
        var text = Convert.ToBase64String(bytes);
        dispatcher.BeginInvoke(() => Tell("feed", m => m["sound"] = text));
    }

    public void Shut()
    {
        (isOpen, micOn) = (false, false);
        turn++;
        Tell("shut");
        offer?.TrySetException(new LiveProblem(LiveTrouble.Sound, "closed"));
        _ = offer?.Task.Exception;
    }

    public void Dispose()
    {
        if (disposed) return;
        Shut();
        disposed = true;
        if (view is { } last) Drop(last);
    }
}
