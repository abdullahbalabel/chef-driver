import AppKit
import SwiftUI
import ChefCore

/// An answer to look at, built from ready parts with the data the engine checked (`AnswerPanel`). There is one; a new
/// answer changes it in place. It goes away by itself unless the user keeps it.
@MainActor
final class AnswerPanelController {
    /// Over the glow around the screen and the controlled window (`OverlayController`), like the bar.
    static let level = NSWindow.Level.statusBar
    private var window: NSPanel?
    private let model = AnswerPanelModel()
    private var watch: Task<Void, Never>?
    private var quiet = 0
    /// The size, place and time it was last shown with.
    private var worn = ""
    var onClosed: () -> Void = {}
    var onKept: () -> Void = {}

    var isOpen: Bool { window?.isVisible == true }

    /// The conversation goes on: it stays a while longer.
    func stay() { quiet = 0 }

    /// The size, place and time the user chose; an open card takes them at once.
    func dress() {
        let chosen = "\(AgentOptions.cardSize) \(AgentOptions.cardPlace) \(AgentOptions.cardStays)"
        guard chosen != worn else { return }
        worn = chosen
        quiet = 0
        model.scale = AgentOptions.cardScale
        if isOpen, let screen = window?.screen ?? NSScreen.main { place(in: screen.visibleFrame, asChosen: true) }
    }

    /// Where a card of this size goes on this part of the screen.
    static func frame(_ size: CGSize, in area: CGRect, place: String) -> CGRect {
        let x = switch place {
        case "left": area.minX + 4
        case "middle": area.midX - size.width / 2
        default: area.maxX - size.width - 4
        }
        return onScreen(CGRect(x: x, y: area.midY - size.height / 2, width: size.width, height: size.height), area)
    }

    private static func onScreen(_ frame: CGRect, _ area: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: min(max(frame.minY, area.minY), max(area.minY, area.maxY - frame.height)), width: frame.width, height: frame.height)
    }

    private func place(in area: CGRect, asChosen: Bool) {
        guard let window else { return }
        model.maxHeight = area.height * 0.8
        window.contentView?.layoutSubtreeIfNeeded()
        let size = window.contentView?.fittingSize ?? .zero
        // It grows and shrinks around its middle; where the user dragged it, it stays.
        let now = window.frame
        window.setFrame(asChosen ? Self.frame(size, in: area, place: AgentOptions.cardPlace) : Self.onScreen(CGRect(x: now.midX - size.width / 2, y: now.midY - size.height / 2, width: size.width, height: size.height), area), display: true)
    }

    func show(_ panel: AnswerPanel, on screen: NSScreen?, arabic: Bool, visibly: Bool = true) {
        model.isArabic = panel.title.contains(where: \.isLetter) ? CalmWords.isArabic(panel.title) : arabic
        model.saved = nil
        model.panel = panel
        if panel.isResult { model.isKept = false } // what was kept is a picture already
        quiet = 0
        let window = self.window ?? make()
        self.window = window
        dress()
        window.appearance = CalmLook.isOn ? CalmLook.appearance : nil
        guard visibly, let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let isNew = !window.isVisible
        place(in: area, asChosen: isNew)
        guard isNew else { return }
        model.isKept = false
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.26; window.animator().alphaValue = 1 }
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if self.model.isKept || self.model.isHovered { self.quiet = 0; continue }
                self.quiet += 1
                let stays = AgentOptions.cardStays
                if stays > 0, self.quiet > stays { self.close() }
            }
        }
    }

    func close() {
        guard isOpen else { return }
        watch?.cancel()
        window?.orderOut(nil)
        model.panel = nil
        onClosed()
    }

    /// Stays until it is closed, and is a picture in the folder for them from now on.
    func keep() {
        guard isOpen, let panel = model.panel else { return }
        model.isKept = true
        onKept()
        do {
            var folder = AgentOptions.cardFolder
            // The chosen folder may be on a disk that isn't there: the card is kept all the same.
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); if !FileManager.default.isWritableFile(atPath: folder.path) { throw CocoaError(.fileWriteNoPermission) } } catch {
                folder = AgentOptions.usualCardFolder
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            let name = String(String(panel.title.map { "/:\\\n".contains($0) ? " " : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: " .")).prefix(60))
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd HH-mm-ss"
            try write(to: folder.appendingPathComponent("\(name.isEmpty ? "Chef" : name) \(format.string(from: Date())).png"))
            model.saved = folder == AgentOptions.usualCardFolder ? CalmWords.of("Saved in Pictures › Chef", CalmLook.isArabic) : L("Saved in ", "اتحفظت في ") + "“\(folder.lastPathComponent)”"
        } catch { model.saved = error.localizedDescription }
    }

    /// The panel as a picture, without its buttons.
    func write(to url: URL) throws {
        let renderer = ImageRenderer(content: AnswerPanelCard(model: model, isPicture: true).environment(\.colorScheme, CalmLook.isDark ? .dark : .light))
        renderer.scale = 2
        guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url)
    }

    private func make() -> NSPanel {
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 492, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.level = Self.level
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        (window.backgroundColor, window.isOpaque, window.hasShadow) = (.clear, false, false)
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.becomesKeyOnlyIfNeeded = true
        model.onKeep = { [weak self] in self?.keep() }
        model.onClose = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: AnswerPanelCard(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        window.contentView = host
        return window
    }
}

