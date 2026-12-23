import AppKit
import ChefCore
import SwiftUI

/// The sign for the live voice, at the top of the screen for as long as its line is open: whether the user's voice leaves this
/// Mac right now, and how much of today's time is used. Clicks go through it.
@MainActor
final class LiveSign {
    private struct Face: View {
        let text: String, hears: Bool, isOpening: Bool, isArabic: Bool
        var body: some View {
            HStack(spacing: 9) {
                Circle().fill(hears ? Color(red: 1, green: 0.35, blue: 0.31) : .white.opacity(isOpening ? 0.75 : 0.4)).frame(width: 9, height: 9)
                Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).fixedSize()
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Capsule().fill(Color(red: 0.11, green: 0.12, blue: 0.14).opacity(0.93)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
            .environment(\.layoutDirection, isArabic ? .rightToLeft : .leftToRight)
        }
    }

    private var panel: NSPanel?

    func show(_ state: LiveState, hears: Bool, used: Int, limit: Int) {
        let arabic = CalmLook.isArabic
        let host = NSHostingView(rootView: Face(text: LiveTexts.sign(state, hears: hears, used: used, limit: limit, arabic: arabic), hears: hears, isOpening: state == .opening, isArabic: arabic))
        let panel = self.panel ?? make()
        self.panel = panel
        panel.contentView = host
        let size = host.fittingSize
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.maxY - size.height - 8, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        (panel.isOpaque, panel.backgroundColor, panel.hasShadow, panel.ignoresMouseEvents, panel.isReleasedWhenClosed) = (false, .clear, false, true, false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.setAccessibilityLabel("Chef live voice")
        return panel
    }
}
