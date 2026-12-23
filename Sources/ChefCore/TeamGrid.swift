#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// How a team shares the screen: each agent gets a part of its own, chosen from the arrangements Windows (Snap Layouts) and
/// macOS (window tiling) have too. A browser doesn't get narrower than about 500 points, so where columns would be too
/// narrow there are quarters: a window that can't fit its part lies over the next one.
public enum TeamGrid {
    /// The part of each agent, from 0 to 1 of the screen, the first agent's first. His is never the smaller one: he gathers
    /// what the others find.
    public static func units(_ count: Int, on size: CGSize) -> [CGRect] {
        guard count > 1, size.width > 0, size.height > 0 else { return [CGRect(x: 0, y: 0, width: 1, height: 1)] }
        /// How much of a comfortable window the smallest part is. More than comfortable is no better.
        func comfort(_ units: [CGRect]) -> Double {
            units.map { min(1.2, Double($0.width * size.width) / 700, Double($0.height * size.height) / 450) }.min() ?? 0
        }
        var best = arrangements(count)[0]
        for next in arrangements(count).dropFirst() where comfort(next) > comfort(best) + 0.001 { best = next }
        return best
    }

    /// The same in the coordinates of `screen`, on whole points, without gaps and without overlaps.
    public static func places(_ count: Int, in screen: CGRect) -> [CGRect] {
        units(count, on: screen.size).map { unit in
            func x(_ part: CGFloat) -> CGFloat { (screen.minX + screen.width * part).rounded() }
            func y(_ part: CGFloat) -> CGFloat { (screen.minY + screen.height * part).rounded() }
            return CGRect(x: x(unit.minX), y: y(unit.minY), width: x(unit.maxX) - x(unit.minX), height: y(unit.maxY) - y(unit.minY))
        }
    }

    /// The simple ones first: they win when others are only as good.
    private static func arrangements(_ count: Int) -> [[CGRect]] {
        func line(_ index: Int) -> CGFloat { CGFloat(index) / CGFloat(count) }
        let columns = (0..<count).map { CGRect(x: line($0), y: 0, width: line($0 + 1) - line($0), height: 1) }
        let rows = (0..<count).map { CGRect(x: 0, y: line($0), width: 1, height: line($0 + 1) - line($0)) }
        let quarters = [CGRect(x: 0, y: 0, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
                        CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)]
        switch count {
        case 3: return [columns, [CGRect(x: 0, y: 0, width: 0.5, height: 1), quarters[1], quarters[3]], [CGRect(x: 0, y: 0, width: 1, height: 0.5), quarters[2], quarters[3]], rows]
        case 4: return [columns, quarters, rows]
        default: return [columns, rows]
        }
    }
}

extension KeyCombo {
    /// Whether these keys take a window out of its part of the screen, hide it, bring somebody else's to the front or go to
    /// another desktop. An agent of a team never needs that. `app`: the one it works in.
    public func rearrangesWindows(in app: String) -> Bool {
        let has = Set(modifiers)
        let isArrow = ["left", "right", "up", "down"].contains(key)
        if HostPlatform.isWindows {
            if has.contains(.command) { return isArrow || ["d", "m", "z", "tab", "home", "f4"].contains(key) || Int(key) != nil }
            if has.contains(.option) { return ["tab", "escape", "space"].contains(key) }
            return key == "f11" && has.isEmpty && !app.lowercased().contains("excel") // a chart there, else full screen
        }
        if ["f3", "f11"].contains(key) { return true } // Mission Control and the desktop
        if has.contains(.control) { return isArrow || key == "f" && !has.isDisjoint(with: [.command, .function]) }
        if key == "f" { return has == [.function] }
        // ⌘⇧H and ⌘⌥M are something else: find and replace, a comment.
        return has == [.command] && ["m", "h"].contains(key) || has == [.command, .option] && key == "h" || has.contains(.command) && ["tab", "`"].contains(key)
    }

    /// What the agent reads then.
    public static let staysInPlace = "those keys would move your window out of its part of the screen or cover a teammate's, so they weren't pressed; work in the window as it is, and scroll or zoom the page when it is too small"
}
