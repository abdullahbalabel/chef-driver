namespace ChefDriver;

/// Whether Windows lets desktop apps hear.
internal static class Microphone
{
    private const string Consent = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone";

    public static bool Allowed
    {
        get
        {
            static bool Denied(Microsoft.Win32.RegistryKey root, string path) { using var key = root.OpenSubKey(path); return key?.GetValue("Value") as string == "Deny"; }
            return !Denied(Microsoft.Win32.Registry.LocalMachine, Consent) && !Denied(Microsoft.Win32.Registry.CurrentUser, Consent) && !Denied(Microsoft.Win32.Registry.CurrentUser, Consent + @"\NonPackaged");
        }
    }
}
