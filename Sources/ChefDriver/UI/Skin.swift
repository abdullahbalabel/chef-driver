import AppKit
import Combine
import SwiftUI

/// What Setup and Settings wear: moving light, glass and Chef's green, or the calm look, dark or light. Every part asks for
/// its colours here, so a look that is chosen while a window is open shows at once and nothing on the page is lost.
/// Another look is one more `Skin`.
struct Skin: Equatable {
    /// The calm colours; nil in the first look.
    let calm: CalmPalette?
    let isDark: Bool
    /// How agents look in the calm look: "ring", "arrow" or "chef".
    let form: String

    static let classic = Skin(calm: nil, isDark: true, form: "")
    static func calm(dark: Bool, form: String) -> Skin { Skin(calm: CalmPalette(dark: dark, aroundNotch: false), isDark: dark, form: form) }

    static func == (a: Skin, b: Skin) -> Bool { a.isCalm == b.isCalm && a.isDark == b.isDark && a.form == b.form }
    var isCalm: Bool { calm != nil }

    // The numbers are how bright white is on the moving light; the calm look has fewer steps.

    func ink(_ opacity: Double = 1) -> Color { calm.map { opacity >= 0.78 ? $0.ink : $0.soft } ?? .white.opacity(opacity) }
    func line(_ opacity: Double) -> Color { calm?.line ?? .white.opacity(opacity) }
    func fill(_ opacity: Double) -> Color { calm.map { opacity >= 0.13 ? $0.track : $0.fill } ?? .primary.opacity(opacity) }
    var colour: Color { calm?.accent ?? Look.lime }
    func accent(_ from: UnitPoint = .leading, _ to: UnitPoint = .trailing) -> AnyShapeStyle {
        calm.map { AnyShapeStyle($0.accent) } ?? AnyShapeStyle(LinearGradient(colors: [Look.lime, Look.mint], startPoint: from, endPoint: to))
    }
    /// Black or white on the accent.
    func onAccent(_ opacity: Double) -> Color { calm?.bar ?? .black.opacity(opacity) }
    /// For words and small signs in the accent: dark enough to read on white.
    var accentWords: Color { isCalm && !isDark ? Self.deepGreen : colour }
    static let deepGreen = Color(.sRGB, red: 0x1F / 255, green: 0x70 / 255, blue: 0x48 / 255)
    var link: Color { isCalm ? accentWords : .accentColor }
    var tint: Color { calm?.accent ?? Look.mint }
    var warning: Color { calm?.amber ?? .orange }
    // For small words. In the first look the Mac's own colours.
    var warningWords: Color { !isCalm ? .orange : isDark ? warning : Self.rgb(0x8A, 0x57, 0x10) }
    var badWords: Color { !isCalm ? .red : isDark ? Self.rgb(0xF0, 0xA0, 0x9A) : Self.rgb(0xB3, 0x26, 0x1E) }
    var goodWords: Color { isCalm ? accentWords : .green }
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255) }
    /// Behind everything; nil where the lights are.
    var ground: Color? { isCalm ? Self.ground(dark: isDark) : nil }
    static func ground(dark: Bool) -> Color { dark ? Color(.sRGB, red: 0x10 / 255, green: 0x12 / 255, blue: 0x14 / 255) : Color(.sRGB, red: 0xF2 / 255, green: 0xF3 / 255, blue: 0xF1 / 255) }
    /// Light around something; the calm look has none.
    func glow(_ opacity: Double) -> Color { isCalm ? .clear : Look.lime.opacity(opacity) }

    var design: Font.Design { isCalm ? .default : .rounded }
    /// The name of a page: large and bold, or smaller and quieter.
    func title(_ size: CGFloat) -> Font { isCalm ? .system(size: (size * 0.74).rounded(), weight: .semibold) : Look.title(size) }
    func radius(_ classic: CGFloat) -> CGFloat { isCalm ? (classic * 0.64).rounded() : classic }
}

private struct SkinKey: EnvironmentKey { static let defaultValue = Skin.classic }
extension EnvironmentValues { var skin: Skin { get { self[SkinKey.self] } set { self[SkinKey.self] = newValue } } }

/// Tells the windows when the Mac turns dark or light, or a picture asks for another look.
@MainActor
final class LookWatch: ObservableObject {
    static let shared = LookWatch()
    @Published private(set) var isDark: Bool
    private var watching: AnyCancellable?

