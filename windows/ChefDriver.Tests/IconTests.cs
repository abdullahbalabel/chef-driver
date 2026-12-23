using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Xunit;

namespace ChefDriver.Tests;

/// The picture of the program itself: what the Start menu, the taskbar and the desktop show.
public class IconTests
{
    /// Draws it again, with Chef as the app draws him: CHEF_ICON=<path of chef.ico>.
    [Fact]
    public void DrawTheIcon()
    {
        if (Environment.GetEnvironmentVariable("CHEF_ICON") is not { } path) return;
        LookTests.OnScreenThread(() =>
        {
            const double side = 512;
            var chef = new Chef3D(side, Chef3D.ChefHue, 1);
            chef.Life.Feel(Mood.Happy);
            for (var i = 0; i < 80; i++) chef.Life.Advance(1 / 40.0, Pose.Rest);
            chef.Show(Pose.Rest);
            chef.Measure(new Size(side, side));
            chef.Arrange(new Rect(0, 0, side, side));
            var whole = new RenderTargetBitmap(512, 512, 96, 96, PixelFormats.Pbgra32);
            whole.Render(chef);
            // Only Chef, as large as the square allows.
            var dots = new byte[512 * 512 * 4];
            whole.CopyPixels(dots, 512 * 4, 0);
            int left = 512, top = 512, right = 0, bottom = 0;
            for (var y = 0; y < 512; y++) for (var x = 0; x < 512; x++) if (dots[(y * 512 + x) * 4 + 3] > 24) (left, top, right, bottom) = (Math.Min(left, x), Math.Min(top, y), Math.Max(right, x), Math.Max(bottom, y));
            var size = Math.Max(right - left, bottom - top) + 1;
            var cut = new Rect((left + right - size) / 2.0, (top + bottom - size) / 2.0, size, size);
            var pictures = new List<(int side, byte[] png)>();
            foreach (var s in new[] { 16, 20, 24, 32, 40, 48, 64, 96, 128, 256 })
            {
                var small = new DrawingVisual();
                RenderOptions.SetBitmapScalingMode(small, BitmapScalingMode.HighQuality);
                using (var draw = small.RenderOpen())
                {
                    var scale = s / (double)size;
                    draw.PushClip(new RectangleGeometry(new Rect(0, 0, s, s)));
                    draw.DrawImage(whole, new Rect(-cut.X * scale, -cut.Y * scale, 512 * scale, 512 * scale));
                }
                var picture = new RenderTargetBitmap(s, s, 96, 96, PixelFormats.Pbgra32);
                picture.Render(small);
                using var memory = new MemoryStream();
                // Only the largest is read as a PNG everywhere.
                if (s == 256) new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } }.Save(memory);
                else
                {
                    var plain = new FormatConvertedBitmap(picture, PixelFormats.Bgra32, null, 0);
                    var rows = new byte[s * s * 4];
                    plain.CopyPixels(rows, s * 4, 0);
                    var into = new BinaryWriter(memory);
                    var mask = (s + 31) / 32 * 4 * s;
                    into.Write(40); into.Write(s); into.Write(s * 2); into.Write((short)1); into.Write((short)32); into.Write(0); into.Write(rows.Length + mask); into.Write(0L); into.Write(0L);
                    for (var y = s - 1; y >= 0; y--) into.Write(rows, y * s * 4, s * 4);
                    into.Write(new byte[mask]);
                }
                pictures.Add((s, memory.ToArray()));
            }
            using var file = new BinaryWriter(File.Create(path));
            file.Write((short)0); file.Write((short)1); file.Write((short)pictures.Count);
            var at = 6 + 16 * pictures.Count;
            foreach (var (s, png) in pictures)
            {
                file.Write((byte)(s % 256)); file.Write((byte)(s % 256)); file.Write((short)0); file.Write((short)1); file.Write((short)32); file.Write(png.Length); file.Write(at);
                at += png.Length;
            }
            foreach (var (_, png) in pictures) file.Write(png);
        });
    }

    /// Without one, Windows shows an empty window in the Start menu.
    [Fact]
    public void TheProgramHasItsOwnIcon()
    {
        var program = Path.Combine(AppContext.BaseDirectory, "ChefDriver.exe");
        Assert.True(File.Exists(program));
        using var icon = System.Drawing.Icon.ExtractIcon(program, 0, 256);
        Assert.NotNull(icon);
        using var picture = icon.ToBitmap();
        Assert.Equal(256, picture.Width);
        var green = 0;
        for (var y = 0; y < 256; y += 8) for (var x = 0; x < 256; x += 8) { var c = picture.GetPixel(x, y); if (c.A > 200 && c.G > c.R + 25 && c.G > c.B + 25) green++; }
        Assert.True(green > 250, $"{green} green dots of 1024");
    }
}
