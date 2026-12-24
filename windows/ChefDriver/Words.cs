global using static ChefDriver.Words;

namespace ChefDriver;

/// The words of the interface. There are two whole interfaces, one in Arabic, from right to left, and one in English, and a page never shows
/// both: only names (Claude, Excel, a model, a file) and what the user himself said stay as they are.
internal static class Words
{
    public static bool IsArabic { get; private set; }
    /// Another language was chosen: what is open is written again.
    public static event Action? LanguageChanged;

    /// A text of the app in the language of the interface. Both stand side by side, so none can be forgotten.
    public static string L(string english, string arabic) => IsArabic ? arabic : english;

    /// "2 tasks" has its own word in Arabic, 3 to 10 the plural, and from 11 on the single one again.
    public static string Counted(int n, string english, string one, string two, string few, string many) =>
        !IsArabic ? $"{n} {english}" : n == 1 ? one : n == 2 ? two : $"{n} {(n is >= 3 and <= 10 ? few : many)}";

    /// As the user chose. Not chosen yet: the language that was shown until now, or the one of Windows; from then on it never changes by itself.
    public static void Settle(SettingsStore settings)
    {
        var arabic = BarWords.Arabic(settings);
        if (settings.BarLanguage is not ("ar" or "en")) { settings.BarLanguage = arabic ? "ar" : "en"; settings.Save(); }
        Use(arabic);
    }

    public static void Choose(SettingsStore settings, string language) { settings.BarLanguage = language; settings.Save(); Use(language == "ar"); }

    public static void Use(bool arabic)
    {
        if (IsArabic == arabic) return;
        IsArabic = arabic;
        LanguageChanged?.Invoke();
    }

    /// Where an interface in this language begins.
    public static System.Windows.FlowDirection Side => IsArabic ? System.Windows.FlowDirection.RightToLeft : System.Windows.FlowDirection.LeftToRight;
}
