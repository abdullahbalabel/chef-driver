using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;

namespace ChefDriver;

/// The live voice in Settings > Voice: who talks with the user, what leaves this PC, which voice, and how long a day.
internal static class LivePane
{
    /// What the user has to know before turning it on, and while it is on.
    internal const string Privacy = "Experimental. While it is on, the voice of everybody in the room and the text of what Chef says go to OpenAI, and it draws on the same Codex limit as OpenBot.";
    internal const string PrivacyArabic = "تجريبي. طول ما هو شغال، صوت كل اللي في الأوضة ونص كلام شيف بيروحوا لـ OpenAI، وبيسحب من نفس حد Codex اللي OpenBot بيستخدمه.";

    /// What Codex says about the account: what is missing, or the plan, how much is used and the voices.
    internal sealed record Account(LiveTrouble? Missing, string Plan = "", LiveLimits Limits = default, string Chosen = "", IReadOnlyList<(string id, string name)>? Voices = null);

    internal static async Task<Account> Look(Func<Task<ICodex>> connect)
    {
        try
        {
            using var codex = await connect();
            var plan = (string?)(await codex.Ask("account/read", new() { ["refreshToken"] = false }))["account"]?["planType"] ?? "";
            LiveLimits limits = default;
            try { limits = LiveLimits.Of(await codex.Ask("account/rateLimits/read", [])); }
            catch (LiveProblem) { }
            var known = await codex.Ask("account/voiceSettings/read", []);
            return new(null, plan, limits, (string?)known["selected"] ?? "", Voices(known));
        }
        catch (LiveProblem p) { return new(p.Kind); }
        catch (InvalidOperationException) { return new(LiveTrouble.Changed); } // it answers in another way now
    }

    /// The voices that this account really has, Arabic ones first.
    internal static List<(string id, string name)> Voices(JsonObject known)
    {
        var all = (known["voices"] as JsonArray ?? []).OfType<JsonObject>().Select(v => (id: (string?)v["voice"] ?? "", name: (string?)v["name"] ?? "", accent: (string?)v["accent"] ?? "")).Where(v => v.id.Length > 0).ToList();
        return [.. all.OrderByDescending(v => v.accent.Contains("Arabic", StringComparison.OrdinalIgnoreCase)).Select(v => (v.id, v.accent.Length > 0 ? $"{v.name} · {v.accent}" : v.name))];
    }

    /// What is needed, in one line. `now`: it was in use, and Chef goes on without it.
    internal static string Why(LiveTrouble kind, bool arabic, bool now, bool withServer = false)
    {
        var line = kind switch
        {
            LiveTrouble.NoCodex => arabic ? "الصوت الحي محتاج برنامج Codex أو تطبيق ChatGPT متسطب على الجهاز." : "The live voice needs Codex or the ChatGPT app on this PC.",
            LiveTrouble.OldCodex => arabic ? "الصوت الحي محتاج نسخة أحدث من Codex." : "The live voice needs a newer Codex.",
            LiveTrouble.NotSignedIn => arabic ? "افتح Codex وسجّل دخول بحساب ChatGPT الأول." : "Open Codex and sign in with ChatGPT first.",
            LiveTrouble.PlanLimit => arabic ? "حد Codex في اشتراك ChatGPT خلص دلوقتي." : "The Codex limit of your ChatGPT plan is used up for now.",
            LiveTrouble.DayLimit => arabic ? "وقت الصوت الحي بتاع النهارده خلص." : "Today's time for the live voice is used up.",
            LiveTrouble.Network => arabic ? "خط الصوت الحي قطع." : "The live voice lost its connection.",
            LiveTrouble.VoiceServer => arabic ? "سيرفر الصوت بتاعك مش بيرد." : "Your voice server doesn't answer.",
            LiveTrouble.Sound or LiveTrouble.Microphone => arabic ? "الصوت الحي ما عرفش يشغّل الصوت على الجهاز." : "The live voice couldn't use the sound of this PC.",
            _ => arabic ? "الصوت الحي مش متاح دلوقتي من ناحية OpenAI." : "The live voice isn't available from OpenAI right now.",
        };
        return !now ? line : line + (withServer ? arabic ? " كمّلت بصوت السيرفر بتاعك." : " I'm going on with your voice server." : arabic ? " كمّلت بصوت الجهاز." : " I'm going on with the voice of this PC.");
    }