@MainActor
final class AnswerPanelModel: ObservableObject {
    @Published var panel: AnswerPanel?
    @Published var isArabic = false
    @Published var saved: String?
    @Published var isKept = false
    @Published var maxHeight: CGFloat = 800
    @Published var scale = 1.0
    var isHovered = false
    var onKeep: () -> Void = {}
    var onClose: () -> Void = {}
}

/// The card: title, up to three parts, and where the numbers are from.
struct AnswerPanelCard: View {
    @ObservedObject var model: AnswerPanelModel
    /// For the picture that is kept: all of it, without buttons.
    var isPicture = false
    @Environment(\.colorScheme) private var scheme
    @State private var height: CGFloat = 0

    private var ar: Bool { model.isArabic }
    /// Small, medium or large: everything in it grows together, and stays sharp.
    private var k: Double { isPicture ? 1 : model.scale }
    @AppStorage(CalmLook.Key.seeThrough, store: AgentOptions.store) private var seeThrough = "little"
    @AppStorage(CalmLook.Key.language, store: AgentOptions.store) private var language = "" // a change writes its words again
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var isSolid: Bool { isPicture || reduceTransparency || CalmGlass.cover(seeThrough, dark: scheme == .dark) == 1 }
    private var p: CalmPalette { CalmPalette(dark: scheme == .dark, aroundNotch: false) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
        Group {
            if isPicture { page } else {
                ScrollView { page.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 } }
                    .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: model.maxHeight).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 440 * k)
        .background {
            // As see-through as the bar. A shadow lies under the whole card, and would show through it.
            if isSolid { shape.fill(p.bar).shadow(color: .black.opacity(isPicture ? 0 : 0.32), radius: 16, y: 8) } else { CalmGlass(palette: p, dark: scheme == .dark, radius: 20 * k, isRoundAbove: true).clipShape(shape) }
        }
        .clipShape(shape.inset(by: isPicture ? 0 : -40))
        .overlay { shape.strokeBorder(p.line, lineWidth: 1).allowsHitTesting(false) }
        .padding(isPicture ? 0 : 26)
        .environment(\.layoutDirection, ar ? .rightToLeft : .leftToRight)
        .onHover { model.isHovered = $0 }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let panel = model.panel {
                HStack(alignment: .top, spacing: 4 * k) {
                    text(panel.title, 16, p.ink, bold: true).padding(.top, 3 * k)
                    if !isPicture {
                        AnswerButton(symbol: "square.and.arrow.down", name: CalmWords.of("Keep", CalmLook.isArabic), p: p, k: k) { model.onKeep() }
                        AnswerButton(symbol: "xmark", name: CalmWords.of("Close", CalmLook.isArabic), p: p, k: k) { model.onClose() }
                    }
                }
                if let about = panel.about { text(about, 12, p.soft).padding(.top, 3 * k) }
                ForEach(Array(panel.parts.enumerated()), id: \.offset) { _, part in
                    if let title = part.title, !title.isEmpty { text(panel.isResult ? shownName(title) : title, 12.5, p.soft).padding(.top, 12 * k).padding(.bottom, -4 * k) }
                    body(of: part).padding(.top, 12 * k)
                }
                if !panel.isResult || !panel.sources.isEmpty { sources(panel).padding(.top, 14 * k) }
                if let saved = model.saved, !isPicture { text(saved, 12, p.accent).padding(.top, 8 * k) }
            }
        }
        .foregroundStyle(p.ink)
        .padding(EdgeInsets(top: 16 * k, leading: 20 * k, bottom: 16 * k, trailing: 16 * k))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A text on its own side: Arabic from the right, English from the left, whatever the panel's language.
    private func text(_ text: String, _ size: CGFloat, _ colour: Color, bold: Bool = false) -> some View {
        Text(InArabic.sided(text, otherwise: ar))
            .font(.system(size: size * k, weight: bold ? .semibold : .regular)).foregroundStyle(colour).lineSpacing(3 * k)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Chef's green first, then his teammates' colours.
    private func colour(_ i: Int) -> Color { AnswerChart.colour(i, dark: scheme == .dark) }

    @ViewBuilder
    private func body(of part: AnswerPanel.Part) -> some View {
        switch part.kind {
        case .bars, .line, .pie: chart(part)
        case .table: table(part)
        case .cards: cards(part)
        case .list: items(part)
        case .note: note(part)
        case .steps: steps(part)
        case .drawing: drawing(part)
        case .text: VStack(alignment: .leading, spacing: 7 * k) { ForEach(Array(part.lines.enumerated()), id: \.offset) { _, line in text(line, 14, p.ink).textSelection(.enabled) } }
            .padding(.horizontal, 13 * k).padding(.vertical, 10 * k).background(box(p.fill))
        }
    }

    private func box(_ colour: Color) -> some View { RoundedRectangle(cornerRadius: 12 * k, style: .continuous).fill(colour) }

    /// What was found or done, each in a box of its own; the one he recommends stands out.
    private func items(_ part: AnswerPanel.Part) -> some View {
        VStack(alignment: .leading, spacing: 8 * k) {
            ForEach(Array(part.items.enumerated()), id: \.offset) { i, item in
                HStack(alignment: .top, spacing: 11 * k) {
                    VStack(alignment: .leading, spacing: 2 * k) {
                        if item.isBest { text("★ " + CalmWords.of("Best choice", CalmLook.isArabic), 11.5, p.accent, bold: true) }
                        text(item.title, 14, p.ink, bold: true)
                        if let detail = item.detail, !detail.isEmpty { text(detail, 13, p.soft) }
                        // A picture opens nothing.
                        if !isPicture, let url = item.url.flatMap(URL.init(string:)), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                            Link(CalmWords.of("Open", CalmLook.isArabic) + " ↗", destination: url).font(.system(size: 12.5 * k, weight: .semibold)).foregroundStyle(p.accent).padding(.top, 3 * k).help(url.host ?? "")
                        }
                    }
                    if let tag = item.tag, !tag.isEmpty {
                        Text(InArabic.sided(tag, otherwise: ar)).font(.system(size: 12.5 * k, weight: .semibold)).foregroundStyle(p.ink).lineLimit(1)
                            .padding(.horizontal, 9 * k).padding(.vertical, 3 * k).background(RoundedRectangle(cornerRadius: 9 * k, style: .continuous).fill(colour(i).opacity(0.2)))
                            .fixedSize() // at most 24 letters
                    }
                }
                .padding(.leading, 14 * k)
                .overlay(alignment: .leading) { Capsule().fill(colour(i)).frame(width: 3 * k) }
                .padding(.horizontal, 13 * k).padding(.vertical, 10 * k)
                .background(box(p.fill))
                .overlay { if item.isBest { RoundedRectangle(cornerRadius: 12 * k, style: .continuous).strokeBorder(p.accent, lineWidth: 1.5 * k) } }
            }
        }
    }

    /// The one sentence that has to stand out.
    private func note(_ part: AnswerPanel.Part) -> some View {
        let (sign, tint) = switch part.tone { case "good": ("checkmark.circle.fill", p.accent); case "warn": ("exclamationmark.triangle.fill", p.amber); default: ("info.circle.fill", colour(1)) }
        return HStack(alignment: .firstTextBaseline, spacing: 11 * k) {
            Image(systemName: sign).font(.system(size: 14 * k)).foregroundStyle(tint).accessibilityHidden(true)
            text(part.lines.joined(separator: " "), 14.5, p.ink, bold: part.tone == "good").textSelection(.enabled)
        }
        .padding(.horizontal, 13 * k).padding(.vertical, 10 * k).background(box(tint.opacity(0.15)))
    }

    private func unit(_ part: AnswerPanel.Part) -> String { part.unit.map { $0.isEmpty ? "" : $0 == "%" ? "%" : " \($0)" } ?? "" }

    private func chart(_ part: AnswerPanel.Part) -> some View {
        let names = part.kind == .pie ? zip(part.labels, part.series[0].values).map { "\($0)  \(AnswerChart.number($1 ?? 0))\(unit(part))" } : part.series.count > 1 ? part.series.map(\.name) : []
        return VStack(alignment: .leading, spacing: 8 * k) {
            AnswerChart(part: part, isTurned: ar, p: p, isStill: isPicture, k: k).frame(height: (part.kind == .pie ? 170 : 190) * k)
            if !names.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120 * k), alignment: .leading)], alignment: .leading, spacing: 4 * k) {
                    ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                        HStack(spacing: 6 * k) { Circle().fill(colour(i)).frame(width: 8 * k, height: 8 * k); Text(InArabic.sided(name, otherwise: ar)).font(.system(size: 12.5 * k)).foregroundStyle(p.soft).lineLimit(1) }
                    }
                }
            }
        }
    }

    private func table(_ part: AnswerPanel.Part) -> some View {
        // The names of the columns on a band of their own, and every second row a little lighter.
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(Array(([part.columns] + part.rows).enumerated()), id: \.offset) { i, row in
                GridRow { ForEach(Array(row.enumerated()), id: \.offset) { j, cell in text(cell, 13, p.ink, bold: i == 0 || j == 0).monospacedDigit().padding(.vertical, 7 * k).padding(.leading, 10 * k).padding(.trailing, 6 * k).frame(maxHeight: .infinity) } }
                    .background(i == 0 ? colour(0).opacity(0.16) : i % 2 == 0 ? p.fill : .clear)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 8 * k, style: .continuous))
    }

    private func cards(_ part: AnswerPanel.Part) -> some View {
        let small = part.cards.count == 3 || part.cards.count > 4
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8 * k, alignment: .top), count: part.cards.count == 1 ? 1 : small ? 3 : 2)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8 * k) {
            ForEach(Array(part.cards.enumerated()), id: \.offset) { i, card in
                VStack(alignment: .leading, spacing: 1) {
                    Capsule().fill(colour(i)).frame(width: 22 * k, height: 3 * k).padding(.bottom, 5 * k)
                    text(card.label, 12, p.soft)
                    text(card.value + unit(part), small ? 17 : 21, p.ink, bold: true)
                    if let note = card.note, !note.isEmpty { text(note, 12, p.soft) }
                }
                .padding(.horizontal, 12 * k).padding(.vertical, 9 * k)
                .background(RoundedRectangle(cornerRadius: 12 * k, style: .continuous).fill(p.fill))
            }
        }
    }

    private func steps(_ part: AnswerPanel.Part) -> some View {
        VStack(alignment: .leading, spacing: 10 * k) {
            ForEach(Array(part.steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .top, spacing: 11 * k) {
                    Text("\(i + 1)").font(.system(size: 12 * k, weight: .semibold)).foregroundStyle(i + 1 == part.at ? p.bar : p.soft).frame(width: 24 * k, height: 24 * k).background(Circle().fill(i + 1 == part.at ? p.accent : p.fill))
                    text(step, 14, p.ink, bold: i + 1 == part.at).padding(.top, 3 * k)
                }
            }
        }
    }

    /// A space of 100 by 60, always from the left.
    private func drawing(_ part: AnswerPanel.Part) -> some View {
        Canvas { c, size in
            let k = size.width / 100
            for s in part.shapes {
                let line = colour(s.color), isBox = s.kind == .box || s.kind == .circle
                let from = CGPoint(x: s.x * k, y: s.y * k), to = CGPoint(x: s.w * k, y: s.h * k)
                let box = CGRect(x: from.x, y: from.y, width: max(1, s.w) * k, height: max(1, s.h) * k)
                if isBox {
                    let shape = s.kind == .box ? Path(roundedRect: box, cornerRadius: 2 * k) : Path(ellipseIn: box)
                    c.fill(shape, with: .color(line.opacity(0.16)))
                    c.stroke(shape, with: .color(line), lineWidth: 0.5 * k)
                } else if s.kind != .text {
                    var path = Path()
                    path.move(to: from); path.addLine(to: to)
                    let angle = atan2(to.y - from.y, to.x - from.x)
                    if s.kind == .arrow { for turn in [2.6, -2.6] { path.move(to: to); path.addLine(to: CGPoint(x: to.x + 2.6 * k * cos(angle + turn), y: to.y + 2.6 * k * sin(angle + turn))) } }
                    c.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: 0.6 * k, lineCap: .round))
                }
                guard let words = s.text, !words.isEmpty else { continue }
                let label = c.resolve(Text(InArabic.sided(words)).font(.system(size: 3.3 * k)).foregroundStyle(p.ink))
                let room = label.measure(in: CGSize(width: isBox ? max(8 * k, box.width - 2 * k) : 40 * k, height: .infinity))
                let middle = isBox ? CGPoint(x: box.midX, y: box.midY) : s.kind == .text ? CGPoint(x: from.x + room.width / 2, y: from.y + room.height / 2) : CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2 - 3 * k)
                c.draw(label, in: CGRect(x: middle.x - room.width / 2, y: middle.y - room.height / 2, width: room.width, height: room.height))
            }
        }
        .aspectRatio(100 / 60, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel(part.shapes.compactMap(\.text).joined(separator: ", "))
    }

    /// Where the numbers are from, always.
    private func sources(_ panel: AnswerPanel) -> some View {
        var words = AttributedString(ar ? "\u{200F}" : "")
        if !panel.sources.isEmpty { words += AttributedString(CalmWords.of(panel.isResult ? "Links" : "Source", CalmLook.isArabic) + ": ") }
        for (i, source) in panel.sources.enumerated() {
            if i > 0 { words += AttributedString(ar ? "، " : ", ") }
            var name = AttributedString(source.text)
            if let url = source.url.flatMap(URL.init(string:)), ["http", "https"].contains(url.scheme?.lowercased() ?? "") { name.link = url; name.foregroundColor = p.accent }
            words += name
        }
        if panel.computed { words += AttributedString((panel.sources.isEmpty ? "" : "  ·  ") + CalmWords.of("Worked out here", CalmLook.isArabic)) }
        return VStack(alignment: .leading, spacing: 2) {
            if words.characters.contains(where: \.isLetter) { Text(words).font(.system(size: 12 * k)).foregroundStyle(p.soft).tint(p.accent).fixedSize(horizontal: false, vertical: true) }
            if panel.fromPicture { text(CalmWords.of("Read from a picture of the screen, so please check", CalmLook.isArabic), 12, p.amber) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnswerButton: View {
    let symbol, name: String
    let p: CalmPalette
    let k: Double
    let action: () -> Void
    @State private var isOver = false
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12.5 * k, weight: .medium)).foregroundStyle(p.soft).frame(width: 28 * k, height: 28 * k).background(Circle().fill(isOver ? p.fill : .clear)).contentShape(Circle()) }
            .buttonStyle(.plain).onHover { isOver = $0 }.help(name).accessibilityLabel(name)
    }
}

