using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;

namespace ChefDriver;

internal static class ScreenCapture
{
    /// The picture size the engine maps coordinates with (`Canvas.fitting` in ChefCore; keep the two the same).
    public static (int width, int height) CanvasSize(int displayWidth, int displayHeight, int longEdge)
    {
        static double Round(double v) => Math.Round(v, MidpointRounding.AwayFromZero);
        double maxWidth = longEdge;
        if (displayHeight > displayWidth)
            maxWidth = (int)Math.Max(1, Round(displayWidth * Math.Max(1, Math.Min(longEdge, (double)displayHeight)) / displayHeight));
        var width = Math.Max(1, Math.Min(maxWidth, displayWidth));
        return ((int)width, (int)Math.Max(1, Round(displayHeight * (width / displayWidth))));
    }

    /// The display as a JPEG of exactly the canvas size, or null when Windows refuses (locked screen, secure prompt).
    public static byte[]? Jpeg(Native.RECT display, int longEdge)
    {
        try
        {
            using var full = new Bitmap(display.Width, display.Height, PixelFormat.Format24bppRgb);
            using (var g = Graphics.FromImage(full)) g.CopyFromScreen(display.Left, display.Top, 0, 0, full.Size, CopyPixelOperation.SourceCopy);
            var (width, height) = CanvasSize(display.Width, display.Height, longEdge);
            using var small = new Bitmap(width, height, PixelFormat.Format24bppRgb);
            using (var g = Graphics.FromImage(small))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBilinear;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(full, new Rectangle(0, 0, width, height));
            }
            using var stream = new MemoryStream();
            using var options = new EncoderParameters(1);
            options.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 72L);
            small.Save(stream, ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid), options);
            return stream.ToArray();
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or System.Runtime.InteropServices.ExternalException) { return null; }
    }
}
