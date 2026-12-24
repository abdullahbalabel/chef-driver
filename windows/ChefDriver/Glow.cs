using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;

namespace ChefDriver;

/// The parts of Setup and Settings. In the first look: moving light behind glass and one bright colour, Chef's own, the
/// same pieces as Aurora.swift in the Mac app. What each one looks like comes from the `Skin` its window wears.
internal static class Glow
{
    public static readonly Color Lime = Look.FromHue(97, 0.6, 0.97), Mint = Color.FromRgb(0x3D, 0xE0, 0xAD), Night = Color.FromRgb(0x09, 0x0B, 0x11);
    public static readonly FontFamily Icons = new("Segoe Fluent Icons, Segoe MDL2 Assets");
    public static readonly FontFamily Display = new("Segoe UI Variable Display, Segoe UI");

    public static LinearGradientBrush Shine(double angle = 25) { var b = new LinearGradientBrush(Lime, Mint, angle); b.Freeze(); return b; }
    public static SolidColorBrush White(double opacity) => Look.Brush(Colors.White, opacity);

    public static TextBlock Text(string text, double size = 13.5, FontWeight? weight = null, double opacity = 1)
    {
        var words = new TextBlock { Text = text, FontSize = size, FontWeight = weight ?? FontWeights.Normal, TextWrapping = TextWrapping.Wrap };
        return words.Wear(s => words.Foreground = s.Ink(opacity));
    }

    /// The name of a page: large and bold, or smaller and quieter.
    public static TextBlock Title(string text, double size)
    {
        var words = Text(text, size, FontWeights.Bold);
        return words.Wear(s => (words.FontSize, words.FontWeight) = s.IsCalm ? (Math.Round(size * 0.74), FontWeights.SemiBold) : (size, FontWeights.Bold));
    }

    public static TextBlock Icon(string glyph, double size, Brush brush) => new()
    { Text = glyph, FontFamily = Icons, FontSize = size, Foreground = brush, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };

    public static TextBlock Icon(string glyph, double size = 15, Func<Skin, Brush>? paint = null)
    {
        var sign = Icon(glyph, size, Brushes.White);
        return sign.Wear(s => sign.Foreground = paint?.Invoke(s) ?? s.Ink());
    }

    public static T Named<T>(T element, string name) where T : DependencyObject { AutomationProperties.SetName(element, name); return element; }

    /// A pane of glass, or a quiet card.
    public static Border Glass(UIElement child, double radius = 22, bool lit = false)
    {
        var pane = new Border { Child = child };
        return pane.Wear(s => s.Pane(pane, radius, lit));
    }