/// Bars, a line or a ring of shares. In Arabic it starts on the right.
struct AnswerChart: View {
    let part: AnswerPanel.Part
    let isTurned: Bool
    let p: CalmPalette
    var isStill = false
    var k = 1.0
    @State private var grown = 0.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func colour(_ i: Int, dark: Bool) -> Color { Color(nsColor: CalmLook.accent(hue: [AgentSkin.chefHue, 212, 34, 330, 268, 12, 180, 60][abs(i) % 8], dark: dark)) }
    static func number(_ v: Double) -> String { abs(v) >= 1e6 ? AnswerPanel.shown(v / 1e6) + "M" : AnswerPanel.shown(v) }

    var body: some View {
        AnswerChartShape(part: part, isTurned: isTurned, p: p, dark: scheme == .dark, grown: isStill || reduceMotion ? 1 : grown, k: k)
            .environment(\.layoutDirection, .leftToRight)
            .onAppear { withAnimation(.easeOut(duration: 0.7)) { grown = 1 } }
            .accessibilityElement()
            .accessibilityLabel(part.labels.enumerated().map { i, label in "\(label) " + part.series.map { Self.number($0.values[i] ?? 0) }.joined(separator: " / ") }.joined(separator: ", "))
    }
}

private struct AnswerChartShape: View, Animatable {
    let part: AnswerPanel.Part
    let isTurned: Bool
    let p: CalmPalette
    let dark: Bool
    var grown: Double
    var k = 1.0
    var animatableData: Double { get { grown } set { grown = newValue } }

