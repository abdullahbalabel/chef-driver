namespace ChefDriver;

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
