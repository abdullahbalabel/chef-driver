using System.Windows;
using Xunit;

namespace ChefDriver.Tests;

/// The window of an agent of a team stays in its part of the screen.
public class PlaceTests
{
    private static Native.RECT Work => Native.WorkArea(Native.MonitorFromPoint(default, 1));
    /// The right half of the lower half, away from the corner where windows open.
    private static Native.RECT Part => new() { Left = Work.Left + Work.Width / 2, Top = Work.Top + Work.Height / 2, Right = Work.Right, Bottom = Work.Bottom };
    private static Window Plain() => new() { Title = "Placed", Width = 420, Height = 320, Left = 40, Top = 40 };

    private static async Task<bool> Settles(Place place, long actedAt)
    {
        for (var i = 0; i < 60; i++) { if (place.Keep(actedAt)) return true; await Task.Delay(50); }
        return false;
    }
    private static void Near(Native.RECT wanted, Native.RECT seen) =>
        Assert.True(Math.Abs(wanted.Left - seen.Left) < 12 && Math.Abs(wanted.Top - seen.Top) < 12 && Math.Abs(wanted.Right - seen.Right) < 12 && Math.Abs(wanted.Bottom - seen.Bottom) < 12,
            $"wanted {wanted.Left},{wanted.Top} – {wanted.Right},{wanted.Bottom}, is {seen.Left},{seen.Top} – {seen.Right},{seen.Bottom}");

    [Fact]
    public async Task GoesBackWhateverTheAgentDid()
    {
        using var app = new Stage(Plain);
        var place = new Place(Part);
        place.Take(app.Handle);
        Assert.True(await Settles(place, 0));
        Near(Part, Apps.Seen(app.Handle));
        foreach (var how in new[] { 3, 6 }) // maximized, minimized
        {
            Native.ShowWindow(app.Handle, how);
            await Task.Delay(300);
            Assert.True(Native.IsZoomed(app.Handle) || Native.IsIconic(app.Handle));
            Assert.False(place.Keep(Environment.TickCount64));
            Assert.True(await Settles(place, Environment.TickCount64));
            Assert.False(Native.IsZoomed(app.Handle) || Native.IsIconic(app.Handle));
            Near(Part, Apps.Seen(app.Handle));
        }
        Native.SetWindowPos(app.Handle, 0, Work.Left + 30, Work.Top + 30, 900, 700, Native.SWP_NOACTIVATE | 4);
        await Task.Delay(100);
        Assert.True(await Settles(place, Environment.TickCount64));
        Near(Part, Apps.Seen(app.Handle));
    }

    [Fact]
    public async Task OpensMaximizedAndStillFits()
    {
        using var app = new Stage(Plain);
        Native.ShowWindow(app.Handle, 3);
        await Task.Delay(300);
        var place = new Place(Part);
        place.Take(app.Handle);
        Assert.True(await Settles(place, 0));
        Assert.False(Native.IsZoomed(app.Handle));
        Near(Part, Apps.Seen(app.Handle));
    }

    /// Too wide for its part: it lies over the next one, but nothing of it is off the screen, and nobody fights with it.
    [Fact]
    public async Task OneThatCannotGetSmallStaysOnTheScreen()
    {
        using var app = new Stage(() => { var w = Plain(); w.MinWidth = 700; return w; });
        var narrow = Part;
        narrow.Left = narrow.Right - 300;
        var place = new Place(narrow);
        place.Take(app.Handle);
        Assert.True(await Settles(place, 0));
        await Task.Delay(400);
        var seen = Apps.Seen(app.Handle);
        Assert.True(seen.Width > 500 && seen.Right <= Work.Right + 2 && seen.Bottom <= Work.Bottom + 2, $"{seen.Left}–{seen.Right}");
        Assert.True(place.Keep(0));
    }

    [Fact]
    public async Task AFixedSizeStays()
    {
        using var app = new Stage(() => { var w = Plain(); w.ResizeMode = ResizeMode.NoResize; return w; });
        await Task.Delay(100);
        var before = Apps.Seen(app.Handle);
        var place = new Place(Part);
        place.Take(app.Handle);
        Assert.True(await Settles(place, 0));
        var seen = Apps.Seen(app.Handle);
        Assert.True(Math.Abs(seen.Width - before.Width) < 4 && Math.Abs(seen.Height - before.Height) < 4);
        Assert.True(seen.Left >= Part.Left - 2 && seen.Top >= Part.Top - 2);
    }