    /// Drawn in the card's own measure, and as large as the card is shown.
    var body: some View {
        Canvas { c, size in
            var c = c
            c.scaleBy(x: k, y: k)
            let size = CGSize(width: size.width / k, height: size.height / k)
            if part.kind == .pie { ring(c, size) } else { bars(c, size) }
        }
    }

    private func words(_ c: GraphicsContext, _ text: String, _ size: CGFloat, _ colour: Color, at point: CGPoint, room: CGFloat = 0, anchor: UnitPoint = .top) {
        var text = text
        func made() -> GraphicsContext.ResolvedText { c.resolve(Text(InArabic.sided(text)).font(.system(size: size)).foregroundStyle(colour)) }
        var label = made()
        while room > 0, text.count > 2, label.measure(in: CGSize(width: 1000, height: 100)).width > room { text = String(text.dropLast(text.hasSuffix("…") ? 2 : 1)) + "…"; label = made() }
        c.draw(label, at: point, anchor: anchor)
    }

    private func bars(_ c: GraphicsContext, _ size: CGSize) {
        let above = 20.0, below = 22.0, high = size.height - above - below, wide = size.width
        let all = part.series.flatMap(\.values).compactMap { $0 }
        guard let most = all.max(), let least = all.min() else { return }
        var top = max(0, most), bottom = min(0, least)
        // A line may start above zero when all of it is far away from there; bars never do.
        if part.kind == .line, least > 0, most < least * 1.6 { bottom = least - (most - least) * 0.25 }
        if top - bottom < 1e-9 { top = bottom + 1 }
        let count = part.labels.count, slot = wide / Double(count)
        func y(_ v: Double) -> Double { above + high * (1 - (v - bottom) / (top - bottom)) }
        func x(_ i: Int) -> Double { isTurned ? wide - slot * (Double(i) + 0.5) : slot * (Double(i) + 0.5) }
        for level in [0, 0.5, 1.0] { let at = (above + high * level).rounded() + 0.5; c.stroke(Path { $0.move(to: CGPoint(x: 0, y: at)); $0.addLine(to: CGPoint(x: wide, y: at)) }, with: .color(p.line)) }
        // The numbers themselves stand on the chart when there is room; otherwise only the highest one.
        let showsAll = count * part.series.count <= 8, every = max(1, Int((Double(count) * 46 / max(1, wide)).rounded(.up)))
        for i in stride(from: 0, to: count, by: every) { words(c, part.labels[i], 11.5, p.soft, at: CGPoint(x: x(i), y: size.height - below + 5), room: slot * Double(every) - 4) }
        let room = min(slot * 0.68, 64), each = room / Double(part.series.count)
        for (s, series) in part.series.enumerated() {
            let colour = AnswerChart.colour(s, dark: dark)
            func middle(_ i: Int) -> Double { part.kind == .line ? x(i) : x(i) - room / 2 + (Double(isTurned ? part.series.count - 1 - s : s) + 0.5) * each }
            if part.kind == .line {
                var path = Path(), isOpen = false
                for i in 0..<count { if let v = series.values[i] { let at = CGPoint(x: x(i), y: y(v)); if isOpen { path.addLine(to: at) } else { path.move(to: at); isOpen = true } } else { isOpen = false } }
                var shown = c
                shown.clip(to: Path(CGRect(x: isTurned ? wide * (1 - grown) : 0, y: 0, width: wide * grown, height: size.height)))
                shown.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                if count <= 14 { for i in 0..<count { if let v = series.values[i] { let dot = Path(ellipseIn: CGRect(x: x(i) - 3, y: y(v) - 3, width: 6, height: 6)); shown.fill(dot, with: .color(p.bar)); shown.stroke(dot, with: .color(colour), lineWidth: 2) } } }
            } else {
                for i in 0..<count { if let v = series.values[i] {
                    let from = y(0), to = y(v * grown), bar = CGRect(x: middle(i) - each / 2 + 1, y: min(from, to), width: max(1, each - 2), height: max(1, abs(from - to)))
                    c.fill(Path(roundedRect: bar, cornerRadius: min(4, bar.width / 2)), with: .color(colour))
                } }
            }
            guard grown > 0.98 else { continue }
            for i in 0..<count { if let v = series.values[i], showsAll || part.series.count == 1 && v == most && i == series.values.firstIndex(of: v) {
                words(c, AnswerChart.number(v) + (part.unit == "%" ? "%" : ""), 11.5, p.ink, at: CGPoint(x: middle(i), y: v < 0 ? y(v) + 2 : y(v) - (part.kind == .line ? 21 : 17)))
            } }
        }
        if let unit = part.unit, !unit.isEmpty, unit != "%" { words(c, unit, 11, p.soft, at: CGPoint(x: isTurned ? wide : 0, y: -1), anchor: isTurned ? .topTrailing : .topLeading) }
    }

