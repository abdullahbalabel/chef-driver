using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace ChefDriver;

/// The short films of the gestures: `assets/hands`, one for every lesson, and one more for whoever has the push turned around.
internal static class HandFilms
{
    public static string? Folder { get; set; } = Path.Combine(AppContext.BaseDirectory, "Hands", "films") is var inside && Directory.Exists(inside) ? inside : null;
    public static string Name(string lesson, bool turned) => lesson == "flick" && turned ? "flick-turned" : lesson;
    public static string? Film(string lesson, bool turned) => Folder is null ? null : Path.Combine(Folder, Name(lesson, turned) + ".mp4");
    /// The moment that says the most, for whoever wants nothing to move.
    public static BitmapImage? Still(string lesson, bool turned)
    {
        if (Folder is null || Path.Combine(Folder, Name(lesson, turned) + ".jpg") is var path && !File.Exists(path)) return null;
        var image = new BitmapImage();
        image.BeginInit();
        (image.CacheOption, image.UriSource) = (BitmapCacheOption.OnLoad, new Uri(path));
        image.EndInit();
        image.Freeze();
        return image;
    }
}

/// The films one after the other, over the page of the hand: each is shown twice, and then comes the next. `turned`: the push turned around, as in
/// his settings. `still`: nothing moves by itself.
internal sealed class HandTutorial : Border
{
    private readonly IReadOnlyList<HandLesson> all;
    private readonly bool turned, still;
    private readonly Action close;
    private readonly MediaElement film = new() { LoadedBehavior = MediaState.Manual, UnloadedBehavior = MediaState.Close, IsMuted = true, Volume = 0, Stretch = Stretch.Uniform };
    private readonly Image picture = new() { Stretch = Stretch.Uniform };
    private readonly TextBlock title = Glow.Text("", 19, FontWeights.Bold), how = Glow.Text("", 14, opacity: 0.7), place = Glow.Text("", 12, opacity: 0.6);
    private readonly Grid line = new();
    private readonly Button before, pause, next;
    private int at, shown;
    private bool stopped;

    public int At => at;
    public string Title => title.Text;

    public HandTutorial(string first, bool turned, bool still, Action close)
    {
        (all, this.turned, this.still, this.close) = (HandLesson.All(turned), turned, still, close);
        film.MediaEnded += (_, _) =>
        {
            // Twice, and on to the next; the last one goes on by itself.
            if (++shown >= 2 && at < all.Count - 1) { Go(at + 1); return; }
            film.Position = TimeSpan.Zero;
            film.Play();
        };
        // A PC without the codecs for films still has the picture.
        film.MediaFailed += (_, _) => film.Visibility = Visibility.Collapsed;
        var screen = new Border { CornerRadius = new(16), Background = Look.Brush(Color.FromRgb(18, 18, 18)), FlowDirection = FlowDirection.LeftToRight };
        var inside = new Grid { Children = { picture, film }, Background = Brushes.Transparent };
        screen.Child = inside;
        screen.SizeChanged += (_, e) => { screen.Height = Math.Round(e.NewSize.Width * 9 / 16); inside.Clip = new RectangleGeometry(new(0, 0, screen.ActualWidth, screen.Height), 16, 16); };
        inside.MouseLeftButtonUp += (_, _) => Hold(!stopped);

        how.Margin = new(0, 4, 0, 0);
        var words = new StackPanel { MinHeight = 66, Margin = new(0, 14, 0, 0), Children = { title, how } };
        line.Margin = new(0, 8, 0, 12);
        for (var i = 0; i < all.Count; i++)
        {
            var mine = i;
            line.ColumnDefinitions.Add(new());
            var bar = new Border { Height = 5, CornerRadius = new(2.5), Margin = new(2.5, 6, 2.5, 6) };
            bar.Wear(s => bar.Background = mine == at ? Look.Brush(s.Colour) : s.Ink(0.15));
            var touch = Glow.Click(new Border { Background = Brushes.Transparent, Child = bar }, all[i].Title, () => Go(mine));
            touch.IsTabStop = false;
            touch.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            Grid.SetColumn(touch, i);
            line.Children.Add(touch);
        }
        before = Glow.Button(L("Previous", "اللي قبلها"), () => Go(at - 1));
        pause = Glow.Button(L("Pause", "وقّف"), () => Hold(!stopped));
        next = Glow.Button(L("Next", "اللي بعدها"), () => { if (at == all.Count - 1) close(); else Go(at + 1); }, filled: true);
        var end = Glow.Button(L("Close", "اقفل"), close);
        (pause.Margin, next.Margin, end.Margin) = (new(10, 0, 0, 0), new(10, 0, 0, 0), new(14, 0, 0, 0));
        pause.Visibility = still ? Visibility.Collapsed : Visibility.Visible;
        place.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(end, Dock.Right);
        DockPanel.SetDock(place, Dock.Right);
        var buttons = new DockPanel { LastChildFill = false, Children = { before, pause, next, end, place } };
        Child = new StackPanel { Children = { screen, words, line, buttons } };
        (MaxWidth, Padding, Margin, HorizontalAlignment, VerticalAlignment, CornerRadius) = (760, new(24), new(24), HorizontalAlignment.Center, VerticalAlignment.Center, new(20));
        this.Wear(s => (Background, BorderBrush, BorderThickness) = (s.Tone?.Bar ?? Look.Brush(Color.FromRgb(0x14, 0x19, 0x20)), s.Line(0.14), new(1)));
        Loaded += (_, _) => { if (!still && !stopped) film.Play(); };
        Unloaded += (_, _) => film.Close();
        at = -1;
        Go(Math.Max(0, Array.IndexOf(HandLesson.Ids, first)));
    }

    public void Go(int to)
    {
        if (to < 0 || to >= all.Count || to == at) return;
        (at, shown) = (to, 0);
        var lesson = all[to];
        (title.Text, how.Text) = (lesson.Title, lesson.How);
        place.Text = L($"{to + 1} of {all.Count}", $"{to + 1} من {all.Count}");
        picture.Source = HandFilms.Still(lesson.Id, turned);
        before.IsEnabled = to > 0;
        before.Opacity = to > 0 ? 1 : 0.5;
        Glow.Retitle(next, to == all.Count - 1 ? L("Finish", "خلاص") : L("Next", "اللي بعدها"));
        foreach (Button one in line.Children) { var bar = (Border)((Border)one.Content).Child; var skin = Skin.Now(this); bar.Background = Grid.GetColumn(one) == at ? Look.Brush(skin.Colour) : skin.Ink(0.15); }
        if (still) { film.Visibility = Visibility.Collapsed; return; }
        if (HandFilms.Film(lesson.Id, turned) is not { } path || !File.Exists(path)) return;
        (film.Visibility, film.Source) = (Visibility.Visible, new Uri(path));
        Hold(false);
    }

    private void Hold(bool on)
    {
        if (still) return;
        stopped = on;
        Glow.Retitle(pause, on ? L("Play", "شغّل") : L("Pause", "وقّف"));
        if (on) film.Pause(); else film.Play();
    }
}
