import AppKit
import SwiftUI

// The Settings window: Chef and the pages on the left, the cards of a page on the right.

/// Cards come in one after another: each one waits a little longer than the one before.
@MainActor
enum SettingsStagger {
    static var next: Double = 0
    static func reset() { next = 0 }
    static func take() -> Double { defer { next += 0.06 }; return next }
}

/// A card with a title, the settings and an optional note. It shadows SwiftUI's `Section` inside this app, so every
/// settings group became a card without rewriting each one.
struct Section<Content: View, Header: View, Footer: View>: View {
    let content: Content
    let header: Header
    let footer: Footer
    @State private var shown = false
    @Environment(\.skin) private var skin

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
                .font(.system(size: 13, weight: .semibold, design: skin.design))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
            VStack(alignment: .leading, spacing: 17) {
                content
                footer
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()
        }
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : skin.isCalm ? 8 : 34)
        .rotation3DEffect(.degrees(shown || skin.isCalm ? 0 : -14), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.5)
        .onAppear {
            let delay = SettingsStagger.take()
            withAnimation(skin.isCalm ? .easeOut(duration: 0.28).delay(delay / 2) : .spring(response: 0.55, dampingFraction: 0.78).delay(delay)) { shown = true }
        }
    }
}

extension Section where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension Section where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
    }
}

extension Section where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
    }
}

/// The agent's face (or a plain dot when there is none).
struct SettingsFace: View {
    var size: CGFloat

    var body: some View {
        if let skin = AgentIdentity.skin {
            Image(decorative: skin, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Circle().fill(Color.white).frame(width: size * 0.6, height: size * 0.6)
        }
    }
}

/// The left side: Chef, the pages, and what still needs the user.
struct SettingsSidebar: View {
    @Binding var tab: SettingsTab
    let mood: ChefMood
    let onDone: () -> Void
    @Namespace private var pill
    @State private var hovered: SettingsTab?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 14) {
                Figure(size: 46, mood: mood)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Chef Driver", "شيف درايفر")).font(skin.isCalm ? .system(size: 16, weight: .semibold) : Look.title(17))
                    Text(L("Settings", "الإعدادات")).font(.system(size: 12, weight: .medium, design: skin.design)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 44)
            .padding(.bottom, 26)

            ForEach(SettingsTab.allCases) { item in
                Button {
                    guard item != tab else { return }
                    SettingsStagger.reset()
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { tab = item }
                } label: { row(item) }
                    .buttonStyle(.plain)
                    .onHover { inside in withAnimation(.easeOut(duration: 0.14)) { hovered = inside ? item : hovered == item ? nil : hovered } }
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
            Spacer()
            HStack {
                Text(L("Saved as you go", "بيتحفظ لوحده")).font(.system(size: 11, weight: .medium, design: skin.design)).foregroundStyle(.tertiary)
                Spacer()
                Button(L("Done", "تمام"), action: onDone)
                    .buttonStyle(GlowButtonStyle(filled: false))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 6)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 16)
        .frame(width: 236)
        .frame(maxHeight: .infinity)
        .background {
            Rectangle().fill(skin.calm?.bar ?? (scheme == .dark ? Color.black.opacity(0.26) : Color.white.opacity(0.42)))
                .overlay(alignment: .trailing) { Rectangle().fill(skin.calm?.line ?? Color.primary.opacity(0.07)).frame(width: 1) }
                .ignoresSafeArea()
        }
    }

    private func row(_ item: SettingsTab) -> some View {
        let isOn = tab == item
        return HStack(spacing: 12) {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .symbolEffect(.bounce, value: isOn && !skin.isCalm)
                .foregroundStyle(isOn ? AnyShapeStyle(skin.isCalm ? skin.accentWords : .black.opacity(0.8)) : AnyShapeStyle(.secondary))
                .frame(width: 30, height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(skin.isCalm ? AnyShapeStyle(.clear) : isOn ? skin.accent(.topLeading, .bottomTrailing) : AnyShapeStyle(Color.primary.opacity(0.07)))
                        .shadow(color: isOn ? skin.glow(0.5) : .clear, radius: 9)
                }
            Text(item.title)
                .font(.system(size: 14, weight: isOn ? .semibold : .medium, design: skin.design))
                .foregroundStyle(isOn ? .primary : .secondary)
            Spacer()
        }
        .padding(7)
        .background {
            if isOn, let calm = skin.calm {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(calm.fill).matchedGeometryEffect(id: "pill", in: pill)
            } else if isOn {
                Color.clear.glass(14).matchedGeometryEffect(id: "pill", in: pill)
            } else if hovered == item {
                RoundedRectangle(cornerRadius: skin.isCalm ? 10 : 14, style: .continuous).fill(Color.primary.opacity(0.05))
            }
        }
        .contentShape(Rectangle())
    }
}

