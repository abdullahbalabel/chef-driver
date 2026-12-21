import Foundation

/// The desktop the agent drives. The brain is shared; what differs per desktop (shortcut names, app ids, the
/// prompt's examples, destructive shell commands) asks here. The app sets it once at launch, so both sets of
/// rules are testable on either system.
public enum HostPlatform: Sendable {
    case mac, windows

    /// Set once, before the first task.
    nonisolated(unsafe) public static var current: HostPlatform = .mac
    static var isWindows: Bool { current == .windows }
}

/// The Windows wording of `SystemPrompt.base`: the same action language and rules, with Windows names,
/// shortcuts and examples. Made by replacement, so an edit to the shared rules reaches both systems.
enum WindowsPrompt {
    private static let replacements: [(String, String)] = [
        ("operates the user's Mac alongside them", "operates the user's Windows PC alongside them"),
        ("`click T cmd` (with modifiers)", "`click T ctrl` (with modifiers)"),
        ("open \"Safari\"           launch or switch to an app;", "open \"Edge\"             launch or switch to an app or a folder (\"Downloads\");"),
        ("hunting in the Dock", "hunting in the taskbar or Start menu"),
        ("cmd+c, cmd+v, enter, esc, tab)", "cmd+c, cmd+v, enter, esc, tab, alt+f4 closes a window)"),
        ("(Mail is frontmost; #4 is the compose button)", "(Outlook is frontmost; #4 is the New mail button)"),
        ("(System Settings is open; #18 is \"Appearance\" in the sidebar)", "(Settings is open; #18 is \"Personalization\" in the sidebar)"),
        ("(next <screen> shows #42 radio \"Dark\")", "(next <screen> shows #42 combobox \"Choose your mode\")"),
        ("say \"Choose Dark here.\"", "say \"Open this list and choose Dark.\""),
        ("cmd+", "ctrl+"),
    ]

    static func adapt(_ prompt: String) -> String {
        replacements.reduce(prompt) { $0.replacingOccurrences(of: $1.0, with: $1.1) } + notes
    }

    private static let notes = """


        # Windows notes
        - Shortcuts use ctrl, alt, shift and win (`key win+e`), never cmd.
        - Apps that run as administrator can't be controlled: if clicks there do nothing, say so and `done`.
        """
}
