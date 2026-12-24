using System.Runtime.InteropServices.WindowsRuntime;
using Windows.Devices.Enumeration;
using Windows.Graphics.Imaging;
using Windows.Media.Capture;
using Windows.Media.Capture.Frames;
using Windows.Media.MediaProperties;

namespace ChefDriver;

/// Where pictures come from: the camera, or a film for tests.
internal interface IHandCamera : IDisposable
{
    /// The next picture and its time in seconds. On any thread, one at a time.
    Action<HandFrame, double> Took { get; set; }
    /// It ended by itself.
    Action Ended { get; set; }
    Task Start();
    /// Other apps can't have it as long as this one does.
    bool IsAlone => false;
}

internal enum CameraTrouble { NotAllowed, None, Taken }
internal sealed class CameraException(CameraTrouble why) : Exception(why.ToString()) { public CameraTrouble Why => why; }

/// The camera of this PC. It is on from `Start` to `Dispose` and not a moment longer; its own light shows it.
internal sealed class HandCamera : IHandCamera
{
    public Action<HandFrame, double> Took { get; set; } = (_, _) => { };
    public Action Ended { get; set; } = () => { };
    private MediaCapture? capture;
    private MediaFrameReader? reader;
    private volatile bool over;
    public bool IsAlone { get; private set; }
    private int looking;
    private byte[] points = [];

    private const string Consent = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\webcam";
    /// Whether Windows lets desktop apps see.
    public static bool Allowed
    {
        get
        {
            static bool Denied(Microsoft.Win32.RegistryKey root, string path) { using var key = root.OpenSubKey(path); return key?.GetValue("Value") as string == "Deny"; }
            return !Denied(Microsoft.Win32.Registry.LocalMachine, Consent) && !Denied(Microsoft.Win32.Registry.CurrentUser, Consent) && !Denied(Microsoft.Win32.Registry.CurrentUser, Consent + @"\NonPackaged");
        }
    }

    public async Task Start()
    {
        if (!Allowed) throw new CameraException(CameraTrouble.NotAllowed);
        // One with colours: the other kind in many laptops only knows the owner's face. The one in the lid before one that stands on the desk,
        // and a real one before those that programs make up.
        var found = (await MediaFrameSourceGroup.FindAllAsync()).SelectMany(g => g.SourceInfos.Where(s => s.SourceKind == MediaFrameSourceKind.Color && s.MediaStreamType is MediaStreamType.VideoPreview or MediaStreamType.VideoRecord).Select(s => (group: g, info: s)))
            .Where(f => f.info.SourceKind == MediaFrameSourceKind.Color)
            .OrderBy(f => Rank(f.info.DeviceInformation)).ThenBy(f => f.info.MediaStreamType == MediaStreamType.VideoPreview ? 0 : 1).ToList();
        if (over) return;
        if (found.Count == 0) throw new CameraException(CameraTrouble.None);
        var (group, info) = (found[0].group, found[0].info);
        try
        {
            // Watched along, as it is set: so a call can have the camera at any time, before or after. Only when these pictures are too small or too
            // few for a hand is it set by this app, which keeps the others out.
            var isShared = false;
            try { isShared = await Open(group, info, MediaCaptureSharingMode.SharedReadOnly); }
            catch (Exception e) when (!over && e is not UnauthorizedAccessException) { }
            if (over) { Close(); return; }
            if (!isShared)
            {
                Close();
                try { await Open(group, info, MediaCaptureSharingMode.ExclusiveControl); }
                // Another app sets it already: small pictures are better than none.
                catch (Exception e) when (!over && e is not UnauthorizedAccessException) { Close(); await Open(group, info, MediaCaptureSharingMode.SharedReadOnly, asItIs: true); }
            }
        }
        catch (UnauthorizedAccessException) { Close(); throw new CameraException(CameraTrouble.NotAllowed); }
        catch (Exception) { Close(); throw new CameraException(CameraTrouble.Taken); }
        if (over) Close();
    }

    internal static int Rank(DeviceInformation? device) => device is null ? 2 : device.EnclosureLocation?.Panel == Windows.Devices.Enumeration.Panel.Front ? 0 : IsReal(device.Id) ? 1 : 3;
    /// Cameras that programs make up (OBS and others) are software devices.
    internal static bool IsReal(string id) => id.Contains("usb#", StringComparison.OrdinalIgnoreCase) || id.Contains("pci#", StringComparison.OrdinalIgnoreCase) || id.Contains("acpi#", StringComparison.OrdinalIgnoreCase) || id.Contains("display#", StringComparison.OrdinalIgnoreCase);

