using System.Diagnostics;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace ChefDriver;

/// Which model Chef thinks with, his key, and a few habits.
internal sealed class SettingsWindow : Window
{
    private readonly SettingsStore settings;
    private readonly EngineClient engine;
    private readonly IReadOnlyList<JsonObject> providers;
    private readonly Action saved;
    private readonly ComboBox provider = new(), model = new() { IsEditable = true }, screenshots = new();
    private readonly TextBox url = new(), instructions = new() { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 74, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly PasswordBox key = new();
    private readonly CheckBox startup = new() { Content = "Start Chef Driver when I sign in to Windows" };
    private readonly CheckBox calm = new() { Content = "Calmer movements (applies after a restart)" };
    private readonly TextBlock note = Small(""), result = Small(""), keyState = Small("");
    private readonly StackPanel keyRow = new(), urlRow = new();
    private readonly Button getKey;

    private static readonly (string id, string title)[] pictures = [("auto", "When it helps (faster)"), ("always", "Always"), ("never", "Never (reads controls only)")];

    public SettingsWindow(SettingsStore settings, EngineClient engine, IReadOnlyList<JsonObject> providers, bool hotkeyWorks, Action saved)
    {
        (this.settings, this.engine, this.providers, this.saved) = (settings, engine, providers, saved);
        Title = "Chef Driver Settings";
        Icon = Look.Chef;
        FontFamily = Look.Font;
        FontSize = 13.5;
        Width = 520;
        SizeToContent = SizeToContent.Height;
        MaxHeight = SystemParameters.WorkArea.Height;
        ResizeMode = ResizeMode.CanMinimize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = Look.Brush(Color.FromRgb(0xF7, 0xFB, 0xF2));

        var page = new StackPanel { Margin = new(24, 18, 24, 20) };
        var title = new StackPanel { Orientation = Orientation.Horizontal, Margin = new(0, 0, 0, 14) };
        title.Children.Add(new System.Windows.Controls.Image { Source = Look.Chef, Width = 46, Height = 46, Margin = new(0, 0, 12, 0) });
        title.Children.Add(new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { new TextBlock { Text = "Chef Driver", FontSize = 19, FontWeight = FontWeights.Bold }, Small(hotkeyWorks ? "Press Ctrl + Alt + Space anywhere. Press Esc twice to stop." : "Ctrl + Alt + Space is used by another app; click the icon instead. Press Esc twice to stop.") } });
        page.Children.Add(title);

        page.Children.Add(Label("Brain"));
        foreach (var p in providers) provider.Items.Add(new ComboBoxItem { Content = (string?)p["title"], Tag = (string?)p["id"] });
        page.Children.Add(Named(provider, "Brain"));
        page.Children.Add(note);
        page.Children.Add(Label("Model"));
        page.Children.Add(Named(model, "Model"));
        urlRow.Children.Add(Label("Server address"));
        urlRow.Children.Add(Named(url, "Server address"));
        page.Children.Add(urlRow);
        keyRow.Children.Add(Label("API key"));
        keyRow.Children.Add(Named(key, "API key"));
        getKey = Look.Button("Get a key", OpenKeyPage);
        var keyLine = new DockPanel { Margin = new(0, 6, 0, 0) };
        DockPanel.SetDock(getKey, Dock.Right);
        keyLine.Children.Add(getKey);
        keyLine.Children.Add(keyState);
        keyRow.Children.Add(keyLine);
        page.Children.Add(keyRow);
        var test = new DockPanel { Margin = new(0, 12, 0, 4) };
        var button = Look.Button("Test", Test);
        DockPanel.SetDock(button, Dock.Left);
        test.Children.Add(button);
        result.Margin = new(12, 0, 0, 0);
        result.VerticalAlignment = VerticalAlignment.Center;
        test.Children.Add(result);
        page.Children.Add(test);

        page.Children.Add(Label("Pictures of the screen"));
        foreach (var (id, text) in pictures) screenshots.Items.Add(new ComboBoxItem { Content = text, Tag = id });
        page.Children.Add(Named(screenshots, "Pictures of the screen"));
        page.Children.Add(Small("Chef reads the front window's controls, and sometimes a picture of the screen. Both go to the brain you choose; with Ollama or LM Studio they stay on this PC."));
        page.Children.Add(Label("Things Chef should always know"));
        page.Children.Add(Named(instructions, "Things Chef should always know"));
        startup.Margin = new(0, 14, 0, 0);
        page.Children.Add(startup);
        calm.Margin = new(0, 8, 0, 0);
        page.Children.Add(calm);

        var done = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new(0, 18, 0, 0) };
        var cancel = Look.Button("Cancel", Close);
        var save = Look.Button("Save", Save, prominent: true);
        save.Margin = new(8, 0, 0, 0);
        done.Children.Add(cancel);
        done.Children.Add(save);
        page.Children.Add(done);
        Content = new ScrollViewer { Content = page, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };

