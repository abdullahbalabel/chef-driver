#if DEBUG
import AppKit
import HandCore
import SwiftUI

/// For looking into what the hand does, in debug builds only: `--hands-look <pictures, folders of pictures or films>` prints what is seen in
/// them, `--hands-draw <folder>` draws the overlay, and `--hands-rehearse <file>` does written gestures on this Mac (`Hands.rehearse`).
@MainActor
enum HandChecks {
    static let flags = ["--hands-look", "--hands-draw", "--hands-rehearse", "--hands-beside"]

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
        } else if words.contains("--hands-beside") {
            // The finger goes around the edge of a window of this app that is drawn again all the time: once that held up both for good.
            struct Busy: View {
                @State private var n = 0
                var body: some View {
                    ScrollView { VStack { ForEach(0..<(20 + n % 9), id: \.self) { i in HStack { Button { } label: { Text(verbatim: "\(i) \(n)") }; Toggle(isOn: .constant(n % 2 == 0)) { Text(verbatim: "\(n)") }; Slider(value: .constant(Double(n % 10) / 10)) } } } }
                        .frame(width: 260, height: 180).onReceive(Timer.publish(every: 0.004, on: .main, in: .common).autoconnect()) { _ in n += 1 }
                }
            }
            NSApplication.shared.setActivationPolicy(.accessory)
            let window = NSWindow(contentRect: CGRect(x: 40, y: 140, width: 260, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentViewController = NSHostingController(rootView: Busy()); window.orderFrontRegardless()
            let many = (0..<4).map { _ in HandTargets() }, top = NSScreen.screens[0].frame.maxY - window.frame.maxY, frame = CGRect(x: window.frame.minX, y: top, width: window.frame.width, height: window.frame.height)
            var looks = 0, own = 0, last = CACurrentMediaTime()
            Thread.detachNewThread { while true { sleep(1); if CACurrentMediaTime() - last > 4 { print("HUNG after", looks); _exit(1) } } }
            let until = CACurrentMediaTime() + 20
            for i in 0..<1_000_000 {
                // Beside every edge, so close that the tries around it land inside.
                for (k, targets) in many.enumerated() {
                    let part = (Double(i) * 0.137 + Double(k) * 0.21).truncatingRemainder(dividingBy: 1), side = (i + k) % 4
                    let point = CGPoint(x: side == 0 ? frame.minX - 9 : side == 1 ? frame.maxX + 9 : frame.minX + part * frame.width, y: side == 2 ? frame.minY - 9 : side == 3 ? frame.maxY + 9 : frame.minY + part * frame.height)
                    targets.look(at: point, now: 0) { looks += 1; if $0?.target.app.contains("Chef") == true { own += 1 } }
                }
                window.setContentSize(NSSize(width: 260 + i % 5, height: 180))
                RunLoop.main.run(until: Date() + 0.002)
                last = CACurrentMediaTime()
                if last > until { break }
            }
            // And what is seen elsewhere: the kind of thing and its app, all over the screen.
            window.orderOut(nil)
            let whole = NSScreen.screens[0].frame.size
            for y in [0.012, 0.25, 0.45, 0.65, 0.988] { for x in [0.03, 0.3, 0.42, 0.6, 0.8, 0.95] {
                let point = CGPoint(x: whole.width * x, y: whole.height * y)
                many[0].look(at: point, now: 0, matters: true) { print("UNDER", Int(point.x), Int(point.y), $0.map { "\($0.target.kind) in \($0.target.app)" } ?? "nothing") }
            } }
            RunLoop.main.run(until: Date() + 4)
            print("LOOKS", looks, "own", own, "trusted", AXIsProcessTrusted())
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
