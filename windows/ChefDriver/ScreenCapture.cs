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

    /// What lies over a window of another app: nothing, a part of it, or all of it.
    public enum Cover { None, Part, All }

    /// Also collects the window's own menus and dialogs, front to back, ending with the window itself.
    public static Cover CoverOf(nint window, List<nint> pieces)
    {
        Native.GetWindowRect(window, out var frame);
        var display = Native.MonitorRect(Native.MonitorFromWindow(window, 2));
        var whole = Rectangle.Intersect(Rectangle.FromLTRB(frame.Left, frame.Top, frame.Right, frame.Bottom), Rectangle.FromLTRB(display.Left, display.Top, display.Right, display.Bottom));
        using var seen = new Region(whole);
        var over = false;
        Native.EnumWindows((h, _) =>
        {
            if (h == window) return false;
            if (!Native.IsWindowVisible(h) || Native.IsIconic(h) || Native.IsCloaked(h) || Native.Pid(h) == Environment.ProcessId || (Native.GetWindowLongPtr(h, Native.GWL_EXSTYLE) & Native.WS_EX_TRANSPARENT) != 0) return true;
            if (Native.Pid(h) == Native.Pid(window) && (Native.GetAncestor(h, 3) == window || Native.Class(h) == "#32768")) { pieces.Add(h); return true; }
            Native.GetWindowRect(h, out var r);
            if (Native.DwmGetWindowAttribute(h, 9, out Native.RECT real, 16) == 0 && real.Width > 0) r = real;
            var part = Rectangle.Intersect(whole, Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom));
            if (part.Width < 4 || part.Height < 4) return true;
            over = true;
            part.Inflate(9, 9); // the invisible borders of the window below
            seen.Exclude(part);
            return true;
        }, 0);
        pieces.Add(window);
        if (!over) return Cover.None;
        using var g = Graphics.FromHwnd(0);
        return seen.IsEmpty(g) ? Cover.All : Cover.Part;
    }

    /// The display as a JPEG of exactly the canvas size, or null when Windows refuses (locked screen, secure prompt).
    /// With `only` just these windows (front to back) at their places, whatever lies over them.
    public static byte[]? Jpeg(Native.RECT display, int longEdge, IReadOnlyList<nint>? only = null)
    {
        try
        {
            using var full = new Bitmap(display.Width, display.Height, PixelFormat.Format24bppRgb);
            if (only is not null)
            {
                if (!Paint(full, display, only)) return null;
            }
            else using (var g = Graphics.FromImage(full)) g.CopyFromScreen(display.Left, display.Top, 0, 0, full.Size, CopyPixelOperation.SourceCopy);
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

    private static bool Paint(Bitmap full, Native.RECT display, IReadOnlyList<nint> windows)
    {
        using var g = Graphics.FromImage(full);
        g.Clear(Color.FromArgb(40, 40, 40));
        var painted = false;
        for (var i = windows.Count - 1; i >= 0; i--)
        {
            if (!Native.GetWindowRect(windows[i], out var r) || r.Width <= 0 || r.Height <= 0) continue;
            using var picture = new Bitmap(r.Width, r.Height, PixelFormat.Format32bppRgb);
            using (var inside = Graphics.FromImage(picture))
            {
                var dc = inside.GetHdc();
                try { if (!Native.PrintWindow(windows[i], dc, 2)) continue; } finally { inside.ReleaseHdc(dc); }
            }
            g.DrawImageUnscaled(picture, r.Left - display.Left, r.Top - display.Top);
            painted = true;
        }
        return painted;
    }
}
