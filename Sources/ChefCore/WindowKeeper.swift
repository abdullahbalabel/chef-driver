#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Decides what an agent's window needs to stay in its part of the screen (`TeamGrid`). It is asked every moment: a window
/// that a step or the program itself made larger, hid or moved goes back; where the user put it, it stays. The Mac app
/// carries it out; the Windows app has the same rules in `Place.cs`.
public struct WindowKeeper: Sendable {
    public struct State: Equatable, Sendable {
        public var frame: CGRect
        public var isMinimized: Bool
        public var isFullScreen: Bool
        public init(frame: CGRect, isMinimized: Bool = false, isFullScreen: Bool = false) {
            (self.frame, self.isMinimized, self.isFullScreen) = (frame, isMinimized, isFullScreen)
        }
    }

    public enum Step: Equatable, Sendable {
        /// It is where it belongs.
        case fine
        /// On its way.
        case wait
        case leaveFullScreen, unminimize
        case put(CGRect)
    }

    /// So long after his last step a change is the agent's own doing.
    static let reaction = 1.5
    /// So long after the user touched something, a change can be his.
    static let hands = 3.0
    static let settling = 0.35
    /// Leaving full screen is an animation.
    static let leaving = 1.6
    /// macOS can leave a small margin around tiled windows.
    static let tolerance: CGFloat = 16

    private let area: CGRect
    private let screen: CGRect
    private var belongs: State
    private var tries = 0
    private var next = -Double.infinity
    /// Until then a change can still be what this asked for.
    private var quiet = -Double.infinity
    /// How it stood when nothing had helped.
    private var gaveUp: State?

    /// `area`: the agent's part of `screen`.
    public init(area: CGRect, on screen: CGRect) {
        (self.area, self.screen) = (area, screen)
        belongs = State(frame: area)
    }

    /// `actedAt`: the agent's last step; `touchedAt`: when the user last clicked or pressed a key. All in seconds of one clock.
    public mutating func step(_ now: State, at time: Double, actedAt: Double, touchedAt: Double) -> Step {
        if quiet == -.infinity { quiet = time + Self.reaction } // where a window was before is nobody's choice
        if Self.isSame(now, belongs) { (tries, gaveUp) = (0, nil); return .fine }
        if time - touchedAt < Self.hands, time - actedAt > Self.reaction, time > quiet { (belongs, tries) = (now, 0); return .fine }
        guard time >= next else { return .wait }
        if tries < 3 {
            tries += 1
            belongs = State(frame: area)
            next = time + (now.isFullScreen ? Self.leaving : Self.settling)
            quiet = next + Self.reaction
            return now.isFullScreen ? .leaveFullScreen : now.isMinimized ? .unminimize : .put(area)
        }
        // It doesn't get that small, or keeps its own size: as it is, but nothing of it off the screen.
        tries = 0
        next = time + Self.settling
        belongs = now
        if let gaveUp, Self.isSame(gaveUp, now) { return .fine } // it can't be moved at all
        gaveUp = now
        guard !now.isFullScreen, !now.isMinimized else { return .fine }
        belongs.frame.origin = CGPoint(x: max(screen.minX, min(now.frame.minX, screen.maxX - now.frame.width)), y: max(screen.minY, min(now.frame.minY, screen.maxY - now.frame.height)))
        return Self.isNear(belongs.frame, now.frame) ? .fine : .put(belongs.frame)
    }

    private static func isSame(_ a: State, _ b: State) -> Bool {
        a.isMinimized == b.isMinimized && a.isFullScreen == b.isFullScreen && (a.isMinimized || isNear(a.frame, b.frame))
    }

    public static func isNear(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance && abs(a.maxX - b.maxX) < tolerance && abs(a.maxY - b.maxY) < tolerance
    }
}
