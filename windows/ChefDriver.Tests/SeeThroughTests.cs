using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Xunit;

namespace ChefDriver.Tests;

public class SeeThroughTests
{
    [Theory]
    [InlineData("none", true, 255, 255)]
    [InlineData("little", true, 180, 215)]
    [InlineData("more", true, 150, 178)]
    [InlineData("little", false, 200, 230)]
    public void TheBarLetsThroughAsMuchAsChosen(string level, bool dark, int least, int most)
    {
        var tone = new CalmTone(dark);
        tone.Show(dark, level, false);
        Assert.InRange((int)tone.Glass.Color.A, least, most);
        Assert.Equal(255, tone.Bar.Color.A); // words on a white button, panels and pointers stay solid
        tone.Show(!dark, false);
        Assert.Equal(level == "none", tone.Glass.Color.A == 255); // dark or light changes, the choice stays
    }

    /// Under the bar there is no shadow, which would darken what shows through; around it there is.
    [Fact]
    public void TheShadowLiesAroundTheBar()
    {
        Environment.SetEnvironmentVariable("CHEF_SETTINGS_DIR", Path.Combine(Path.GetTempPath(), "chef-look-tests"));
        LookTests.OnScreenThread(() =>
        {
            foreach (var (level, tone) in new[] { ("little", "dark"), ("more", "dark"), ("little", "light") })
            {
                var bar = new CalmBar(new SettingsStore { Style = "calm", Tone = tone, SeeThrough = level, BarLanguage = "ar" });
                bar.Asked("هات فواتير ديسمبر");
                bar.Busy(true);
                bar.Status("Read “costs.xlsx” in Excel", "بقرا “costs.xlsx” في الإكسيل");
                LookTests.Pump(900);
                var (slab, shade) = bar.Pictures();
                var middle = Alpha(shade, 250, 620 - 40 - 12);
                Assert.Equal(0, middle);
                Assert.True(Alpha(shade, 250, 620 - 40 + 8) > 20);
                if (CalmTone.Through(new SettingsStore()) != "none") Assert.InRange(Alpha(slab, 250, 620 - 40 - 6), 120, 235);
                if (Environment.GetEnvironmentVariable("CHEF_RENDER") is { Length: > 0 } folder)
                    foreach (var (name, picture) in new[] { ("slab", slab), ("shade", shade) })
                    {
                        var png = new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } };
                        using var file = File.Create(Path.Combine(folder, $"through-{level}-{tone}-{name}.png"));
                        png.Save(file);
                    }
                bar.Leave();
            }
        });
    }

    private static int Alpha(RenderTargetBitmap picture, int x, int y)
    {
        var pixel = new byte[4];
        picture.CopyPixels(new Int32Rect(x, y, 1, 1), pixel, 4, 0);
        return pixel[3];
    }
}