    private func ring(_ c: GraphicsContext, _ size: CGSize) {
        let values = part.series[0].values.map { $0 ?? 0 }, sum = values.reduce(0, +)
        let radius = size.height / 2 - 12, middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let gap = values.filter { $0 > 0 }.count > 1 ? 0.025 : 0
        var from = -Double.pi / 2
        for (i, v) in values.enumerated() where sum > 0 {
            let turn = v / sum * .pi * 2 * grown
            defer { from += turn }
            guard turn > gap else { continue }
            let path = Path { path in
                for step in 0...60 {
                    let a = from + gap / 2 + (turn - gap) * Double(step) / 60
                    let at = CGPoint(x: middle.x + radius * cos(a) * (isTurned ? -1 : 1), y: middle.y + radius * sin(a))
                    if step == 0 { path.move(to: at) } else { path.addLine(to: at) }
                }
            }
            c.stroke(path, with: .color(AnswerChart.colour(i, dark: dark)), lineWidth: 20)
        }
        let unit = part.unit ?? "", hasUnit = !unit.isEmpty && unit != "%"
        words(c, AnswerChart.number(sum) + (unit == "%" ? "%" : ""), 19, p.ink, at: CGPoint(x: middle.x, y: middle.y - (hasUnit ? 6 : 0)), anchor: .center)
        if hasUnit { words(c, unit, 11.5, p.soft, at: CGPoint(x: middle.x, y: middle.y + 8)) }
    }
}
