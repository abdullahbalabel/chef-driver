using System.Globalization;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;

namespace ChefDriver;

/// The routines in Settings: what each one does, when, what it may do without asking, and what it did so far. The engine
/// keeps them; this only shows them and sends back what changed.
internal sealed class RoutinesPage : StackPanel
{
    private readonly SettingsHost host;
    private readonly HashSet<string> open = [];
    private JsonArray routines = [], runs = [];
    private string shown = "";

    public RoutinesPage(SettingsHost host)
    {
        this.host = host;
        host.Engine.Send("routines");
        Lay();
    }

    public void Hear(JsonObject p)
    {
        // What the user is changing right now stays as it is.
        var text = p.ToJsonString();
        if (text == shown) return;
        shown = text;
        (routines, runs) = ((JsonArray)p["routines"]!.DeepClone(), (JsonArray)p["runs"]!.DeepClone());
        if (IsKeyboardFocusWithin && System.Windows.Input.Keyboard.FocusedElement is TextBox) return;
        Lay();
    }

    private void Edit(JsonObject routine) => host.Engine.Send("editRoutine", new() { ["routine"] = routine.DeepClone() });

    private void Lay()
    {
        Children.Clear();
        if (routines.Count == 0)
        {
            Children.Add(Card(Glow.Text(L("No routines yet", "مفيش روتين لسه"), 15, FontWeights.SemiBold), Small(L("When Chef has finished a task well, say “save it as Monthly invoices”. Later “Hey Chef, monthly invoices” does it again, and he asks only about what changed, such as the month.", "لما شيف يخلّص مهمة كويس، قول «احفظها باسم فواتير الشهر». وبعد كده «يا شيف، فواتير الشهر» يعملها تاني، وهيسألك بس عن اللي اتغيّر، زي الشهر."))));
            return;
        }
        foreach (var node in routines) Children.Add(One((JsonObject)node!));
    }

    private static TextBlock Small(string text) => Glow.Text(text, 12, opacity: 0.6);
    private static TextBlock Own(string text, double size = 13, double opacity = 0.85) { var t = Glow.Text(text, size, opacity: opacity); (t.FlowDirection, t.TextWrapping) = (Look.Direction(text), TextWrapping.Wrap); return t; }

    private static Border Card(params FrameworkElement?[] rows)
    {
        var inside = new StackPanel();
        foreach (var row in rows.OfType<FrameworkElement>())
        {
            if (inside.Children.Count > 0) row.Margin = new(row.Margin.Left, row.Margin.Top + 12, row.Margin.Right, row.Margin.Bottom);
            inside.Children.Add(row);
        }
        var pane = Glow.Glass(inside);
        (pane.Padding, pane.Margin) = (new(20), new(0, 0, 0, 14));
        return pane;
    }

    private static string When(JsonNode? time) => DateTimeOffset.TryParse((string?)time, CultureInfo.InvariantCulture, out var at) ? at.LocalDateTime.ToString(at.LocalDateTime.Date == DateTime.Today ? L("'today' HH:mm", "'النهارده' HH:mm") : L("ddd d MMM, HH:mm", "dddd d MMMM، HH:mm"), IsArabic ? inArabic : CultureInfo.InvariantCulture) : "";
    /// Egyptian names of days and months, with the numbers of the rest of the page.
    private static readonly CultureInfo inArabic = MakeArabic();
    private static CultureInfo MakeArabic()
    {
        var one = (CultureInfo)CultureInfo.InvariantCulture.Clone();
        one.DateTimeFormat.DayNames = ["الأحد", "الاتنين", "التلات", "الأربع", "الخميس", "الجمعة", "السبت"];
        one.DateTimeFormat.MonthNames = one.DateTimeFormat.MonthGenitiveNames = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر", ""];
        return one;
    }