    /// False: shared, and its pictures aren't good enough.
    private async Task<bool> Open(MediaFrameSourceGroup group, MediaFrameSourceInfo info, MediaCaptureSharingMode sharing, bool asItIs = false)
    {
        var mine = capture = new MediaCapture();
        await mine.InitializeAsync(new MediaCaptureInitializationSettings { SourceGroup = group, SharingMode = sharing, MemoryPreference = MediaCaptureMemoryPreference.Cpu, StreamingCaptureMode = StreamingCaptureMode.Video });
        if (!mine.FrameSources.TryGetValue(info.Id, out var source)) throw new CameraException(CameraTrouble.None);
        static double Rate(MediaFrameFormat f) => f.FrameRate is not { Denominator: > 0 } r ? 0 : (double)r.Numerator / r.Denominator;
        if (sharing == MediaCaptureSharingMode.SharedReadOnly && !asItIs && source.CurrentFormat is { } now && !IsEnough(now.VideoFormat.Width, now.VideoFormat.Height, Rate(now))) return false;
        IsAlone = sharing == MediaCaptureSharingMode.ExclusiveControl;
        if (IsAlone)
        {
            var best = source.SupportedFormats.OrderBy(f => Worth(f.VideoFormat.Width, f.VideoFormat.Height, Rate(f))).FirstOrDefault();
            if (best is not null) await source.SetFormatAsync(best);
        }
        mine.Failed += (_, _) => { if (!over) Ended(); };
        reader = await mine.CreateFrameReaderAsync(source, MediaEncodingSubtypes.Bgra8);
        reader.AcquisitionMode = MediaFrameReaderAcquisitionMode.Realtime; // only the newest: a late picture is no use
        reader.FrameArrived += Arrived;
        if (await reader.StartAsync() != MediaFrameReaderStartStatus.Success) throw new CameraException(CameraTrouble.Taken);
        return true;
    }

    /// Fingers can be told apart, and a push isn't over between two pictures.
    internal static bool IsEnough(uint width, uint height, double rate) => width >= 640 && height >= 480 && rate >= 24;

    /// 1280 by 720, thirty a second or a little more: enough for fingers, and less light is lost than with sixty.
    internal static double Worth(uint width, uint height, double rate) => Math.Abs(height - 720.0) / 100 + Math.Abs(width - 1280.0) / 400 + (rate < 24 ? 40 + (24 - rate) : rate > 31 ? (rate - 30) / 30 : 0);

    private void Arrived(MediaFrameReader from, MediaFrameArrivedEventArgs _)
    {
        // Still busy with the one before: this one is left out.
        if (over || Interlocked.Exchange(ref looking, 1) == 1) return;
        try
        {
            using var frame = from.TryAcquireLatestFrame();
            using var bitmap = frame?.VideoMediaFrame?.SoftwareBitmap;
            if (bitmap is null) return;
            using var plain = bitmap.BitmapPixelFormat == BitmapPixelFormat.Bgra8 ? null : SoftwareBitmap.Convert(bitmap, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore);
            var picture = plain ?? bitmap;
            // One place in memory for all of them: each picture is written over by the next, and none is kept.
            var size = picture.PixelWidth * picture.PixelHeight * 4;
            if (points.Length != size) points = new byte[size];
            picture.CopyToBuffer(points.AsBuffer());
            Took(new HandFrame(picture.PixelWidth, picture.PixelHeight, points), (frame!.SystemRelativeTime ?? TimeSpan.FromMilliseconds(Environment.TickCount64)).TotalSeconds);
        }
        catch (Exception e) when (e is ObjectDisposedException or System.Runtime.InteropServices.COMException or InvalidOperationException) { }
        finally { Interlocked.Exchange(ref looking, 0); }
    }

    private void Close()
    {
        var (r, c) = (reader, capture);
        (reader, capture) = (null, null);
        if (r is not null) { r.FrameArrived -= Arrived; r.Dispose(); }
        c?.Dispose();
        Array.Clear(points);
    }

    public void Dispose() { over = true; Close(); }
}