        instructions.Text = settings.CustomInstructions;
        Select(screenshots, settings.Screenshots);
        startup.IsChecked = Startup.Enabled;
        calm.IsChecked = settings.ReduceMotion;
        provider.SelectionChanged += (_, _) => ShowProvider();
        Select(provider, settings.Provider);
    }

    private static TextBlock Label(string text) => new() { Text = text, FontWeight = FontWeights.SemiBold, Margin = new(0, 13, 0, 5) };
    private static TextBlock Small(string text) => new() { Text = text, FontSize = 12, Opacity = 0.72, TextWrapping = TextWrapping.Wrap, Margin = new(0, 5, 0, 0) };
    private static Control Named(Control control, string name)
    {
        System.Windows.Automation.AutomationProperties.SetName(control, name);
        control.Padding = new(8, 6, 8, 6);
        return control;
    }
    private static void Select(ComboBox box, string id) => box.SelectedItem = box.Items.Cast<ComboBoxItem>().FirstOrDefault(i => (string?)i.Tag == id) ?? box.Items[0];
    private static string Chosen(ComboBox box) => (string?)(box.SelectedItem as ComboBoxItem)?.Tag ?? "";
    private JsonObject Current => providers.First(p => (string?)p["id"] == Chosen(provider));

    private void ShowProvider()
    {
        var p = Current;
        var id = Chosen(provider);
        note.Text = (string?)p["note"] ?? "";
        model.Items.Clear();
        foreach (var name in p["models"]!.AsArray()) model.Items.Add((string)name!);
        model.Text = settings.Models.GetValueOrDefault(id) is { Length: > 0 } chosen ? chosen : (string?)p["defaultModel"] ?? "";
        urlRow.Visibility = (bool?)p["customURL"] == true ? Visibility.Visible : Visibility.Collapsed;
        url.Text = settings.BaseUrls.GetValueOrDefault(id) is { Length: > 0 } saved ? saved : (string?)p["baseURL"] ?? "";
        keyRow.Visibility = (bool?)p["needsKey"] == true || (bool?)p["customURL"] == true ? Visibility.Visible : Visibility.Collapsed;
        getKey.Visibility = p["keyURL"] is null ? Visibility.Collapsed : Visibility.Visible;
        key.Clear();
        keyState.Text = KeyStore.Read(id) is null ? "Kept in the Windows Credential Manager." : "A key is saved. Leave this empty to keep it.";
        result.Text = "";
        engine.Send("models", settings.Configuration(id, model.Text, Address, KeyStore.Read(id) ?? ""));
    }

    private string Address => urlRow.Visibility == Visibility.Visible ? url.Text.Trim() : "";

    private void OpenKeyPage()
    {
        if ((string?)Current["keyURL"] is { } link && link.StartsWith("https://")) Process.Start(new ProcessStartInfo(link) { UseShellExecute = true })?.Dispose();
    }

    private void Test()
    {
        result.Text = "Checking…";
        engine.Send("test", settings.Configuration(Chosen(provider), model.Text.Trim(), Address, key.Password.Length > 0 ? key.Password.Trim() : KeyStore.Read(Chosen(provider)) ?? ""));
    }

    public void ShowResult(bool ok, string text) => result.Text = (ok ? "✓ " : "✗ ") + text;

    public void ShowModels(string id, IEnumerable<string> names)
    {
        if (id != Chosen(provider)) return;
        var text = model.Text;
        foreach (var name in names.Where(n => !model.Items.Contains(n))) model.Items.Add(name);
        model.Text = text;
    }

    private void Save()
    {
        var id = Chosen(provider);
        if (key.Password.Length > 0 && !KeyStore.Write(id, key.Password.Trim())) { result.Text = "✗ Windows couldn't save the key."; return; }
        settings.Provider = id;
        settings.Models[id] = model.Text.Trim();
        if (urlRow.Visibility == Visibility.Visible) settings.BaseUrls[id] = Address;
        settings.Screenshots = Chosen(screenshots);
        settings.CustomInstructions = instructions.Text.Trim();
        settings.ReduceMotion = calm.IsChecked == true;
        settings.Save();
        Startup.Enabled = startup.IsChecked == true;
        saved();
        Close();
    }
}

/// The per-user "start when I sign in" entry.
internal static class Startup
{
    private const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public static bool Enabled
    {
        get { using var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(Run); return key?.GetValue("Chef Driver") is not null; }
        set
        {
            if (value == Enabled) return;
            using var key = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(Run);
            if (value) key.SetValue("Chef Driver", $"\"{Environment.ProcessPath}\"");
            else key.DeleteValue("Chef Driver", throwOnMissingValue: false);
        }
    }
}