    /// The card for the page. `card` builds it the way the page builds its own.
    public static IEnumerable<FrameworkElement> Cards(SettingsStore settings, Func<string, FrameworkElement?[], FrameworkElement> card, Action changed, Func<Task<ICodex>>? connect = null)
    {
        static TextBlock Small(string text) => Glow.Text(text, 12, opacity: 0.6);
        var more = new StackPanel();
        var asked = 0;
        void Keep() { settings.Save(); changed(); }

        void More(FrameworkElement row) { row.Margin = new(0, more.Children.Count == 0 ? 0 : 13, 0, 0); more.Children.Add(row); }
        async void Fill()
        {
            more.Children.Clear();
            var mine = ++asked;
            if (settings.VoiceServer == SpeechServer.Id) { more.Children.Add(Small("You are heard on this PC. Your server reads aloud what Chef says.")); More(SpeechPane.Rows(settings, Keep)); return; }
            if (settings.VoiceServer != LiveVoice.Id) { more.Children.Add(Small("Everything is heard and said on this PC.")); return; }
            var privacy = Glow.Text(Privacy, 13, FontWeights.Medium);
            var arabic = Glow.Text(PrivacyArabic, 13, FontWeights.Medium);
            (privacy.TextWrapping, arabic.TextWrapping, arabic.FlowDirection) = (TextWrapping.Wrap, TextWrapping.Wrap, FlowDirection.RightToLeft);
            var state = Small("Asking Codex…");
            var voice = new Glow.Menu("Voice", [("", "As in ChatGPT")], settings.LiveVoiceName, v => { settings.LiveVoiceName = v; Keep(); });
            var today = Small(Today(settings));
            var credits = Glow.Switch("Go on with my ChatGPT credits", "After the plan's limit the live voice spends the credits you bought from ChatGPT. Off: it waits until the limit is back.", settings.LiveCredits, v => { settings.LiveCredits = v; Keep(); });
            credits.Visibility = settings.LiveCredits ? Visibility.Visible : Visibility.Collapsed;
            var helper = new ContentControl { Focusable = false };
            void Helper() => (helper.Content, helper.Visibility) = settings.LocalVoiceHelps && settings.ServerHelps ? (SpeechPane.Rows(settings, Keep), Visibility.Visible) : (null, Visibility.Collapsed);
            Helper();
            foreach (var row in new FrameworkElement[]
            {
                privacy, arabic, state, Glow.Row("Voice", voice),
                Glow.Row("At most, a day", Glow.Choice("At most, a day", [(5, "5 min"), (15, "15 min"), (30, "30 min"), (60, "60 min")], settings.LiveMinutes, v => { settings.LiveMinutes = v; Keep(); today.Text = Today(settings); })),
                today,
                Glow.Row("When it can't speak", Glow.Choice("When it can't speak", [("", "Only write"), ("local", "This PC's voice"), (SpeechServer.Id, "My voice server")], !settings.LocalVoiceHelps ? "" : settings.ServerHelps ? SpeechServer.Id : "local", v => { (settings.LocalVoiceHelps, settings.ServerHelps) = (v.Length > 0, v == SpeechServer.Id); Keep(); Helper(); })),
                Small("For example when the limit of your ChatGPT plan is used up. The bar then says why, and when it is back."),
                helper,
                credits,
                Small("It opens after “Hey Chef” or a click on the microphone, and closes after a silence. A line in Chef's bar shows when your voice leaves this PC. “Stop”, “wait”, “no” and “go on” are always heard here, and so is the word for paying and deleting."),
            }) More(row);
            var account = await Look(connect ?? (async () => await CodexLink.Open()));
            if (mine != asked) return;
            state.Text = account.Missing is { } missing ? Why(missing, false, false) + "\n" + Why(missing, true, false)
                : "Codex is ready, signed in with ChatGPT" + (account.Plan.Length > 0 ? " " + char.ToUpperInvariant(account.Plan[0]) + account.Plan[1..] : "") + (account.Limits.Used is { } used ? $". {used}% of its limit is used" + (account.Limits.BackAt is { } back ? $", back at {LiveSign.Clock(back, false, DateTimeOffset.Now)}." : ".") : ".");
            credits.Visibility = settings.LiveCredits || account.Limits.HasCredits ? Visibility.Visible : Visibility.Collapsed;
            if (account.Voices is { Count: > 0 } voices) voice.Fill([("", "As in ChatGPT" + (voices.FirstOrDefault(v => v.id == account.Chosen).name is { } own ? $" ({own})" : "")), .. voices], settings.LiveVoiceName);
        }

        Fill();
        yield return card("Who talks with you", [
            Glow.Row("Voice", Glow.Choice("Who talks with you", [("local", "This PC"), (SpeechServer.Id, "My voice server"), (LiveVoice.Id, "ChatGPT live voice")], settings.VoiceServer, v => { settings.VoiceServer = v; Keep(); Fill(); })),
            more]);
    }

    private static string Today(SettingsStore settings) => $"Used today: {new LiveUse(SettingsStore.Folder).Minutes} of {settings.LiveMinutes} minutes.";
}
