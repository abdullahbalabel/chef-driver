using System.Globalization;
using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace ChefDriver;

/// An answer to look at, built from ready parts with the data the engine checked (`AnswerPanel`). There is one; a new
/// answer changes it in place. It goes away by itself unless the user keeps it.
internal sealed class AnswerWindow
{
    private const double Wide = 440, Edge = 26;

    private readonly Window window = Look.Floating(false);
    private readonly nint handle;
    private readonly SettingsStore settings;
    private readonly CalmTone tone;
    private readonly Border card, shade;
    private readonly Grid frame;
    private readonly Grid page = new();
    private readonly StackPanel tools = new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Top };
    private readonly TextBlock saved = new() { FontSize = 12, Margin = new(0, 8, 0, 0), Visibility = Visibility.Collapsed, TextWrapping = TextWrapping.Wrap };
    private readonly DispatcherTimer watch = new() { Interval = TimeSpan.FromSeconds(1) };
    private readonly bool calm;
    private int quiet;
    private bool arabic, moved, kept;
    private string title = "";

    public Action Closed { get; set; } = () => { };
    public Action Kept { get; set; } = () => { };
    public bool IsOpen { get; private set; }
    /// What a task came to: it comes by itself, and "close it" doesn't mean it.
    public bool IsResult { get; private set; }
    internal nint Handle => handle;

    public AnswerWindow(SettingsStore settings)
    {
        this.settings = settings;
        calm = settings.CalmMotion;
        tone = new CalmTone(CalmTone.IsDark(settings));
        card = new Border { CornerRadius = new(20), Background = tone.Glass, BorderBrush = tone.Line, BorderThickness = new(1), Padding = new(20, 16, 16, 16), Child = page };
        shade = new Border { CornerRadius = new(20), Background = tone.Bar, Effect = new DropShadowEffect { BlurRadius = 34, ShadowDepth = 12, Direction = 270, Opacity = 0.4 } };
        window.FontFamily = CalmMark.Font;
        window.Content = frame = new Grid { Margin = new(Edge), Width = Wide, Children = { shade, card } };
        Dress();
        window.Left = window.Top = -32000;
        window.Show();
        handle = new WindowInteropHelper(window).Handle;
        Native.SetWindowLongPtr(handle, Native.GWL_EXSTYLE, Native.GetWindowLongPtr(handle, Native.GWL_EXSTYLE) | Native.WS_EX_TOOLWINDOW);
        Native.HideFromCapture(handle);
        card.MouseLeftButtonDown += (_, e) => { if (e.ButtonState == MouseButtonState.Pressed) { moved = true; try { window.DragMove(); } catch (InvalidOperationException) { } } };
        window.SizeChanged += (_, _) => { if (IsOpen && !moved) Place(); };
        watch.Tick += (_, _) => { if (kept || card.IsMouseOver) { quiet = 0; return; } if (++quiet > settings.CardStays && settings.CardStays > 0) Close(); };
    }

    /// There is more to read here than in the bar, so less shows through.
    private string Through => CalmTone.Through(settings) switch { "more" => "little", "little" => "faint", var none => none };
    private double Scale => settings.CardSize switch { "small" => 0.85, "large" => 1.3, _ => 1 };

    /// The size, place and surface the user chose; an open card takes them at once.
    public void Dress()
    {
        tone.Show(CalmTone.IsDark(settings), Through, false);
        // Its shadow lies under the whole card, and would show through it.
        shade.Visibility = Through == "none" ? Visibility.Visible : Visibility.Hidden;
        frame.LayoutTransform = Scale == 1 ? Transform.Identity : new ScaleTransform(Scale, Scale);
        quiet = 0;
        if (!IsOpen) return;
        moved = false;
        window.UpdateLayout();
        Place();
    }

    /// The conversation goes on: it stays a while longer.
    public void Stay() => quiet = 0;

    private void Place()
    {
        var area = Native.WorkArea(Native.MonitorFromPoint(settings.BarX is { } x && settings.BarY is { } y && settings.Style == "calm" ? new() { X = x, Y = y } : default, settings.BarX is null ? 1u : 2u));
        var scale = VisualTreeHelper.GetDpi(window).DpiScaleX;
        int width = (int)(window.ActualWidth * scale), height = (int)(window.ActualHeight * scale);
        Native.SetWindowPos(handle, Native.HWND_TOPMOST, settings.CardPlace switch { "left" => area.Left + (int)(4 * scale), "middle" => area.Left + (area.Right - area.Left - width) / 2, _ => area.Right - width - (int)(4 * scale) }, Math.Max(area.Top, area.Top + (area.Bottom - area.Top - height) / 2), 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
    }

    public void Show(JsonObject panel)
    {
        if (CalmTone.IsDark(settings) != tone.Dark) tone.Show(!tone.Dark, Through, false);
        title = (string?)panel["title"] ?? "";
        var parts = panel["parts"]!.AsArray().Select(p => (JsonObject)p!).ToList();
        arabic = title.Any(char.IsLetter) ? Look.Direction(title) == FlowDirection.RightToLeft : BarWords.Arabic(settings);
        card.FlowDirection = arabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
        var next = new StackPanel();
        var head = Text(title, 16, tone.Ink, true);
        head.Margin = new(0, 1, 8, 0);
        tools.Children.Clear();
        (tools.Parent as System.Windows.Controls.Panel)?.Children.Remove(tools);
        tools.Children.Add(Sign("\uE74E", BarWords.Of("Keep", arabic), Keep));
        tools.Children.Add(Sign("\uE711", BarWords.Of("Close", arabic), Close));
        DockPanel.SetDock(tools, Dock.Right);
        next.Children.Add(new DockPanel { Children = { tools, head } });
        var isResult = IsResult = (bool?)panel["isResult"] == true;
        if ((string?)panel["about"] is { Length: > 0 } about) { var asked = Text(about, 12, tone.Soft); asked.Margin = new(0, 3, 8, 0); next.Children.Add(asked); }
        foreach (var part in parts)
        {
            if ((string?)part["title"] is { Length: > 0 } name) { var small = Text(name, 12.5, tone.Soft); small.Margin = new(0, 12, 4, -4); next.Children.Add(small); }
            var body = Part(part);
            body.Margin = new(0, 12, 4, 0);
            next.Children.Add(body);
        }
        if (!isResult || panel["sources"] is JsonArray { Count: > 0 }) next.Children.Add(Sources(panel));
        (saved.Parent as System.Windows.Controls.Panel)?.Children.Remove(saved);
        saved.Visibility = Visibility.Collapsed;
        saved.Foreground = tone.Accent;
        next.Children.Add(saved);
        var scroll = new ScrollViewer { Content = next, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Focusable = false, MaxHeight = Math.Max(300, SystemParameters.WorkArea.Height * 0.8 / Scale) };
        var old = page.Children.OfType<UIElement>().ToList();
        page.Children.Add(scroll);
        foreach (var o in old) page.Children.Remove(o);
        if (!calm) { scroll.Opacity = 0; Glow.Fade(scroll, 1, 260); }
        quiet = 0;
        if (isResult) kept = false; // what was kept is a picture already
        if (IsOpen) return;
        IsOpen = true;
        (moved, kept) = (false, false);
        window.UpdateLayout();
        Place();
        Place(); // the first call can change the DPI
        watch.Start();
        if (calm) { window.Opacity = 1; return; }
        window.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(260)));
        var move = new TranslateTransform(0, 14);
        ((Grid)window.Content).RenderTransform = move;
        move.BeginAnimation(TranslateTransform.YProperty, Settle.To(0, 560));
    }

    public void Close()
    {
        if (!IsOpen) return;
        IsOpen = false;
        watch.Stop();
        window.BeginAnimation(UIElement.OpacityProperty, null);
        Native.SetWindowPos(handle, 0, -32000, -32000, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
        page.Children.Clear();
        Closed();
    }

    /// Stays until it is closed, and is a picture in the folder for them from now on.
    public void Keep()
    {
        if (!IsOpen) return;
        kept = true;
        Kept();
        try
        {
            var name = string.Concat(title.Select(c => System.IO.Path.GetInvalidFileNameChars().Contains(c) ? ' ' : c)).Trim().TrimEnd('.');
            tools.Visibility = saved.Visibility = Visibility.Collapsed;
            window.UpdateLayout();
            var picture = Picture(card, tone);
            void Save(string to)
            {
                Directory.CreateDirectory(to);
                using var stream = File.Create(System.IO.Path.Combine(to, $"{(name.Length == 0 ? "Chef" : name.Length > 60 ? name[..60] : name)} {DateTime.Now:yyyy-MM-dd HH-mm-ss}.png"));
                new PngBitmapEncoder { Frames = { BitmapFrame.Create(picture) } }.Save(stream);
            }
            var folder = settings.CardFolder.Length > 0 ? settings.CardFolder : SettingsStore.UsualCardFolder;
            // The chosen folder may be on a disk that isn't there, or closed to him: the card is kept all the same.
            try { Save(folder); }
            catch (Exception e) when (folder != SettingsStore.UsualCardFolder && e is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException) { Save(folder = SettingsStore.UsualCardFolder); }
            saved.Text = folder == SettingsStore.UsualCardFolder ? BarWords.Of("Saved in Pictures › Chef", arabic) : (arabic ? "اتحفظت في" : "Saved in") + $" “{new DirectoryInfo(folder).Name}”";
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or NotSupportedException) { saved.Text = e.Message; }
        (tools.Visibility, saved.Visibility) = (Visibility.Visible, Visibility.Visible);
    }

    private static RenderTargetBitmap Picture(FrameworkElement what, CalmTone tone)
    {
        var visual = new DrawingVisual();
        var size = new Rect(0, 0, what.ActualWidth, what.ActualHeight);
        using (var c = visual.RenderOpen()) { c.DrawRectangle(tone.Bar, null, size); c.DrawRectangle(new VisualBrush(what), null, size); }
        var picture = new RenderTargetBitmap((int)(size.Width * 2), (int)(size.Height * 2), 192, 192, PixelFormats.Pbgra32);
        picture.Render(visual);
        return picture;
    }

    // Pieces

    private TextBlock Text(string text, double size, Brush brush, bool bold = false) => new()
    { Text = Sides.Shown(text), FontSize = size, Foreground = brush, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, TextWrapping = TextWrapping.Wrap, FlowDirection = Side(text), TextAlignment = Side(text) == FlowDirection.RightToLeft == arabic ? TextAlignment.Left : TextAlignment.Right };

    private FlowDirection Side(string text) => text.Any(char.IsLetter) ? Look.Direction(text) : arabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;

    private Button Sign(string glyph, string name, Action act)
    {
        var face = new Border { Width = 28, Height = 28, CornerRadius = new(14), Background = Brushes.Transparent, Child = new TextBlock { Text = glyph, FontFamily = Glow.Icons, FontSize = 13, Foreground = tone.Soft, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
        var button = Glow.Click(face, name, act);
        button.ToolTip = name;
        button.Focusable = false;
        button.MouseEnter += (_, _) => face.Background = tone.Fill;
        button.MouseLeave += (_, _) => face.Background = Brushes.Transparent;
        return button;
    }

    /// Chef's green first, then his teammates' colours.
    private Color Colour(int i) => CalmTone.Of(new[] { Chef3D.ChefHue, 212.0, 34, 330, 268, 12, 180, 60 }[i % 8], tone.Dark);

    private FrameworkElement Part(JsonObject part) => (string?)part["kind"] switch
    {
        "table" => Table(part), "cards" => Cards(part), "list" => Items(part), "note" => Note(part), "steps" => Steps(part), "drawing" => Drawing(part), "text" => Paragraphs(part), _ => Chart(part),
    };

    private static List<string> Strings(JsonNode? list) => (list as JsonArray ?? []).Select(v => (string?)v ?? "").ToList();

    private FrameworkElement Chart(JsonObject part)
    {
        var series = part["series"]!.AsArray().Select(s => (name: (string?)s!["name"] ?? "", values: s["values"]!.AsArray().Select(v => v is null ? (double?)null : (double)v).ToList())).ToList();
        var chart = new ChartPicture((string)part["kind"]!, Strings(part["labels"]), series.Select(s => s.values).ToList(), (string?)part["unit"] ?? "", tone, Colour, arabic, calm) { Height = (string)part["kind"]! == "pie" ? 170 : 190, FlowDirection = FlowDirection.LeftToRight };
        var names = (string)part["kind"]! == "pie" ? Strings(part["labels"]).Zip(series[0].values, (l, v) => $"{l}  {ChartPicture.Number(v ?? 0)}{Unit(part)}").ToList() : series.Count > 1 ? series.Select(s => s.name).ToList() : [];
        if (names.Count == 0) return chart;
        var legend = new WrapPanel { Margin = new(0, 8, 0, 0) };
        for (var i = 0; i < names.Count; i++)
            legend.Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Margin = new(0, 0, 14, 4), Children = { new Ellipse { Width = 8, Height = 8, Fill = Look.Brush(Colour(i)), Margin = new(0, 1, 6, 0), VerticalAlignment = VerticalAlignment.Center }, Text(names[i], 12.5, tone.Soft) } });
        return new StackPanel { Children = { chart, legend } };
    }

    private static string Unit(JsonObject part) => (string?)part["unit"] is { Length: > 0 } unit ? unit == "%" ? "%" : " " + unit : "";

    private FrameworkElement Table(JsonObject part)
    {
        var (columns, rows) = (Strings(part["columns"]), part["rows"]!.AsArray().Select(Strings).ToList());
        var grid = new Grid();
        for (var i = 0; i < columns.Count; i++) grid.ColumnDefinitions.Add(new() { Width = i == 0 ? new(1.4, GridUnitType.Star) : new(1, GridUnitType.Star) });
        void Line(IReadOnlyList<string> cells, bool isHead)
        {
            var row = grid.RowDefinitions.Count;
            grid.RowDefinitions.Add(new());
            // The names of the columns on a band of their own, and every second row a little lighter.
            var under = new Border { CornerRadius = new(8), Background = isHead ? Look.Brush(Colour(0), 0.16) : row % 2 == 0 ? tone.Fill : Brushes.Transparent };
            Grid.SetRow(under, row);
            Grid.SetColumnSpan(under, columns.Count);
            grid.Children.Add(under);
            for (var i = 0; i < cells.Count; i++)
            {
                var cell = Text(cells[i], 13, tone.Ink, isHead || i == 0);
                cell.Margin = new(10, 7, 8, 8);
                System.Windows.Documents.Typography.SetNumeralAlignment(cell, FontNumeralAlignment.Tabular);
                Grid.SetRow(cell, row);
                Grid.SetColumn(cell, i);
                grid.Children.Add(cell);
            }
        }
        Line(columns, true);
        foreach (var row in rows) Line(row, false);
        return grid;
    }

    private FrameworkElement Cards(JsonObject part)
    {
        var cards = part["cards"]!.AsArray().Select(c => (JsonObject)c!).ToList();
        var grid = new System.Windows.Controls.Primitives.UniformGrid { Columns = cards.Count == 1 ? 1 : cards.Count is 3 or > 4 ? 3 : 2, Margin = new(-4) };
        for (var i = 0; i < cards.Count; i++)
        {
            var c = cards[i];
            var value = Text((string?)c["value"] + Unit(part), cards.Count is 3 or > 4 ? 17 : 21, tone.Ink, true);
            value.Margin = new(0, 1, 0, 0);
            var inside = new StackPanel { Children = { new Border { Height = 3, Width = 22, CornerRadius = new(1.5), Background = Look.Brush(Colour(i)), HorizontalAlignment = HorizontalAlignment.Left, Margin = new(0, 1, 0, 6) }, Text((string?)c["label"] ?? "", 12, tone.Soft), value } };
            if ((string?)c["note"] is { Length: > 0 } note) inside.Children.Add(Text(note, 12, tone.Soft));
            grid.Children.Add(new Border { CornerRadius = new(12), Background = tone.Fill, Padding = new(12, 9, 12, 10), Margin = new(4), Child = inside });
        }
        return new Grid { Children = { grid } }; // its place is set from outside, and the grid reaches beyond it
    }

    /// What a task came to, in Chef's own words.
    private FrameworkElement Paragraphs(JsonObject part)
    {
        var list = new StackPanel();
        foreach (var line in Strings(part["lines"])) { var words = Text(line, 14, tone.Ink); words.Margin = new(0, list.Children.Count == 0 ? 0 : 7, 0, 0); words.LineHeight = 21; list.Children.Add(words); }
        return Box(list, tone.Fill);
    }

    private static Border Box(UIElement inside, Brush fill) => new() { CornerRadius = new(12), Background = fill, Padding = new(13, 10, 13, 11), Child = inside };

    /// What was found or done, each in a box of its own; the one he recommends stands out.
    private FrameworkElement Items(JsonObject part)
    {
        var list = new StackPanel();
        var items = part["items"]!.AsArray().Select(i => (JsonObject)i!).ToList();
        for (var i = 0; i < items.Count; i++)
        {
            var (item, colour) = (items[i], Colour(i));
            var isBest = (bool?)item["isBest"] == true;
            var words = new StackPanel();
            var name = Text((string?)item["title"] ?? "", 14, tone.Ink, true);
            if (isBest) words.Children.Add(Text("★ " + BarWords.Of("Best choice", arabic), 11.5, tone.Accent, true));
            words.Children.Add(name);
            if ((string?)item["detail"] is { Length: > 0 } detail) { var more = Text(detail, 13, tone.Soft); (more.Margin, more.LineHeight) = (new(0, 2, 0, 0), 19); words.Children.Add(more); }
            if ((string?)item["url"] is { Length: > 0 } url && Link(BarWords.Of("Open", arabic) + " ↗", url) is { } link)
            {
                var open = Text("", 12.5, tone.Accent, true);
                (open.FlowDirection, open.TextAlignment, open.Margin) = (arabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight, TextAlignment.Left, new(0, 5, 0, 0));
                open.Inlines.Add(link);
                words.Children.Add(open);
            }
            var row = new DockPanel();
            if ((string?)item["tag"] is { Length: > 0 } tag)
            {
                var pill = new Border { CornerRadius = new(9), Background = Look.Brush(colour, 0.2), Padding = new(9, 2, 9, 3), Margin = new(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Top, MaxWidth = 130, Child = Text(tag, 12.5, tone.Ink, true) };
                DockPanel.SetDock(pill, Dock.Right);
                row.Children.Add(pill);
            }
            var strip = new Border { Width = 3, CornerRadius = new(1.5), Background = Look.Brush(colour), Margin = new(0, 1, 11, 1) };
            DockPanel.SetDock(strip, Dock.Left);
            row.Children.Add(strip);
            row.Children.Add(words);
            var box = Box(row, tone.Fill);
            box.Margin = new(0, i == 0 ? 0 : 8, 0, 0);
            if (isBest) (box.BorderBrush, box.BorderThickness) = (tone.Accent, new(1.5));
            list.Children.Add(box);
        }
        return list;
    }

    /// The one sentence that has to stand out.
    private FrameworkElement Note(JsonObject part)
    {
        var (sign, colour) = (string?)part["tone"] switch { "good" => ("\uE73E", tone.Accent), "warn" => ("\uE7BA", tone.Amber), _ => ("\uE946", Look.Brush(Colour(1))) };
        var icon = new TextBlock { Text = sign, FontFamily = Glow.Icons, FontSize = 14, Foreground = colour, Margin = new(0, 4, 11, 0), VerticalAlignment = VerticalAlignment.Top };
        DockPanel.SetDock(icon, Dock.Left);
        var words = Text(string.Join(" ", Strings(part["lines"])), 14.5, tone.Ink, (string?)part["tone"] == "good");
        words.LineHeight = 21;
        return Box(new DockPanel { Children = { icon, words } }, Look.Brush(((SolidColorBrush)colour).Color, 0.15));
    }

    private System.Windows.Documents.Hyperlink? Link(string name, string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var address) || address.Scheme is not ("http" or "https")) return null;
        var link = new System.Windows.Documents.Hyperlink(new System.Windows.Documents.Run(name)) { Foreground = tone.Accent, TextDecorations = null, Focusable = false, ToolTip = address.Host };
        link.Click += (_, _) => { try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(address.AbsoluteUri) { UseShellExecute = true }); } catch (System.ComponentModel.Win32Exception) { } };
        return link;
    }

    private FrameworkElement Steps(JsonObject part)
    {
        var list = new StackPanel();
        var (steps, at) = (Strings(part["steps"]), (int?)part["at"] ?? 0);
        for (var i = 0; i < steps.Count; i++)
        {
            var isNow = i + 1 == at;
            var number = new Border { Width = 24, Height = 24, CornerRadius = new(12), Background = isNow ? tone.Accent : tone.Fill, VerticalAlignment = VerticalAlignment.Top, Margin = new(0, 0, 11, 0), Child = new TextBlock { Text = $"{i + 1}", FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = isNow ? tone.Bar : tone.Soft, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
            var words = Text(steps[i], 14, tone.Ink, isNow);
            words.Margin = new(0, 2, 0, 0);
            DockPanel.SetDock(number, Dock.Left);
            list.Children.Add(new DockPanel { Margin = new(0, 5, 0, 5), Children = { number, words } });
        }
        return list;
    }

    private FrameworkElement Drawing(JsonObject part)
    {
        var canvas = new Canvas { Width = 100, Height = 60, FlowDirection = FlowDirection.LeftToRight };
        foreach (var node in part["shapes"]!.AsArray())
        {
            var s = (JsonObject)node!;
            double N(string key) => (double?)s[key] ?? 0;
            var (kind, x, y, w, h, colour) = ((string?)s["kind"], N("x"), N("y"), N("w"), N("h"), Colour((int)N("color")));
            var (line, fill) = (Look.Brush(colour), Look.Brush(colour, 0.16));
            if (kind is "box" or "circle")
            {
                Shape shape = kind == "box" ? new Rectangle { RadiusX = 2, RadiusY = 2 } : new Ellipse();
                (shape.Width, shape.Height, shape.Stroke, shape.Fill, shape.StrokeThickness) = (Math.Max(1, w), Math.Max(1, h), line, fill, 0.5);
                Canvas.SetLeft(shape, x);
                Canvas.SetTop(shape, y);
                canvas.Children.Add(shape);
            }
            else if (kind is "line" or "arrow")
            {
                canvas.Children.Add(new Line { X1 = x, Y1 = y, X2 = w, Y2 = h, Stroke = line, StrokeThickness = 0.6, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round });
                var angle = Math.Atan2(h - y, w - x);
                if (kind == "arrow") foreach (var turn in new[] { 2.6, -2.6 }) canvas.Children.Add(new Line { X1 = w, Y1 = h, X2 = w + 2.6 * Math.Cos(angle + turn), Y2 = h + 2.6 * Math.Sin(angle + turn), Stroke = line, StrokeThickness = 0.6, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round });
            }
            if ((string?)s["text"] is not { Length: > 0 } text) continue;
            var isBox = kind is "box" or "circle";
            var label = new TextBlock { Text = text, FontSize = 3.3, Foreground = tone.Ink, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, FlowDirection = Look.Direction(text), MaxWidth = isBox ? Math.Max(8, w - 2) : 40 };
            label.Measure(new(double.PositiveInfinity, double.PositiveInfinity));
            var middle = isBox ? new Point(x + w / 2, y + h / 2) : kind == "text" ? new Point(x + label.DesiredSize.Width / 2, y + label.DesiredSize.Height / 2) : new Point((x + w) / 2, (y + h) / 2 - 3);
            Canvas.SetLeft(label, middle.X - label.DesiredSize.Width / 2);
            Canvas.SetTop(label, middle.Y - label.DesiredSize.Height / 2);
            canvas.Children.Add(label);
        }
        return new Viewbox { Child = canvas, Stretch = Stretch.Uniform };
    }

    /// Where the numbers are from, always.
    private FrameworkElement Sources(JsonObject panel)
    {
        var list = new StackPanel { Margin = new(0, 14, 4, 0) };
        var words = Text("", 12, tone.Soft);
        var sources = (panel["sources"] as JsonArray ?? []).Select(s => (JsonObject)s!).ToList();
        words.FlowDirection = arabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
        words.TextAlignment = TextAlignment.Left;
        void Add(string text) => words.Inlines.Add(new System.Windows.Documents.Run(text));
        if (sources.Count > 0) Add(BarWords.Of((bool?)panel["isResult"] == true ? "Links" : "Source", arabic) + ": ");
        for (var i = 0; i < sources.Count; i++)
        {
            if (i > 0) Add(arabic ? "، " : ", ");
            var name = (string?)sources[i]["text"] ?? "";
            if ((string?)sources[i]["url"] is { Length: > 0 } url && Link(name, url) is { } link) words.Inlines.Add(link); else Add(name);
        }
        if ((bool?)panel["computed"] == true) Add((sources.Count > 0 ? "  ·  " : "") + BarWords.Of("Worked out here", arabic));
        if (words.Inlines.Count > 0) list.Children.Add(words);
        if ((bool?)panel["fromPicture"] == true) list.Children.Add(new TextBlock { Text = BarWords.Of("Read from a picture of the screen, so please check", arabic), FontSize = 12, Foreground = tone.Amber, TextWrapping = TextWrapping.Wrap, Margin = new(0, 2, 0, 0) });
        return list;
    }
}

/// Bars, a line or a ring of shares. In Arabic it starts on the right.
internal sealed class ChartPicture : FrameworkElement
{
    private static readonly DependencyProperty GrownProperty = DependencyProperty.Register("Grown", typeof(double), typeof(ChartPicture), new FrameworkPropertyMetadata(1.0, FrameworkPropertyMetadataOptions.AffectsRender));
    private readonly string kind, unit;
    private readonly IReadOnlyList<string> labels;
    private readonly IReadOnlyList<List<double?>> series;
    private readonly CalmTone tone;
    private readonly Func<int, Color> colour;
    private readonly bool turned;

    public ChartPicture(string kind, IReadOnlyList<string> labels, IReadOnlyList<List<double?>> series, string unit, CalmTone tone, Func<int, Color> colour, bool turned, bool calm)
    {
        (this.kind, this.labels, this.series, this.unit, this.tone, this.colour, this.turned) = (kind, labels, series, unit, tone, colour, turned);
        System.Windows.Automation.AutomationProperties.SetName(this, string.Join(", ", labels.Select((l, i) => $"{l} {string.Join(" / ", series.Select(s => Number(s[i] ?? 0)))}")));
        if (!calm) Loaded += (_, _) => BeginAnimation(GrownProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(700)) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } });
    }

    internal static string Number(double v) => Math.Abs(v) >= 1e6 ? (v / 1e6).ToString("0.##", CultureInfo.InvariantCulture) + "M" : v.ToString(Math.Abs(v) >= 1000 ? "#,0" : "0.##", CultureInfo.InvariantCulture);

    private FormattedText Text(string text, double size, Brush brush, double most = 0)
    {
        var made = new FormattedText(text, CultureInfo.InvariantCulture, Look.Direction(text), new Typeface(CalmMark.Font, FontStyles.Normal, FontWeights.Normal, FontStretches.Normal), size, brush, VisualTreeHelper.GetDpi(this).PixelsPerDip);
        if (most > 0) (made.MaxTextWidth, made.MaxLineCount, made.Trimming) = (Math.Max(8, most), 1, TextTrimming.CharacterEllipsis);
        return made;
    }

    /// Text around `x`, whatever its direction.
    private static void Put(DrawingContext c, FormattedText text, double x, double y)
    {
        text.TextAlignment = TextAlignment.Left;
        if (text.MaxTextWidth > 0) { text.TextAlignment = TextAlignment.Center; c.DrawText(text, new(x - text.MaxTextWidth / 2, y)); } // with a width of its own, a text starts at its left edge in both directions
        else c.DrawText(text, new(text.FlowDirection == FlowDirection.RightToLeft ? x + text.Width / 2 : x - text.Width / 2, y));
    }

    protected override void OnRender(DrawingContext c)
    {
        if (ActualWidth < 40) return;
        var grown = (double)GetValue(GrownProperty);
        if (kind == "pie") { Pie(c, grown); return; }
        const double above = 20, below = 22;
        double left = 0, right = ActualWidth, high = ActualHeight - above - below;
        var all = series.SelectMany(s => s).OfType<double>().ToList();
        if (all.Count == 0) return;
        double top = Math.Max(0, all.Max()), bottom = Math.Min(0, all.Min());
        // A line may start above zero when all of it is far away from there; bars never do.
        if (kind == "line" && all.Min() > 0 && all.Max() < all.Min() * 1.6) bottom = all.Min() - (all.Max() - all.Min()) * 0.25;
        if (top - bottom < 1e-9) top = bottom + 1;
        double Y(double v) => above + high * (1 - (v - bottom) / (top - bottom));
        double slot = (right - left) / labels.Count;
        double X(int i) => turned ? right - slot * (i + 0.5) : left + slot * (i + 0.5);
        var guide = new Pen(tone.Line, 1);
        foreach (var part in new[] { 0, 0.5, 1 }) { var y = Math.Round(above + high * part) + 0.5; c.DrawLine(guide, new(left, y), new(right, y)); }
        // The numbers themselves stand on the chart when there is room; otherwise only the highest one.
        var showsAll = labels.Count * series.Count <= 8;
        var every = Math.Max(1, (int)Math.Ceiling(labels.Count * 46.0 / Math.Max(1, right - left)));
        for (var i = 0; i < labels.Count; i += every) Put(c, Text(labels[i], 11.5, tone.Soft, slot * every - 4), X(i), ActualHeight - below + 5);
        for (var s = 0; s < series.Count; s++)
        {
            var brush = Look.Brush(colour(s));
            if (kind == "line")
            {
                var pen = new Pen(brush, 2.2) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
                var shape = new StreamGeometry();
                using (var g = shape.Open())
                {
                    var open = false;
                    for (var i = 0; i < labels.Count; i++)
                    {
                        if (series[s][i] is not { } v) { open = false; continue; }
                        var p = new Point(X(i), Y(v));
                        if (open) g.LineTo(p, true, true); else { g.BeginFigure(p, false, false); open = true; }
                    }
                }
                c.PushClip(new RectangleGeometry(turned ? new(right - (right - left) * grown, 0, (right - left) * grown + 4, ActualHeight) : new(left, 0, (right - left) * grown + 4, ActualHeight)));
                c.DrawGeometry(null, pen, shape);
                for (var i = 0; i < labels.Count && labels.Count <= 14; i++) if (series[s][i] is { } v) c.DrawEllipse(tone.Bar, new Pen(brush, 2), new(X(i), Y(v)), 3, 3);
                c.Pop();
            }
            else
            {
                double room = Math.Min(slot * 0.68, 64), wide = room / series.Count;
                for (var i = 0; i < labels.Count; i++)
                {
                    if (series[s][i] is not { } v) continue;
                    double x = X(i) - room / 2 + (turned ? series.Count - 1 - s : s) * wide, y0 = Y(0), y1 = Y(v * grown);
                    var r = new Rect(x + 1, Math.Min(y0, y1), Math.Max(1, wide - 2), Math.Max(1, Math.Abs(y0 - y1)));
                    c.DrawRoundedRectangle(brush, null, r, Math.Min(4, r.Width / 2), Math.Min(4, r.Width / 2));
                }
            }
            for (var i = 0; i < labels.Count && grown > 0.98; i++)
                if (series[s][i] is { } v && (showsAll || series.Count == 1 && v == all.Max() && i == series[s].IndexOf(v)))
                {
                    double x = kind == "line" ? X(i) : X(i) - Math.Min(slot * 0.68, 64) / 2 + ((turned ? series.Count - 1 - s : s) + 0.5) * Math.Min(slot * 0.68, 64) / series.Count;
                    Put(c, Text(Number(v) + (unit == "%" ? "%" : ""), 11.5, tone.Ink), x, (v < 0 ? Y(v) + 2 : Y(v) - (kind == "line" ? 21 : 17)));
                }
        }
        if (unit.Length > 0 && unit != "%") { var text = Text(unit, 11, tone.Soft); c.DrawText(text, new(text.FlowDirection == FlowDirection.RightToLeft ? (turned ? right : left + text.Width) : (turned ? right - text.Width : left), -1)); }
    }

    private void Pie(DrawingContext c, double grown)
    {
        var values = series[0].Select(v => v ?? 0).ToList();
        var sum = values.Sum();
        double radius = ActualHeight / 2 - 12, from = -Math.PI / 2;
        var middle = new Point(ActualWidth / 2, ActualHeight / 2);
        for (var i = 0; i < values.Count; i++)
        {
            var turn = values[i] / sum * Math.PI * 2 * grown;
            var gap = values.Count(v => v > 0) > 1 ? 0.025 : 0;
            if (turn <= gap) { from += turn; continue; }
            Point At(double a) => new(middle.X + radius * Math.Cos(a) * (turned ? -1 : 1), middle.Y + radius * Math.Sin(a));
            var pen = new Pen(Look.Brush(colour(i)), 20);
            if (turn > Math.PI * 1.998) c.DrawEllipse(null, pen, middle, radius, radius);
            else
            {
                var shape = new StreamGeometry();
                using (var g = shape.Open()) { g.BeginFigure(At(from + gap / 2), false, false); g.ArcTo(At(from + turn - gap / 2), new(radius, radius), 0, turn - gap > Math.PI, turned ? SweepDirection.Counterclockwise : SweepDirection.Clockwise, true, false); }
                c.DrawGeometry(null, pen, shape);
            }
            from += turn;
        }
        var total = Text(Number(sum) + (unit == "%" ? "%" : ""), 19, tone.Ink);
        Put(c, total, middle.X, middle.Y - total.Height / 2 - (unit.Length > 0 && unit != "%" ? 6 : 0));
        if (unit.Length > 0 && unit != "%") Put(c, Text(unit, 11.5, tone.Soft), middle.X, middle.Y + 8);
    }
}
