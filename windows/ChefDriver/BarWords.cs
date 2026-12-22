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
        ["Putting a team together"] = "بجمّع الفريق",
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
    };

    /// Texts that carry something else ("Downloading… 42%") stay as they are.
    public static string Of(string text, bool inArabic) => inArabic && arabic.TryGetValue(text, out var known) ? known : text;

    /// What the speech model is doing before it can listen.
    public static string Preparing(string text, bool inArabic) => inArabic ? text.Replace("Downloading the voice model", "بنزّل موديل السمع").Replace("Downloading", "بنزّل موديل السمع").Replace("Preparing", "بجهّز السمع") : text;

    public static string TeamAtWork(int count, bool inArabic) => !inArabic ? $"{count} agents at work" : count == 2 ? "وكيلين شغالين" : $"{count} وكلاء شغالين";
    public static string TeamPlan(int count, bool inArabic) => !inArabic ? $"{count} parts, and I ask before anything is sent" : count == 2 ? "جزئين، وهسألك قبل أي إرسال" : $"{count} أجزاء، وهسألك قبل أي إرسال";
}
