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
            if (settings.VoiceServer == SpeechServer.Id) { more.Children.Add(Small(L("You are heard on this PC. Your server reads aloud what Chef says.", "بيسمعك على الجهاز ده. والسيرفر بتاعك بيقول كلام شيف بصوته."))); More(SpeechPane.Rows(settings, Keep)); return; }
            if (settings.VoiceServer != LiveVoice.Id) { more.Children.Add(Small(L("Everything is heard and said on this PC.", "السمع والكلام كله على الجهاز ده."))); return; }
            var privacy = Glow.Text(L(Privacy, PrivacyArabic), 13, FontWeights.Medium);
            var state = Small(L("Asking Codex…", "بسأل Codex…"));
            var voice = new Glow.Menu(L("Voice", "الصوت"), [("", L("As in ChatGPT", "زي اللي في ChatGPT"))], settings.LiveVoiceName, v => { settings.LiveVoiceName = v; Keep(); });
            var today = Small(Today(settings));
            var credits = Glow.Switch(L("Go on with my ChatGPT credits", "كمّل برصيدي في ChatGPT"), L("After the plan's limit the live voice spends the credits you bought from ChatGPT. Off: it waits until the limit is back.", "بعد ما حد الاشتراك يخلص، الصوت الحي بيصرف من الرصيد اللي اشتريته من ChatGPT. لو مقفول: بيستنى لحد ما الحد يرجع."), settings.LiveCredits, v => { settings.LiveCredits = v; Keep(); });
            credits.Visibility = settings.LiveCredits ? Visibility.Visible : Visibility.Collapsed;
            var helper = new ContentControl { Focusable = false };
            void Helper() => (helper.Content, helper.Visibility) = settings.LocalVoiceHelps && settings.ServerHelps ? (SpeechPane.Rows(settings, Keep), Visibility.Visible) : (null, Visibility.Collapsed);
            Helper();
            foreach (var row in new FrameworkElement[]
            {
                privacy, state, Glow.Row(L("Voice", "الصوت"), voice),
                Glow.Row(L("At most, a day", "أقصى وقت في اليوم"), Glow.Choice(L("At most, a day", "أقصى وقت في اليوم"), [(5, L("5 min", "5 دقايق")), (15, L("15 min", "15 دقيقة")), (30, L("30 min", "30 دقيقة")), (60, L("60 min", "ساعة"))], settings.LiveMinutes, v => { settings.LiveMinutes = v; Keep(); today.Text = Today(settings); })),
                today,
                Glow.Row(L("When it can't speak", "لما ما يقدرش يتكلم"), Glow.Choice(L("When it can't speak", "لما ما يقدرش يتكلم"), [("", L("Only write", "يكتب بس")), ("local", L("This PC's voice", "صوت الجهاز ده")), (SpeechServer.Id, L("My voice server", "سيرفر الصوت بتاعي"))], !settings.LocalVoiceHelps ? "" : settings.ServerHelps ? SpeechServer.Id : "local", v => { (settings.LocalVoiceHelps, settings.ServerHelps) = (v.Length > 0, v == SpeechServer.Id); Keep(); Helper(); })),
                Small(L("For example when the limit of your ChatGPT plan is used up. The bar then says why, and when it is back.", "مثلًا لما حد اشتراكك في ChatGPT يخلص. الشريط بيقول لك السبب وهيرجع إمتى.")),
                helper,
                credits,
                Small(L("It opens after “Hey Chef” or a click on the microphone, and closes after a silence. A line in Chef's bar shows when your voice leaves this PC. “Stop”, “wait”, “no” and “go on” are always heard here, and so is the word for paying and deleting.", "بيتفتح بعد «يا شيف» أو لما تدوس على الميكروفون، وبيقفل بعد السكوت. سطر في شريط شيف بيبيّن إمتى صوتك بيخرج من الجهاز. «وقف» و«استنى» و«لأ» و«كمّل» دايمًا بتتسمع هنا، وكمان كلمة الدفع والحذف.")),
            }) More(row);
            var account = await Look(connect ?? (async () => await CodexLink.Open()));
            if (mine != asked) return;
            state.Text = account.Missing is { } missing ? Why(missing, IsArabic, false)
                : L("Codex is ready, signed in with ChatGPT", "Codex جاهز، ومسجل دخول بحساب ChatGPT") + (account.Plan.Length > 0 ? " " + char.ToUpperInvariant(account.Plan[0]) + account.Plan[1..] : "") + (account.Limits.Used is { } used ? L($". {used}% of its limit is used", $". استخدمت {used}% من الحد") + (account.Limits.BackAt is { } back ? L(", back at ", "، وبيرجع ") + LiveSign.Clock(back, IsArabic, DateTimeOffset.Now) + "." : ".") : ".");
            credits.Visibility = settings.LiveCredits || account.Limits.HasCredits ? Visibility.Visible : Visibility.Collapsed;
            if (account.Voices is { Count: > 0 } voices) voice.Fill([("", L("As in ChatGPT", "زي اللي في ChatGPT") + (voices.FirstOrDefault(v => v.id == account.Chosen).name is { } own ? $" ({own})" : "")), .. voices], settings.LiveVoiceName);
        }

        Fill();
        yield return card(L("Who talks with you", "مين بيكلمك"), [
            Glow.Row(L("Voice", "الصوت"), Glow.Choice(L("Who talks with you", "مين بيكلمك"), [("local", L("This PC", "الجهاز ده")), (SpeechServer.Id, L("My voice server", "سيرفر الصوت بتاعي")), (LiveVoice.Id, L("ChatGPT live voice", "صوت ChatGPT الحي"))], settings.VoiceServer, v => { settings.VoiceServer = v; Keep(); Fill(); })),
            more]);
    }

    private static string Today(SettingsStore settings) => L($"Used today: {new LiveUse(SettingsStore.Folder).Minutes} of {settings.LiveMinutes} minutes.", $"استخدمت النهارده {new LiveUse(SettingsStore.Folder).Minutes} من {settings.LiveMinutes} دقيقة.");
}
