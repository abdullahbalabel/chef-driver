using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;

namespace ChefDriver;

/// The sign for the live voice, at the top of the screen in both looks for as long as its line is open: whether the user's
/// voice leaves this PC right now, and how much of today's time is used. Clicks go through it.
internal sealed class LiveSign
{
    private readonly Ellipse dot = new() { Width = 9, Height = 9, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock text = new() { FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White, Margin = new(9, 0, 0, 1), VerticalAlignment = VerticalAlignment.Center };
    private readonly Border face;
    private Window? window;

    public LiveSign() => face = new Border
    {
        CornerRadius = new(15), Padding = new(13, 6, 15, 7), Background = new SolidColorBrush(Color.FromArgb(0xEE, 0x1C, 0x1F, 0x24)), BorderThickness = new(1), BorderBrush = Look.Brush(Colors.White, 0.16),
        HorizontalAlignment = HorizontalAlignment.Center, Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { dot, text } },
    };

    public UIElement Face => face;
    public string Says => text.Text;

    internal static string Words(LiveState state, bool hears, int used, int limit, bool arabic)
    {
        var time = limit <= 0 ? "" : arabic ? $"  ·  {used} من {limit} دقيقة النهارده" : $"  ·  {used} of {limit} min today";
        return (state == LiveState.Opening ? (arabic ? "بفتح الصوت الحي، ولسه بسمعك من الجهاز" : "Opening the live voice; this PC still listens")
            : hears ? (arabic ? "صوتك رايح لـ OpenAI دلوقتي" : "Your voice is going to OpenAI now")
            : arabic ? "الصوت الحي مفتوح، وصوتك مش خارج" : "The live voice is open; your voice stays here") + time;
    }

    public void Fill(LiveState state, bool hears, int used, int limit, bool arabic)
    {
        text.Text = Words(state, hears, used, limit, arabic);
        face.FlowDirection = arabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
        dot.Fill = hears ? new SolidColorBrush(Color.FromRgb(0xFF, 0x5A, 0x4F)) : Look.Brush(Colors.White, state == LiveState.Opening ? 0.75 : 0.4);
    }

    public void Show(LiveState state, bool hears, int used, int limit, bool arabic)
    {
        Fill(state, hears, used, limit, arabic);
        if (window is null)
        {
            window = new Window { Title = "Chef live voice", WindowStyle = WindowStyle.None, AllowsTransparency = true, Background = Brushes.Transparent, ShowInTaskbar = false, ShowActivated = false, Topmost = true, SizeToContent = SizeToContent.WidthAndHeight, FontFamily = Glow.Display, Content = face };
            window.SizeChanged += (_, _) => Place();
            window.Show();
            Native.MakeOverlay(new WindowInteropHelper(window).Handle, clickThrough: true);
        }
        Place();
    }

    private void Place()
    {
        if (window is null) return;
        var area = SystemParameters.WorkArea;
        (window.Left, window.Top) = (area.Left + (area.Width - window.ActualWidth) / 2, area.Top + 8);
    }

    public void Hide()
    {
        if (window is not { } old) return;
        window = null;
        old.Content = null;
        old.Close();
    }
}