    private FrameworkElement One(JsonObject r)
    {
        var id = (string)r["id"]!;
        var mine = runs.Select(n => (JsonObject)n!).Where(n => (string?)n["routine"] == id).Reverse().ToList();
        var line = r["next"] is { } next ? L("Next: ", "الجاية: ") + When(next) : L("When you ask for it", "لما تطلبه");
        if (mine.FirstOrDefault() is { } last) line += L("   ·   Last: ", "   ·   آخر مرة: ") + When(last["started"]) + L(", ", "، ") + Ending(last);
        var toggle = Glow.Switch((string)r["name"]!, line, (bool?)r["isOn"] != false, v => { r["isOn"] = v; Edit(r); });
        var isOpen = open.Contains(id);
        var more = Glow.Button(isOpen ? L("Close", "اقفل") : L("Open", "افتح"), () => { if (!open.Remove(id)) open.Add(id); Lay(); });
        var run = Glow.Button(L("Run now", "شغّله دلوقتي"), () => host.RunRoutine(id, (string)r["name"]!));
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Children = { run, more } };
        more.Margin = new(8, 0, 0, 0);
        if (!isOpen) return Card(toggle, buttons);
        var sure = false;
        Button remove = null!;
        remove = Glow.Button(L("Delete", "احذف"), async () =>
        {
            if (sure) { host.Engine.Send("removeRoutine", new() { ["routine"] = id }); return; }
            sure = true;
            Glow.Retitle(remove, L("Sure? Delete it", "أكيد؟ احذفه"));
            await Task.Delay(4000);
            sure = false;
            Glow.Retitle(remove, L("Delete", "احذف"));
        });
        remove.Margin = new(8, 0, 0, 0);
        buttons.Children.Add(remove);
        return Card(toggle, buttons, Title(L("What it does", "بيعمل إيه")), What(r), Title(L("When", "إمتى")), Schedule(r), Title(L("Sending and paying", "الإرسال والدفع")), Approval(r), Title(L("Records", "السجل")), Records(mine));
    }

    private static TextBlock Title(string text) { var t = Glow.Text(text, 13, FontWeights.SemiBold, 0.6); t.Margin = new(0, 8, 0, -4); return t; }

    private FrameworkElement What(JsonObject r)
    {
        var list = new StackPanel();
        var name = new TextBox { Text = (string)r["name"]! };
        void Rename() { var text = name.Text.Trim(); if (text.Length == 0 || text == (string)r["name"]!) return; r["name"] = text; Edit(r); }
        name.LostKeyboardFocus += (_, _) => Rename();
        list.Children.Add(Glow.Row(L("Name", "الاسم"), Glow.Field(name, L("Name of the routine", "اسم الروتين"), 330)));
        var task = Own((string)r["task"]!);
        task.Margin = new(0, 10, 0, 0);
        list.Children.Add(task);
        var number = 0;
        foreach (var step in r["steps"] as JsonArray ?? [])
        {
            var words = Own($"{++number}.  {(string)step!}", 13, 0.7);
            words.FlowDirection = Look.Direction((string)step!);
            words.Margin = new(0, 5, 0, 0);
            list.Children.Add(words);
        }
        foreach (var ask in r["asks"] as JsonArray ?? [])
        {
            var words = Small(L("Asks each time: ", "بيسأل كل مرة: ") + (string)ask!["question"]! + ((string?)ask["last"] is { Length: > 0 } last ? L($"   (last time: {last})", $"   (آخر مرة: {last})") : ""));
            words.Margin = new(0, 8, 0, 0);
            list.Children.Add(words);
        }
        return list;
    }

    private static string[] days => [L("Sunday", "الأحد"), L("Monday", "الاتنين"), L("Tuesday", "التلات"), L("Wednesday", "الأربع"), L("Thursday", "الخميس"), L("Friday", "الجمعة"), L("Saturday", "السبت")];

    private FrameworkElement Schedule(JsonObject r)
    {
        var list = new StackPanel();
        var s = r["schedule"] as JsonObject;
        list.Children.Add(Glow.Row(L("Repeat", "التكرار"), Glow.Choice(L("Repeat", "التكرار"), [("", L("Only when I ask", "لما أطلبه بس")), ("day", L("Daily", "كل يوم")), ("week", L("Weekly", "كل أسبوع")), ("month", L("Monthly", "كل شهر"))], (string?)s?["every"] ?? "", every =>
        {
            if (every.Length == 0) r.Remove("schedule");
            else { s ??= new() { ["hour"] = 9, ["minute"] = 0, ["weekday"] = 1, ["day"] = 1 }; s["every"] = every; if (r["schedule"] != s) r["schedule"] = s; }
            Edit(r);
            Lay();
        })));
        if (s is null) return list;
        void Add(string title, FrameworkElement control) { var row = Glow.Row(title, control); row.Margin = new(0, 10, 0, 0); list.Children.Add(row); }
        if ((string?)s["every"] == "week") Add(L("Day", "اليوم"), new Glow.Menu(L("Day", "اليوم"), [.. days.Select((d, i) => ($"{i + 1}", d))], $"{(int?)s["weekday"] ?? 1}", v => { s["weekday"] = int.Parse(v); Edit(r); }));
        if ((string?)s["every"] == "month") Add(L("Day of the month", "يوم كام في الشهر"), new Glow.Menu(L("Day of the month", "يوم كام في الشهر"), [.. Enumerable.Range(1, 31).Select(d => ($"{d}", d == 31 ? L("Last day", "آخر يوم") : $"{d}"))], $"{(int?)s["day"] ?? 1}", v => { s["day"] = int.Parse(v); Edit(r); }));
        var time = new TextBox { Text = $"{(int?)s["hour"] ?? 9:00}:{(int?)s["minute"] ?? 0:00}" };
        void Set()
        {
            if (TimeOnly.TryParse(time.Text.Trim(), CultureInfo.InvariantCulture, out var at)) { if ((int?)s["hour"] == at.Hour && (int?)s["minute"] == at.Minute) return; (s["hour"], s["minute"]) = (at.Hour, at.Minute); Edit(r); }
            time.Text = $"{(int?)s["hour"] ?? 9:00}:{(int?)s["minute"] ?? 0:00}";
        }
        time.LostKeyboardFocus += (_, _) => Set();
        time.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Set(); };
        Add(L("Time", "الساعة"), Glow.Field(time, L("Time", "الساعة"), 90));
        var note = Small(L("Chef Driver has to be open. A time that passed while the PC was off is made up for within 12 hours. What he has to ask waits on the screen.", "لازم شيف درايفر يكون مفتوح. لو المعاد فات والجهاز مقفول، بيعوّضه خلال 12 ساعة. واللي محتاج يسألك عليه بيستناك على الشاشة."));
        note.Margin = new(0, 10, 0, 0);
        list.Children.Add(note);
        return list;
    }

    /// Kept as SAR, EGP and so on, whatever the language of the interface: that is what the engine compares with the screen before he pays.
    private static readonly (string id, string arabic)[] currencies = [("SAR", "ريال سعودي"), ("EGP", "جنيه مصري"), ("USD", "دولار"), ("EUR", "يورو"), ("AED", "درهم إماراتي"), ("GBP", "جنيه إسترليني")];
    /// The name in Arabic was kept for a while.
    internal static string Currency(string? kept) => kept is not { Length: > 0 } ? "SAR" : currencies.FirstOrDefault(c => c.arabic == kept).id ?? kept;

    private FrameworkElement Approval(JsonObject r)
    {
        var list = new StackPanel();
        list.Children.Add(Glow.Row(L("Before he sends or pays", "قبل ما يبعت أو يدفع"), Glow.Choice(L("Before he sends or pays", "قبل ما يبعت أو يدفع"), [("ask", L("Stop and ask me", "يقف ويسألني")), ("limits", L("Go ahead within limits", "يكمّل في حدود"))], (string?)r["approval"] ?? "ask", v => { r["approval"] = v; Edit(r); Lay(); })));
        if ((string?)r["approval"] != "limits") return list;
        void Add(string title, FrameworkElement control) { var row = Glow.Row(title, control); row.Margin = new(0, 10, 0, 0); list.Children.Add(row); }
        var who = new TextBox { Text = string.Join(", ", (r["recipients"] as JsonArray ?? []).Select(n => (string?)n)) };
        who.LostKeyboardFocus += (_, _) => { r["recipients"] = new JsonArray([.. who.Text.Split([',', '،', ';'], StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Select(n => (JsonNode)n)]); Edit(r); };
        Add(L("Only to", "لناس معينة بس"), Glow.Field(who, L("Allowed recipients", "المسموح يتبعت لهم"), 330, L("name@company.com, Sam Green", "أحمد علي، name@company.com")));
        var most = new TextBox { Text = (double?)r["maxAmount"] is { } amount ? amount.ToString("0.##", CultureInfo.InvariantCulture) : "" };
        most.LostKeyboardFocus += (_, _) => { if (double.TryParse(most.Text.Trim(), NumberStyles.Number, CultureInfo.InvariantCulture, out var v) && v > 0) r["maxAmount"] = v; else { r.Remove("maxAmount"); most.Text = ""; } Edit(r); };
        var chosen = Currency((string?)r["currency"]);
        r["currency"] = chosen;
        var currency = new Glow.Menu(L("Currency", "العملة"), [.. currencies.Select(c => (c.id, L(c.id, c.arabic)))], chosen, v => { r["currency"] = v; Edit(r); }) { Margin = new(8, 0, 0, 0) };
        Add(L("Pay at most", "أقصى مبلغ يدفعه"), new StackPanel { Orientation = Orientation.Horizontal, Children = { Glow.Field(most, L("Pay at most", "أقصى مبلغ يدفعه"), 110, L("never", "ولا حاجة")), currency } });
        var note = Small(L("He checks the recipient and the total on the screen itself. Anyone else, a higher amount, or something he can't read there: he stops and asks. Deleting and passwords always ask.", "بيراجع الشخص والإجمالي من الشاشة نفسها. لو حد تاني، أو مبلغ أكبر، أو حاجة مش قادر يقراها، بيقف ويسألك. الحذف وكلمات السر بيسألك عليهم دايمًا."));
        note.Margin = new(0, 10, 0, 0);
        list.Children.Add(note);
        return list;
    }

    private static string Ending(JsonObject run) => (string?)run["end"] switch { "done" => L("done", "خلص"), "failed" => L("didn't work", "ما نفعش"), "stopped" => L("stopped", "وقف"), "missed" => L("missed, the PC was off", "فات، الجهاز كان مقفول"), _ => L("not finished", "ما خلصش") };

    private static FrameworkElement Records(List<JsonObject> runs)
    {
        var list = new StackPanel();
        if (runs.Count == 0) { list.Children.Add(Small(L("It hasn't run yet.", "لسه ما اشتغلش."))); return list; }
        foreach (var run in runs.Take(12))
        {
            var good = (string?)run["end"] == "done";
            var sign = Glow.Icon(good ? "\uE73E" : (string?)run["end"] is null ? "\uE769" : "\uE783", 12, s => good ? s.AccentWords : s.Warning);
            (sign.VerticalAlignment, sign.Margin) = (VerticalAlignment.Top, new(0, 4, 12, 0));
            DockPanel.SetDock(sign, Dock.Left);
            var words = new StackPanel { Children = { Glow.Text($"{When(run["started"])}   ·   {Ending(run)}" + ((bool?)run["bySchedule"] == true ? L("   ·   by itself", "   ·   لوحده") : ""), 13, FontWeights.SemiBold) } };
            if (run["values"] is JsonObject { Count: > 0 } values) words.Children.Add(Own(string.Join(L(", ", "، "), values.Select(v => (string?)v.Value)), 12.5, 0.7));
            foreach (var step in run["steps"] as JsonArray ?? []) words.Children.Add(Own("• " + (string)step!, 12.5, 0.7));
            if ((string?)run["result"] is { Length: > 0 } result) words.Children.Add(Own(result, 12.5));
            foreach (var ok in run["approved"] as JsonArray ?? []) words.Children.Add(Own(((bool?)ok!["inAdvance"] == true ? L("Within the limits: ", "في الحدود: ") : L("You said yes: ", "إنت وافقت: ")) + (string)ok["question"]!, 12, 0.6));
            list.Children.Add(new DockPanel { Margin = new(0, list.Children.Count == 0 ? 0 : 12, 0, 0), Children = { sign, words } });
        }
        return list;
    }
}
