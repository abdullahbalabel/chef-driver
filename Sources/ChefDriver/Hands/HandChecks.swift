#if DEBUG
import AppKit
import HandCore
import SwiftUI

/// For looking into what the hand does, in debug builds only: `--hands-look <pictures, folders of pictures or films>` prints what is seen in
/// them, `--hands-draw <folder>` draws the overlay, and `--hands-rehearse <file>` does written gestures on this Mac (`Hands.rehearse`).
@MainActor
enum HandChecks {
    static let flags = ["--hands-look", "--hands-draw", "--hands-rehearse"]

    /// `chef`: stands in for Chef, so that a rehearsal starts no task.
    static func run(_ words: [String]) {
        setvbuf(stdout, nil, _IOLBF, 0)
        if let at = words.firstIndex(of: "--hands-look") {
            let eyes = HandEyes()
            var moved: Spot?
            eyes.saw = { sight in for event in sight.events { if case .moved(let s) = event { moved = s; continue }; if let m = moved { print("   moved to", String(format: "%.2f %.2f", m.x, m.y)); moved = nil }; print("  ", event) } }
            for path in words.dropFirst(at + 1) { eyes.play(URL(fileURLWithPath: path)); RunLoop.main.run(until: Date() + 0.2) }
        } else if let folder = DebugOptions.value(after: "--hands-draw", in: words) {
            func save(_ image: NSImage, _ name: String) { if let t = image.tiffRepresentation, let r = NSBitmapImageRep(data: t), let png = r.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")) } }
            let overlay = HandOverlay(visibleToPictures: true)
            overlay.point(CGPoint(x: 700, y: 420), holds: false); overlay.voice(true); overlay.glow(CGRect(x: 640, y: 400, width: 150, height: 40), name: "تقرير ديسمبر.xlsx"); overlay.say("«افتح ده»، يعني تقرير ديسمبر.xlsx", sign: "waveform")
            save(overlay.picture, "overlay")
            overlay.away(); overlay.hold(0.6, sign: "arrow.up.left.and.arrow.down.right"); overlay.say("الشباك ملا الشاشة", sign: "arrow.up.left.and.arrow.down.right")
            save(overlay.picture, "overlay-window")
        } else if let file = DebugOptions.value(after: "--hands-rehearse", in: words), let script = try? String(contentsOfFile: file, encoding: .utf8) {
            var isBusy = false
            let chef = ConnectorHandlers(submit: { print("to Chef:", $0); return 1 }, stop: { print("Chef stops"); isBusy = false }, status: { ["busy": isBusy] })
            let hands = Hands(link: HandLink(chef: chef), rehearses: true)
            RunLoop.main.run(until: Date() + 0.3)
            for part in script.components(separatedBy: "\nbusy\n").enumerated() { isBusy = part.offset > 0; hands.rehearse(part.element.split(separator: "\n").map(String.init)) }
        }
        exit(0)
    }
}
#endif
