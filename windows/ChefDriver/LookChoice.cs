using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;

namespace ChefDriver;

/// The two looks side by side, each as a small living picture of itself. For Setup and Settings; a click shows it at once.
internal sealed class LookChoice : Grid
{
    private readonly SettingsStore settings;
    private readonly Action changed;

    public LookChoice(SettingsStore settings, Action changed)
    {
        (this.settings, this.changed) = (settings, changed);
        Fill();
    }

    private void Fill()
    {
        Children.Clear();
        ColumnDefinitions.Clear();
        var column = 0;
        foreach (var (id, title, detail, picture) in new[] { ("classic", "Playful", "Chef sits on your screen and opens a bubble.", Playful()), ("calm", "Calm", "One quiet bar above the taskbar.", Calm()) })
        {
            ColumnDefinitions.Add(new());
            var isOn = settings.Style == id;
            var name = Glow.Text(title, 15, FontWeights.SemiBold);
            var small = Glow.Text(detail, 12, opacity: 0.62);
            (name.Margin, small.Margin) = (new(3, 11, 0, 0), new(3, 2, 0, 1));
            var pane = Glow.Glass(new StackPanel { Margin = new(10), Children = { picture, name, small } }, 20, isOn);
            if (isOn) pane.Effect = new DropShadowEffect { Color = Glow.Lime, BlurRadius = 22, ShadowDepth = 0, Opacity = 0.22 };
            var card = Glow.Click(pane, title + (isOn ? ", chosen" : ""), () => { if (settings.Style == id) return; settings.Style = id; settings.Save(); Fill(); changed(); });
            card.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            card.Margin = new(column == 0 ? 0 : 7, 0, column == 0 ? 7 : 0, 0);
            SetColumn(card, column++);
            Children.Add(card);
        }
    }

    private static Border Desk(params UIElement[] parts)
    {
        var desk = new Grid { Height = 112 };
        foreach (var part in parts) desk.Children.Add(part);
        return new() { CornerRadius = new(13), Background = new LinearGradientBrush(Color.FromRgb(0x3B, 0x46, 0x50), Color.FromRgb(0x1F, 0x26, 0x2C), 60), Child = desk, ClipToBounds = true };
    }

    private Border Playful() => Desk(
        new Border { Width = 96, Height = 32, CornerRadius = new(15), Background = new LinearGradientBrush(Look.Lighter(Look.Accent), Look.Accent, 90), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center, Margin = new(20, 0, 0, 22),
            Child = new Border { Height = 5, CornerRadius = new(2.5), Background = Look.Brush(Look.Ink, 0.45), Margin = new(16, 0, 34, 0) } },
        new ChefFigure(46, calm: settings.CalmMotion) { HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new(0, 0, 16, 12) });

    private Border Calm()
    {
        var tone = new CalmTone(CalmTone.IsDark(settings));
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new(9, 0, 13, 0), Children = { new Orb(tone, tone.Accent, settings.CalmMotion, 16) { Spins = true }, new Border { Width = 58, Height = 5, CornerRadius = new(2.5), Background = tone.Ink, Opacity = 0.75, Margin = new(9, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center }, new Border { Width = 16, Height = 5, CornerRadius = new(2.5), Background = tone.Soft, Opacity = 0.7, VerticalAlignment = VerticalAlignment.Center } } };
        return Desk(
            new Border { Height = 13, CornerRadius = new(0, 0, 13, 13), VerticalAlignment = VerticalAlignment.Bottom, Background = Look.Brush(Colors.Black, 0.3) },
            new Border { Height = 30, CornerRadius = new(15), Background = tone.Bar, BorderBrush = tone.Line, BorderThickness = new(1), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Margin = new(0, 0, 0, 21), Child = row, Effect = new DropShadowEffect { BlurRadius = 14, ShadowDepth = 5, Direction = 270, Opacity = 0.45 } });
    }
}
