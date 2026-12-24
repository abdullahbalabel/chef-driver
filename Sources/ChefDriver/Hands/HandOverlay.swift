import AppKit
import HandCore

/// The ring that follows the finger, a glow around what it is on, and one line at the bottom that says what just happened.
final class HandOverlay {
    static let green = NSColor(srgbRed: 0.65, green: 0.9, blue: 0.69, alpha: 1)
    private let window: NSPanel, view: Paper
    private var hides: DispatchWorkItem?

    init(visibleToPictures: Bool = false) {
        let screen = NSScreen.screens.first?.frame ?? .zero
        window = NSPanel(contentRect: screen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        view = Paper(frame: NSRect(origin: .zero, size: screen.size))
        window.contentView = view
        (window.isOpaque, window.backgroundColor, window.hasShadow, window.ignoresMouseEvents, window.hidesOnDeactivate) = (false, .clear, false, true, false)
        window.level = .screenSaver
        window.canHide = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Chef looks at the screen too, and this is nothing on it.
        window.sharingType = visibleToPictures ? .readOnly : .none
    }

    private func fit() {
        guard let screen = NSScreen.screens.first?.frame else { return }
        if window.frame != screen { window.setFrame(screen, display: false); view.frame = NSRect(origin: .zero, size: screen.size) }
        if !window.isVisible { window.orderFrontRegardless() }
    }

    /// `point` and `frame` count from the top left.
    func point(_ point: CGPoint, holds: Bool) { fit(); view.point = point; view.holds = holds; view.place() }
    /// `sign`: what it is going to be, inside the ring.
    func hold(_ progress: Double, sign: String? = nil) { if progress > 0.15 || view.progress > 0 { fit() }; view.progress = progress; view.holdSign = sign; view.place(); if progress == 0 { leave() } }
    /// A small microphone at the ring while he is heard.
    func voice(_ speaks: Bool) { guard view.speaks != speaks else { return }; view.speaks = speaks; view.place() }
    func glow(_ frame: CGRect?, name: String) { view.glow = frame; view.name = name; view.place() }
    func away() { view.progress = 0; view.point = nil; view.glow = nil; view.holds = false; view.speaks = false; view.place(); leave() }

    private(set) var said = ""
    func say(_ text: String, sign: String, seconds: Double = 2.2) {
        said = text
        fit()
        view.line = (text, sign); view.place()
        hides?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.view.line = nil; self?.view.place(); self?.leave() }
        hides = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func leave() { if view.point == nil, view.line == nil, view.progress == 0 { window.orderOut(nil) } }
    var picture: NSImage { view.place(); let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); let i = NSImage(size: view.bounds.size); i.addRepresentation(rep); return i }

    final class Paper: NSView {
        var point: CGPoint?, holds = false, speaks = false, glow: CGRect?, name = "", progress = 0.0, holdSign: String?, line: (text: String, sign: String)?
        override var isFlipped: Bool { true }
        func place() { needsDisplay = true }

        override func draw(_ dirty: NSRect) {
            let green = HandOverlay.green
            if let glow, point != nil {
                let box = NSBezierPath(roundedRect: glow.insetBy(dx: -5, dy: -5), xRadius: 10, yRadius: 10)
                green.withAlphaComponent(holds ? 0.34 : 0.16).setFill(); box.fill()
                green.setStroke(); box.lineWidth = 2.5; box.stroke()
                if !name.isEmpty { tag(name, over: glow) }
            }
            if let point {
                let r: CGFloat = holds ? 9 : 17
                let ring = NSBezierPath(ovalIn: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r))
                NSColor.black.withAlphaComponent(0.35).setStroke(); ring.lineWidth = 6; ring.stroke()
                green.setStroke(); ring.lineWidth = 3; ring.stroke()
                green.setFill(); NSBezierPath(ovalIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)).fill()
                if speaks, let image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .bold).applying(.init(paletteColors: [.black]))) {
                    let badge = CGRect(x: point.x + 16, y: point.y + 14, width: 28, height: 28)
                    NSBezierPath(ovalIn: badge).fill()
                    image.draw(in: CGRect(x: badge.midX - image.size.width / 2, y: badge.midY - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            if progress > (holdSign == nil ? 0.15 : 0.02) {
                let r: CGFloat = holdSign == nil ? 26 : 38, at = CGPoint(x: bounds.midX, y: bounds.maxY - 124 - r), arc = NSBezierPath()
                arc.appendArc(withCenter: at, radius: r, startAngle: -90, endAngle: -90 + 360 * progress)
                NSColor.black.withAlphaComponent(holdSign == nil ? 0.3 : 0.6).setFill(); NSBezierPath(ovalIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)).fill()
                green.setStroke(); arc.lineWidth = 5; arc.lineCapStyle = .round; arc.stroke()
                if let holdSign, let image = NSImage(systemSymbolName: holdSign, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 25, weight: .semibold).applying(.init(paletteColors: [.white]))) {
                    image.draw(in: CGRect(x: at.x - image.size.width / 2, y: at.y - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            if let line { pill(line.text, line.sign) }
        }

        private func words(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSAttributedString {
            let style = NSMutableParagraphStyle(); (style.baseWritingDirection, style.lineBreakMode) = (CalmLook.isArabic ? .rightToLeft : .leftToRight, .byTruncatingTail)
            return NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor.white, .paragraphStyle: style])
        }

        private func tag(_ text: String, over frame: CGRect) {
            let words = words(String(text.prefix(44)), 12, .medium), size = words.size()
            let w = min(320, size.width) + 18, y = frame.minY > 34 ? frame.minY - 32 : frame.maxY + 8
            let box = CGRect(x: max(6, min(bounds.width - w - 6, frame.midX - w / 2)), y: y, width: w, height: 23)
            NSColor(white: 0.1, alpha: 0.9).setFill(); NSBezierPath(roundedRect: box, xRadius: 11.5, yRadius: 11.5).fill()
            words.draw(in: box.insetBy(dx: 9, dy: 3.5))
        }

        private func pill(_ text: String, _ sign: String) {
            let words = words(text, 17, .semibold), w = min(bounds.width - 80, words.size().width) + 74
            let box = CGRect(x: bounds.midX - w / 2, y: bounds.maxY - 108, width: w, height: 46)
            NSColor(white: 0.1, alpha: 0.93).setFill(); NSBezierPath(roundedRect: box, xRadius: 23, yRadius: 23).fill()
            HandOverlay.green.withAlphaComponent(0.5).setStroke(); let edge = NSBezierPath(roundedRect: box, xRadius: 23, yRadius: 23); edge.lineWidth = 1; edge.stroke()
            if let image = NSImage(systemSymbolName: sign, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 18, weight: .semibold).applying(.init(paletteColors: [HandOverlay.green]))) {
                image.draw(in: CGRect(x: box.maxX - 22 - image.size.width, y: box.midY - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            words.draw(in: CGRect(x: box.minX + 20, y: box.minY + 11.5, width: w - 70, height: 26))
        }
    }
}
