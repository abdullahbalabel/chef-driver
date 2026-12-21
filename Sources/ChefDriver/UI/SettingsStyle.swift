import AppKit
import SwiftUI

// The playful look of the Settings window: a sidebar with the agent, sticker cards with a hard shadow that spring in
// one after another, and a switch whose knob is the agent's own face.

/// Cards come in one after another: each one waits a little longer than the one before.
@MainActor
enum SettingsStagger {
    static var next: Double = 0
    static func reset() { next = 0 }
    static func take() -> Double { defer { next += 0.07 }; return next }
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
        VStack(alignment: .leading, spacing: 14) {
            header
                .font(.system(size: 17, weight: .black, design: .rounded))
                .foregroundStyle(Color.uiAccent)
            VStack(alignment: .leading, spacing: 16) { content }
            footer
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.uiAccent).offset(y: 6)
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(nsColor: .controlBackgroundColor))
                RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.uiAccent, lineWidth: 3)
            }
        )
        .padding(.bottom, 6)
        .scaleEffect(shown ? 1 : 0.9, anchor: .top)
        .rotationEffect(.degrees(shown ? 0 : -1.5))
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 26)
        .onAppear {
            let delay = SettingsStagger.take()
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6).delay(delay)) { shown = true }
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

/// A chunky switch: the knob is the agent's face and it jumps from side to side with a spring.
struct ChunkyToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            configuration.label
            Spacer(minLength: 8)
            ChunkyTrack(isOn: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.5)) { configuration.isOn.toggle() }
        }
    }
}

private struct ChunkyTrack: View {
    let isOn: Bool

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(Color.black.opacity(0.55)).offset(y: 3)
            Capsule().fill(isOn ? Color.uiAccent : Color.gray.opacity(0.35))
            Capsule().strokeBorder(Color.black.opacity(0.55), lineWidth: 2.5)
            ZStack {
                Circle().fill(Color.white)
                Circle().strokeBorder(Color.black.opacity(0.55), lineWidth: 2)
                SettingsFace(size: 22).scaleEffect(isOn ? 1 : 0.8).saturation(isOn ? 1 : 0)
            }
            .frame(width: 30, height: 30)
            .padding(3)
        }
        .frame(width: 62, height: 36)
        .padding(.bottom, 3)
    }
}

/// The left side: the agent, the tabs as chunky buttons and Done.
struct SettingsSidebar: View {
    @Binding var tab: SettingsTab
    let onDone: () -> Void
    @Namespace private var pill

    var body: some View {
        VStack(spacing: 6) {
            SettingsFace(size: 92)
                .shadow(color: .black.opacity(0.35), radius: 0, x: 3, y: 5)
                .phaseAnimator([0.0, 1.0]) { face, phase in
                    face.offset(y: -phase * 4).scaleEffect(x: 1 + phase * 0.03, y: 1 - phase * 0.04, anchor: .bottom)
                } animation: { _ in .easeInOut(duration: 1.2) }
                .keyframeAnimator(initialValue: 0.0, trigger: tab) { face, angle in
                    face.rotationEffect(.degrees(angle))
                } keyframes: { _ in
                    KeyframeTrack {
                        CubicKeyframe(-16, duration: 0.08)
                        CubicKeyframe(13, duration: 0.1)
                        CubicKeyframe(-7, duration: 0.1)
                        SpringKeyframe(0, duration: 0.35, spring: .bouncy)
                    }
                }
                .padding(.top, 10)
            Text("Chef Driver")
                .font(.system(size: 22, weight: .black, design: .rounded))
                .foregroundStyle(.white)
            Text("Make it yours")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.bottom, 16)

            ForEach(SettingsTab.allCases) { item in
                Button {
                    SettingsStagger.reset()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.65)) { tab = item }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 22)
                        Text(item.title)
                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .foregroundStyle(tab == item ? Color.black.opacity(0.85) : Color.white)
                    .background {
                        if tab == item {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.55)).offset(y: 3)
                                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.black.opacity(0.55), lineWidth: 2.5)
                            }
                            .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer()
            Button(action: onDone) {
                Text("Done")
                    .font(.system(size: 15, weight: .black, design: .rounded))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        ZStack {
                            Capsule().fill(Color.black.opacity(0.55)).offset(y: 3)
                            Capsule().fill(Color.white)
                            Capsule().strokeBorder(Color.black.opacity(0.55), lineWidth: 2.5)
                        }
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .padding(.bottom, 4)
            Text("Saved as you go")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(
            LinearGradient(colors: [Color.uiAccent, Color.uiAccent.opacity(0.78)], startPoint: .top, endPoint: .bottom)
        )
    }
}

/// The big title above the cards of a tab.
struct SettingsPageTitle: View {
    let tab: SettingsTab

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tab.title)
                .font(.system(size: 34, weight: .black, design: .rounded))
            Text(tab.tagline)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }
}

extension SettingsTab {
    var tagline: String {
        switch self {
        case .general: return "Which brain to use, and how to wake it up"
        case .behavior: return "How fast, how careful and how polite"
        case .agents: return "How your agents look and work together"
        case .voice: return "Talk to it, and let it talk back"
        case .connections: return "Let other apps send it work"
        case .permissions: return "What macOS lets it see and touch"
        }
    }
}

/// A chunky button with a hard shadow that sinks when pressed.
struct ChunkyButtonStyle: ButtonStyle {
    var filled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .black, design: .rounded))
            .foregroundStyle(filled ? Color.white : Color.black.opacity(0.85))
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(
                ZStack {
                    Capsule().fill(Color.black.opacity(0.55)).offset(y: configuration.isPressed ? 1 : 4)
                    Capsule().fill(filled ? Color.uiAccent : Color.white)
                    Capsule().strokeBorder(Color.black.opacity(0.55), lineWidth: 2.5)
                }
            )
            .offset(y: configuration.isPressed ? 3 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.5), value: configuration.isPressed)
            .padding(.bottom, 4)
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
