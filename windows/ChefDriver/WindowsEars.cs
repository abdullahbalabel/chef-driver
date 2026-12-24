using System.IO;
using System.Speech.AudioFormat;
using System.Speech.Recognition;

namespace ChefDriver;

/// What Windows itself brings to turn talk into text, on this PC. It knows only the languages Windows has a recognizer
/// for, which is often English alone.
internal static class WindowsEars
{
    public const string Id = "windows";
    private static readonly Lazy<RecognizerInfo[]> installed = new(() =>
    {
        try { return [.. SpeechRecognitionEngine.InstalledRecognizers()]; }
        catch (Exception e) when (e is PlatformNotSupportedException or InvalidOperationException or System.Runtime.InteropServices.COMException) { return []; }
    });
    private static readonly SemaphoreSlim gate = new(1, 1);

    public static bool IsHere => installed.Value.Length > 0;
    public static bool OnlyEnglish => installed.Value.Select(r => r.Culture.TwoLetterISOLanguageName).Distinct().ToList() is ["en"];
    public static string Title
    {
        get
        {
            var tongues = installed.Value.Select(r => r.Culture.TwoLetterISOLanguageName).Distinct().ToList();
            return tongues is ["en"] ? L("Windows (English only)", "ويندوز (إنجليزي بس)") : L("Windows", "ويندوز");
        }
    }

    private static RecognizerInfo? For(string language) =>
        installed.Value.FirstOrDefault(r => r.Culture.TwoLetterISOLanguageName == language) ?? (language == "auto" ? installed.Value.FirstOrDefault() : null);

    /// The words in `sound` (16,000 numbers a second), or null when Windows doesn't know the language.
    public static async Task<string?> Read(float[] sound, string language)
    {
        if (For(language) is not { } which) return null;
        await gate.WaitAsync();
        try
        {
            return await Task.Run(() =>
            {
                using var engine = new SpeechRecognitionEngine(which);
                engine.LoadGrammar(new DictationGrammar());
                var bytes = new byte[sound.Length * 2];
                for (var i = 0; i < sound.Length; i++) BitConverter.TryWriteBytes(bytes.AsSpan(i * 2), (short)(Math.Clamp(sound[i], -1f, 1f) * 32767));
                engine.SetInputToAudioStream(new MemoryStream(bytes), new SpeechAudioFormatInfo(Listener.Rate, AudioBitsPerSample.Sixteen, AudioChannel.Mono));
                var parts = new List<string>();
                while (engine.Recognize() is { } said) parts.Add(said.Text);
                return string.Join(' ', parts);
            });
        }
        catch (Exception e) when (e is InvalidOperationException or IOException or System.Runtime.InteropServices.COMException or FormatException) { return null; }
        finally { gate.Release(); }
    }
}
