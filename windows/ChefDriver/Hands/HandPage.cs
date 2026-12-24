using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace ChefDriver;

/// What a hand and a head can do, in the order they are tried. `IsExtra`: it can be switched off.
internal sealed record HandLesson(string Id, string Sign, string Title, string How, bool IsExtra = true)
{
    public static readonly string[] Ids = ["point", "click", "scroll", "palm", "lips", "flick", "maximize", "minimize", "drag", "menu", "zoom", "thumb", "nod", "swipe", "ear", "away"];

    /// In the language of now. `scrollsBack`: the push up and down is turned around.
    public static IReadOnlyList<HandLesson> All(bool scrollsBack) => [.. Ids.Select(id => id switch
    {
        "point" => new HandLesson(id, "point", L("Raise a finger", "ارفع صباعك"), L("One finger, the rest of the hand closed, upright or lying across. The circle follows it.", "صباع واحد وباقي الإيد مقفولة، واقفة أو نايمة بالعرض. الدايرة هتمشي معاه."), false),
        "click" => new(id, "pinch", L("Pinch to click", "اقرص عشان تضغط"), L("Bring thumb and forefinger together and open them at once.", "لمّ الإبهام على السبابة وافتحهم على طول."), false),
        "scroll" => new(id, "scroll", L("Pinch and move", "اقرص وحرّك"), L("Keep the pinch closed and move your hand up or down to scroll.", "خلّي القرصة مقفولة وطلّع إيدك أو نزّلها."), false),
        "palm" => new(id, "palm", L("Open palm", "كف مفتوح"), L("Show your palm to the camera for half a second while Chef works: he stops.", "وش إيدك للكاميرا نص ثانية وشيف شغال: يقف."), false),
        "lips" => new(id, "mute", L("Finger on your lips", "صباع على البق"), L("Like “shh”. The sound of the PC goes off, and on again when you repeat it.", "زي «ششش». صوت الجهاز يتقفل، وتكرارها يرجّعه."), false),
        "flick" => new(id, "updown", L("Push up or down", "زقة لفوق أو لتحت"), scrollsBack
            ? L("Push an open palm up, from the wrist or with your arm: the page goes up. Push it down: it goes down. Quickly there, slowly back, as often as you like.", "كف مفتوح وزقه لفوق، بالرسغ أو بدراعك: الصفحة تطلع. زقه لتحت: تنزل. الزقة بسرعة والرجوع براحة، وكررها زي ما تحب.")
            : L("Push an open palm up, from the wrist or with your arm: the page goes down. Push it down: it goes up. Quickly there, slowly back, as often as you like.", "كف مفتوح وزقه لفوق، بالرسغ أو بدراعك: الصفحة تنزل. زقه لتحت: تطلع. الزقة بسرعة والرجوع براحة، وكررها زي ما تحب.")),
        "maximize" => new(id, "grow", L("Open your fist", "قبضة وتفتحها"), L("Close your hand a moment, open it wide and hold a second: the window fills the screen. Close it again before that and nothing happens.", "اقفل إيدك لحظة وافتحها على الآخر واثبت ثانية: الشباك يملا الشاشة. لو رجّعتها قبل الثانية ما يحصلش حاجة.")),
        "minimize" => new(id, "lower", L("Close your palm", "كف وتقفله"), L("Open your hand a moment, make a fist and hold a second: the window goes down. Open the fist right away and it comes back.", "افتح إيدك لحظة واقفلها قبضة واثبت ثانية: الشباك ينزل تحت. افتح قبضتك تاني على طول يرجع.")),
        "drag" => new(id, "hand", L("Take and carry", "امسك وانقل"), L("Pinch, hold half a second, then move your hand. Open your fingers where you want it.", "اقرص واثبت نص ثانية، وبعدها حرّك إيدك. افتح صوابعك مكان ما تحب.")),
        "menu" => new(id, "menu", L("Two fingers", "صباعين"), L("While you point, stretch the second finger too, a little apart from the first. The menu of choices opens.", "وإنت بتشاور، افرد الصباع التاني كمان وابعده شوية عن الأول. تفتح قايمة الاختيارات.")),
        "zoom" => new(id, "larger", L("Zoom with both hands", "كبّر بإيديك الاتنين"), L("Pinch with both a moment, then move them apart. Bring them together to zoom out.", "اقرص بالاتنين لحظة، وبعدها بعّدهم عن بعض. قرّبهم عشان تصغّر.")),
        "thumb" => new(id, "yes", L("Thumb up or down", "إبهام لفوق أو لتحت"), L("When Chef asks about his plan: up is yes, down is no. Risky steps such as deleting can only be refused with it.", "لما شيف يسألك على الخطة: لفوق موافق، ولتحت لأ. الخطوات المهمة زي المسح تتلغي بيه بس.")),
        "nod" => new(id, "face", L("A nod", "هزة الراس"), L("For the same question: nod for yes, shake your head for no.", "لنفس السؤال: هز راسك أيوه أو لأ.")),
        "swipe" => new(id, "swipe", L("Push sideways", "زقة بالعرض"), L("Push an open palm left or right. It closes Chef's card, and turns the slides while you present.", "كف مفتوح وزقه لليمين أو الشمال. يقفل كارت شيف، ويقلّب الشرايح وإنت بتعرض.")),
        "ear" => new(id, "ear", L("Hand beside your ear", "إيد جنب الودن"), L("A flat palm beside your ear: Chef starts to listen, in place of “Hey Chef”.", "كف مفرود جنب ودنك: شيف يبدأ يسمعك، بدل «يا شيف».")),
        _ => new(id, "walk", L("You left and came back", "قمت ورجعت"), L("If you leave while Chef works, he tells you how far he is when you are back.", "لو قمت من مكانك وشيف شغال، أول ما ترجع يقول لك وصل لفين.")),
    })];
}

