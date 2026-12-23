using System.Diagnostics;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;

namespace ChefDriver;

/// Which AI thinks for Chef, and everything that one needs: model, address, key and a test. Used in Settings and, with
/// fewer rows, in Setup. Every change is saved at once.
internal sealed class BrainPane : StackPanel
{
    private readonly SettingsStore settings;
    private readonly EngineClient engine;
    private readonly Func<IReadOnlyList<JsonObject>> providers;
    private readonly Action changed;
    private readonly bool compact;
    private readonly HashSet<string> listed = [];
    private Glow.Menu? model;
    private TextBlock? result, claudeLine;

    /// What Claude Code said about itself: installed, signedIn, path, version, text. Null until asked.
    public static JsonObject? Claude { get; set; }

    public BrainPane(SettingsStore settings, EngineClient engine, Func<IReadOnlyList<JsonObject>> providers, Action changed, bool compact = false)
    {
        (this.settings, this.engine, this.providers, this.changed, this.compact) = (settings, engine, providers, changed, compact);
        Build();
    }

    private JsonObject? Of(string id) => providers().FirstOrDefault(p => (string?)p["id"] == id);
    private JsonObject? Current => Of(settings.Provider);
    private string Model => settings.Models.GetValueOrDefault(settings.Provider) is { Length: > 0 } m ? m : (string?)Current?["defaultModel"] ?? "";
    private static bool Is(JsonObject? p, string what) => (bool?)p?[what] == true;

    /// Whether Chef can start with what is chosen now.
    public bool Ready => settings.Provider == "claude" ? Is(Claude, "installed") && Is(Claude, "signedIn")
        : Current is { } p && (!Is(p, "needsKey") || KeyStore.Read(settings.Provider) is not null) && (!Is(p, "customURL") || Is(p, "local") || settings.BaseUrls.ContainsKey(settings.Provider));

    public void AskClaude() => engine.Send("claudeStatus", new() { ["claudePath"] = settings.ClaudePath });

    private void Save() { settings.Save(); changed(); }

    private static FrameworkElement Spaced(FrameworkElement e) { e.Margin = new(0, 0, 0, 13); return e; }
    private static TextBlock Small(string text) => Glow.Text(text, 12, opacity: 0.6);

    private IReadOnlyList<(string, string)> Names()
    {
        var titles = Current?["titles"];
        var names = (Current?["models"]?.AsArray() ?? []).Select(m => (string)m!).Concat(listed).Append(Model).Where(m => m.Length > 0).Distinct();
        return [.. names.Select(m => (m, (string?)titles?[m] ?? m))];
    }

    public void Build()
    {
        Children.Clear();
        (model, result, claudeLine) = (null, null, null);
        var isClaude = settings.Provider == "claude";
        if (!compact || !isClaude)
            Children.Add(Spaced(Glow.Row("Provider", new Glow.Menu("Provider", [.. providers().Where(p => !compact || (string?)p["id"] != "claude").Select(p => ((string)p["id"]!, (string?)p["title"] ?? ""))], settings.Provider, id =>
            {
                settings.Provider = id;
                listed.Clear();
                Save();
                Dispatcher.BeginInvoke(Build);
            }))));
        if (Current is not { } p) return;
        if (!isClaude && (string?)p["note"] is { Length: > 0 } note) Children.Add(Spaced(Small(note)));
        if (Is(p, "customURL")) Children.Add(Spaced(Address(p)));
        if (Is(p, "needsKey") || Is(p, "customURL") && !Is(p, "local")) Children.Add(Spaced(Key(p)));
        if (!compact || !isClaude)
        {
            model = new Glow.Menu("Model", Names(), Model, m => { settings.Models[settings.Provider] = m; Save(); });
            Children.Add(Spaced(Glow.Row("Model", model)));
        }
        if (!compact) Children.Add(Spaced(Custom()));
        if ((isClaude || settings.Provider == "chatgpt") && !compact)
            Children.Add(Spaced(Glow.Row("Thinking", Glow.Choice("Thinking", [("low", "Low"), ("medium", "Medium"), ("high", "High")], settings.Effort, e => { settings.Effort = e; Save(); }))));
        if (settings.Provider == "chatgpt" && !compact) Children.Add(Spaced(Small("Low is the quickest. Of the models, Terra and Luna answer about twice as fast as Astra.")));
        if (!isClaude)
        {
            result = Small("");
            result.VerticalAlignment = VerticalAlignment.Center;
            result.Margin = new(12, 0, 0, 0);
            var test = Glow.Button("Test connection", () => { result!.Text = "Checking…"; engine.Send("test", settings.ForEngine()); });
            DockPanel.SetDock(test, Dock.Left);
            Children.Add(Spaced(new DockPanel { Children = { test, result } }));
        }
        if (!compact)
            Children.Add(Small(isClaude ? "Uses the Claude Code you already have, with your Claude subscription. What Chef sees on the screen goes to Anthropic; password fields never do."
                : Is(p, "local") ? "This model runs on your PC. What Chef sees on the screen stays here." : $"What Chef sees on the screen goes to {((string?)p["title"] ?? "this provider").Split(" (")[0]}; password fields never do."));
        if (!isClaude && (KeyStore.Read(settings.Provider) is not null || Is(p, "local") || !Is(p, "needsKey"))) engine.Send("models", settings.ForEngine());
    }

    private FrameworkElement Address(JsonObject p)
    {
        var box = new TextBox { Text = settings.BaseUrls.GetValueOrDefault(settings.Provider, "") };
        void Keep()
        {
            var text = box.Text.Trim();
            if (text.Length > 0 && !(Uri.TryCreate(text, UriKind.Absolute, out var url) && url.Scheme is "http" or "https")) { if (result is not null) result.Text = "✗ Enter an http:// or https:// address."; return; }
            if (text == settings.BaseUrls.GetValueOrDefault(settings.Provider, "")) return;
            if (text.Length == 0) settings.BaseUrls.Remove(settings.Provider); else settings.BaseUrls[settings.Provider] = text;
            Save();
        }
        box.LostKeyboardFocus += (_, _) => Keep();
        box.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Keep(); };
        return Glow.Row("Address", Glow.Field(box, "Address", 330, (string?)p["baseURL"] ?? "https://"));
    }

