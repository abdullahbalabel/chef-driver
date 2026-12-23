import AppKit

/// The menu bar item: open the panel, stop the task, start over, settings, setup, quit.
@MainActor
final class StatusItemController {
    private let statusItem: NSStatusItem
    private let openItem: StatusMenuItem
    private let stopItem: StatusMenuItem
    private let listenItem: StatusMenuItem
    private var isBusy = false

    init(hotKeyName: String,
         onShowPanel: @escaping () -> Void,
         onStopTask: @escaping () -> Void,
         onNewConversation: @escaping () -> Void,
         onClearScreen: @escaping () -> Void = {},
         onListen: @escaping () -> Void = {},
         onSettings: @escaping () -> Void,
         onSetup: @escaping () -> Void,
         onQuit: @escaping () -> Void) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        openItem = StatusMenuItem(title: "Open Chef Driver", handler: onShowPanel)
        stopItem = StatusMenuItem(title: "Stop Task", handler: onStopTask)
        stopItem.isEnabled = false
        listenItem = StatusMenuItem(title: "Listen for “Hey Chef”", handler: onListen)
        listenItem.state = AgentOptions.alwaysListen ? .on : .off
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(openItem)
        menu.addItem(stopItem)
        menu.addItem(StatusMenuItem(title: "New Conversation", handler: onNewConversation))
        menu.addItem(StatusMenuItem(title: "Clear the Card and Drawings", handler: onClearScreen))
        menu.addItem(listenItem)
        menu.addItem(.separator())
        menu.addItem(StatusMenuItem(title: "Settings…", keyEquivalent: ",", handler: onSettings))
        menu.addItem(StatusMenuItem(title: "Setup & Permissions…", handler: onSetup))
        menu.addItem(.separator())
        menu.addItem(StatusMenuItem(title: "Quit Chef Driver", keyEquivalent: "q", handler: onQuit))
        statusItem.menu = menu

        updateHotKeyName(hotKeyName)
        applySymbol()
    }

    /// While a task runs (even with the bar minimized) the icon shows motion and Stop Task is enabled.
    func setBusy(_ busy: Bool) {
        guard busy != isBusy else { return }
        isBusy = busy
        stopItem.isEnabled = busy
        applySymbol()
    }

    func setListensAlways(_ on: Bool) { listenItem.state = on ? .on : .off }

    private func applySymbol() {
        guard let button = statusItem.button else { return }
        let image = MascotIcon.image(busy: isBusy)
        image.accessibilityDescription = isBusy ? "Chef Driver is working" : "Chef Driver"
        button.image = image
        button.toolTip = isBusy ? "Chef Driver is working" : "Chef Driver"
    }

    /// Shows the current global shortcut next to "Open Chef Driver".
    func updateHotKeyName(_ name: String) {
        let title = "Open Chef Driver"
        guard !name.isEmpty else {
            openItem.attributedTitle = nil
            openItem.title = title
            return
        }
        let font = NSFont.menuFont(ofSize: 0)
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: 200)]
        let attributed = NSMutableAttributedString(string: title, attributes: [.font: font, .paragraphStyle: paragraph])
        attributed.append(NSAttributedString(string: "\t\(name)", attributes: [
            .font: font,
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]))
        openItem.title = title
        openItem.attributedTitle = attributed
    }
}

/// A menu item that runs a closure.
private final class StatusMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func run() {
        handler()
    }
}
