namespace ChefDriver;

/// The calm bar's own words, in Arabic for people who speak or write Arabic to Chef.
internal static class BarWords
{
    /// `BarLanguage` is "ar", "en" or "auto": the language the user last used with him.
    public static bool Arabic(SettingsStore settings) => settings.BarLanguage switch
    {
        "ar" => true, "en" => false,
        _ => settings.WroteArabic ?? (settings.VoiceLanguage == "ar" || System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ar"),
    };

    private static readonly Dictionary<string, string> arabic = new()
    {
        ["Chef"] = "شيف",
        ["Say “Hey Chef”"] = "قول «يا شيف»",
        ["Ask me anything"] = "اطلب مني أي حاجة",
        ["I'm listening"] = "سامعك",
        ["Tell me what you need"] = "قول لي عايز إيه",
        ["I stopped to listen"] = "وقفت أسمعك",
        ["Say “go on”, or change anything"] = "قول «كمّل»، أو عدّل أي حاجة",
        ["Thinking…"] = "بفكّر",
        ["Working…"] = "شغال",
        ["Paused while you use the PC"] = "مستني لحد ما تخلّص",
        ["Putting a team together"] = "بجمّع الفريق", ["Getting the team back together"] = "برجّع الفريق يكمّل",
        ["Continue"] = "كمّل",
        ["Cancel"] = "لأ، استنى",
        ["Try Again"] = "جرّب تاني",
        ["Settings…"] = "الإعدادات",
        ["Done"] = "خلصت",
        ["Stopped"] = "وقفت",
        ["is done"] = "خلّص",
        ["didn't finish"] = "ما خلّصش",
        ["Couldn't finish"] = "ما عرفتش أكمّل",
        ["Something needs attention"] = "فيه حاجة محتاجاك",
        ["Something went wrong"] = "حصلت مشكلة",
        ["I can't hear you"] = "مش سامعك",
        ["Or say “yes”"] = "أو قول «أيوه»",
        ["To approve by voice, say this word:"] = "عشان توافق بصوتك، قول الكلمة دي:",
        ["That wasn't the word. Click Continue or Cancel."] = "مش هي الكلمة. دوس على الزرار بنفسك.",
        ["I heard you, but that wasn't the word. Say:"] = "سمعتك، بس مش هي الكلمة. قول:",
        ["I heard you, but I'm not sure what you mean. Say “start”, or what to change."] = "سمعتك، بس مش متأكد قصدك إيه. قول «ابدأ»، أو قول لي أغيّر إيه.",
        ["I heard you, but that isn't what I asked for. Say just that, or “yes” or “no”."] = "سمعتك، بس مش ده اللي سألتك عنه. قوله لوحده، أو قول أيوه أو لا.",
        ["I heard you, but I'm not sure what you mean. Say yes or no."] = "سمعتك، بس مش متأكد قصدك إيه. قول أيوه أو لا.",
        ["That wasn't the word. Say:"] = "مش هي الكلمة. قول:",
        ["Or tell Chef what to do instead…"] = "أو قول لي أعمل إيه بدالها",
        ["Add to the task…"] = "زوّد على المهمة",
        ["What should I do?"] = "أعمل لك إيه؟",
        ["Stop"] = "وقّف",
        ["Stop listening"] = "بطّل تسمع",
        ["Talk to Chef"] = "كلّم شيف",
        ["The microphone waits for “Hey Chef”"] = "الميكروفون مستني «يا شيف»",
        ["The microphone is on"] = "الميكروفون شغال",
        ["Work as a team"] = "اشتغلوا فريق",
        ["Model"] = "الموديل",
        ["Start"] = "ابدأ",
        ["Leave it"] = "سيبها",
        ["That's right"] = "تمام",
        ["Say “start”, or change any step"] = "قول «ابدأ»، أو عدّل أي خطوة",
        ["Say “go on” or “leave it”"] = "قول «كمّل» أو «سيبها»",
        ["Say “yes”, or something else"] = "قول «أيوه»، أو قول غيرها",
        ["Say it, or write it"] = "قولها أو اكتبها",
        ["Say “save it as …” and I'll do it again for you"] = "قول «احفظها باسم …» وأكررها لك",
        ["connection"] = "النت قطع.",
        ["sleep"] = "الجهاز نام.",
        ["closed"] = "البرنامج اتقفل.",
        ["limit"] = "الخطوة دي خدت محاولات كتير.",
        ["failed"] = "حصلت مشكلة.",
        ["I'll go on by myself in a moment."] = "هكمّل لوحدي بعد شوية.",
        ["I'll look at the screen first, so nothing is done twice."] = "هبص على الشاشة الأول عشان ما أعملش حاجة مرتين.",
        ["Links"] = "اللينكات",
        ["Keep"] = "احتفظ بها",
        ["Open"] = "افتح",
        ["Best choice"] = "الأفضل",
        ["Close"] = "اقفل",
        ["Saved in Pictures › Chef"] = "اتحفظت في الصور › Chef",
        ["Worked out here"] = "محسوبة هنا",
        ["Read from a picture of the screen, so please check"] = "مقرية من صورة الشاشة، راجعها",
        ["Source"] = "المصدر",
    };

    /// Texts that carry something else ("Downloading… 42%") stay as they are.
    /// "I heard: …. The word is:"
    public const string HeardInstead = "I heard: ", SayThis = ". The word is:";
    public static string Of(string text, bool inArabic) => inArabic && text.StartsWith(HeardInstead) && text.EndsWith(SayThis) ? $"سمعت «{text[HeardInstead.Length..^SayThis.Length]}». الكلمة هي:" : inArabic && arabic.TryGetValue(text, out var known) ? known : text;

    /// What the speech model is doing before it can listen.
    public static string Preparing(string text, bool inArabic) => inArabic ? text.Replace("Downloading the voice model", "بنزّل موديل السمع").Replace("Downloading", "بنزّل موديل السمع").Replace("Preparing", "بجهّز السمع") : text;

    private static readonly Dictionary<string, string> why = new() { ["connection"] = "The connection was lost.", ["sleep"] = "The PC went to sleep.", ["closed"] = "Chef Driver was closed.", ["limit"] = "This step took too many tries.", ["failed"] = "Something went wrong." };
    public static string Why(string reason, bool inArabic) => inArabic ? Of(reason, true) : why.GetValueOrDefault(reason, "");
    public static string StoppedAt(int step, int count, bool inArabic) => count < 2 ? (inArabic ? "وقفت في نص المهمة" : "Stopped in the middle") : inArabic ? $"وقفت عند خطوة {step} من {count}" : $"Stopped at step {step} of {count}";
    public static string Of(int done, int count, bool inArabic) => inArabic ? $"{done} من {count}" : $"{done} of {count}";
    public static string PlanTitle(int count, bool inArabic) => inArabic ? $"{(count == 2 ? "خطوتين" : count <= 10 ? $"{count} خطوات" : $"{count} خطوة")}، وهسألك قبل أي إرسال" : $"{count} steps, and I ask before anything is sent";

    public static string TeamAtWork(int count, bool inArabic) => !inArabic ? $"{count} agents at work" : count == 2 ? "وكيلين شغالين" : $"{count} وكلاء شغالين";
    public static string TeamPlan(int count, bool inArabic) => !inArabic ? $"{count} parts, and I ask before anything is sent" : count == 2 ? "جزئين، وهسألك قبل أي إرسال" : $"{count} أجزاء، وهسألك قبل أي إرسال";
}
