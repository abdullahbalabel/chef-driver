using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;

namespace ChefDriver;

/// Chef's colours and small building blocks.
internal static class Look
{
    public static readonly Color Accent = Color.FromRgb(0xAA, 0xF7, 0x5E);
    public static readonly Color Ink = Color.FromRgb(0x14, 0x24, 0x08);
    public static readonly FontFamily Font = new("Segoe UI Variable Text, Segoe UI");
    public static readonly BitmapImage Chef = Load("pack://application:,,,/ChefDriver;component/Assets/chef.png");

    private static BitmapImage Load(string address) { _ = Application.Current; var image = new BitmapImage(new Uri(address)); image.Freeze(); return image; }

    public static SolidColorBrush Brush(Color c, double opacity = 1) { var b = new SolidColorBrush(c) { Opacity = opacity }; b.Freeze(); return b; }

    /// Whether text starts right to left (Arabic, Hebrew…): decided by its first letter.
    public static FlowDirection Direction(string text)
    {
        foreach (var c in text)
        {
            if (c is >= '\u0590' and <= '\u08FF' or >= '\uFB1D' and <= '\uFEFC') return FlowDirection.RightToLeft;
            if (char.IsLetter(c)) return FlowDirection.LeftToRight;
        }
        return FlowDirection.LeftToRight;
    }

    public static Button Button(string text, Action click, bool prominent = false)
    {
        var button = new Button { Content = text, Focusable = false, Cursor = System.Windows.Input.Cursors.Hand, FontWeight = FontWeights.SemiBold, FontSize = 13 };
        var normal = prominent ? Brush(Ink) : Brush(Ink, 0.12);
        var over = prominent ? Brush(Color.FromRgb(0x2A, 0x42, 0x16)) : Brush(Ink, 0.2);
        button.Foreground = prominent ? Brushes.White : Brush(Ink);
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(10));
        border.SetValue(Border.PaddingProperty, new Thickness(14, 7, 14, 7));
        border.SetBinding(Border.BackgroundProperty, new System.Windows.Data.Binding("Background") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        content.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);
        button.Template = new ControlTemplate(typeof(Button)) { VisualTree = border };
        button.Background = normal;
        button.MouseEnter += (_, _) => button.Background = over;
        button.MouseLeave += (_, _) => button.Background = normal;
        button.Click += (_, _) => click();
        return button;
    }

    /// A pop: the element grows in with a little overshoot, or shrinks away.
    public static Task Pop(UIElement element, bool show)
    {
        var done = new TaskCompletionSource();
        if (element.RenderTransform is not ScaleTransform scale || scale.IsFrozen) element.RenderTransform = scale = new ScaleTransform(show ? 0.4 : 1, show ? 0.4 : 1);
        var duration = TimeSpan.FromMilliseconds(show ? 260 : 150);
        IEasingFunction ease = show ? new BackEase { Amplitude = 0.5, EasingMode = EasingMode.EaseOut } : new CubicEase { EasingMode = EasingMode.EaseIn };
        var size = new DoubleAnimation(show ? 1 : 0.4, duration) { EasingFunction = ease };
        var fade = new DoubleAnimation(show ? 1 : 0, TimeSpan.FromMilliseconds(show ? 140 : 150));
        size.Completed += (_, _) => done.TrySetResult();
        scale.BeginAnimation(ScaleTransform.ScaleXProperty, size);
        scale.BeginAnimation(ScaleTransform.ScaleYProperty, size);
        element.BeginAnimation(UIElement.OpacityProperty, fade);
        return done.Task;
    }

    public static Window Floating(bool activatable) => new()
    {
        WindowStyle = WindowStyle.None, AllowsTransparency = true, Background = null, ShowInTaskbar = false, Topmost = true, ResizeMode = ResizeMode.NoResize,
        ShowActivated = false, Focusable = activatable, SizeToContent = SizeToContent.WidthAndHeight, FontFamily = Font, UseLayoutRounding = true,
        WindowStartupLocation = WindowStartupLocation.Manual, Left = -32000, Top = -32000, Title = "Chef Driver",
    };
}