    public static void Fade(UIElement e, double to, int ms = 180, int delay = 0) =>
        e.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(to, TimeSpan.FromMilliseconds(ms)) { BeginTime = TimeSpan.FromMilliseconds(delay) });

    public static DoubleAnimation Spring(double to, int ms = 380, double amplitude = 0.35) =>
        new(to, TimeSpan.FromMilliseconds(ms)) { EasingFunction = new BackEase { Amplitude = amplitude, EasingMode = EasingMode.EaseOut } };

    private static readonly ControlTemplate bare = MakeBare(typeof(Button)), bareToggle = MakeBare(typeof(ToggleButton)), bareRadio = MakeBare(typeof(RadioButton));

    private static ControlTemplate MakeBare(Type type)
    {
        var frame = new FrameworkElementFactory(typeof(Border));
        frame.SetValue(Border.BackgroundProperty, Brushes.Transparent);
        frame.AppendChild(new FrameworkElementFactory(typeof(ContentPresenter)));
        return new ControlTemplate(type) { VisualTree = frame };
    }

    private static readonly Style focusRing = MakeFocusRing();

    /// A thin bright line around what the keyboard is on. It is drawn when the keyboard arrives and goes with the look after that.
    private static Style MakeFocusRing()
    {
        var line = new FrameworkElementFactory(typeof(Rectangle));
        line.SetValue(Shape.StrokeProperty, Look.Brush(Lime));
        line.AddHandler(FrameworkElement.LoadedEvent, new RoutedEventHandler((sender, _) => { var ring = (Rectangle)sender; ring.Wear(s => ring.Stroke = Look.Brush(s.Colour)); }));
        line.SetValue(Shape.StrokeThicknessProperty, 2.0);
        line.SetValue(Rectangle.RadiusXProperty, 12.0);
        line.SetValue(Rectangle.RadiusYProperty, 12.0);
        line.SetValue(FrameworkElement.MarginProperty, new Thickness(-3));
        var style = new Style { Setters = { new Setter(Control.TemplateProperty, new ControlTemplate { VisualTree = line }) } };
        style.Seal();
        return style;
    }

    /// Anything that can be clicked, without the look of a Windows button.
    public static Button Click(UIElement content, string name, Action act)
    {
        var button = new Button { Content = content, Template = bare, Cursor = Cursors.Hand, FocusVisualStyle = focusRing };
        button.Click += (_, _) => act();
        return Named(button, name);
    }

    /// The one bright button of a page (filled), or a quiet one.
    public static Button Button(string text, Action act, bool filled = false, bool large = false)
    {
        var label = new TextBlock { Text = text, FontSize = large ? 15.5 : 13, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center };
        var glow = new DropShadowEffect { Color = Lime, BlurRadius = 16, ShadowDepth = 3, Direction = 270, Opacity = 0.32 };
        var face = new Border
        {
            Child = label, Padding = large ? new(26, 12, 26, 13) : new(15, 6, 15, 7), BorderThickness = new(1), RenderTransformOrigin = new(0.5, 0.5), RenderTransform = new ScaleTransform(),
        };
        var button = Click(face, text, act);
        void Paint(Skin s)
        {
            var isOver = button.IsMouseOver;
            face.CornerRadius = new(s.IsCalm ? large ? 12 : 10 : large ? 23 : 16);
            // The calm look's one strong button is ink on its ground, as in the bar.
            label.Foreground = !filled ? s.Ink() : s.OnAccent(0.85);
            face.Background = !filled ? s.Fill(isOver ? 0.14 : 0.08) : s.Tone?.Ink ?? s.Accent();
            face.BorderBrush = s.IsCalm ? Brushes.Transparent : filled ? new LinearGradientBrush(Color.FromArgb(190, 255, 255, 255), Color.FromArgb(0, 255, 255, 255), 90) : White(0.12);
            face.Effect = filled && !s.IsCalm ? glow : null;
            face.Opacity = filled && s.IsCalm && isOver ? 0.84 : 1;
        }
        face.Wear(Paint);
        void Size(double to) { foreach (var p in new[] { ScaleTransform.ScaleXProperty, ScaleTransform.ScaleYProperty }) ((ScaleTransform)face.RenderTransform).BeginAnimation(p, Skin.Now(face).Size(to, 220)); }
        void Over(bool isOver) { Size(isOver ? 1.03 : 1); Paint(Skin.Now(face)); if (filled) glow.BeginAnimation(DropShadowEffect.OpacityProperty, new DoubleAnimation(isOver ? 0.65 : 0.32, TimeSpan.FromMilliseconds(180))); }
        button.MouseEnter += (_, _) => Over(true);
        button.MouseLeave += (_, _) => Over(false);
        button.PreviewMouseLeftButtonDown += (_, _) => Size(0.95);
        button.PreviewMouseLeftButtonUp += (_, _) => Size(1.03);
        button.IsEnabledChanged += (_, _) => button.Opacity = button.IsEnabled ? 1 : 0.4;
        button.VerticalAlignment = VerticalAlignment.Center;
        return button;
    }

    /// Changes the words on a button made by `Button`.
    public static void Retitle(Button button, string text)
    {
        ((TextBlock)((Border)button.Content).Child).Text = text;
        Named(button, text);
    }

    // Switch

    private static Grid Track(out Action<bool, bool> show)
    {
        var on = new Border { CornerRadius = new(14), Opacity = 0 };
        on.Wear(s => (on.Background, on.Effect) = (s.Accent(0), s.Shine(14, 0.5)));
        var off = new Border { CornerRadius = new(14) };
        off.Wear(s => off.Background = s.Fill(0.13));
        var knob = new Border { Width = 22, Height = 22, CornerRadius = new(11), HorizontalAlignment = HorizontalAlignment.Left, Margin = new(3), RenderTransform = new TranslateTransform(),
            Effect = new DropShadowEffect { BlurRadius = 5, ShadowDepth = 1.5, Direction = 270, Opacity = 0.35 } };
        var lit = false;
        // On the pale green of the calm dark look a white knob would be lost.
        void Paint(Skin s) => knob.Background = s.Tone is { Dark: true } tone ? lit ? tone.Bar : tone.Ink : Brushes.White;
        knob.Wear(Paint);
        show = (isOn, animated) =>
        {
            lit = isOn;
            Paint(Skin.Now(knob));
            Fade(on, isOn ? 1 : 0, animated ? 180 : 0);
            ((TranslateTransform)knob.RenderTransform).BeginAnimation(TranslateTransform.XProperty, Skin.Now(knob).Move(isOn ? 20 : 0, animated ? 320 : 1));
        };
        return new Grid { Width = 48, Height = 28, VerticalAlignment = VerticalAlignment.Center, Children = { off, on, knob } };
    }

    /// A switch by itself, for pictures.
    public static Grid SwitchPicture(out Action<bool, bool> show) => Track(out show);

    /// A row with a title, a plain explanation and a switch. The whole row can be clicked.
    public static ToggleButton Switch(string title, string detail, bool isOn, Action<bool> changed)
    {
        var track = Track(out var show);
        track.Margin = new(18, 0, 0, 0);
        DockPanel.SetDock(track, Dock.Right);
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { Text(title, 14, FontWeights.SemiBold) } };
        if (detail.Length > 0) { var small = Text(detail, 12, opacity: 0.6); small.Margin = new(0, 3, 0, 0); words.Children.Add(small); }
        var row = new ToggleButton { Content = new DockPanel { Children = { track, words } }, IsChecked = isOn, Template = bareToggle, Cursor = Cursors.Hand, FocusVisualStyle = focusRing, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        show(isOn, false);
        row.Checked += (_, _) => { show(true, true); changed(true); };
        row.Unchecked += (_, _) => { show(false, true); changed(false); };
        AutomationProperties.SetHelpText(row, detail);
        return Named(row, title);
    }

    /// How much of something: a line with a knob, and what its two ends mean.
    public static FrameworkElement Slide(string title, double value, double least, double most, string less, string more, Action<double> changed)
    {
        var slide = Named(new Slider { Minimum = least, Maximum = most, Value = value, SmallChange = (most - least) / 20, LargeChange = (most - least) / 5, IsMoveToPointEnabled = true, Width = 190, Template = slider, FocusVisualStyle = focusRing, VerticalAlignment = VerticalAlignment.Center, Margin = new(10, 0, 10, 0) }, title);
        slide.Wear(s => (slide.Background, slide.Foreground, slide.BorderBrush) = (s.Fill(0.16), s.IsCalm ? s.Ink() : Brushes.White, Look.Brush(s.Colour)));
        slide.ValueChanged += (_, e) => changed(Math.Round(e.NewValue, 2));
        TextBlock from = Text(less, 12, opacity: 0.6), to = Text(more, 12, opacity: 0.6);
        from.VerticalAlignment = to.VerticalAlignment = VerticalAlignment.Center;
        return Row(title, new StackPanel { Orientation = Orientation.Horizontal, Children = { from, slide, to } });
    }
    private static readonly ControlTemplate slider = (ControlTemplate)System.Windows.Markup.XamlReader.Parse("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Slider">
          <Grid Background="Transparent" Height="26">
            <Border Height="5" CornerRadius="2.5" Background="{TemplateBinding Background}" VerticalAlignment="Center"/>
            <Track x:Name="PART_Track">
              <Track.DecreaseRepeatButton><RepeatButton Command="Slider.DecreaseLarge" Focusable="False"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Grid Background="Transparent"><Border Height="5" CornerRadius="2.5" VerticalAlignment="Center" Background="{Binding BorderBrush, RelativeSource={RelativeSource AncestorType=Slider}}"/></Grid></ControlTemplate></RepeatButton.Template></RepeatButton></Track.DecreaseRepeatButton>
              <Track.IncreaseRepeatButton><RepeatButton Command="Slider.IncreaseLarge" Focusable="False"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Grid Background="Transparent"/></ControlTemplate></RepeatButton.Template></RepeatButton></Track.IncreaseRepeatButton>
              <Track.Thumb><Thumb Width="20" Height="20"><Thumb.Template><ControlTemplate TargetType="Thumb"><Ellipse Fill="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Slider}}"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
            </Track>
          </Grid>
        </ControlTemplate>
        """);

    // Rows and choices

    /// Name on the left, the control at the right edge.
    public static DockPanel Row(string title, FrameworkElement control)
    {
        control.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(control, Dock.Right);
        var label = Text(title, 14, FontWeights.SemiBold);
        label.VerticalAlignment = VerticalAlignment.Center;
        label.Margin = new(0, 0, 14, 0);
        return new DockPanel { MinHeight = 30, Children = { control, label } };
    }

    /// A choice between a few values: a pill slides under the chosen one.
    public static FrameworkElement Choice<T>(string title, IReadOnlyList<(T value, string name)> options, T chosen, Action<T> changed)
    {
        var pill = new Border { HorizontalAlignment = HorizontalAlignment.Left, Width = 0, RenderTransform = new TranslateTransform() };
        pill.Wear(s =>
        {
            pill.CornerRadius = new(s.IsCalm ? 8 : 14);
            // Calm: a small raised card, not a second bright thing on the page.
            pill.Background = s.Tone is null ? Shine(0) : s.Tone.Dark ? s.Tone.Track : s.Tone.Bar;
            pill.Effect = s.Tone is { Dark: false } ? new DropShadowEffect { BlurRadius = 5, ShadowDepth = 1, Direction = 270, Opacity = 0.22 } : s.Shine(12, 0.4);
        });
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        var inside = new Grid { Children = { pill, row } };
        var group = Guid.NewGuid().ToString();
        RadioButton? at = null;
        (double x, double width) aim = (-1, 0);
        void Move(FrameworkElement to, bool animated)
        {
            if (!to.IsLoaded || to.ActualWidth == 0) return;
            var x = to.TranslatePoint(new(0, 0), row).X;
            // On its way there already: a choice that changes the look isn't cut short.
            if (!animated && aim == (x, to.ActualWidth)) return;
            aim = (x, to.ActualWidth);
            ((TranslateTransform)pill.RenderTransform).BeginAnimation(TranslateTransform.XProperty, Skin.Now(pill).Move(x, animated ? 340 : 1, 0.25));
            pill.BeginAnimation(FrameworkElement.WidthProperty, new DoubleAnimation(to.ActualWidth, TimeSpan.FromMilliseconds(animated ? 220 : 1)));
        }
        foreach (var (value, name) in options)
        {
            var label = new TextBlock { Text = name, FontSize = 12.5, FontWeight = FontWeights.SemiBold, Margin = new(14, 5, 14, 6) };
            var one = new RadioButton { Content = label, GroupName = group, Template = bareRadio, Cursor = Cursors.Hand, FocusVisualStyle = focusRing, IsChecked = Equals(value, chosen) };
            if (one.IsChecked == true) at = one;
            void Paint() { var s = Skin.Now(one); label.Foreground = one.IsChecked != true ? s.Ink(0.62) : s.IsCalm ? s.Ink() : s.OnAccent(0.85); }
            one.Wear(_ => Paint());
            one.Checked += (_, _) => { at = one; Paint(); Move(one, true); changed(value); };
            one.Unchecked += (_, _) => Paint();
            one.SizeChanged += (_, _) => { if (one.IsChecked == true) one.Dispatcher.BeginInvoke(() => Move(one, false)); };
            row.Children.Add(Named(one, $"{title}: {name}"));
        }
        var track = new Border { Padding = new(3), Child = inside };
        return track.Wear(s =>
        {
            (track.CornerRadius, track.Background) = (new(s.IsCalm ? 11 : 17), s.Fill(0.08));
            // Another font moves the words; the pill follows when they are laid out.
            track.Dispatcher.BeginInvoke(() => { if (at is not null) Move(at, false); }, System.Windows.Threading.DispatcherPriority.Loaded);
        });
    }

    /// A choice from a longer list, in a glass menu.
    public sealed class Menu : Button
    {
        private readonly TextBlock label = new() { FontSize = 13, FontWeight = FontWeights.Medium, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 300, VerticalAlignment = VerticalAlignment.Center };
        private readonly Popup popup;
        private readonly Border pane;
        private readonly StackPanel list = new();
        private readonly string title;
        private readonly Action<string> changed;
        private IReadOnlyList<(string id, string name)> options = [];
        private string chosen = "";

        public Menu(string title, IReadOnlyList<(string id, string name)> options, string chosen, Action<string> changed)
        {
            (this.title, this.changed) = (title, changed);
            var down = new TextBlock { Text = "\uE70D", FontFamily = Icons, FontSize = 9, Margin = new(9, 1, 0, 0), VerticalAlignment = VerticalAlignment.Center };
            var face = new Border { BorderThickness = new(1), Padding = new(14, 6, 12, 7), Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { label, down } } };
            (Content, Template, Cursor, FocusVisualStyle) = (face, bare, Cursors.Hand, focusRing);
            void Paint() => face.Background = Skin.Now(this).Fill(IsMouseOver ? 0.14 : 0.08);
            MouseEnter += (_, _) => Paint();
            MouseLeave += (_, _) => Paint();
            pane = new Border { BorderThickness = new(1), Padding = new(5), Margin = new(14, 4, 14, 20),
                Child = new ScrollViewer { Content = list, MaxHeight = 330, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden, Focusable = false },
                Effect = new DropShadowEffect { BlurRadius = 20, ShadowDepth = 6, Direction = 270, Opacity = 0.5 } };
            popup = new Popup { PlacementTarget = this, Placement = PlacementMode.Bottom, StaysOpen = false, AllowsTransparency = true, Child = pane, PopupAnimation = PopupAnimation.Fade };
            this.Wear(s =>
            {
                Paint();
                (face.CornerRadius, face.BorderBrush, label.Foreground, down.Foreground) = (new(s.IsCalm ? 10 : 16), s.IsCalm ? Brushes.Transparent : White(0.1), s.Ink(), s.Ink(0.6));
                (pane.CornerRadius, pane.Background, pane.BorderBrush) = (new(s.IsCalm ? 12 : 14), s.Tone?.Bar ?? Look.Brush(Color.FromRgb(0x1B, 0x22, 0x2B)), s.Line(0.16));
                if (s.IsCalm) System.Windows.Documents.TextElement.SetFontFamily(popup!, s.Font); else popup!.ClearValue(System.Windows.Documents.TextElement.FontFamilyProperty);
                popup!.IsOpen = false; // its lines have the colours of the moment it opened
                Skin.SetNow(popup, s); // it is no part of the window's own tree
            });
            Click += (_, _) => Open();
            popup.PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) { popup.IsOpen = false; Focus(); e.Handled = true; } };
            Fill(options, chosen);
        }

        public string Chosen => chosen;
        public bool IsOpen => popup.IsOpen;
        public UIElement Pane => popup.Child;

        public void Fill(IReadOnlyList<(string id, string name)> options, string chosen)
        {
            (this.options, this.chosen) = (options, chosen);
            label.Text = options.FirstOrDefault(o => o.id == chosen).name ?? (chosen.Length > 0 ? chosen : L("Choose…", "اختار…"));
            AutomationProperties.SetName(this, $"{title}: {label.Text}");
        }

        public void Open()
        {
            list.Children.Clear();
            pane.FlowDirection = Side; // it is no part of the window's own tree
            var skin = Skin.Now(this);
            Button? current = null;
            foreach (var (id, name) in options)
            {
                var isOn = id == chosen;
                var line = new Border { CornerRadius = new(9), Padding = new(10, 7, 16, 8), Background = Brushes.Transparent, MinWidth = Math.Max(120, ActualWidth - 12),
                    Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { new TextBlock { Text = isOn ? "\uE73E" : "", FontFamily = Icons, FontSize = 11, Width = 20, Foreground = skin.AccentWords, VerticalAlignment = VerticalAlignment.Center }, new TextBlock { Text = name, FontSize = 13, Foreground = skin.Ink(isOn ? 1 : 0.85) } } } };
                var item = Glow.Click(line, name, () => { popup.IsOpen = false; if (id == this.chosen) return; Fill(this.options, id); changed(id); });
                item.MouseEnter += (_, _) => line.Background = skin.Fill(0.1);
                item.MouseLeave += (_, _) => line.Background = Brushes.Transparent;
                list.Children.Add(item);
                if (isOn) current = item;
            }
            popup.IsOpen = true;
            current?.Dispatcher.BeginInvoke(() => { current.BringIntoView(); current.Focus(); }, System.Windows.Threading.DispatcherPriority.Input);
        }
    }

    // Fields

    /// A text field cut into the glass; it lights up while it is typed in.
    public static Border Field(Control input, string name, double width = double.NaN, string hint = "")
    {
        Named(input, name);
        (input.Background, input.BorderThickness, input.FontSize, input.Padding) = (Brushes.Transparent, new(0), 13, new(9, 6, 9, 7));
        input.Wear(s => input.Foreground = s.Ink());
        input.FocusVisualStyle = null;
        var prompt = Text(hint, 13, opacity: 0.38);
        (prompt.Margin, prompt.IsHitTestVisible, prompt.TextWrapping, prompt.TextTrimming) = (new(11, 6, 9, 7), false, TextWrapping.NoWrap, TextTrimming.CharacterEllipsis);
        if (input is TextBox box)
        {
            box.Wear(s => (box.CaretBrush, box.SelectionBrush) = (Look.Brush(s.Colour), Look.Brush(s.Colour, 0.5)));
            void Hint() => prompt.Visibility = box.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            box.TextChanged += (_, _) => { Hint(); box.FlowDirection = Look.Direction(box.Text); };
            Hint();
        }
        if (input is PasswordBox secret)
        {
            secret.Wear(s => (secret.CaretBrush, secret.SelectionBrush) = (Look.Brush(s.Colour), Look.Brush(s.Colour, 0.5)));
            secret.PasswordChanged += (_, _) => prompt.Visibility = secret.Password.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        var frame = new Border { CornerRadius = new(10), BorderThickness = new(1.2), Width = width, Child = new Grid { Children = { prompt, input } } };
        void Edge() { var s = Skin.Now(frame); frame.BorderBrush = input.IsKeyboardFocused ? Look.Brush(s.Colour, 0.8) : s.Line(0.12); }
        input.GotKeyboardFocus += (_, _) => Edge();
        input.LostKeyboardFocus += (_, _) => Edge();
        return frame.Wear(s => { frame.Background = s.Fill(0.07); Edge(); });
    }

    /// A short text the user can copy.
    public static FrameworkElement Code(string text)
    {
        var words = new TextBox { Text = text, IsReadOnly = true, FontFamily = new("Cascadia Mono, Consolas"), FontSize = 12, Background = Brushes.Transparent, BorderThickness = new(0), TextWrapping = TextWrapping.Wrap };
        words.Wear(s => words.Foreground = s.Ink(0.85));
        var sign = Icon("\uE8C8", 13, s => s.Ink(0.8));
        var copy = Click(sign, L("Copy", "انسخ"), async () =>
        {
            try { Clipboard.SetText(text); } catch (System.Runtime.InteropServices.COMException) { return; }
            sign.Text = "\uE73E";
            await Task.Delay(1500);
            sign.Text = "\uE8C8";
        });
        copy.VerticalAlignment = VerticalAlignment.Top;
        copy.Margin = new(10, 1, 0, 0);
        DockPanel.SetDock(copy, Dock.Right);
        var pane = new Border { CornerRadius = new(10), Padding = new(12, 9, 12, 9), Child = new DockPanel { Children = { copy, words } } };
        pane.FlowDirection = FlowDirection.LeftToRight;
        return pane.Wear(s => pane.Background = s.Fill(0.06));
    }

    /// A frame without Windows' title bar: the page goes up to the edges and can be dragged at the top.
    public static Window Window(string title, double width, double height, bool resizable, UIElement page, SettingsStore settings)
    {
        var window = new Window
        {
            Title = title, Icon = Look.Chef, Width = width, Height = height, FontSize = 13.5, WindowStartupLocation = WindowStartupLocation.CenterScreen,
            ResizeMode = resizable ? ResizeMode.CanResize : ResizeMode.CanMinimize, UseLayoutRounding = true, WindowStyle = WindowStyle.SingleBorderWindow,
        };
        TextOptions.SetTextFormattingMode(window, TextFormattingMode.Ideal);
        System.Windows.Shell.WindowChrome.SetWindowChrome(window, new() { CaptionHeight = 44, GlassFrameThickness = new(0, 0, 0, 1), CornerRadius = new(0), UseAeroCaptionButtons = false, ResizeBorderThickness = resizable ? new(6) : new(0) });
        Button Corner(string glyph, string name, Color? over, Action act)
        {
            var sign = Icon(glyph, 10);
            var face = new Border { Width = 46, Height = 34, Child = sign };
            var button = Click(face, name, act);
            button.IsTabStop = false;
            void Paint(Skin s)
            {
                var isOver = button.IsMouseOver;
                face.Background = !isOver ? null : over is { } colour ? Look.Brush(colour) : s.IsCalm ? s.Fill(0.14) : Look.Brush(Color.FromArgb(40, 255, 255, 255));
                sign.Foreground = isOver && s.IsCalm && over is not null ? Brushes.White : s.Ink(0.75); // white on red
            }
            sign.Wear(Paint);
            button.MouseEnter += (_, _) => Paint(Skin.Now(face));
            button.MouseLeave += (_, _) => Paint(Skin.Now(face));
            System.Windows.Shell.WindowChrome.SetIsHitTestVisibleInChrome(button, true);
            return button;
        }
        var corner = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
            Children = { Corner("\uE921", "", null, () => window.WindowState = WindowState.Minimized), Corner("\uE8BB", "", Color.FromRgb(0xC4, 0x2B, 0x1C), window.Close) } };
        var whole = new Grid { Children = { page, corner } };
        window.Content = whole;
        // From right to left the corner is on the left, as in Windows' own Arabic windows.
        void Reword() { whole.FlowDirection = Side; Named(corner.Children[0], L("Minimize", "نزّله")); Named(corner.Children[1], L("Close", "اقفل")); }
        Reword();
        LanguageChanged += Reword;
        window.Closed += (_, _) => LanguageChanged -= Reword;
        Skin.Follow(window, settings);
        return window;
    }
}

/// Slow northern lights.
internal sealed class Aurora : Grid
{
    private readonly List<(double x, double y, double size, TranslateTransform shift, Ellipse spot)> spots = [];
    private readonly Canvas sky = new() { Opacity = 0.62, ClipToBounds = true };

    public Aurora(double strength = 1, bool calm = false)
    {
        Background = Look.Brush(Glow.Night);
        IsHitTestVisible = false;
        sky.Opacity *= strength;
        (Color colour, double x, double y, double size, double speed)[] lights =
        [
            (Glow.Lime, 0.16, 0.2, 0.34, 0.11), (Glow.Mint, 0.42, 0.02, 0.3, 0.083), (Color.FromRgb(0x33, 0x80, 0xFF), 0.86, 0.12, 0.36, 0.097),
            (Color.FromRgb(0x8C, 0x4D, 0xFF), 0.98, 0.62, 0.3, 0.071), (Color.FromRgb(0x0D, 0x9E, 0x99), 0.1, 0.86, 0.28, 0.059),
        ];
        foreach (var (colour, x, y, size, speed) in lights)
        {
            var brush = new RadialGradientBrush();
            // The edge of a wide blur.
            foreach (var (at, alpha) in new[] { (0.0, 0.74), (0.25, 0.66), (0.45, 0.48), (0.62, 0.27), (0.8, 0.09), (1.0, 0.0) }) brush.GradientStops.Add(new(Color.FromArgb((byte)(alpha * 255), colour.R, colour.G, colour.B), at));
            brush.Freeze();
            var drift = new TranslateTransform();
            var shift = new TranslateTransform();
            var spot = new Ellipse { Fill = brush, RenderTransform = new TransformGroup { Children = { drift, shift } } };
            sky.Children.Add(spot);
            spots.Add((x, y, size, shift, spot));
            if (calm) continue;
            void Drift(DependencyProperty way, double reach, double seconds)
            {
                var move = new DoubleAnimation(-reach, reach, TimeSpan.FromSeconds(seconds)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever, EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut }, BeginTime = TimeSpan.FromSeconds(-seconds * (0.3 + 0.37 * spots.Count % 1)) };
                Timeline.SetDesiredFrameRate(move, 24);
                drift.BeginAnimation(way, move);
            }
            Drift(TranslateTransform.XProperty, 80, Math.PI / speed / 2);
            Drift(TranslateTransform.YProperty, 60, Math.PI / speed / 2.6);
        }
        Children.Add(sky);
        Children.Add(new Border { Background = new LinearGradientBrush(Color.FromArgb(0, Glow.Night.R, Glow.Night.G, Glow.Night.B), Color.FromArgb(191, Glow.Night.R, Glow.Night.G, Glow.Night.B), 90) });
        SizeChanged += (_, _) => Lay();
    }

    private void Lay()
    {
        foreach (var (x, y, size, _, spot) in spots)
        {
            var radius = size * ActualWidth * 1.42;
            (spot.Width, spot.Height) = (radius * 2, radius * 1.55);
            Canvas.SetLeft(spot, x * ActualWidth - radius);
            Canvas.SetTop(spot, y * ActualHeight - radius * 0.775);
        }
    }

    /// 0 to 1: moves the colours to another arrangement.
    public void Phase(double phase)
    {
        for (var i = 0; i < spots.Count; i++)
            spots[i].shift.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(phase * (i % 2 == 0 ? 0.3 : -0.26) * Math.Max(ActualWidth, 400), TimeSpan.FromSeconds(1.4)) { EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut } });
    }
}

/// Bars that move as if somebody speaks, or as loud as somebody really does.
internal sealed class VoiceBars : StackPanel
{
    private readonly List<ScaleTransform> bars = [];
    private readonly bool calm;
    private double loud = -1;

    public VoiceBars(int count, double height, Brush? brush = null, double width = 4, double gap = 4, bool calm = false)
    {
        this.calm = calm;
        (Orientation, Height, IsHitTestVisible) = (Orientation.Horizontal, height, false);
        brush ??= new LinearGradientBrush(Glow.Lime, Glow.Mint, 90);
        for (var i = 0; i < count; i++)
        {
            var size = new ScaleTransform(1, 0.15);
            bars.Add(size);
            Children.Add(new Border { Width = width, Height = height, CornerRadius = new(width / 2), Background = brush, Margin = new(0, 0, gap, 0), RenderTransformOrigin = new(0.5, 0.5), RenderTransform = size });
        }
        IsVisibleChanged += (_, _) => { CompositionTarget.Rendering -= Move; if (IsVisible) CompositionTarget.Rendering += Move; };
        Unloaded += (_, _) => CompositionTarget.Rendering -= Move;
    }

    /// 0 to 1; below 0 the bars move by themselves.
    public void Level(double level) => loud = level;

    private void Move(object? sender, EventArgs e)
    {
        var t = calm ? 0 : Environment.TickCount64 / 1000.0;
        for (var i = 0; i < bars.Count; i++)
        {
            var middle = 1 - Math.Abs((double)i / Math.Max(1, bars.Count - 1) - 0.5) * 1.5;
            var level = Math.Abs(Math.Sin(t * 3.1 + i * 0.55) * Math.Sin(t * 1.7 + i * 0.21));
            var goal = middle * (loud < 0 ? 0.18 + 0.82 * level : 0.14 + loud * (0.35 + 0.65 * Math.Abs(Math.Sin(t * 9 + i * 1.3))));
            bars[i].ScaleY += (Math.Max(0.08, goal) - bars[i].ScaleY) * 0.35;
        }
    }
}

/// Keys of a shortcut, pressed one after another.
internal sealed class Keycaps : StackPanel
{
    public Keycaps(string shortcut, double size, bool calm = false)
    {
        Orientation = Orientation.Horizontal;
        Glow.Named(this, shortcut);
        this.Wear(s => { Children.Clear(); if (s.Tone is { } tone) Flat(shortcut, size, tone); else Lay(shortcut, size, calm); }, Skin.Shown);
    }

    /// Quiet keys that stand still.
    private void Flat(string shortcut, double size, CalmTone tone)
    {
        foreach (var key in shortcut.Split(" + "))
            Children.Add(new Border { Width = key.Length > 4 ? size * 2.1 : size * 1.15, Height = size, Margin = new(0, 0, size * 0.14, size * 0.1), CornerRadius = new(size * 0.2), Background = tone.Bar, BorderBrush = tone.Track, BorderThickness = new(1, 1, 1, 2.5),
                Child = new TextBlock { Text = key, FontSize = size * 0.27, FontWeight = FontWeights.SemiBold, Foreground = tone.Ink, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } });
    }

    private void Lay(string shortcut, double size, bool calm)
    {
        var number = 0;
        foreach (var key in shortcut.Split(" + "))
        {
            var lit = new Border { CornerRadius = new(size * 0.24), Background = Look.Brush(Glow.Lime), Opacity = 0 };
            var down = new TranslateTransform();
            var cap = new Grid { RenderTransform = down, Children = {
                new Border { CornerRadius = new(size * 0.24), Background = new LinearGradientBrush(Color.FromRgb(0x4D, 0x4D, 0x4D), Color.FromRgb(0x2B, 0x2B, 0x2B), 90), BorderBrush = new LinearGradientBrush(Color.FromArgb(102, 255, 255, 255), Color.FromArgb(13, 255, 255, 255), 90), BorderThickness = new(1) },
                lit, new TextBlock { Text = key, FontSize = size * 0.29, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } } };
            Children.Add(new Grid { Width = key.Length > 4 ? size * 2.3 : size * 1.15, Height = size, Margin = new(0, 0, size * 0.16, size * 0.1), Children = {
                new Border { CornerRadius = new(size * 0.24), Background = Look.Brush(Colors.Black, 0.55), RenderTransform = new TranslateTransform(0, size * 0.1) }, cap } });
            var wait = 1.5 + number++ * 0.09;
            if (calm) continue;
            DoubleAnimationUsingKeyFrames Press(double value) => new() { Duration = TimeSpan.FromSeconds(2.2), RepeatBehavior = RepeatBehavior.Forever, KeyFrames = {
                new LinearDoubleKeyFrame(0, TimeSpan.FromSeconds(wait)), new LinearDoubleKeyFrame(value, TimeSpan.FromSeconds(wait + 0.08)), new LinearDoubleKeyFrame(value, TimeSpan.FromSeconds(wait + 0.38)), new LinearDoubleKeyFrame(0, TimeSpan.FromSeconds(wait + 0.5)) } };
            down.BeginAnimation(TranslateTransform.YProperty, Press(size * 0.09));
            lit.BeginAnimation(OpacityProperty, Press(0.3));
        }
    }
}

/// One burst of paper.
internal sealed class Confetti : FrameworkElement
{
    private readonly (double angle, double speed, double spin, Brush colour, double size)[] pieces;
    private readonly long start = Environment.TickCount64;

    public Confetti()
    {
        IsHitTestVisible = false;
        var random = Random.Shared;
        Color[] colours = [Glow.Lime, Glow.Mint, Colors.White, Color.FromRgb(0x66, 0xB3, 0xFF), Color.FromRgb(0xBF, 0x80, 0xFF), Colors.Orange];
        pieces = [.. Enumerable.Range(0, 90).Select(_ => (-2.7 + random.NextDouble() * 2.25, 380 + random.NextDouble() * 600, -9 + random.NextDouble() * 18, (Brush)Look.Brush(colours[random.Next(colours.Length)]), 5 + random.NextDouble() * 6))];
        CompositionTarget.Rendering += Next;
        Unloaded += (_, _) => CompositionTarget.Rendering -= Next;
    }

    private double Time => (Environment.TickCount64 - start) / 1000.0;
    private void Next(object? sender, EventArgs e) { InvalidateVisual(); if (Time > 3.6) CompositionTarget.Rendering -= Next; }

    protected override void OnRender(DrawingContext c)
    {
        var t = Time;
        if (t > 3.5) return;
        c.PushOpacity(Math.Clamp(3.4 - t, 0, 1));
        foreach (var (angle, speed, spin, colour, size) in pieces)
        {
            var drag = (1 - Math.Exp(-1.9 * t)) / 1.9;
            c.PushTransform(new TranslateTransform(ActualWidth / 2 + Math.Cos(angle) * speed * drag + Math.Sin(t * 3 + spin) * 9, ActualHeight * 0.62 + Math.Sin(angle) * speed * drag + 82 * t * t));
            c.PushTransform(new RotateTransform(spin * t * 57));
            c.PushTransform(new ScaleTransform(1, Math.Abs(Math.Cos(t * spin * 0.8)) * 0.9 + 0.1));
            c.DrawRoundedRectangle(colour, null, new(-size / 2, -size / 3, size, size * 0.66), 1.5, 1.5);
            for (var i = 0; i < 3; i++) c.Pop();
        }
        c.Pop();
    }
}

/// Chef alive inside a window: he blinks, breathes, and watches the pointer or something else.
internal sealed class ChefFigure : Grid
{
    private readonly Chef3D chef;
    private readonly bool calm;
    private long last = Environment.TickCount64;
    private Pose pose = Pose.Rest;

    /// Where he looks, from -1 to 1; null follows the pointer.
    public Point? Gaze { get; set; }
    public Mood Mood { set => chef.Life.Feel(value); }

    public ChefFigure(double size, double hue = Chef3D.ChefHue, bool calm = false)
    {
        this.calm = calm;
        chef = new Chef3D(size * 2, hue, 1.1) { Margin = new(-size / 2) };
        (Width, Height, IsHitTestVisible) = (size, size, false);
        Children.Add(chef);
        IsVisibleChanged += (_, _) => { CompositionTarget.Rendering -= Next; if (IsVisible) CompositionTarget.Rendering += Next; };
        Unloaded += (_, _) => CompositionTarget.Rendering -= Next;
    }

    private void Next(object? sender, EventArgs e)
    {
        var now = Environment.TickCount64;
        if (now - last < (Width > 100 ? 14 : 30)) return;
        var dt = Math.Min(0.1, (now - last) / 1000.0);
        last = now;
        double x = 0, y = 0;
        if (Gaze is { } g) (x, y) = (g.X, g.Y);
        else if (!calm && PresentationSource.FromVisual(this) is not null)
        {
            Native.GetCursorPos(out var p);
            var middle = PointToScreen(new(ActualWidth / 2, ActualHeight / 2));
            double dx = p.X - middle.X, dy = p.Y - middle.Y, distance = Math.Max(1, Math.Sqrt(dx * dx + dy * dy)), pull = Math.Min(1, distance / 420);
            (x, y) = (dx / distance * pull, dy / distance * pull);
        }
        var k = 1 - Math.Exp(-dt * 7);
        pose = pose with { Yaw = pose.Yaw + (x * 38 - pose.Yaw) * k, Pitch = pose.Pitch + (y * 24 + 3 - pose.Pitch) * k, LookX = pose.LookX + (x - pose.LookX) * k * 1.8, LookY = pose.LookY + (-y - pose.LookY) * k * 1.8 };
        chef.Life.Advance(dt, pose);
        chef.Show(pose);
    }
}