    private init() {
        let app = NSApplication.shared
        isDark = app.effectiveAppearance.uiIsDark
        watching = app.publisher(for: \.effectiveAppearance).map(\.uiIsDark).removeDuplicates()
            .sink { [weak self] dark in MainActor.assumeIsolated { if self?.isDark != dark { self?.isDark = dark } } }
    }
}

/// A window's content in the look the user chose. The content keeps its place and state when that changes.
struct Dressed<Content: View>: View {
    /// The first look of Setup is always dark; that of Settings follows the Mac.
    private let isDarkInClassic: Bool
    private let content: Content
    @AppStorage(CalmLook.Key.style, store: AgentOptions.store) private var style = "classic"
    @AppStorage(CalmLook.Key.tone, store: AgentOptions.store) private var tone = "system"
    @AppStorage(CalmLook.Key.form, store: AgentOptions.store) private var form = "ring"
    @AppStorage(CalmLook.Key.language, store: AgentOptions.store) private var language = ""
    @ObservedObject private var watch = LookWatch.shared

    init(isDarkInClassic: Bool = false, @ViewBuilder content: () -> Content) {
        self.isDarkInClassic = isDarkInClassic
        self.content = content()
    }

    var body: some View {
        let _ = (style, tone, form, language) // a change of any of them comes here; `CalmLook` knows what counts
        let isCalm = CalmLook.isOn
        let isDark = isCalm ? CalmLook.appearance?.uiIsDark ?? watch.isDark : isDarkInClassic || watch.isDark
        let skin = isCalm ? Skin.calm(dark: isDark, form: CalmLook.form) : Skin.classic
        let first = skin.calm.map { AnyShapeStyle($0.ink) } ?? AnyShapeStyle(HierarchicalShapeStyle.primary)
        let second = skin.calm.map { AnyShapeStyle($0.soft) } ?? AnyShapeStyle(HierarchicalShapeStyle.secondary)
        let third = skin.calm.map { AnyShapeStyle($0.soft) } ?? AnyShapeStyle(HierarchicalShapeStyle.tertiary)
        content
            // Another language: every word on the page is written again. The page itself is kept outside of it (`Place`).
            .id(CalmLook.isArabic)
            .environment(\.layoutDirection, CalmLook.isArabic ? .rightToLeft : .leftToRight)
            .foregroundStyle(first, second, third)
            .tint(skin.tint)
            .environment(\.skin, skin)
            .environment(\.colorScheme, isDark ? .dark : .light)
            // Text cursors and menus belong to AppKit, which asks the window.
            .background(WindowTone(name: isCalm ? CalmLook.appearance?.name : isDarkInClassic ? .darkAqua : nil))
    }
}

/// Which page of a window is open: it outlives a change of the language.
@MainActor
final class Place<Page>: ObservableObject {
    @Published var page: Page
    init(_ page: Page) { self.page = page }
}

/// Makes the window around it dark or light, or as the Mac is (nil).
private struct WindowTone: NSViewRepresentable {
    let name: NSAppearance.Name?
    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ view: Holder, context: Context) { view.name = name; view.putSoon() }

    final class Holder: NSView {
        var name: NSAppearance.Name?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); putSoon() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        /// Not while SwiftUI is in the middle of its own work.
        func putSoon() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.appearance?.name != self.name else { return }
                window.appearance = self.name.flatMap { NSAppearance(named: $0) }
            }
        }
    }
}

/// Behind a page: slow northern lights, or nothing but the calm ground.
struct Backdrop: View {
    var phase = 0.0
    var strength = 1.0
    @Environment(\.skin) private var skin

    var body: some View {
        if let ground = skin.ground { ground.ignoresSafeArea() } else { Aurora(phase: phase, strength: strength) }
    }
}

/// An agent alive inside a window: Chef himself, or the ring or arrow the user chose for the calm look.
struct Figure: View {
    let size: CGFloat
    var still = false
    var hue: Double?
    var mood: ChefMood?
    var gaze: CGVector?
    @Environment(\.skin) private var skin

