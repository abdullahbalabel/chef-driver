using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace ChefDriver;

/// What the user chose. Saved as JSON in %APPDATA%\Chef Driver; API keys go to the Windows Credential Manager.
internal sealed class SettingsStore
{
    public string Provider { get; set; } = "claude";
    public Dictionary<string, string> Models { get; set; } = [];
    public Dictionary<string, string> BaseUrls { get; set; } = [];
    public string Screenshots { get; set; } = "auto";
    public int ScreenshotWidth { get; set; } = 1280;
    public string CustomInstructions { get; set; } = "";
    /// How long Claude Code may think: low, medium or high.
    public string Effort { get; set; } = "low";
    public string ClaudePath { get; set; } = "";
    public int MaxSteps { get; set; } = 40;
    public bool InstantCommands { get; set; } = true;
    public bool PauseOnUserInput { get; set; } = true;
    /// Keeps what the user asks it to remember, and the last tasks, for later ones.
    public bool Memory { get; set; } = true;
    /// A longer task: goes on alone after the plan and after an interruption, or asks first.
    public bool GoesOnAlone { get; set; }
    /// Says the plan and each finished step aloud when the task was spoken.
    public bool TellsSteps { get; set; } = true;
    /// Answers may come as a chart, table, cards, steps or a drawing.
    public bool VisualAnswers { get; set; } = true;
    /// Whatever a task came to is shown in a card when it is over; also when that is only "I opened it".
    public bool ShowsResults { get; set; } = true;
    public bool ShowsSmallResults { get; set; } = true;
    /// Older versions' switch; `DrawingsStay` took its place.
    public bool? KeepDrawings { get; set; }
    // The card with an answer, and what he draws on the screen
    /// Seconds the card stays when nobody points at it or talks about it; 0 until it is closed.
    public int CardStays { get; set; } = 180;
    /// small, medium or large.
    public string CardSize { get; set; } = "medium";
    /// right, middle or left of the screen.
    public string CardPlace { get; set; } = "right";
    /// Where a kept card is saved; empty: Pictures › Chef.
    public string CardFolder { get; set; } = "";
    [System.Text.Json.Serialization.JsonIgnore] public static string UsualCardFolder => Path.Combine(Environment.GetEnvironmentVariable("CHEF_SETTINGS_DIR") is { Length: > 0 } test ? test : Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "Chef");
    public bool ShowDrawings { get; set; } = true;
    /// Seconds the drawings stay after the task; 0 until they are cleared or another task begins.
    public int DrawingsStay { get; set; } = 10;
    /// instant, fast, balanced or deliberate.
    public string MouseSpeed { get; set; } = "balanced";
    public string Shortcut { get; set; } = Shortcuts.All[0].name;
    /// A task that can be split may go to several agents without being asked for. (`TeamMode` was the old name: a button switched it on for good.)
    public bool SplitsAlone { get; set; }
    /// The team button: for the next task only, so it is never saved.
    [System.Text.Json.Serialization.JsonIgnore] public bool TeamNext { get; set; }
    /// A task begins: whether the button was pressed for it. It goes off again.
    public bool TakeTeamNext() { var was = TeamNext; TeamNext = false; return was; }
    /// Agents of a team get columns of the screen.
    public bool SplitScreen { get; set; } = true;
    /// The agent borrows the mouse and keyboard only for moments.
    public bool Background { get; set; } = true;
    public bool SpeechBubbles { get; set; } = true;
    public bool WindowGlow { get; set; } = true;
    // The look
    /// classic: Chef's icon and his bubble. calm: one small bar above the taskbar.
    public string Style { get; set; } = "classic";
    /// How agents look on the screen in the calm look: ring, arrow or chef.
    public string AgentForm { get; set; } = "ring";
    /// system, dark or light, for the calm look.
    public string Tone { get; set; } = "system";
    /// How much of what is behind it shows through the calm bar: none, little or more.
    public string SeeThrough { get; set; } = "little";
    /// The calm bar's own words: auto (as the user writes and speaks), ar or en.
    public string BarLanguage { get; set; } = "auto";
    /// What the user last wrote or said was Arabic; null before the first time.
    public bool? WroteArabic { get; set; }
    /// Where the middle of the calm bar was dragged to, in physical pixels; null is the middle of the main screen.
    public int? BarX { get; set; }
    public int? BarY { get; set; }
    // Voice
    public string VoiceLanguage { get; set; } = "auto";
    /// windows for what Windows brings; anything else is the recommended one.
    public string VoiceModel { get; set; } = "";
    /// Seconds of silence that end an instruction.
    public double VoicePause { get; set; } = 0.8;
    /// Begins at the first short breath, and adds the rest while it works.
    public bool StartEarly { get; set; } = true;
    /// Older versions' switch; `Speaks` took its place.
    public bool SpeakReplies { get; set; }
    /// When he says his answers aloud, with whichever voice: always, spoken (when he was spoken to) or never; null follows the older switch.
    public string? Speaks { get; set; }
    /// One setting for every voice. With the live voice or a server of the user's own he answers aloud when he was spoken to.
    [System.Text.Json.Serialization.JsonIgnore] public string SpeaksWhen => Speaks is "always" or "spoken" or "never" ? Speaks : SpeakReplies ? "always" : VoiceServer is LiveVoice.Id or SpeechServer.Id ? "spoken" : "never";
    /// Of a long answer only the point is said aloud.
    public bool SaysShort { get; set; }
    /// Another voice speaks when the live one can't: the one of this PC, or with `ServerHelps` the user's own server.
    public bool LocalVoiceHelps { get; set; }
    public bool ServerHelps { get; set; }
    /// The user's own voice server: its address with /v1, and its names for the model and the voice.
    public string SpeechAddress { get; set; } = "";
    public string SpeechModel { get; set; } = "";
    public string SpeechVoice { get; set; } = "";
    /// The live voice goes on with ChatGPT credits after the plan's limit.
    public bool LiveCredits { get; set; }
    /// Who talks with the user: local is this PC alone, server is the user's own voice server (it only speaks), live is ChatGPT's live voice through the user's own Codex (experimental).
    public string VoiceServer { get; set; } = "local";
    /// The live voice's name for its voice; empty is the one the user has in ChatGPT.
    public string LiveVoiceName { get; set; } = "";
    /// Minutes a day that the live voice may be open.
    public int LiveMinutes { get; set; } = 15;
    /// The microphone always waits for his name; otherwise it is on only after a click.
    public bool AlwaysListen { get; set; }
    /// While he listens, what is said goes to the model, which decides what it is for; otherwise fixed rules on this PC do.
    public bool Understands { get; set; } = true;
    /// Files and Excel directly, without the mouse.
    public bool ShortWay { get; set; } = true;
    /// The bubble says what he does at each moment.
    public bool ShowSteps { get; set; } = true;
    /// Simple, flat movements. Also on when Windows' own animations are off.
    public bool ReduceMotion { get; set; }
    [System.Text.Json.Serialization.JsonIgnore] public bool CalmMotion => ReduceMotion || !System.Windows.SystemParameters.ClientAreaAnimation;
    /// Whether other apps on this PC may send tasks.
    public bool Connector { get; set; }
    public int ConnectorPort { get; set; } = 47615;
    // The hand in front of the camera. That it is on is never saved: it begins switched off.
    /// Gestures the user doesn't want, by HandCore's names, and nod and away.
    public HashSet<string> HandOff { get; set; } = [];
    /// How quick and how calm the pointer is, 1 as it was made.
    public double HandSpeed { get; set; } = 1;
    public double HandCalm { get; set; } = 1;
    /// A push up moves the page up instead of down.
    public bool HandScrollsBack { get; set; }
    /// Hears "open this" while a finger points.
    public bool HandVoice { get; set; }
    public bool Welcomed { get; set; }
    /// Where the icon sits, in physical pixels.
    public int? IconX { get; set; }
    public int? IconY { get; set; }

