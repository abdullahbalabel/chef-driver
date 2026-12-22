import AppKit
import SwiftUI

// The Settings window: Chef and the pages on the left, glass cards over moving light on the right.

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

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
                .font(.system(size: 13, weight: .semibold, design: .rounded))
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
        .offset(y: shown ? 0 : 34)
        .rotation3DEffect(.degrees(shown ? 0 : -14), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.5)
        .onAppear {
            let delay = SettingsStagger.take()
            withAnimation(.spring(response: 0.55, dampingFraction: 0.78).delay(delay)) { shown = true }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 14) {
                ChefFigure(size: 46, mood: mood)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Chef Driver").font(Look.title(17))
                    Text("Settings").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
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
                Text("Saved as you go").font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.tertiary)
                Spacer()
                Button("Done", action: onDone)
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
            Rectangle().fill(scheme == .dark ? Color.black.opacity(0.26) : Color.white.opacity(0.42))
                .overlay(alignment: .trailing) { Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1) }
                .ignoresSafeArea()
        }
    }

    private func row(_ item: SettingsTab) -> some View {
        let isOn = tab == item
        return HStack(spacing: 12) {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .symbolEffect(.bounce, value: isOn)
                .foregroundStyle(isOn ? AnyShapeStyle(Color.black.opacity(0.8)) : AnyShapeStyle(.secondary))
                .frame(width: 30, height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isOn ? AnyShapeStyle(LinearGradient(colors: [Look.lime, Look.mint], startPoint: .topLeading, endPoint: .bottomTrailing))
                              : AnyShapeStyle(Color.primary.opacity(0.07)))
                        .shadow(color: isOn ? Look.lime.opacity(0.5) : .clear, radius: 9)
                }
            Text(item.title)
                .font(.system(size: 14, weight: isOn ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isOn ? .primary : .secondary)
            Spacer()
        }
        .padding(7)
        .background {
            if isOn {
                Color.clear.glass(14).matchedGeometryEffect(id: "pill", in: pill)
            } else if hovered == item {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05))
            }
        }
        .contentShape(Rectangle())
    }
}

/// The top of a page: its name and a small living scene about it.
struct SettingsPageTitle: View {
    let tab: SettingsTab
    let shortcut: String

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tab.title).font(Look.title(38)).tracking(-0.8)
                Text(tab.tagline)
                    .font(.system(size: 14.5, weight: .medium, design: .rounded))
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
        case .look: ChefFigure(size: 84, mood: .proud).padding(.trailing, 12)
        case .voice: VoiceBars().padding(.trailing, 10)
        case .behavior, .routines, .connections, .permissions:
            Image(systemName: tab.symbol)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [Look.lime, Look.mint], startPoint: .top, endPoint: .bottom))
                .symbolEffect(.pulse)
                .frame(width: 84, height: 84)
                .glass(26)
                .tilts(16)
                .shadow(color: Look.lime.opacity(0.25), radius: 22)
        }
    }
}

/// Three agents in conversation: whoever talks is looked at by the others.
struct AgentsTalking: View {
    @State private var speaker = 0
    private let hues: [Double] = [272, AgentSkin.chefHue, 30]

    var body: some View {
        HStack(spacing: 34) {
            ForEach(0..<3, id: \.self) { i in
                ChefFigure(size: 44, hue: hues[i], mood: i == speaker ? .talking : .happy,
                           gaze: CGVector(dx: i == speaker ? (i == 0 ? 0.9 : i == 2 ? -0.9 : 0) : Double((speaker - i).signum()) * 0.9, dy: 0))
                    .offset(y: i == speaker ? -7 : 0)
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
        case .general: return "Which brain to use, and how to wake it up"
        case .look: return "Two looks, one Chef"
        case .behavior: return "How fast, how careful and how polite"
        case .routines: return "Jobs he does again when you say their name"
        case .agents: return "How your agents look and work together"
        case .voice: return "Talk to it, and let it talk back"
        case .connections: return "Let other apps send it work"
        case .permissions: return "What macOS lets it see and touch"
        }
    }

    /// Chef's face while the page is open.
    var mood: ChefMood {
        switch self {
        case .general: return .happy
        case .look: return .proud
        case .behavior, .routines: return .focused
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
