import Foundation

/// Requests simple enough to run without asking the model: "open Safari", "scroll down", "new tab".
/// They still go through the risk gate and the executor's own checks. Anything this grammar doesn't
/// recognize exactly, or an `open` that fails, goes to the model as usual.
///
/// Shortcuts depend on the app in front: ⌘R is Reload in a browser but Reply in Mail and Run in Xcode,
/// ⌘T is a new tab in a browser but the Fonts panel in Mail, and ⌘W closes the whole window in an app
/// without tabs. Those go to the model unless the frontmost app is one where they mean what was asked.
public enum InstantCommands {

    /// The commands for `instruction`, or nil when it needs the model.
    /// - Parameters:
    ///   - frontmostBundleID: The app that will get the keys (nil when unknown: app-specific
    ///     shortcuts then go to the model).
    ///   - frontIsSelf: Chef Driver itself is in front (after Settings): every key shortcut would land in its
    ///     own windows ("paste" into a Settings field), so they all go to the model, which hands activation
    ///     back first. Scrolls and `open` stay instant.
    ///   - lastScroll: The last instant scroll and when it ran, for "again" / "more".
    public static func actions(for instruction: String, frontmostBundleID: String? = nil, frontIsSelf: Bool = false,
                               lastScroll: (at: Date, dy: Int)? = nil, now: Date = Date()) -> [Action]? {
        if HostPlatform.isWindows, let actions = macActions(for: instruction, frontmostBundleID: frontmostBundleID,
                                                            frontIsSelf: frontIsSelf, lastScroll: lastScroll, now: now) {
            return actions.map(windowsAction)
        }
        if HostPlatform.isWindows { return nil }
        return macActions(for: instruction, frontmostBundleID: frontmostBundleID, frontIsSelf: frontIsSelf,
                          lastScroll: lastScroll, now: now)
    }

    /// The same request with Windows shortcuts.
    private static func windowsAction(_ action: Action) -> Action {
        guard case let .key(combos) = action else { return action }
        return .key(combos.map { combo in
            switch (combo.key, combo.modifiers) {
            case ("[", [.command]): return KeyCombo(modifiers: [.option], key: "left")
            case ("]", [.command]): return KeyCombo(modifiers: [.option], key: "right")
            case ("]", [.command, .shift]): return KeyCombo(modifiers: [.control], key: "tab")
            case ("[", [.command, .shift]): return KeyCombo(modifiers: [.control, .shift], key: "tab")
            case ("z", [.command, .shift]): return KeyCombo(modifiers: [.control], key: "y")
            default:
                return KeyCombo(modifiers: combo.modifiers.map { $0 == .command ? .control : $0 }, key: combo.key,
                                repeatCount: combo.repeatCount)
            }
        })
    }

    private static func macActions(for instruction: String, frontmostBundleID: String?, frontIsSelf: Bool,
                                   lastScroll: (at: Date, dy: Int)?, now: Date) -> [Action]? {
        let text = normalized(instruction)
        guard !text.isEmpty, text.count <= 60 else { return nil }
        if frontIsSelf, globalShortcuts[text] != nil || tabShortcuts[text] != nil || browserShortcuts[text] != nil {
            return nil
        }
        if let keys = globalShortcuts[text] { return [.key([keys])] }
        // A gated phrase never falls through to `open` or `scroll` ("new tab" in Mail is not "open tab").
        if let keys = tabShortcuts[text] {
            return frontmostBundleID.map(KnownApps.tabbedBundleIDs.contains) == true ? [.key([keys])] : nil
        }
        if let keys = browserShortcuts[text] {
            return frontmostBundleID.map(KnownApps.browserBundleIDs.contains) == true ? [.key([keys])] : nil
        }
        if let repeated = repeatScroll(text, lastScroll: lastScroll, now: now) { return [repeated] }
        if let scroll = scroll(text) { return [scroll] }
        if let open = open(text, original: instruction) { return [open] }
        return nil
    }

    // MARK: Grammar

    /// Shortcuts that mean the same in nearly every Mac app.
    private static let globalShortcuts: [String: KeyCombo] = [
        "new window": KeyCombo(modifiers: [.command], key: "n"),
        "open a new window": KeyCombo(modifiers: [.command], key: "n"),
        "undo": KeyCombo(modifiers: [.command], key: "z"),
        "redo": KeyCombo(modifiers: [.command, .shift], key: "z"),
        "copy": KeyCombo(modifiers: [.command], key: "c"),
        "copy that": KeyCombo(modifiers: [.command], key: "c"),
        "paste": KeyCombo(modifiers: [.command], key: "v"),
        "paste it": KeyCombo(modifiers: [.command], key: "v"),
        "select all": KeyCombo(modifiers: [.command], key: "a"),
        "save": KeyCombo(modifiers: [.command], key: "s"),
        "save it": KeyCombo(modifiers: [.command], key: "s"),
        "find": KeyCombo(modifiers: [.command], key: "f"),
        "zoom in": KeyCombo(modifiers: [.command], key: "="),
        "zoom out": KeyCombo(modifiers: [.command], key: "-"),
    ]