    /// The person moved it, or maximized it to read something: there it stays, until the agent moves it again.
    [Fact]
    public async Task WhereTheUserPutItItStays()
    {
        using var app = new Stage(Plain);
        var place = new Place(Part);
        place.Take(app.Handle);
        Assert.True(await Settles(place, 0));
        var before = ChefDriver.Stage.Unpressed;
        try
        {
            ChefDriver.Stage.Unpressed = () => 100;
            // Right after it was put there a click says nothing about where he wants it.
            Native.ShowWindow(app.Handle, 3);
            await Task.Delay(300);
            Assert.False(place.Keep(Environment.TickCount64 - 5000));
            Assert.True(await Settles(place, Environment.TickCount64 - 5000));
            Assert.False(Native.IsZoomed(app.Handle));
            await Task.Delay(1600);
            Native.ShowWindow(app.Handle, 3);
            await Task.Delay(300);
            Assert.True(place.Keep(Environment.TickCount64 - 5000));
            ChefDriver.Stage.Unpressed = () => 60_000;
            Assert.True(place.Keep(Environment.TickCount64 - 5000));
            Assert.True(Native.IsZoomed(app.Handle));
        }
        finally { ChefDriver.Stage.Unpressed = before; }
    }

    /// A whole screen without a frame isn't "a window of a fixed size": it has to leave that first.
    [Fact]
    public async Task AFullScreenWindowIsNeverFine()
    {
        using var app = new Stage(() => { var w = Plain(); w.WindowStyle = WindowStyle.None; w.ResizeMode = ResizeMode.NoResize; return w; });
        var screen = Native.MonitorRect(Native.MonitorFromWindow(app.Handle, 2));
        Native.SetWindowPos(app.Handle, 0, screen.Left, screen.Top, screen.Width, screen.Height, Native.SWP_NOACTIVATE | 4);
        await Task.Delay(150);
        Assert.True(Apps.IsFullScreen(app.Handle));
        Assert.False(Apps.CanWorkIn(app.Handle));
        var place = new Place(Part);
        place.Take(app.Handle);
        Assert.False(await Settles(place, 0));
        Assert.True(place.IsFullScreen);
    }

    /// What an agent asks for with keys that move windows never reaches the computer; alone he may.
    [Fact]
    public async Task KeysThatMoveWindowsAreRefusedInATeam()
    {
        foreach (var inTeam in new[] { true, false })
        {
            using var rig = new Rig(more: inTeam ? new() { ["teamRules"] = "You are Basil." } : null);
            rig.Model.Replies.Enqueue("key win+up\ndone");
            rig.Model.Replies.Enqueue("done");
            await rig.Run("make it bigger");
            Assert.Equal(!inTeam, rig.Methods.Contains("press"));
        }
    }

    /// A teammate is no contact: nothing an agent opens leads into a chat or mail program.
    [Fact]
    public async Task AnAgentOfATeamOpensNoOtherProgramThroughALink()
    {
        foreach (var link in new[] { "mailto:pepper@example.com", "whatsapp://send?text=302" })
            await Assert.ThrowsAsync<InvalidOperationException>(() => Apps.OpenLink(link, 0, "Microsoft Edge", default));
    }

    [Fact]
    public async Task EveryAgentGetsAPartOfTheScreen()
    {
        using var rig = new Rig();
        rig.Model.Replies.Enqueue("member | Basil | Microsoft Edge | one | ok\nmember | Pepper | Microsoft Edge | two | ok\nmember | Mango | Microsoft Edge | three | ok\nlead | go");
        rig.Send("plan", new() { ["text"] = "as a team, compare", ["screen"] = new System.Text.Json.Nodes.JsonArray(0, 0, 1500, 900) });
        var parts = (await rig.Next("plan"))["members"]!.AsArray().Select(m => string.Join(",", m!["place"]!.AsArray().Select(v => (double)v!))).ToList();
        Assert.Equal(["0,0,750,900", "750,0,750,450", "750,450,750,450"], parts);
    }
}