    /// A copy to try out beside the installed one (`build.ps1 -Trial` puts trial.txt in its folder). It has its own settings.
    public static bool Trial { get; } = File.Exists(Path.Combine(AppContext.BaseDirectory, "trial.txt"));
    private static string Installed => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Chef Driver");
    public static string Folder => Environment.GetEnvironmentVariable("CHEF_SETTINGS_DIR") is { Length: > 0 } custom ? custom : Trial ? Installed + " trial" : Installed;

    /// The first start of a trial copy takes over what the user chose in the installed app; that one's files are only read.
    public static void BeginTrial()
    {
        if (!Trial || File.Exists(FilePath)) return;
        try
        {
            Directory.CreateDirectory(Folder);
            foreach (var name in new[] { "settings.json", "memory.json" })
                if (File.Exists(Path.Combine(Installed, name))) File.Copy(Path.Combine(Installed, name), Path.Combine(Folder, name));
            var settings = Load();
            settings.Connector = false; // that door belongs to the installed app
            settings.Save();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } // then it starts with a fresh setup
    }
    private static string FilePath => Path.Combine(Folder, "settings.json");

    public static SettingsStore Load()
    {
        try
        {
            var known = JsonSerializer.Deserialize<SettingsStore>(File.ReadAllText(FilePath)) ?? new();
            if (known.KeepDrawings == true) known.DrawingsStay = 0;
            known.KeepDrawings = null;
            return known;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return new(); }
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Folder);
            var draft = FilePath + ".new";
            File.WriteAllText(draft, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
            File.Move(draft, FilePath, overwrite: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    public JsonObject ForEngine() => Configuration(Provider, Models.GetValueOrDefault(Provider, ""), BaseUrls.GetValueOrDefault(Provider, ""), KeyStore.Read(Provider) ?? "");

    public JsonObject Configuration(string provider, string model, string baseUrl, string key) => new()
    {
        ["provider"] = provider, ["model"] = model, ["baseURL"] = baseUrl, ["apiKey"] = key, ["screenshots"] = Screenshots, ["customInstructions"] = CustomInstructions,
        ["effort"] = Effort, ["maxSteps"] = MaxSteps, ["instantCommands"] = InstantCommands, ["claudePath"] = ClaudePath, ["screenshotWidth"] = ScreenshotWidth,
        ["shortWay"] = ShortWay, ["understands"] = Understands, ["memoryFile"] = Memory ? MemoryFile.FilePath : "",
        ["goesOnAlone"] = GoesOnAlone, ["visualAnswers"] = VisualAnswers, ["showsResults"] = ShowsResults, ["showsSmallResults"] = ShowsSmallResults, ["placeFile"] = Path.Combine(Folder, "task.json"), ["routinesFolder"] = Folder,
    };
}

/// The key combinations that can bring Chef up.
internal static class Shortcuts
{
    /// Windows' numbers: 1 is Alt, 2 is Ctrl, 4 is Shift.
    public static readonly (string name, uint modifiers)[] All = [("Ctrl + Alt + Space", 3), ("Ctrl + Shift + Space", 6), ("Ctrl + Space", 2), ("Alt + Space", 1)];
    public static uint Modifiers(string name) => All.FirstOrDefault(s => s.name == name) is { name: not null } found ? found.modifiers : All[0].modifiers;
}

/// API keys in the Windows Credential Manager, one per provider.
internal static class KeyStore
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct CREDENTIAL
    {
        public uint Flags, Type; public string TargetName; public string? Comment; public long LastWritten; public uint BlobSize; public nint Blob;
        public uint Persist, AttributeCount; public nint Attributes; public string? TargetAlias, UserName;
    }
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true, EntryPoint = "CredWriteW")] private static extern bool CredWrite(ref CREDENTIAL c, uint flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true, EntryPoint = "CredReadW")] private static extern bool CredRead(string target, uint type, uint flags, out nint c);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, EntryPoint = "CredDeleteW")] private static extern bool CredDelete(string target, uint type, uint flags);
    [DllImport("advapi32.dll")] private static extern void CredFree(nint c);

    private static string Target(string provider) => "Chef Driver/" + provider;

    public static string? Read(string provider)
    {
        if (!CredRead(Target(provider), 1, 0, out var pointer)) return null;
        try
        {
            var c = Marshal.PtrToStructure<CREDENTIAL>(pointer);
            return c.BlobSize == 0 ? null : Marshal.PtrToStringUni(c.Blob, (int)c.BlobSize / 2);
        }
        finally { CredFree(pointer); }
    }

    /// Saves a key; an empty one removes it. False when Windows refuses.
    public static bool Write(string provider, string key)
    {
        if (key.Length == 0) { CredDelete(Target(provider), 1, 0); return true; }
        var bytes = Encoding.Unicode.GetBytes(key);
        var blob = Marshal.AllocHGlobal(bytes.Length);
        try
        {
            Marshal.Copy(bytes, 0, blob, bytes.Length);
            var c = new CREDENTIAL { Type = 1, TargetName = Target(provider), BlobSize = (uint)bytes.Length, Blob = blob, Persist = 2, UserName = provider };
            return CredWrite(ref c, 0);
        }
        finally { Marshal.FreeHGlobal(blob); }
    }
}