    /// Tab shortcuts, only for apps with tabs (`KnownApps.tabbedBundleIDs`).
    private static let tabShortcuts: [String: KeyCombo] = [
        "new tab": KeyCombo(modifiers: [.command], key: "t"),
        "open a new tab": KeyCombo(modifiers: [.command], key: "t"),
        "open new tab": KeyCombo(modifiers: [.command], key: "t"),
        "close tab": KeyCombo(modifiers: [.command], key: "w"),
        "close this tab": KeyCombo(modifiers: [.command], key: "w"),
        "close the tab": KeyCombo(modifiers: [.command], key: "w"),
        "reopen closed tab": KeyCombo(modifiers: [.command, .shift], key: "t"),
        "next tab": KeyCombo(modifiers: [.command, .shift], key: "]"),
        "previous tab": KeyCombo(modifiers: [.command, .shift], key: "["),
    ]

    /// Browser shortcuts, only for browsers (`KnownApps.browserBundleIDs`).
    private static let browserShortcuts: [String: KeyCombo] = [
        "reload": KeyCombo(modifiers: [.command], key: "r"),
        "reload the page": KeyCombo(modifiers: [.command], key: "r"),
        "refresh": KeyCombo(modifiers: [.command], key: "r"),
        "refresh the page": KeyCombo(modifiers: [.command], key: "r"),
        "go back": KeyCombo(modifiers: [.command], key: "["),
        "go forward": KeyCombo(modifiers: [.command], key: "]"),
    ]

    /// How long after an instant scroll "again" or "more" repeats it.
    static let repeatScrollWindow: TimeInterval = 15

    /// "again" / "more" repeat the last instant scroll, "a little more" by half, shortly after it.
    private static func repeatScroll(_ text: String, lastScroll: (at: Date, dy: Int)?, now: Date) -> Action? {
        guard let lastScroll, lastScroll.dy != 0, now.timeIntervalSince(lastScroll.at) <= repeatScrollWindow else { return nil }
        switch text {
        case "again", "more": return .scroll(nil, dx: 0, dy: lastScroll.dy)
        case "a little more", "a bit more":
            let half = lastScroll.dy / 2
            return .scroll(nil, dx: 0, dy: half == 0 ? lastScroll.dy.signum() : half)
        default: return nil
        }
    }

    /// Lines in a "page down".
    static let pageLines = 25

    private static func scroll(_ text: String) -> Action? {
        let amounts: [String: Int] = ["": 5, " a bit": 2, " a little": 2, " a lot": 15, " more": 5, " a page": pageLines]
        for (direction, sign) in [("down", 1), ("up", -1)] {
            if text == "page \(direction)" { return .scroll(nil, dx: 0, dy: sign * pageLines) }
            for (suffix, lines) in amounts where text == "scroll \(direction)\(suffix)" {
                return .scroll(nil, dx: 0, dy: sign * lines)
            }
        }
        return nil
    }

    /// "open Safari", "launch Notes", "switch to Slack", "go to github.com". Only a short name or address:
    /// "open the settings", "open Safari and search for…" or "open my last email" need the model.
    private static func open(_ text: String, original: String) -> Action? {
        let verbs = ["open ", "launch ", "start ", "switch to ", "go to ", "open up "]
        guard let verb = verbs.filter({ text.hasPrefix($0) }).max(by: { $0.count < $1.count }) else { return nil }
        let target = String(text.dropFirst(verb.count)).trimmingCharacters(in: .whitespaces)
        let words = target.split(separator: " ")
        guard !target.isEmpty, words.count <= 3 else { return nil }
        let looksLikeAddress = isAddress(target)
        if verb == "go to " && !looksLikeAddress { return nil } // "go to settings" is a place inside an app
        if !looksLikeAddress {
            let blocked: Set<Substring> = ["the", "my", "a", "an", "this", "that", "it", "new", "and", "then", "in", "on",
                                           "with", "for", "to", "from", "of", "all", "last", "latest", "first", "next",
                                           "previous", "settings", "preferences", "file", "folder", "tab", "window", "email",
                                           "message", "link", "page", "document"]
            guard words.allSatisfy({ !blocked.contains($0) }),
                  target.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" || $0 == "." }) else { return nil }
        }
        // The user's own spelling (the app name's case matters for display, not for launching).
        let originalTrimmed = stripPunctuation(original.trimmingCharacters(in: .whitespacesAndNewlines))
        let originalTarget = originalTrimmed.count >= target.count ? String(originalTrimmed.suffix(target.count)) : target
        return .open(originalTarget.lowercased() == target ? originalTarget : target)
    }

