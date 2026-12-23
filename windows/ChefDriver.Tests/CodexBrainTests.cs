using System.Diagnostics;
using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Xunit;
using Xunit.Abstractions;

namespace ChefDriver.Tests;

/// ChatGPT's models as Chef's brain, in the real engine with a pretend desktop. CHEF_LIVE=1 for the real models: that uses the plan
/// of whoever is signed in to Codex on this PC. CHEF_BRAINS names the models.
public sealed class CodexBrainTests(ITestOutputHelper output)
{
    private static readonly bool line = Environment.GetEnvironmentVariable("CHEF_LIVE") == "1";
    public static TheoryData<string> Models => [.. (Environment.GetEnvironmentVariable("CHEF_BRAINS") ?? "gpt-6.1-terra").Split(',')];

    [Theory]
    [InlineData(false, "isn't on this computer"), InlineData(true, "too old")]
    public async Task WithoutCodexHeSaysWhatIsNeeded(bool old, string says)
    {
        using var rig = new Rig(more: new() { ["provider"] = "chatgpt", ["model"] = "", ["baseURL"] = "" });
        rig.Answer = (method, _) => method == "codex" ? new() { ["old"] = old } : null;
        await rig.Run("write hello");
        Assert.Contains(rig.Events, e => e.p.ToJsonString().Contains(says) || e.p.ToJsonString().Contains(says.Replace("'", "\\u0027")));
        Assert.DoesNotContain("type", rig.Methods);
        rig.Send("test", new() { ["provider"] = "chatgpt" });
        var result = await rig.Next("testResult");
        Assert.False((bool)result["ok"]!);
        Assert.Contains(says, (string)result["text"]!);
    }

    [Theory, MemberData(nameof(Models))]
    public async Task HeWorksWithTheUsersOwnChatGPT(string model)
    {
        if (!line) return;
        var typed = "";
        var clock = Stopwatch.StartNew();
        using var rig = new Rig(more: new() { ["provider"] = "chatgpt", ["model"] = model, ["baseURL"] = "", ["screenshots"] = "always" });
        void Note(string text) => output.WriteLine($"{clock.ElapsedMilliseconds / 1000.0:0.00} {text}");
        var picture = Picture();
        rig.Answer = (method, p) =>
        {
            if (method is not "observe") Note(method + " " + p.ToJsonString());
            if (method == "codex") return new() { ["path"] = CodexLink.Find().GetAwaiter().GetResult().path };
            if (method == "type") typed += (string?)p["text"];
            if (method == "resolve") return new() { ["found"] = true, ["point"] = new JsonArray(340, 210), ["role"] = "AXTextArea", ["label"] = "Text", ["enabled"] = true };
            if (method != "observe") return null;
            return new()
            {
                ["app"] = "Notes", ["bundle"] = "win.notes", ["pid"] = 5, ["title"] = "Notes", ["display"] = new JsonArray(0, 0, 1280, 720), ["cursor"] = new JsonArray(640, 700), ["accessible"] = true, ["canCapture"] = true, ["running"] = new JsonArray("Notes"),
                ["elements"] = new JsonArray(new JsonObject { ["id"] = 1, ["role"] = "AXTextArea", ["label"] = "Text", ["value"] = typed, ["frame"] = new JsonArray(40, 60, 600, 300), ["focused"] = true }),
                ["jpeg"] = (bool?)p["screenshot"] == true ? picture : null,
            };
        };
        await rig.Run("اكتب في النوتة: اجتماع بكرة الساعة عشرة", 60);
        Note("written");
        Assert.Contains("اجتماع بكرة الساعة عشرة", typed);

        // It is only in the picture: the list of elements doesn't have it.
        await rig.Run("دوس على الزرار الأخضر اللي في الصورة، مرة واحدة بس", 60);
        Note("clicked");
        var click = rig.Calls.Last(c => c.method == "click").p;
        Assert.InRange((double)click["x"]!, 930, 1070);
        Assert.InRange((double)click["y"]!, 465, 535);

        // Stopped in the middle, and the next task is done in the same conversation.
        typed = "";
        rig.Submit("اكتب قصيدة طويلة عن البحر في النوتة");
        await Task.Delay(900);
        rig.Send("stop");
        await Task.Delay(300);
        Note("stopped");
        await rig.Run("اكتب في النوتة كلمة: شكرا", 60);
        Assert.Contains("شكرا", typed);
        Note("again");
        Assert.DoesNotContain(rig.Events, e => e.name == "error");
    }

    /// 1280 by 720, with a green button around 1000,500.
    private static string Picture()
    {
        byte[]? bytes = null;
        var ui = new Thread(() =>
        {
            var drawing = new DrawingVisual();
            using (var d = drawing.RenderOpen())
            {
                d.DrawRectangle(Brushes.WhiteSmoke, null, new(0, 0, 1280, 720));
                d.DrawRectangle(Brushes.White, new(Brushes.Gray, 1), new(40, 60, 600, 300));
                d.DrawRoundedRectangle(Brushes.Firebrick, null, new(720, 460, 160, 80), 10, 10);
                d.DrawRoundedRectangle(Brushes.ForestGreen, null, new(920, 460, 160, 80), 10, 10);
            }
            var picture = new RenderTargetBitmap(1280, 720, 96, 96, PixelFormats.Pbgra32);
            picture.Render(drawing);
            var file = new JpegBitmapEncoder { QualityLevel = 85, Frames = { BitmapFrame.Create(picture) } };
            using var into = new MemoryStream();
            file.Save(into);
            bytes = into.ToArray();
        });
        ui.SetApartmentState(ApartmentState.STA);
        ui.Start();
        ui.Join();
        return Convert.ToBase64String(bytes!);
    }
}
