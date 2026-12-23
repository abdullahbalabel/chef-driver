using Xunit;

namespace ChefDriver.Tests;

/// The same lines as in Tests/ChefCoreTests/InArabicTests.swift.
public class SidesTests
{
    [Theory]
    [InlineData("Excel اتفتح والملف جاهز", true), InlineData("Microsoft Excel و Google Drive مفتوحين", true), InlineData("report.xlsx اتحفظ على الـ Desktop", true), InlineData("WhatsApp: بعت الرسالة", true)]
    [InlineData("خلصت", true), InlineData("فتحت Microsoft Excel Quarterly Report", true), InlineData("«Save» بدوس على الزرار", true), InlineData("OK تمام", true), InlineData("Basil: هات الفواتير من الإيميل", true), InlineData("“شقق المدينة”", true), InlineData("1. افتح Excel", true)]
    [InlineData("Saved as شقق المدينة on the Desktop", false), InlineData("Send the summary to أحمد?", false), InlineData("Open the file “شقق المدينة.xlsx”", false), InlineData("Done", false), InlineData("", false), InlineData("12:30", false), InlineData("شقق المدينة is saved now on the desktop", false)]
    public void TheWholeTextDecidesItsSide(string text, bool arabic) => Assert.Equal(arabic, Sides.IsArabic(text));

    [Fact]
    public void OneForeignWordDoesNotChangeTheLanguageHeSpeaks()
    {
        Assert.True(Sides.Speaks("افتح Excel", null));
        Assert.True(Sides.Speaks("افتح Excel", false));
        Assert.True(Sides.Speaks("OK", true));
        Assert.True(Sides.Speaks("Google Drive", true));
        Assert.False(Sides.Speaks("open my calendar please", true));
        Assert.False(Sides.Speaks("OK", null));
        Assert.Null(Sides.Speaks("123", null));
    }

    [Theory]
    [InlineData("شغّلت C++ خلاص", "شغّلت |C++| خلاص"), InlineData("@Basil  هات الملف", "|@Basil|  هات الملف"), InlineData("الملف في /Users/abdul/ جاهز", "الملف في |/Users/abdul/| جاهز"), InlineData("فتحت report (final) دلوقتي", "فتحت |report (final)| دلوقتي")]
    [InlineData("الملف على الـ Desktop. Microsoft Edge مفتوح", "الملف على الـ Desktop.< Microsoft Edge مفتوح"), InlineData("فتحت Excel، Word، Outlook", "فتحت Excel،< Word،< Outlook")]
    [InlineData("بدوس على “Send”", null), InlineData("فتحت Excel.", null), InlineData("خلصت (Excel) كله", "خلصت |(Excel)| كله"), InlineData("Excel  ·  خلصت", null), InlineData("الوقت 12:30 والملف report.xlsx جاهز", null), InlineData("Open /Users/abdul", null)]
    public void NamesStayWhole(string text, string? shown) => Assert.Equal(shown ?? text, Sides.Shown(text).Replace('\u200E', '|').Replace('\u200F', '<'));

    [Fact]
    public void AProblemInsideAProblemIsToldInArabic() => Assert.Equal("ما عرفتش أحط خطة للشغل ده. الجهاز مقفول. افتحه واطلب مني تاني.", BarWords.Problem("I couldn't plan this: This PC is locked.", true));

    [Fact]
    public void HisQuestionIsAnsweredWithItsOwnWordsSoonAfter() { Assert.Equal(700, ChefApp.EchoLasts("ده ولا ده؟ ")); Assert.Equal(2000, ChefApp.EchoLasts("ليه؟ خلصت.")); }

    [Fact]
    public void ATextThatIsCopiedKeepsItsNamesClean() => Assert.Equal("على C:/x/ وعلى Desktop.\u200F Edge مفتوح", Sides.Shown("على C:/x/ وعلى Desktop. Edge مفتوح", copied: true));

    [Fact]
    public void HisWordsFollowTheUserAlsoWithAnEnglishBar()
    {
        var settings = new SettingsStore { BarLanguage = "en", WroteArabic = true };
        Assert.False(BarWords.Arabic(settings));
        Assert.True(BarWords.Speaks(settings));
        Assert.Contains("مقفول", BarWords.Problem("This PC is locked. Unlock it, then ask me again.", true));
        Assert.Equal("النت قطع.", BarWords.Problem("النت قطع.", true));
        Assert.Equal("Something new", BarWords.Problem("Something new", false));
        Assert.StartsWith("حصلت مشكلة", BarWords.Problem("Something new", true));
    }
}
