using System.Text.Json;
using System.Windows;
using System.Windows.Interop;
using Xunit;

namespace ChefDriver.Tests;

public class TeamTests
{
    [Theory]
    [InlineData("As a team, compare two phones", true)]
    [InlineData("team: compare two phones", true)]
    [InlineData("اشتغلوا فريق واعملوا جدول", true)]
    [InlineData("اشتغلوا كـفريق", true)]
    [InlineData("عايز أكتر من وكيل على المهمة دي", true)]
    [InlineData("open the Teams app", false)]
    [InlineData("ابعت الملف لفريق المبيعات", false)]
    [InlineData("نتيجة ماتش فريق الأهلي", false)]
    [InlineData("Email the sales team: the meeting moved", false)]
    [InlineData("عايزك تدورلي على شقة في المدينة", false)]
    [InlineData("دور على شقة من غير فريق", false)]
    public void ATeamOnlyWhenAskedFor(string text, bool wanted) => Assert.Equal(wanted, Team.IsWanted(text));

    /// The old switch was turned on by one click and stayed on: what it left in the file no longer counts, and the button isn't saved.
    [Fact]
    public void OneAgentUnlessTheUserChoseOtherwise()
    {
        var old = JsonSerializer.Deserialize<SettingsStore>("""{"TeamMode":true,"SplitScreen":true}""")!;
        Assert.False(old.SplitsAlone);
        Assert.False(old.TeamNext);
        old.TeamNext = true;
        Assert.DoesNotContain("TeamNext", JsonSerializer.Serialize(old));
    }

    [Fact]
    public void AnotherPageIsATabNotAWindow()
    {
        Assert.True(Desktop.AsksForSecondWindow(["control"], "n"));
        Assert.True(Desktop.AsksForSecondWindow(["control", "shift"], "N"));
        Assert.False(Desktop.AsksForSecondWindow(["control"], "t"));
        Assert.False(Desktop.AsksForSecondWindow([], "n"));
    }

    /// The bright frame lies on the window it belongs to and under Chef's bar, also after that window came to the front again.
    [Fact]
    public void TheFrameNeverCoversTheBar()
    {
        using var app = new Stage(() => new Window { Title = "Worked in", Width = 500, Height = 360, Left = 120, Top = 120 });
        nint frame = 0, bar = 0;
        List<nint> Order() { var all = new List<nint>(); Native.EnumWindows((h, _) => { all.Add(h); return true; }, 0); return all; }
        LookTests.OnScreenThread(() =>
        {
            var top = Look.Floating(false);
            (top.SizeToContent, top.Width, top.Height, top.Left, top.Top) = (SizeToContent.Manual, 200, 40, 200, 110);
            top.Show();
            bar = new WindowInteropHelper(top).Handle;
            var overlay = new Overlay();
            try
            {
                overlay.Frame(app.Handle);
                frame = overlay.FrameHandle;
                void Check(string when)
                {
                    LookTests.Pump(200);
                    var order = Order();
                    Assert.True(order.IndexOf(bar) < order.IndexOf(frame), $"{when}: the bar is over the frame");
                    Assert.True(order.IndexOf(frame) < order.IndexOf(app.Handle), $"{when}: the frame is over its window");
                }
                Check("at first");
                Native.SetWindowPos(app.Handle, 0, 0, 0, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | 2);
                Check("after the window came forward");
                Native.SetWindowPos(app.Handle, 0, 160, 150, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
                Check("after it moved");
            }
            finally { overlay.Close(); top.Close(); }
        });
    }
}