    var body: some View {
        if skin.isCalm, skin.form != "chef" {
            CalmFigure(form: skin.form, colour: Color(nsColor: CalmLook.accent(hue: hue ?? AgentSkin.chefHue, dark: skin.isDark)), side: size * (size > 100 ? 0.56 : 0.72), still: still)
                .frame(width: size, height: size)
        } else {
            ChefFigure(size: skin.isCalm ? size * 0.76 : size, still: still, hue: hue, mood: mood, gaze: gaze).frame(width: size, height: size)
                .id(skin.isCalm) // he is drawn for one size
        }
    }
}

/// The ring or the arrow of the calm look, large, and going round slowly.
private struct CalmFigure: View {
    let form: String
    let colour: Color
    let side: CGFloat
    let still: Bool
    @Environment(\.skin) private var skin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var active

    var body: some View {
        let unit = side / 24, isLarge = side > 60
        // A thick line looks heavy when it is large.
        let line = unit * (isLarge ? 1.3 : 2)
        ZStack {
            if isLarge {
                Circle().fill(RadialGradient(colors: [colour.opacity(skin.isDark ? 0.22 : 0.16), colour.opacity(0)], center: .center, startRadius: 0, endRadius: side * 1.2))
                    .frame(width: side * 2.4, height: side * 2.4)
            }
            if form == "arrow" {
                ArrowShape().fill(colour).frame(width: side, height: side)
            } else {
                Circle().fill(skin.calm?.bar ?? .clear)
                Circle().inset(by: unit * 2).stroke(skin.calm?.track ?? .clear, lineWidth: line)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still || reduceMotion || active == .inactive)) { context in
                    Circle().inset(by: unit * 2).trim(from: 0, to: 0.32).stroke(colour, style: StrokeStyle(lineWidth: line + unit * 0.2, lineCap: .round))
                        .rotationEffect(.degrees(still || reduceMotion ? -90 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 7) / 7 * 360 - 90))
                }
                Circle().fill(colour).frame(width: unit * 6.4, height: unit * 6.4)
            }
        }
        .frame(width: side, height: side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The pointer of the calm look, drawn in a square of 24.
private struct ArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + (x + 1.6) * unit, y: rect.minY + (y + 1) * unit) }
        var path = Path()
        path.move(to: at(3, 2.6))
        path.addLine(to: at(18.2, 9.4))
        path.addCurve(to: at(18.1, 11.6), control1: at(19.2, 9.9), control2: at(19.1, 11.3))
        path.addLine(to: at(12.1, 13.4))
        path.addLine(to: at(9.2, 19.1))
        path.addCurve(to: at(7, 18.9), control1: at(8.7, 20.1), control2: at(7.3, 19.9))
        path.addLine(to: at(1.7, 4))
        path.addCurve(to: at(3, 2.6), control1: at(1.5, 3.1), control2: at(2.2, 2.3))
        path.closeSubpath()
        return path
    }
}

/// As if somebody speaks: many bright bars, or one quiet line.
struct Speaking: View {
    var bars = 21
    var height: CGFloat = 54
    @Environment(\.skin) private var skin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var active

    var body: some View {
        if let calm = skin.calm {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || active == .inactive)) { context in
                let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000)
                Canvas { canvas, size in
                    var path = Path()
                    for x in stride(from: 0.0, through: Double(size.width), by: 2.5) {
                        let reach = pow(max(0, sin(.pi * x / Double(size.width))), 1.6) * 12
                        let y = Double(size.height) / 2 + reach * (sin(x * 0.16 + t * 5.2) * 0.6 + sin(x * 0.27 - t * 7.1) * 0.4)
                        if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    canvas.stroke(path, with: .color(calm.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: CGFloat(bars) * 8, height: height)
            .accessibilityHidden(true)
        } else {
            VoiceBars(bars: bars, height: height)
        }
    }
}

/// The Mac's own buttons, as Setup has them in the first look, or the quiet ones of the calm look.
struct CalmOnlyButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: PrimitiveButtonStyleConfiguration
        @Environment(\.skin) private var skin
        var body: some View {
            if skin.isCalm { Button(configuration).buttonStyle(GlowButtonStyle(filled: false)) } else { Button(configuration).buttonStyle(.automatic) }
        }
    }
}

/// A button that is only words: the Mac's own link, or the calm accent.
struct LinkButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        if skin.isCalm { Button(title, action: action).buttonStyle(.plain).foregroundStyle(skin.link) } else { Button(title, action: action).buttonStyle(.link).foregroundStyle(Color(nsColor: .linkColor)) }
    }
}
