import AppKit

/// The bar as a Dynamic Island: flush with the top edge of the screen (over the menu bar), wrapped around the
/// camera notch when the screen has one, compact while idle and growing downward when it has something to show.
enum Island {
    static var enabled: Bool { AgentOptions.islandBar }

    /// Height and width of the camera notch of the screen the bar is on (0 when there is none).
    nonisolated(unsafe) static var notchHeight: CGFloat = 0
    nonisolated(unsafe) static var notchWidth: CGFloat = 0
    static let sideWidth: CGFloat = 84

    static func update(for screen: NSScreen?) {
        guard let screen else { notchHeight = 0; notchWidth = 0; return }
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notchHeight = top
            notchWidth = max(0, screen.frame.width - left.width - right.width)
        } else {
            notchHeight = 0
            notchWidth = 0
        }
    }

    static var hasNotch: Bool { enabled && notchHeight > 0 }
    static var restingHeight: CGFloat { enabled ? max(notchHeight, 34) : 36 }
    static var restingWidth: CGFloat { enabled ? (notchHeight > 0 ? notchWidth + 2 * sideWidth : 210) : 220 }
    static var topInset: CGFloat { enabled ? 0 : 8 }
    /// Transparent room around the pill (sides and bottom) where the glow is drawn, so it shines outward.
    static var glowMargin: CGFloat { enabled ? 24 : 0 }
}