/// The top of a page: its name and a small living scene about it.
struct SettingsPageTitle: View {
    let tab: SettingsTab
    let shortcut: String
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tab.title).font(skin.title(38)).tracking(skin.isCalm ? -0.3 : -0.8)
                Text(tab.tagline)
                    .font(.system(size: 14.5, weight: .medium, design: skin.design))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 10)
            scene.frame(height: 92)
        }
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var scene: some View {
        switch tab {
        case .general: Keycaps(shortcut: shortcut, size: 40)
        case .agents: AgentsTalking()
        case .look: Figure(size: 84, mood: .proud).padding(.trailing, 12)
        case .voice: Speaking().padding(.trailing, 10)
        case .behavior, .hands, .routines, .connections, .permissions:
            Image(systemName: tab.symbol)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(skin.accent(.top, .bottom))
                .symbolEffect(.pulse, isActive: !skin.isCalm)
                .frame(width: 84, height: 84)
                .glass(26)
                .tilts(16)
                .shadow(color: skin.glow(0.25), radius: 22)
        }
    }
}

/// Three agents in conversation: whoever talks is looked at by the others.
struct AgentsTalking: View {
    @State private var speaker = 0
    @Environment(\.skin) private var skin
    private let hues: [Double] = [272, AgentSkin.chefHue, 30]

    var body: some View {
        HStack(spacing: 34) {
            ForEach(0..<3, id: \.self) { i in
                Figure(size: 44, hue: hues[i], mood: i == speaker ? .talking : .happy,
                           gaze: CGVector(dx: i == speaker ? (i == 0 ? 0.9 : i == 2 ? -0.9 : 0) : Double((speaker - i).signum()) * 0.9, dy: 0))
                    // A ring has no face: the one who talks is the clear one.
                    .opacity(skin.isCalm && i != speaker ? 0.5 : 1)
                    .offset(y: i == speaker ? (skin.isCalm ? -3 : -7) : 0)
                    .animation(.spring(response: 0.35, dampingFraction: 0.5), value: speaker)
            }
        }
        .padding(.horizontal, 26)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.8))
                speaker = (speaker + [1, 2].randomElement()!) % 3
            }
        }
        .accessibilityHidden(true)
    }
}

extension SettingsTab {
    var tagline: String {
        switch self {
        case .general: return L("Which brain to use, and how to wake it up", "يفكّر بإيه، وتنادي عليه إزاي")
        case .look: return L("Two looks, one Chef", "شكلين، وشيف واحد")
        case .behavior: return L("How fast, how careful and how polite", "سرعته وحرصه وذوقه")
        case .hands: return L("Your hand in front of the camera, in place of the mouse", "إيدك قدام الكاميرا بدل الماوس")
        case .routines: return L("Jobs he does again when you say their name", "شغل بيكرره لما تقول اسمه")
        case .agents: return L("How your agents look and work together", "شكل الوكلاء، وشغلهم مع بعض")
        case .voice: return L("Talk to it, and let it talk back", "كلّمه، وخلّيه يرد عليك")
        case .connections: return L("Let other apps send it work", "خلّي برامج تانية تبعت له شغل")
        case .permissions: return L("What macOS lets it see and touch", "اللي الماك بيسمح له يشوفه ويلمسه")
        }
    }

    /// Chef's face while the page is open.
    var mood: ChefMood {
        switch self {
        case .general: return .happy
        case .look: return .proud
        case .behavior, .routines: return .focused
        case .hands: return .happy
        case .agents: return .proud
        case .voice: return .talking
        case .connections: return .thinking
        case .permissions: return .asking
        }
    }
}

/// The menu bar icon: the agent's guitar-pick body with eyes and a smile cut out, so it follows light and dark.
/// While a task runs the eyes squint and speed lines trail behind it.
enum MascotIcon {
    static func image(busy: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            let body = NSBezierPath()
            let a = NSPoint(x: 5.5, y: 14.5), b = NSPoint(x: 18.5, y: 14.5), c = NSPoint(x: 12, y: 2.5)
            body.move(to: a); body.line(to: b); body.line(to: c); body.close()
            body.lineJoinStyle = .round
            body.lineWidth = 3.6
            NSColor.black.setFill(); NSColor.black.setStroke()
            body.fill(); body.stroke()
            if busy {
                for (i, y) in [13.0, 9.5, 6.0].enumerated() {
                    let line = NSBezierPath()
                    line.move(to: NSPoint(x: 0.8 + Double(i), y: y))
                    line.line(to: NSPoint(x: 4.2 + Double(i) * 0.6, y: y))
                    line.lineWidth = 1.4
                    line.lineCapStyle = .round
                    line.stroke()
                }
            }
            NSGraphicsContext.current?.compositingOperation = .clear
            if busy {
                for x in [9.2, 14.8] {
                    let eye = NSBezierPath()
                    eye.move(to: NSPoint(x: x - 1.3, y: 10.4)); eye.line(to: NSPoint(x: x + 1.3, y: 10.4))
                    eye.lineWidth = 1.5; eye.lineCapStyle = .round; eye.stroke()
                }
            } else {
                for x in [9.2, 14.8] {
                    NSBezierPath(ovalIn: NSRect(x: x - 1.1, y: 9.2, width: 2.2, height: 2.8)).fill()
                }
            }
            let smile = NSBezierPath()
            smile.appendArc(withCenter: NSPoint(x: 12, y: 9.2), radius: 2.1, startAngle: 215, endAngle: 325)
            smile.lineWidth = 1.3; smile.lineCapStyle = .round
            smile.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
