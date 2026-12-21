using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Xunit;

namespace ChefDriver.Tests;

public class ChefLookTests
{
    private static void Save(FrameworkElement e, string name, double scale = 1)
    {
        e.Measure(new Size(e.Width, e.Height));
        e.Arrange(new Rect(0, 0, e.Width, e.Height));
        e.UpdateLayout();
        var picture = new RenderTargetBitmap((int)(e.Width * scale), (int)(e.Height * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        picture.Render(e);
        using var file = File.Create(Path.Combine(Environment.GetEnvironmentVariable("CHEF_RENDER")!, name));
        new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } }.Save(file);
    }

    [Fact]
    public void FlightsStartAndEndOnTheirPoints()
    {
        foreach (var calm in new[] { false, true })
        {
            var flight = new Flight(100, 100, 900, 500, calm);
            var (x0, y0, _) = flight.At(0);
            var (x1, y1, landed) = flight.At(1);
            Assert.Equal((100, 100, 900, 500), ((int)Math.Round(x0), (int)Math.Round(y0), (int)Math.Round(x1), (int)Math.Round(y1)));
            Assert.Equal(0, landed.Lift, 3);
            Assert.True(flight.Milliseconds <= 560);
            Assert.Equal(!calm, flight.At(0.5).pose.Lift > 0.5);
        }
    }

    [Fact]
    public void DrawsChef()
    {
        if (Environment.GetEnvironmentVariable("CHEF_RENDER") is not { Length: > 0 }) return;
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try
            {
                var sheet = new Canvas { Width = 1200, Height = 620, Background = new SolidColorBrush(Color.FromRgb(0xE9, 0xEE, 0xF5)) };
                Pose[] poses = [Pose.Rest, new(45, 0, -18, 1, -0.05, 1, 0), new(-55, 20, 15, 0.7, 0, -1, -1), new(-20, 23, 0, 0, 0.3, 0, -1)];
                for (var i = 0; i < poses.Length; i++)
                {
                    var stage = new ChefStage();
                    stage.Show(poses[i]);
                    Canvas.SetLeft(stage, i * 290);
                    sheet.Children.Add(stage);
                    var big = new Chef3D(300);
                    big.Show(poses[i]);
                    Canvas.SetLeft(big, i * 290);
                    Canvas.SetTop(big, 300);
                    sheet.Children.Add(big);
                }
                Save(sheet, "chef.png");
            }
            catch (Exception e) { failure = e; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        Assert.True(failure is null, failure?.ToString());
    }
}
