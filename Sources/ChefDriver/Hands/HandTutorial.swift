import AVFoundation
import SwiftUI

/// The short films of the gestures: `assets/hands`, one for every lesson, and one more for whoever has the push turned around.
enum HandFilms {
    static let folder: URL? = {
        if let inside = Bundle.main.resourceURL?.appendingPathComponent("Hands", isDirectory: true), isFolder(inside) { return inside }
        #if DEBUG
        // Not built as an app: straight from the project.
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("assets/hands", isDirectory: true)
        if isFolder(project) { return project }
        #endif
        return nil
    }()
    private static func isFolder(_ url: URL) -> Bool { (try? url.checkResourceIsReachable()) == true }

    static func name(_ lesson: HandLesson, turned: Bool) -> String { lesson == .flick && turned ? "flick-turned" : lesson.rawValue }
    static func film(_ lesson: HandLesson, turned: Bool) -> URL? { folder?.appendingPathComponent(name(lesson, turned: turned) + ".mp4") }
    /// The moment that says the most, for whoever wants nothing to move.
    static func still(_ lesson: HandLesson, turned: Bool) -> NSImage? {
        let name = name(lesson, turned: turned)
        if let known = stills.object(forKey: name as NSString) { return known }
        guard let folder, let image = NSImage(contentsOf: folder.appendingPathComponent(name + ".jpg")) else { return nil }
        stills.setObject(image, forKey: name as NSString)
        return image
    }
    private static let stills = NSCache<NSString, NSImage>()
}

/// One film, again and again without a gap, and without a sound.
private struct HandFilm: NSViewRepresentable {
    let url: URL, plays: Bool

    final class Screen: NSView {
        private let film = AVPlayerLayer(), player = AVQueuePlayer()
        private var looper: AVPlayerLooper?, url: URL?
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = CGColor(gray: 0.07, alpha: 1)
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            film.player = player; film.videoGravity = .resizeAspect
            layer?.addSublayer(film)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); film.frame = bounds; CATransaction.commit() }
        func show(_ new: URL, plays: Bool) {
            if new != url {
                url = new
                looper?.disableLooping(); player.removeAllItems()
                looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: new))
            }
            if plays { player.play() } else { player.pause() }
        }
        func end() { looper?.disableLooping(); looper = nil; player.pause(); player.removeAllItems() }
    }
    func makeNSView(context: Context) -> Screen { Screen() }
    func updateNSView(_ view: Screen, context: Context) { view.show(url, plays: plays) }
    static func dismantleNSView(_ view: Screen, coordinator: ()) { view.end() }
}

/// The films one after the other, on the page of the hand: each is shown twice, and then comes the next.
struct HandTutorial: View {
    @Binding var lesson: HandLesson?
    /// The push turned around, as in his settings.
    let turned: Bool
    /// What is still on the page while it goes away.
    @State private var last = HandLesson.point
    @State private var isStopped = false
    /// How long this one is still shown, in seconds. None: from its start.
    @State private var left: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isReadAloud
    @Environment(\.skin) private var skin

    var body: some View {
        let now = lesson ?? last
        let all = HandLesson.allCases, index = all.firstIndex(of: now) ?? 0
        VStack(alignment: .leading, spacing: 14) {
            picture(now)
                .aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle()).onTapGesture { if !reduceMotion { isStopped.toggle() } }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(now.title).font(.system(size: 19, weight: .bold, design: skin.design))
                Text(now.how).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 5) {
                ForEach(all) { one in
                    Capsule().fill(one == now ? skin.colour : Color.primary.opacity(0.15)).frame(height: 5).padding(.vertical, 6).contentShape(Rectangle()).onTapGesture { lesson = one }
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                Button(L("Previous", "اللي قبلها")) { lesson = all[index - 1] }.disabled(index == 0)
                if !reduceMotion { Button(isStopped ? L("Play", "شغّل") : L("Pause", "وقّف")) { isStopped.toggle() } }
                Button(index == all.count - 1 ? L("Finish", "خلاص") : L("Next", "اللي بعدها")) { lesson = index == all.count - 1 ? nil : all[index + 1] }
                Spacer()
                Text(L("\(index + 1) of \(all.count)", "\(index + 1) من \(all.count)")).font(.system(size: 12)).foregroundStyle(.secondary)
                Button(L("Close", "اقفل")) { lesson = nil }.keyboardShortcut(.cancelAction)
            }
            .controlSize(.large)
        }
        .onChange(of: now) { isStopped = false; left = nil }
        .onChange(of: lesson, initial: true) { if let lesson { last = lesson } }
        // Not while it is stopped, and not for whoever wants nothing to move or has the page read to him: he goes on himself.
        .task(id: "\(now.rawValue) \(isStopped) \(reduceMotion) \(isReadAloud)") {
            guard !isStopped, !reduceMotion, !isReadAloud, index < all.count - 1, let url = HandFilms.film(now, turned: turned), let long = try? await AVURLAsset(url: url).load(.duration).seconds, long.isFinite else { return }
            let time = left ?? max(2, long * 2), began = ContinuousClock.now
            try? await Task.sleep(for: .seconds(time))
            guard lesson == now else { return }
            if Task.isCancelled { left = max(0.5, time - (ContinuousClock.now - began) / .seconds(1)) } else { lesson = all[index + 1] }
        }
    }

    @ViewBuilder private func picture(_ now: HandLesson) -> some View {
        if reduceMotion, let still = HandFilms.still(now, turned: turned) { Image(nsImage: still).resizable() }
        else if let url = HandFilms.film(now, turned: turned) { HandFilm(url: url, plays: !isStopped && !reduceMotion) }
    }
}