    private static func isAddress(_ target: String) -> Bool {
        guard !target.contains(" ") else { return false }
        if target.hasPrefix("http://") || target.hasPrefix("https://") { return true }
        let parts = target.split(separator: ".")
        guard parts.count >= 2, let tld = parts.last, (2...6).contains(tld.count), tld.allSatisfy(\.isLetter) else { return false }
        return parts.allSatisfy { !$0.isEmpty }
    }

    // MARK: Head start

    /// Everyday apps a task can start with. Only these exact names: a guess would open the wrong app.
    private static let headStartApps: Set<String> = [
        "safari", "google chrome", "chrome", "microsoft edge", "edge", "firefox", "arc", "finder", "textedit", "notes", "calculator",
        "calendar", "reminders", "maps", "music", "spotify", "photos", "preview", "pages", "numbers", "keynote",
        "word", "microsoft word", "excel", "microsoft excel", "powerpoint", "microsoft powerpoint", "outlook", "microsoft outlook",
        "teams", "microsoft teams", "slack", "mail", "messages", "whatsapp", "telegram", "system settings",
        "activity monitor", "app store", "books", "freeform", "stickies", "xcode", "visual studio code", "figma", "notion",
    ]

    /// The app to open while the model gets ready: "open Calculator and work out…", "in Finder, rename…",
    /// "افتح TextEdit واكتب…". nil when the request doesn't start with a known app.
    public static func headStart(for instruction: String) -> String? {
        let text = instruction.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var rest = Substring(text)
        for polite in ["please ", "can you ", "could you ", "ممكن ", "لو سمحت "] where rest.lowercased().hasPrefix(polite) {
            rest = rest.dropFirst(polite.count)
        }
        let verbs = ["open up ", "open ", "launch ", "start ", "switch to ", "in ", "using ", "افتح ", "شغل ", "شغّل ", "في "]
        guard let verb = verbs.first(where: { rest.lowercased().hasPrefix($0) }) else { return nil }
        rest = rest.dropFirst(verb.count)
        // The longest name wins: "Microsoft Word" before a shorter one.
        let lower = rest.lowercased()
        let name = headStartApps.filter { name in
            guard lower.hasPrefix(name) else { return false }
            let after = lower.dropFirst(name.count)
            // "maps" the app, not "maps.google.com"; "Notes" but not "Notes folder".
            return after.isEmpty || [",", ":", "،", ". ", " and ", " then ", " to ", " و"].contains { after.hasPrefix($0) }
        }.max { $0.count < $1.count }
        return name.map { String(rest.prefix($0.count)) }
    }

    // MARK: Normalizing