    private FrameworkElement Key(JsonObject p)
    {
        var id = settings.Provider;
        var saved = KeyStore.Read(id) is not null;
        var box = new PasswordBox();
        var line = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new(0, 7, 0, 0) };
        void Keep()
        {
            if (box.Password.Trim().Length == 0) return;
            if (!KeyStore.Write(id, box.Password.Trim())) { line.Children.Clear(); line.Children.Add(Small("✗ Windows couldn't save the key.")); return; }
            changed();
            Build();
        }
        box.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Keep(); };
        box.LostKeyboardFocus += (_, _) => Dispatcher.BeginInvoke(Keep);
        line.Children.Add(Small(saved ? "Saved in the Windows Credential Manager." : "Kept in the Windows Credential Manager, not in a file."));
        void Link(string text, Action act)
        {
            var words = Glow.Text(text, 12, FontWeights.SemiBold);
            words.Wear(s => words.Foreground = s.AccentWords);
            var link = Glow.Click(words, text, act);
            link.Margin = new(12, 0, 0, 0);
            line.Children.Add(link);
        }
        if (saved) Link("Remove key", () => { KeyStore.Write(id, ""); changed(); Build(); });
        if ((string?)p["keyURL"] is { } page && page.StartsWith("https://", StringComparison.Ordinal)) Link("Get a key", () => Process.Start(new ProcessStartInfo(page) { UseShellExecute = true })?.Dispose());
        return new StackPanel { Children = { Glow.Row("API key", Glow.Field(box, "API key", 330, saved ? "••••••••  (saved)" : "Paste your key")), line } };
    }

    /// Any model name, also one that is in no list yet.
    private FrameworkElement Custom()
    {
        var box = new TextBox();
        void Use()
        {
            var name = box.Text.Trim();
            // One word: a space or a slash would name something else for Claude Code.
            if (name.Length == 0 || name.StartsWith('-') || name.Any(char.IsWhiteSpace) || settings.Provider == "claude" && name.Contains('/')) return;
            settings.Models[settings.Provider] = name;
            box.Clear();
            model?.Fill(Names(), name);
            Save();
        }
        box.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Return) Use(); };
        var use = Glow.Button("Use", Use);
        use.Margin = new(8, 0, 0, 0);
        return Glow.Row("Custom model", new StackPanel { Orientation = Orientation.Horizontal, Children = { Glow.Field(box, "Custom model", 266, "Type any model name"), use } });
    }

    // What the engine answers

    public void Hear(string name, JsonObject p)
    {
        switch (name)
        {
            case "testResult": if (result is not null) result.Text = ((bool?)p["ok"] == true ? "✓ " : "✗ ") + (string?)p["text"]; break;
            case "models":
                if ((string?)p["provider"] != settings.Provider) break;
                foreach (var m in p["models"]!.AsArray()) listed.Add((string)m!);
                model?.Fill(Names(), Model);
                if ((string?)p["error"] is { Length: > 0 } problem && result is { Text: "" }) result.Text = "✗ " + problem;
                break;
            case "claudeStatus": Claude = p; break;
            case "providers": if (model is { IsOpen: false }) model.Fill(Names(), Model); else if (model is null) Build(); break;
        }
    }

    /// "Signed in", "Not installed"…
    public static string ClaudeLine => Claude is null ? "Looking for it…" : !Is(Claude, "installed") ? "Not installed yet" : Is(Claude, "signedIn") ? "Found, signed in and ready" : "Found, not signed in";
}
