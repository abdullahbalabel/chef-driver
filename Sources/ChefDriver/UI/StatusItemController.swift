import AppKit

/// The menu bar item: open the panel, stop the task, start over, settings, setup, quit.
@MainActor
final class StatusItemController {
    private let statusItem: NSStatusItem
    private let openItem: StatusMenuItem
    private let stopItem: StatusMenuItem
    private let listenItem: StatusMenuItem
    private let handsItem: StatusMenuItem
    private var isBusy = false
    private let words = StatusMenuWords()
    private var hotKeyName = ""

    init(hotKeyName: String,
         onShowPanel: @escaping () -> Void,
         onStopTask: @escaping () -> Void,
         onNewConversation: @escaping () -> Void,
         onClearScreen: @escaping () -> Void = {},
         onListen: @escaping () -> Void = {},
         onHands: @escaping () -> Void = {},
         onSettings: @escaping () -> Void,
         onSetup: @escaping () -> Void,
         onQuit: @escaping () -> Void) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        openItem = StatusMenuItem(title: "Open Chef Driver", handler: onShowPanel)
        stopItem = StatusMenuItem(title: "Stop Task", handler: onStopTask)
        stopItem.isEnabled = false
        listenItem = StatusMenuItem(title: "Listen for “Hey Chef”", handler: onListen)
        listenItem.state = AgentOptions.alwaysListen ? .on : .off
        handsItem = StatusMenuItem(title: "Use My Hand as the Mouse", handler: onHands)
        let menu = NSMenu()
        menu.delegate = words
        menu.autoenablesItems = false
        menu.addItem(openItem)
        menu.addItem(stopItem)
        menu.addItem(StatusMenuItem(title: "New Conversation", handler: onNewConversation))
        menu.addItem(StatusMenuItem(title: "Clear the Card and Drawings", handler: onClearScreen))
        menu.addItem(listenItem)
        menu.addItem(handsItem)
        menu.addItem(.separator())
        menu.addItem(StatusMenuItem(title: "Settings…", keyEquivalent: ",", handler: onSettings))
        menu.addItem(StatusMenuItem(title: "Setup & Permissions…", handler: onSetup))
        menu.addItem(.separator())
        menu.addItem(StatusMenuItem(title: "Quit Chef Driver", keyEquivalent: "q", handler: onQuit))
        statusItem.menu = menu

        updateHotKeyName(hotKeyName)
        words.renewed = { [weak self] in if let self { self.updateHotKeyName(self.hotKeyName); self.handsItem.state = HandModel.shared.isOn ? .on : .off; self.applySymbol() } }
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
        image.accessibilityDescription = isBusy ? L("Chef Driver is working", "شيف درايفر شغال") : L("Chef Driver", "شيف درايفر")
        button.image = image
        button.toolTip = isBusy ? L("Chef Driver is working", "شيف درايفر شغال") : L("Chef Driver", "شيف درايفر")
    }

    /// Shows the current global shortcut next to "Open Chef Driver".
    func updateHotKeyName(_ name: String) {
        hotKeyName = name
        let title = CalmWords.of(openItem.english, CalmLook.isArabic)
        guard !name.isEmpty else {
            openItem.attributedTitle = nil
            openItem.title = title
            return
        }
        let font = NSFont.menuFont(ofSize: 0)
        let paragraph = NSMutableParagraphStyle()
        paragraph.baseWritingDirection = CalmLook.isArabic ? .rightToLeft : .leftToRight
        paragraph.tabStops = [NSTextTab(textAlignment: CalmLook.isArabic ? .left : .right, location: 200)]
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

/// The menu in the language of the bar, each time it opens.
private final class StatusMenuWords: NSObject, NSMenuDelegate {
    var renewed: () -> Void = {}

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.userInterfaceLayoutDirection = CalmLook.isArabic ? .rightToLeft : .leftToRight
        for case let item as StatusMenuItem in menu.items { item.title = CalmWords.of(item.english, CalmLook.isArabic) }
        renewed()
    }
}

/// A menu item that runs a closure.
private final class StatusMenuItem: NSMenuItem {
    private let handler: () -> Void
    let english: String

    init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        english = title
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