    static func normalized(_ instruction: String) -> String {
        var t = stripPunctuation(instruction.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        for prefix in ["please ", "can you ", "could you ", "hey glide ", "glide "] where t.hasPrefix(prefix) {
            t.removeFirst(prefix.count)
        }
        for suffix in [" please", " for me"] where t.hasSuffix(suffix) {
            t.removeLast(suffix.count)
        }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func stripPunctuation(_ s: String) -> String {
        var t = s
        while let last = t.last, ".!?".contains(last) { t.removeLast() }
        return t
    }
}

/// Bundle ids of apps whose shortcuts instant commands rely on.
public enum KnownApps {
    /// Browsers: ⌘R reloads, ⌘[ and ⌘] go back and forward, and ⌘L focuses the address bar. The one
    /// list for both instant commands and `AppLauncher.frontmostBrowserWithWindow` (loading pages in
    /// the current tab).
    public static let browserBundleIDs: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.canary",
        "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac", "org.mozilla.firefox",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "app.zen-browser.zen", "org.chromium.Chromium",
        // Windows apps: "win." and the program's name.
        "win.msedge", "win.chrome", "win.firefox", "win.brave", "win.opera", "win.vivaldi", "win.arc", "win.zen",
    ]

    /// Apps where ⌘T, ⌘W and ⇧⌘[ ] mean tabs: the browsers, Finder and the terminals.
    public static let tabbedBundleIDs: Set<String> = browserBundleIDs.union([
        "com.apple.finder", "com.apple.Terminal", "com.googlecode.iterm2",
        "win.explorer",
    ])
}

/// Short tips about an app's quirks, shown to the model in the `<screen>` block while that app is in front.
/// Built in for common apps; `custom` (from the user's AppNotes.json, keyed by bundle id) adds to or
/// replaces them.
public enum AppNotes {
    public static let builtIn: [String: String] = [
        "com.apple.Safari": "⌘L focuses the address bar; ⌘T opens a tab; ⌘F jumps to a text far down a long page",
        "com.google.Chrome": "⌘L focuses the address bar; ⌘T opens a tab; ⌘F jumps to a text far down a long page",
        "company.thebrowser.Browser": "⌘L opens the command bar for URLs and search; ⌘T opens a new tab",
        "org.mozilla.firefox": "⌘L focuses the address bar; ⌘T opens a tab",
        "com.apple.finder": "⇧⌘G opens Go to Folder (type a path); ⇧⌘N makes a folder whose name is ready to type (no Return first); ⌘⌫ moves the selection to the Trash (destructive); Return renames the selected file: only the name without its extension is selected, so type just that",
        "com.apple.mail": "⌘N starts a message; ⇧⌘D sends it (needs confirmation); the To field takes Return between addresses",
        "com.apple.MobileSMS": "Return sends a message; ⌘N starts a new conversation",
        "com.tinyspeck.slackmacgap": "⌘K jumps to a channel or person; Return sends a message; ⇧Return adds a line break",
        "com.hnc.Discord": "⌘K jumps to a channel or server; Return sends a message",
        "com.apple.Notes": "⌘N makes a note; the first line becomes its title",
        "com.apple.iCal": "⌘N makes an event; type a natural phrase like 'Lunch tomorrow at 1pm'",
        "com.apple.reminders": "⌘N adds a reminder to the selected list",
        "com.apple.Music": "Space plays or pauses; ⌘F searches the library",
        "com.spotify.client": "Space plays or pauses; ⌘L focuses search",
        "com.apple.systempreferences": "⌘F or the sidebar search field finds a setting by name",
        "com.apple.Terminal": "Return runs the typed command: check commands before sending Return",
        "com.googlecode.iterm2": "Return runs the typed command: check commands before sending Return",
        "com.microsoft.VSCode": "⇧⌘P opens the command palette; ⌘P opens a file by name",
        "com.microsoft.Word": "once a document is open its page has the keyboard: type right away, no click on the page. Bold heading: key cmd+b, type it, key cmd+b, then the rest",
        "com.microsoft.Excel": "typing goes to the selected cell, A1 in a new workbook (key cmd+n), no click needed: \\t moves right, \\n goes to the start of the next row, so type a whole table at once; dates always as yyyy-mm-dd; move with the arrow keys (key up*3 right) or click a cell",
        "com.apple.TextEdit": "⌘N makes a document; ⌘S saves",
        "com.apple.calculator": "faster than the buttons: type the whole sum, such as \"12*3=\"; escape clears; the result is the last number in the display",
        "com.apple.Maps": "for a route, open \"maps://?saddr=FROM&daddr=TO&dirflg=d\" (d drive, w walk, r transit); for a place, open \"maps://?q=NAME\"",
        "win.msedge": "ctrl+l focuses the address bar; ctrl+t opens a tab; type a URL then Return to load it",
        "win.chrome": "ctrl+l focuses the address bar; ctrl+t opens a tab; type a URL then Return to load it",
        "win.firefox": "ctrl+l focuses the address bar; ctrl+t opens a tab",
        "win.explorer": "ctrl+l focuses the path bar (type a path then Return); F2 renames, and only the visible part of the name is typed: when the list shows \"notes\" for notes.txt, type the new name without .txt; Delete moves the selection to the Recycle Bin (destructive)",
        "win.outlook": "ctrl+n starts a message; alt+s and ctrl+enter send it (needs confirmation)",
        "win.olk": "ctrl+n starts a message; ctrl+enter sends it (needs confirmation)",
        "win.slack": "ctrl+k jumps to a channel or person; Return sends a message; shift+enter adds a line break",
        "win.discord": "ctrl+k jumps to a channel or server; Return sends a message",
        "win.windowsterminal": "Return runs the typed command: check commands before sending Return",
        "win.code": "ctrl+shift+p opens the command palette; ctrl+p opens a file by name",
        "win.systemsettings": "the search box at the top left finds a setting by name",
    ]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var customNotes: [String: String] = [:]

    /// Notes from the user, keyed by bundle id. An empty string hides a built-in note.
    public static var custom: [String: String] {
        get { lock.withLock { customNotes } }
        set { lock.withLock { customNotes = newValue } }
    }

    public static func note(forBundleID bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        let note = custom[bundleID] ?? builtIn[bundleID]
        return note?.isEmpty == false ? note : nil
    }

    /// Parses an AppNotes.json file: `{"com.apple.Safari": "…"}`. Invalid files give no notes.
    public static func parse(_ data: Data) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }
}
