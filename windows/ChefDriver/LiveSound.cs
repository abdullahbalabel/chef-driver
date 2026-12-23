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
    private readonly TaskCompletionSource here = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly System.Windows.Threading.Dispatcher dispatcher = System.Windows.Threading.Dispatcher.CurrentDispatcher;
    private bool disposed;
    private volatile bool isFed, isOpen;

    /// Tests: a recording that the web engine takes for the microphone.
    internal static string? Recording { get; set; }

    private async Task Start()
    {
        try
        {
            var arguments = "--autoplay-policy=no-user-gesture-required --disable-background-timer-throttling --disable-renderer-backgrounding";
            if (Environment.GetEnvironmentVariable("CHEF_MUTE") == "1") arguments += " --mute-audio";
            if (Recording is { } file) arguments += $" --use-fake-device-for-media-stream --use-fake-ui-for-media-stream --use-file-for-fake-audio-capture=\"{file}%noloop\"";
            var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Chef Driver", "live" + (SettingsStore.Trial ? "-trial" : "") + (Recording is null ? "" : "-test"));
            var engine = await CoreWebView2Environment.CreateAsync(null, folder, new CoreWebView2EnvironmentOptions(arguments));
            var made = await engine.CreateCoreWebView2ControllerAsync(new nint(-3)); // no window: a parent for messages only
            if (disposed) { made.Close(); return; }
            view = made;
            var web = made.CoreWebView2;
            (web.Settings.AreDevToolsEnabled, web.Settings.AreDefaultContextMenusEnabled, web.Settings.IsStatusBarEnabled, web.Settings.AreHostObjectsAllowed) = (false, false, false, false);
            web.SetVirtualHostNameToFolderMapping("chef.live", Path.Combine(AppContext.BaseDirectory, "Live"), CoreWebView2HostResourceAccessKind.Deny);
            web.PermissionRequested += (_, e) => (e.State, e.Handled, e.SavesInProfile) = (e.PermissionKind == CoreWebView2PermissionKind.Microphone && e.Uri.StartsWith(Home, StringComparison.OrdinalIgnoreCase) ? CoreWebView2PermissionState.Allow : CoreWebView2PermissionState.Deny, true, false);
            web.NavigationStarting += (_, e) => e.Cancel = !e.Uri.StartsWith(Home, StringComparison.OrdinalIgnoreCase);
            web.NewWindowRequested += (_, e) => e.Handled = true;
            web.ProcessFailed += (_, e) => { offer?.TrySetException(new LiveProblem(LiveTrouble.Sound, e.Reason.ToString())); starting = null; if (view == made) { view = null; if (isOpen) Lost("the web engine ended"); } };
            web.WebMessageReceived += (_, e) => Hear(e.WebMessageAsJson);
            web.Navigate(Home + "live.html");
            await here.Task.WaitAsync(TimeSpan.FromSeconds(15));
        }
        catch (Exception e) when (e is WebView2RuntimeNotFoundException or COMException or TimeoutException or IOException or UnauthorizedAccessException or InvalidOperationException or ArgumentException) { starting = null; throw new LiveProblem(LiveTrouble.Sound, e.Message); }
    }

    private void Hear(string json)
    {
        if (disposed || JsonNode.Parse(json) is not JsonObject message) return;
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
        var message = new JsonObject { ["what"] = what };
        more?.Invoke(message);
        try { to.CoreWebView2.PostWebMessageAsJson(message.ToJsonString()); } catch (Exception e) when (e is COMException or InvalidOperationException) { }
    }

    public async Task<string> Open(bool fed)
    {
        await (starting ??= Start());
        if (disposed) throw new LiveProblem(LiveTrouble.Sound, "closed");
        (isFed, isOpen) = (fed, true);
        offer = new(TaskCreationOptions.RunContinuationsAsynchronously);
        Tell("open", m => m["microphone"] = !fed);
        try { return await offer.Task.WaitAsync(TimeSpan.FromSeconds(12)); }
        catch (TimeoutException) { throw new LiveProblem(fed ? LiveTrouble.Sound : LiveTrouble.Microphone, "no offer"); }
    }

    public void Answer(string sdp) => Tell("answer", m => m["sdp"] = sdp);
    public void Mic(bool on) => Tell("mic", m => m["on"] = on);
    public void Gate(bool on) => Tell("gate", m => m["on"] = on);

    /// Any thread.
    public void Feed(ReadOnlySpan<float> sound)
    {
        if (!isFed || !isOpen) return;
        var bytes = new byte[sound.Length * 2];
        for (var i = 0; i < sound.Length; i++) BitConverter.TryWriteBytes(bytes.AsSpan(i * 2), (short)(Math.Clamp(sound[i], -1f, 1f) * 32767));
        var text = Convert.ToBase64String(bytes);
        dispatcher.BeginInvoke(() => Tell("feed", m => m["sound"] = text));
    }

    public void Shut() { isOpen = false; Tell("shut"); }

    public void Dispose()
    {
        if (disposed) return;
        Shut();
        disposed = true;
        try { view?.Close(); } catch (Exception e) when (e is COMException or InvalidOperationException) { }
        view = null;
    }
}