/// Settings > Hand: the camera, what can be tried, and what is switched off. `cover` puts something over the whole window, or takes it away again.
internal sealed class HandPage : StackPanel
{
    private readonly HandControl? hand;
    private readonly SettingsStore settings;
    private readonly Action<FrameworkElement?> cover;
    private readonly Image picture = new() { Stretch = Stretch.UniformToFill };
    private readonly HandBones bones = new();
    private readonly StackPanel trouble = new() { VerticalAlignment = VerticalAlignment.Center, Margin = new(24) }, off = new() { VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock seen = new() { FontSize = 14, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White }, today = Small(""), privacy = Small("");
    private readonly Border seenPill;
    private readonly Dictionary<string, Action> marks = [];
    private readonly ToggleButton? turn, voice;
    private readonly TextBlock? turnDetail;
    private readonly Button? tries, wrong;
    private WriteableBitmap? shown;
    private bool quiet, left;

    private static TextBlock Small(string text) => Glow.Text(text, 12, opacity: 0.6);

    public HandPage(HandControl? hand, SettingsStore settings, Func<string, FrameworkElement?[], FrameworkElement> card, Action<FrameworkElement?> cover)
    {
        (this.hand, this.settings, this.cover) = (hand, settings, cover);
        seenPill = new Border { CornerRadius = new(16), Background = Look.Brush(Colors.Black, 0.65), Padding = new(14, 6, 14, 7), Child = seen, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Margin = new(12) };
        if (hand is null) { Children.Add(card(L("Hand", "الإيد"), [Small(L("The part of Chef that sees the hand is missing. Please download Chef Driver again.", "الجزء اللي بيشوف الإيد ناقص. نزّل شيف درايفر تاني."))])); return; }

        turn = Glow.Switch(L("Your hand in place of the mouse", "إيدك بدل الماوس"), " ", hand.IsOn, v => { if (!quiet) hand.Turn(v); });
        turnDetail = (TextBlock)((StackPanel)((DockPanel)turn.Content).Children[1]).Children[1];
        tries = Glow.Button(L("Try it here first", "جرّب هنا الأول"), () => hand.Practise(!hand.Practises));
        wrong = Glow.Button(L("The last one was wrong", "آخر إشارة كانت غلط"), hand.Wrong);
        wrong.Margin = new(10, 0, 0, 0);
        today.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(today, Dock.Right);
        var buttons = new DockPanel { LastChildFill = false, Children = { today, tries, wrong } };
        Children.Add(card(L("Camera", "الكاميرا"), [turn, View(), buttons, privacy]));

        var lessons = HandLesson.All(settings.HandScrollsBack);
        var rows = new List<FrameworkElement?>();
        if (HandFilms.Folder is not null)
        {
            var show = Glow.Button(L("Show me how", "وريني إزاي"), () => Film("point"), filled: true);
            DockPanel.SetDock(show, Dock.Left);
            var about = Small(L("A short film of every gesture. Or click the round sign beside one of them.", "فيلم قصير لكل حركة. أو دوس على العلامة المدورة جنب أي حركة."));
            (about.Margin, about.VerticalAlignment) = (new(14, 0, 0, 0), VerticalAlignment.Center);
            rows.Add(new DockPanel { Children = { show, about } });
        }
        rows.AddRange(lessons.Select(Lesson));
        Children.Add(card(L("Gestures", "الحركات"), [.. rows]));

        void Tune() { settings.Save(); hand.Tune(); }
        voice = Glow.Switch(L("Listen while I point", "اسمعني وأنا بشاور"), L("Point at something and say “open this”. Your words and the name of that thing go to Chef, who does it.", "شاور على حاجة وقول «افتح ده». كلامك واسم الحاجة دي بيروحوا لشيف عشان ينفّذ."), settings.HandVoice, v => { if (!quiet) hand.UseVoice(v); });
        Children.Add(card(L("Pointer and voice", "المؤشر والصوت"), [
            Glow.Slide(L("Pointer speed", "سرعة المؤشر"), settings.HandSpeed, 0.5, 1.8, L("Slower", "أبطأ"), L("Faster", "أسرع"), v => { settings.HandSpeed = v; Tune(); }),
            Glow.Slide(L("Pointer steadiness", "ثبات المؤشر"), settings.HandCalm, 0.5, 2.5, L("Lighter", "أخف"), L("Steadier", "أثبت"), v => { settings.HandCalm = v; Tune(); }),
            Glow.Switch(L("Turn the push up and down around", "اعكس زقة فوق وتحت"), L("A push up moves the page up instead of down.", "زقة لفوق تطلّع الصفحة بدل ما تنزّلها."), settings.HandScrollsBack, v => { settings.HandScrollsBack = v; Tune(); }),
            voice]));

        hand.Changed += Refresh;
        hand.Seen += Saw;
        hand.Pictured += Show;
        IsVisibleChanged += (_, _) => Watched();
        Loaded += (_, _) =>
        {
            if (window is null && Window.GetWindow(this) is { } mine) (window = mine).StateChanged += OnState;
            Watched();
        };
        Refresh();
    }

    /// The page goes: nothing is tried any more, and the camera is off unless the hand is in use.
    public void Leave()
    {
        if (left) return;
        left = true;
        cover(null);
        if (hand is null) return;
        hand.Changed -= Refresh;
        hand.Seen -= Saw;
        hand.Pictured -= Show;
        if (window is not null) window.StateChanged -= OnState;
        hand.PageIsSeen(false, isThere: false);
    }

    private Window? window;
    private void OnState(object? sender, EventArgs e) => Watched();
    /// A window that is put down is still "visible" to WPF. Nobody sees the page then, so nothing is tried and the camera is off.
    private void Watched() { if (!left) { var isDown = window?.WindowState == WindowState.Minimized; hand?.PageIsSeen(IsVisible && !isDown, isThere: !isDown); } }

    private void Film(string id) => cover(new HandTutorial(id, settings.HandScrollsBack, settings.CalmMotion, () => cover(null)));

    // The camera

    private FrameworkElement View()
    {
        var sign = HandSigns.Make("palm", 44, Look.Brush(HandOverlay.Green));
        off.Children.Add(sign);
        off.Children.Add(new TextBlock { Text = L("The camera is off", "الكاميرا مقفولة"), FontSize = 14, Foreground = Look.Brush(Colors.White, 0.7), HorizontalAlignment = HorizontalAlignment.Center, Margin = new(0, 12, 0, 0) });
        var inside = new Grid { Children = { picture, bones, off, trouble, seenPill } };
        var frame = new Border { Background = Brushes.Black, CornerRadius = new(16), Child = inside };
        // 16 to 9, with round corners.
        frame.SizeChanged += (_, e) => { frame.Height = Math.Round(e.NewSize.Width * 9 / 16); inside.Clip = new RectangleGeometry(new(0, 0, frame.ActualWidth, frame.Height), 16, 16); };
        return frame;
    }

    private void Show(int width, int height, byte[] points)
    {
        if (shown is null || shown.PixelWidth != width || shown.PixelHeight != height) picture.Source = shown = new WriteableBitmap(width, height, 96, 96, PixelFormats.Bgr32, null);
        shown.WritePixels(new(0, 0, width, height), points, width * 4, 0);
    }

    private void Saw(HandSight? sight)
    {
        bones.Sight = sight;
        if (sight is null) { shown = null; picture.Source = null; }
        seen.Text = Words(sight);
    }

    internal static string Words(HandSight? sight) => sight?.Hand is null ? L("I don't see your hand", "مش شايف إيدك")
        : sight.Holding switch
        {
            "maximize" => L("Hold a second: the window will fill the screen", "اثبت ثانية: الشباك هيملا الشاشة"),
            "minimize" => L("Hold a second: the window will go down", "اثبت ثانية: الشباك هينزل"),
            "grab" => L("Hold a moment and I take it", "اثبت لحظة وهمسكها"),
            _ => sight.Shape switch
            {
                "palm" => L("Palm", "كف"), "point" => sight.IsArmed ? L("You have the pointer", "المؤشر معاك") : L("One finger", "صباع"), "pinch" => L("Pinch", "قرصة"), "two" => L("Two fingers", "صباعين"),
                "thumbUp" => L("Thumb up", "إبهام لفوق"), "thumbDown" => L("Thumb down", "إبهام لتحت"), _ => L("I see your hand", "شايف إيدك"),
            },
        };

    // What is on, what went wrong, what was done

    private void Refresh()
    {
        if (hand is null || left) return;
        quiet = true;
        (turn!.IsChecked, voice!.IsChecked) = (hand.IsOn, settings.HandVoice);
        quiet = false;
        turnDetail!.Text = hand.IsOn ? L("On, everywhere on this PC. While you type or move the mouse, only the open palm counts.", "شغّالة دلوقتي على الجهاز كله. وإنت بتكتب أو بتحرّك الماوس، الكف بس هو اللي بيتحسب.")
            : hand.HasKeys ? L($"Turn it on here, or with the hand in Chef's bar, or with {HandControl.Keys}.", $"شغّلها من هنا، أو من علامة الإيد في شريط شيف، أو بـ {HandControl.Keys}.") : L("Turn it on here, or with the hand in Chef's bar.", "شغّلها من هنا، أو من علامة الإيد في شريط شيف.");
        tries!.Visibility = hand.IsOn ? Visibility.Collapsed : Visibility.Visible;
        Glow.Retitle(tries, hand.Practises ? L("Stop trying", "وقّف التجربة") : L("Try it here first", "جرّب هنا الأول"));
        var count = hand.Today.Where(t => t.Key != "wrong").Sum(t => t.Value);
        wrong!.IsEnabled = count > 0;
        wrong.Opacity = count > 0 ? 1 : 0.5;
        var bad = hand.Today.GetValueOrDefault("wrong");
        today.Text = L($"Today: {count} {(count == 1 ? "gesture" : "gestures")}, {bad} wrong", $"النهارده: {Counted(count, "", "إشارة واحدة", "إشارتين", "إشارات", "إشارة")}، {bad} غلط");
        privacy.Text = L("The picture of the camera is read on this PC as it comes, and is neither kept nor sent.", "صورة الكاميرا بتتحلل على جهازك لحظة بلحظة، وما بتتحفظش ولا بتتبعت.") + (hand.IsOn ? "" : L(" While you try, nothing is pressed on your PC.", " وفي التجربة مفيش حاجة بتتضغط في جهازك."))
            + (hand.HasCameraAlone ? L(" This camera is Chef's alone meanwhile: turn the hand off before a video call.", " الكاميرا دي بتبقى مع شيف لوحده وقتها: اقفل الإيد قبل مكالمة الفيديو.") : "");

        var isLive = hand.IsOn || hand.Practises;
        trouble.Children.Clear();
        if (hand.Trouble is { } what)
        {
            trouble.Children.Add(new TextBlock { Text = what, FontSize = 15, FontWeight = FontWeights.Medium, Foreground = Brushes.White, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap });
            if (hand.Help is { } help)
            {
                var open = Glow.Button(help.title, () => { try { Process.Start(new ProcessStartInfo(help.page) { UseShellExecute = true })?.Dispose(); } catch (System.ComponentModel.Win32Exception) { } }, filled: true);
                (open.HorizontalAlignment, open.Margin) = (HorizontalAlignment.Center, new(0, 14, 0, 0));
                trouble.Children.Add(open);
            }
        }
        off.Visibility = hand.Trouble is null && !isLive ? Visibility.Visible : Visibility.Collapsed;
        seenPill.Visibility = hand.Trouble is null && isLive ? Visibility.Visible : Visibility.Collapsed;
        if (!isLive) Saw(null);
        foreach (var mark in marks.Values) mark();
    }

    // The gestures

    private FrameworkElement Lesson(HandLesson lesson)
    {
        var face = new Border { Width = 34, Height = 34, CornerRadius = new(17) };
        void Mark(Skin s)
        {
            var isDone = hand!.Done.Contains(lesson.Id);
            face.Child = isDone ? HandSigns.Make("check", 17, Brushes.Black) : HandSigns.Make(lesson.Sign, 17, s.AccentWords);
            face.Background = isDone ? Look.Brush(HandOverlay.Green) : Look.Brush(s.Colour, 0.14);
        }
        face.Wear(Mark);
        marks[lesson.Id] = () => Mark(Skin.Now(face));
        var round = Glow.Click(face, L($"Show me: {lesson.Title}", $"وريني: {lesson.Title}"), () => { if (HandFilms.Folder is not null) Film(lesson.Id); });
        (round.ToolTip, round.VerticalAlignment, round.Margin) = (L("Show me how", "وريني إزاي"), VerticalAlignment.Center, new(0, 0, 14, 0));
        DockPanel.SetDock(round, Dock.Left);
        FrameworkElement words;
        if (lesson.IsExtra)
            words = Glow.Switch(lesson.Title, lesson.How, !settings.HandOff.Contains(lesson.Id), v => { if (v) settings.HandOff.Remove(lesson.Id); else settings.HandOff.Add(lesson.Id); settings.Save(); hand!.Tune(); });
        else
        {
            var how = Small(lesson.How);
            how.Margin = new(0, 3, 0, 0);
            words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { Glow.Text(lesson.Title, 14, FontWeights.SemiBold), how } };
        }
        return new DockPanel { Children = { round, words } };
    }
}

/// The bones of the hand over the camera's picture, which is already turned like a mirror.
internal sealed class HandBones : FrameworkElement
{
    private HandSight? sight;
    public HandSight? Sight { set { sight = value; InvalidateVisual(); } }

    public HandBones() => (FlowDirection, IsHitTestVisible) = (FlowDirection.LeftToRight, false);

    protected override void OnRender(DrawingContext draw)
    {
        if (sight is not { Hand: { Length: 21 } hand, Width: > 0 } now) return;
        Point? At(int i) => hand[i] is { } p ? new Point(p.x / now.Width * ActualWidth, p.y * ActualHeight) : null;
        var isLive = now.Shape != "other" || now.Holding.Length > 0;
        var pen = new Pen(isLive ? Look.Brush(HandOverlay.Green) : Look.Brush(Colors.White, 0.75), 3.5) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
        foreach (var start in new[] { 1, 5, 9, 13, 17 })
        {
            var from = At(0);
            for (var i = start; i < start + 4; i++) { if (At(i) is not { } to) continue; if (from is { } a) draw.DrawLine(pen, a, to); from = to; }
        }
        for (var i = 0; i < 21; i++) if (At(i) is { } p) draw.DrawEllipse(Brushes.White, null, p, 4, 4);
    }
}
