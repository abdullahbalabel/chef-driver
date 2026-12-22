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
            Children.Add(Card(Glow.Text("No routines yet", 15, FontWeights.SemiBold), Small("When Chef has finished a task well, say “save it as Monthly invoices”. Later “Hey Chef, monthly invoices” does it again, and he asks only about what changed, such as the month."), Arabic("بعد مهمة ناجحة قول «احفظها باسم فواتير الشهر». وبعدها «يا شيف، فواتير الشهر».")));
            return;
        }
        foreach (var node in routines) Children.Add(One((JsonObject)node!));
    }

    private static TextBlock Small(string text) => Glow.Text(text, 12, opacity: 0.6);
    private static TextBlock Arabic(string text) { var t = Small(text); (t.FlowDirection, t.TextWrapping) = (FlowDirection.RightToLeft, TextWrapping.Wrap); return t; }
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

    private static string When(JsonNode? time) => DateTimeOffset.TryParse((string?)time, CultureInfo.InvariantCulture, out var at) ? at.LocalDateTime.ToString(at.LocalDateTime.Date == DateTime.Today ? "'today' HH:mm" : "ddd d MMM, HH:mm", CultureInfo.InvariantCulture) : "";

    private FrameworkElement One(JsonObject r)
    {
        var id = (string)r["id"]!;
        var mine = runs.Select(n => (JsonObject)n!).Where(n => (string?)n["routine"] == id).Reverse().ToList();
        var line = r["next"] is { } next ? "Next: " + When(next) : "When you ask for it";
        if (mine.FirstOrDefault() is { } last) line += "   ·   Last: " + When(last["started"]) + ", " + Ending(last);
        var toggle = Glow.Switch((string)r["name"]!, line, (bool?)r["isOn"] != false, v => { r["isOn"] = v; Edit(r); });
        var isOpen = open.Contains(id);
        var more = Glow.Button(isOpen ? "Close" : "Open", () => { if (!open.Remove(id)) open.Add(id); Lay(); });
        var run = Glow.Button("Run now", () => host.RunRoutine(id, (string)r["name"]!));
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Children = { run, more } };
        more.Margin = new(8, 0, 0, 0);
        if (!isOpen) return Card(toggle, buttons);
        var sure = false;
        Button remove = null!;
        remove = Glow.Button("Delete", async () =>
        {
            if (sure) { host.Engine.Send("removeRoutine", new() { ["routine"] = id }); return; }
            sure = true;
            Glow.Retitle(remove, "Sure? Delete it");
            await Task.Delay(4000);
            sure = false;
            Glow.Retitle(remove, "Delete");
        });
        remove.Margin = new(8, 0, 0, 0);
        buttons.Children.Add(remove);
        return Card(toggle, buttons, Title("What it does"), What(r), Title("When"), Schedule(r), Title("Sending and paying"), Approval(r), Title("Records"), Records(mine));
    }

    private static TextBlock Title(string text) { var t = Glow.Text(text, 13, FontWeights.SemiBold, 0.6); t.Margin = new(0, 8, 0, -4); return t; }

    private FrameworkElement What(JsonObject r)
    {
        var list = new StackPanel();
        var name = new TextBox { Text = (string)r["name"]! };
        void Rename() { var text = name.Text.Trim(); if (text.Length == 0 || text == (string)r["name"]!) return; r["name"] = text; Edit(r); }
        name.LostKeyboardFocus += (_, _) => Rename();
        list.Children.Add(Glow.Row("Name", Glow.Field(name, "Name of the routine", 330)));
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
            var words = Small($"Asks each time: {(string)ask!["question"]!}" + ((string?)ask["last"] is { Length: > 0 } last ? $"   (last time: {last})" : ""));
            words.Margin = new(0, 8, 0, 0);
            list.Children.Add(words);
        }
        return list;
    }

    private static readonly string[] days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

    private FrameworkElement Schedule(JsonObject r)
    {
        var list = new StackPanel();
        var s = r["schedule"] as JsonObject;
        list.Children.Add(Glow.Row("Repeat", Glow.Choice("Repeat", [("", "Only when I ask"), ("day", "Daily"), ("week", "Weekly"), ("month", "Monthly")], (string?)s?["every"] ?? "", every =>
        {
            if (every.Length == 0) r.Remove("schedule");
            else { s ??= new() { ["hour"] = 9, ["minute"] = 0, ["weekday"] = 1, ["day"] = 1 }; s["every"] = every; if (r["schedule"] != s) r["schedule"] = s; }
            Edit(r);
            Lay();
        })));
        if (s is null) return list;
        void Add(string title, FrameworkElement control) { var row = Glow.Row(title, control); row.Margin = new(0, 10, 0, 0); list.Children.Add(row); }
        if ((string?)s["every"] == "week") Add("Day", new Glow.Menu("Day", [.. days.Select((d, i) => ($"{i + 1}", d))], $"{(int?)s["weekday"] ?? 1}", v => { s["weekday"] = int.Parse(v); Edit(r); }));
        if ((string?)s["every"] == "month") Add("Day of the month", new Glow.Menu("Day of the month", [.. Enumerable.Range(1, 31).Select(d => ($"{d}", d == 31 ? "Last day" : $"{d}"))], $"{(int?)s["day"] ?? 1}", v => { s["day"] = int.Parse(v); Edit(r); }));
        var time = new TextBox { Text = $"{(int?)s["hour"] ?? 9:00}:{(int?)s["minute"] ?? 0:00}" };
        void Set()
        {
            if (TimeOnly.TryParse(time.Text.Trim(), CultureInfo.InvariantCulture, out var at)) { if ((int?)s["hour"] == at.Hour && (int?)s["minute"] == at.Minute) return; (s["hour"], s["minute"]) = (at.Hour, at.Minute); Edit(r); }
            time.Text = $"{(int?)s["hour"] ?? 9:00}:{(int?)s["minute"] ?? 0:00}";
        }
        time.LostKeyboardFocus += (_, _) => Set();
        time.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Set(); };
        Add("Time", Glow.Field(time, "Time", 90));
        var note = Small("Chef Driver has to be open. A time that passed while the PC was off is made up for within 12 hours. What he has to ask waits on the screen.");
        note.Margin = new(0, 10, 0, 0);
        list.Children.Add(note);
        return list;
    }

    private FrameworkElement Approval(JsonObject r)
    {
        var list = new StackPanel();
        list.Children.Add(Glow.Row("Before he sends or pays", Glow.Choice("Before he sends or pays", [("ask", "Stop and ask me"), ("limits", "Go ahead within limits")], (string?)r["approval"] ?? "ask", v => { r["approval"] = v; Edit(r); Lay(); })));
        if ((string?)r["approval"] != "limits") return list;
        void Add(string title, FrameworkElement control) { var row = Glow.Row(title, control); row.Margin = new(0, 10, 0, 0); list.Children.Add(row); }
        var who = new TextBox { Text = string.Join(", ", (r["recipients"] as JsonArray ?? []).Select(n => (string?)n)) };
        who.LostKeyboardFocus += (_, _) => { r["recipients"] = new JsonArray([.. who.Text.Split([',', '،', ';'], StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Select(n => (JsonNode)n)]); Edit(r); };
        Add("Only to", Glow.Field(who, "Allowed recipients", 330, "name@company.com, Sam Green"));
        var most = new TextBox { Text = (double?)r["maxAmount"] is { } amount ? amount.ToString("0.##", CultureInfo.InvariantCulture) : "" };
        most.LostKeyboardFocus += (_, _) => { if (double.TryParse(most.Text.Trim(), NumberStyles.Number, CultureInfo.InvariantCulture, out var v) && v > 0) r["maxAmount"] = v; else { r.Remove("maxAmount"); most.Text = ""; } Edit(r); };
        var currency = new Glow.Menu("Currency", [("SAR", "SAR"), ("EGP", "EGP"), ("USD", "USD"), ("EUR", "EUR"), ("AED", "AED"), ("GBP", "GBP")], (string?)r["currency"] is { Length: > 0 } c ? c : "SAR", v => { r["currency"] = v; Edit(r); }) { Margin = new(8, 0, 0, 0) };
        if ((string?)r["currency"] is not { Length: > 0 }) r["currency"] = "SAR";
        Add("Pay at most", new StackPanel { Orientation = Orientation.Horizontal, Children = { Glow.Field(most, "Pay at most", 110, "never"), currency } });
        var note = Small("He checks the recipient and the total on the screen itself. Anyone else, a higher amount, or something he can't read there: he stops and asks. Deleting and passwords always ask.");
        note.Margin = new(0, 10, 0, 0);
        list.Children.Add(note);
        return list;
    }

    private static string Ending(JsonObject run) => (string?)run["end"] switch { "done" => "done", "failed" => "didn't work", "stopped" => "stopped", "missed" => "missed, the PC was off", _ => "not finished" };

    private static FrameworkElement Records(List<JsonObject> runs)
    {
        var list = new StackPanel();
        if (runs.Count == 0) { list.Children.Add(Small("It hasn't run yet.")); return list; }
        foreach (var run in runs.Take(12))
        {
            var good = (string?)run["end"] == "done";
            var sign = Glow.Icon(good ? "\uE73E" : (string?)run["end"] is null ? "\uE769" : "\uE783", 12, good ? Look.Brush(Glow.Lime) : Look.Brush(System.Windows.Media.Color.FromRgb(0xF2, 0xB0, 0x5E)));
            (sign.VerticalAlignment, sign.Margin) = (VerticalAlignment.Top, new(0, 4, 12, 0));
            DockPanel.SetDock(sign, Dock.Left);
            var words = new StackPanel { Children = { Glow.Text($"{When(run["started"])}   ·   {Ending(run)}" + ((bool?)run["bySchedule"] == true ? "   ·   by itself" : ""), 13, FontWeights.SemiBold) } };
            if (run["values"] is JsonObject { Count: > 0 } values) words.Children.Add(Own(string.Join(", ", values.Select(v => (string?)v.Value)), 12.5, 0.7));
            foreach (var step in run["steps"] as JsonArray ?? []) words.Children.Add(Own("• " + (string)step!, 12.5, 0.7));
            if ((string?)run["result"] is { Length: > 0 } result) words.Children.Add(Own(result, 12.5));
            foreach (var ok in run["approved"] as JsonArray ?? []) words.Children.Add(Own(((bool?)ok!["inAdvance"] == true ? "Within the limits: " : "You said yes: ") + (string)ok["question"]!, 12, 0.6));
            list.Children.Add(new DockPanel { Margin = new(0, list.Children.Count == 0 ? 0 : 12, 0, 0), Children = { sign, words } });
        }
        return list;
    }
}
