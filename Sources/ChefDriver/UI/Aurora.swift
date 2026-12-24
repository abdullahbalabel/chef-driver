import AppKit
import SwiftUI

// The parts of Setup and Settings. In the first look: moving light behind glass, one bright colour (Chef's own), and Chef
// himself in 3D. What each part looks like comes from the `Skin` its window wears.

enum Look {
    /// Chef's green: buttons, switches and everything that is on.
    static let lime = Color(nsColor: NSColor(hue: 97 / 360, saturation: 0.6, brightness: 0.97, alpha: 1))
    static let mint = Color(red: 0.24, green: 0.88, blue: 0.68)
    static let ink = Color(red: 0.035, green: 0.045, blue: 0.065)
    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }
}

/// Slow northern lights. In light mode they are washed out to pearl.
struct Aurora: View {
    /// 0...1: moves the colours to another arrangement (the setup steps use it).
    var phase = 0.0
    var strength = 1.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var active

    private var isDark: Bool { scheme == .dark }

    var body: some View {
        ZStack {
            isDark ? Look.ink : Color(red: 0.95, green: 0.965, blue: 0.97)
            // Behind another window it stands still: no work for something nobody looks at.
            TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion || active == .inactive)) { context in
                lights(at: context.date.timeIntervalSinceReferenceDate)
            }
            .opacity((isDark ? 0.62 : 0.4) * strength)
            LinearGradient(colors: [.clear, (isDark ? Look.ink : .white).opacity(0.75)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    private func lights(at time: Double) -> some View {
        Canvas { context, size in
            context.addFilter(.blur(radius: min(size.width, size.height) * 0.16))
            let spots: [(Color, Double, Double, Double, Double)] = [
                (Look.lime, 0.16, 0.2, 0.34, 0.11), (Look.mint, 0.42, 0.02, 0.3, 0.083),
                (Color(red: 0.2, green: 0.5, blue: 1), 0.86, 0.12, 0.36, 0.097), (Color(red: 0.55, green: 0.3, blue: 1), 0.98, 0.62, 0.3, 0.071),
                (Color(red: 0.05, green: 0.62, blue: 0.6), 0.1, 0.86, 0.28, 0.059),
            ]
            for (i, spot) in spots.enumerated() {
                let turn = time * spot.4 * 2 + Double(i) * 1.7 + phase * 2.4
                let x = (spot.1 + 0.09 * sin(turn) + phase * (i % 2 == 0 ? 0.16 : -0.14)) * size.width
                let y = (spot.2 + 0.1 * cos(turn * 1.3)) * size.height
                let radius = spot.3 * size.width * (1 + 0.12 * sin(turn * 0.7))
                context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius * 0.72, width: radius * 2, height: radius * 1.44)),
                             with: .color(spot.0.opacity(0.75)))
            }
        }
    }
}

/// A pane of glass: a light edge at the top, a soft shadow below. In the calm look a quiet flat card.
struct Glass: ViewModifier {
    var radius: CGFloat = 22
    /// Bright around the edge, for what is chosen.
    var glow: Color?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.skin) private var skin

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: skin.radius(radius), style: .continuous)
        let isDark = scheme == .dark
        let edge: [Color]
        if let calm = skin.calm { edge = glow == nil ? [calm.line, calm.line] : [calm.accent, calm.accent] }
        else if let glow { edge = [glow, glow.opacity(0.35)] }
        else { edge = [.white.opacity(isDark ? 0.24 : 0.95), .white.opacity(isDark ? 0.04 : 0.4)] }
        return content
            .background {
                shape.fill(skin.calm?.bar ?? (isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.72)))
                    .shadow(color: .black.opacity(skin.isCalm ? 0 : isDark ? 0.3 : 0.09), radius: 22, y: 12)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: edge, startPoint: .top, endPoint: .bottom), lineWidth: glow == nil ? 1 : 1.5)
                    .allowsHitTesting(false)
            }
            .shadow(color: skin.isCalm ? .clear : glow?.opacity(0.28) ?? .clear, radius: 18)
    }
}

extension View {
    func glass(_ radius: CGFloat = 22, glow: Color? = nil) -> some View { modifier(Glass(radius: radius, glow: glow)) }

    /// Tilts a little towards the pointer, like a card in the hand.
    func tilts(_ degrees: Double = 5) -> some View { modifier(Tilt(degrees: degrees)) }
}

private struct Tilt: ViewModifier {
    let degrees: Double
    @State private var at = CGPoint(x: 0.5, y: 0.5)
    @State private var size = CGSize(width: 1, height: 1)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.skin) private var skin

    func body(content: Content) -> some View {
        let degrees = skin.isCalm ? 0 : degrees
        let sideways = Double(at.x - 0.5) * 2 * degrees, upwards = Double(0.5 - at.y) * 2 * degrees
        return content
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size = $0 }
            .rotation3DEffect(.degrees(sideways), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .rotation3DEffect(.degrees(upwards), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: at)
            .onContinuousHover { phase in
                guard !reduceMotion else { return }
                if case let .active(point) = phase {
                    at = CGPoint(x: point.x / max(1, size.width), y: point.y / max(1, size.height))
                } else {
                    at = CGPoint(x: 0.5, y: 0.5)
                }
            }
    }
}

/// The one bright button of a page (filled), or a quiet glass one.
struct GlowButtonStyle: ButtonStyle {
    var filled = true
    var large = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, style: self, isEnabled: isEnabled) }

    private struct Face: View {
        let configuration: Configuration
        let style: GlowButtonStyle
        let isEnabled: Bool
        @State private var hovered = false
        @Environment(\.skin) private var skin

        /// Round ends, or the small corners of the calm bar's buttons.
        private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: skin.isCalm ? (style.large ? 12 : 9) : 100, style: .continuous) }

        var body: some View {
            configuration.label
                .font(.system(size: style.large ? 16 : 13, weight: .semibold, design: skin.design))
                .foregroundStyle(style.filled ? AnyShapeStyle(skin.onAccent(0.85)) : AnyShapeStyle(.primary))
                .padding(.horizontal, style.large ? 26 : 15)
                .padding(.vertical, style.large ? 13 : 7)
                .background {
                    if let calm = skin.calm {
                        // The one strong button is ink on its ground, as in the bar.
                        shape.fill(style.filled ? calm.ink.opacity(hovered && isEnabled ? 0.84 : 1) : hovered ? calm.track : calm.fill)
                    } else if style.filled {
                        Capsule().fill(LinearGradient(colors: [Look.lime, Look.mint], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay { Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .clear], startPoint: .top, endPoint: .center), lineWidth: 1) }
                            .shadow(color: Look.lime.opacity(isEnabled ? (hovered ? 0.6 : 0.32) : 0), radius: hovered ? 20 : 12, y: 4)
                    } else {
                        Capsule().fill(Color.primary.opacity(hovered ? 0.14 : 0.08))
                            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) }
                    }
                }
                .contentShape(shape)
                .scaleEffect(configuration.isPressed ? (skin.isCalm ? 0.97 : 0.95) : hovered && isEnabled && !skin.isCalm ? 1.03 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .saturation(isEnabled ? 1 : 0.2)
                .animation(.spring(response: 0.28, dampingFraction: 0.6), value: configuration.isPressed)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

/// A switch: the knob stretches while it is pressed and the track lights up.
struct GlowToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @GestureState private var pressed = false

        var body: some View {
            HStack(spacing: 16) {
                configuration.label
                Spacer(minLength: 8)
                GlowSwitch(isOn: configuration.isOn, pressed: pressed)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true }
                .onEnded { if abs($0.translation.height) < 24 { configuration.isOn.toggle() } })
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(configuration.isOn ? L("On", "شغال") : L("Off", "مقفول"))
            .accessibilityAction { configuration.isOn.toggle() }
        }
    }
}

struct GlowSwitch: View {
    let isOn: Bool
    var pressed = false
    @Environment(\.skin) private var skin

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(skin.fill(0.13))
            Capsule().fill(skin.accent())
                .opacity(isOn ? 1 : 0)
                .shadow(color: skin.glow(isOn ? 0.55 : 0), radius: 9)
            // On the pale green of the calm dark look a white knob would be lost.
            Capsule().fill(skin.isCalm && skin.isDark ? (isOn ? skin.onAccent(1) : skin.ink()) : .white)
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1.5)
                .frame(width: pressed ? 28 : 22, height: 22)
                .padding(3)
        }
        .frame(width: 48, height: 28)
        .animation(.spring(response: 0.32, dampingFraction: skin.isCalm ? 0.86 : 0.65), value: isOn)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: pressed)
    }
}

/// Keys of a shortcut, pressed one after another.
struct Keycaps: View {
    let keys: [String]
    var size: CGFloat = 58
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.skin) private var skin
    /// The calm keys stand still.
    private var down: Bool { pressed && !skin.isCalm }

    init(shortcut: String, size: CGFloat = 58) {
        let symbols = shortcut.prefix { "⌃⌥⇧⌘".contains($0) }
        keys = symbols.map(String.init) + [String(shortcut.dropFirst(symbols.count))]
        self.size = size
    }

    var body: some View {
        HStack(spacing: size * 0.16) {
            ForEach(Array(keys.enumerated()), id: \.offset) { i, key in
                Text(key)
                    .font(.system(size: key.count > 1 ? size * 0.27 : size * 0.42, weight: .semibold, design: skin.design))
                    .frame(minWidth: key.count > 1 ? size * 2.3 : size, minHeight: size)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        if let calm = skin.calm {
                            shape.fill(calm.track).offset(y: 1.5)
                            shape.fill(calm.bar)
                            shape.strokeBorder(calm.track, lineWidth: 1)
                        } else {
                            ZStack {
                                shape.fill(Color.black.opacity(0.55)).offset(y: down ? 1 : size * 0.1)
                                shape.fill(LinearGradient(colors: [Color(white: 0.3), Color(white: 0.17)], startPoint: .top, endPoint: .bottom))
                                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                                shape.fill(Look.lime.opacity(down ? 0.3 : 0))
                            }
                        }
                    }
                    .foregroundStyle(skin.ink())
                    .offset(y: down ? size * 0.09 : 0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.6).delay(Double(i) * 0.09), value: down)
            }
        }
        .environment(\.layoutDirection, .leftToRight) // as they stand on the keyboard
        .task {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                pressed = true
                try? await Task.sleep(for: .seconds(0.55))
                pressed = false
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: " "))
    }
}

/// One burst of paper.
struct Confetti: View {
    @State private var start = Date()
    private let pieces = (0..<90).map { _ in
        (angle: Double.random(in: -2.7 ... -0.45), speed: Double.random(in: 380...980), spin: Double.random(in: -9...9),
         color: [Look.lime, Look.mint, .white, Color(red: 0.4, green: 0.7, blue: 1), Color(red: 0.75, green: 0.5, blue: 1), .orange].randomElement()!,
         size: Double.random(in: 5...11))
    }

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(start)
            Canvas { canvas, size in
                guard t < 3.6 else { return }
                for piece in pieces {
                    let drag = (1 - exp(-1.9 * t)) / 1.9
                    let x = size.width / 2 + cos(piece.angle) * piece.speed * drag + sin(t * 3 + piece.spin) * 9
                    let y = size.height * 0.62 + sin(piece.angle) * piece.speed * drag + 150 * t * t * 0.55
                    var paper = canvas
                    paper.opacity = min(1, max(0, 3.4 - t))
                    paper.translateBy(x: x, y: y)
                    paper.rotate(by: .radians(piece.spin * t))
                    paper.scaleBy(x: 1, y: abs(cos(t * piece.spin * 0.8)) * 0.9 + 0.1)
                    paper.fill(Path(roundedRect: CGRect(x: -piece.size / 2, y: -piece.size / 3, width: piece.size, height: piece.size * 0.66), cornerRadius: 1.5),
                               with: .color(piece.color))
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear { start = Date() }
    }
}

/// Bars that move as if somebody speaks.
struct VoiceBars: View {
    var bars = 21
    var height: CGFloat = 54
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<bars, id: \.self) { i in
                    let middle = 1 - abs(Double(i) / Double(bars - 1) - 0.5) * 1.5
                    let level = abs(sin(t * 3.1 + Double(i) * 0.55) * sin(t * 1.7 + Double(i) * 0.21))
                    Capsule().fill(LinearGradient(colors: [Look.lime, Look.mint], startPoint: .top, endPoint: .bottom))
                        .frame(width: 4, height: max(5, height * middle * (0.18 + 0.82 * level)))
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }
}

/// A choice between a few values: a pill slides under the chosen one.
struct GlowChoice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, name: String)]
    @Namespace private var pill
    @Environment(\.skin) private var skin

    /// Calm: a small raised card, not a second bright thing on the page.
    @ViewBuilder private var mark: some View {
        if let calm = skin.calm {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(skin.isDark ? calm.track : calm.bar).shadow(color: .black.opacity(skin.isDark ? 0 : 0.18), radius: 2, y: 1)
        } else {
            Capsule().fill(LinearGradient(colors: [Look.lime, Look.mint], startPoint: .leading, endPoint: .trailing)).shadow(color: Look.lime.opacity(0.4), radius: 8)
        }
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 2) {
                ForEach(options, id: \.value) { option in
                    let isOn = option.value == selection
                    Button { withAnimation(.spring(response: 0.34, dampingFraction: 0.74)) { selection = option.value } } label: {
                        Text(option.name)
                            .font(.system(size: 12.5, weight: isOn ? .semibold : .medium, design: skin.design))
                            .foregroundStyle(isOn ? AnyShapeStyle(skin.isCalm ? skin.ink() : .black.opacity(0.85)) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 6)
                            .background {
                                if isOn { mark.matchedGeometryEffect(id: "pill", in: pill) }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: skin.isCalm ? 11 : 100, style: .continuous).fill(skin.fill(0.08)))
        }
    }
}

/// A choice from a longer list, in a glass menu.
struct GlowMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, name: String)]
    @State private var hovered = false
    @Environment(\.skin) private var skin

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: skin.isCalm ? 9 : 100, style: .continuous)
        LabeledContent(title) {
            Menu {
                // Plain buttons, not a Picker: inside a menu a Picker's rows take on the page's `GlowRowStyle`,
                // which splits each one into two items that can't be chosen.
                ForEach(options, id: \.value) { option in
                    Button { selection = option.value } label: {
                        if option.value == selection { Label(option.name, systemImage: "checkmark") } else { Text(option.name) }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(options.first { $0.value == selection }?.name ?? L("Choose…", "اختار…")).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
                .font(.system(size: 13, weight: .medium, design: skin.design))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(shape.fill(skin.fill(hovered ? 0.14 : 0.08)))
                .overlay(shape.strokeBorder(skin.isCalm ? .clear : Color.primary.opacity(0.1)))
                .contentShape(shape)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { hovered = $0 }
        }
    }
}

/// Name on the left, the control at the right edge.
struct GlowRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.skin) private var skin
        var body: some View {
            HStack(spacing: 14) {
                configuration.label.font(.system(size: 14, weight: .semibold, design: skin.design))
                Spacer(minLength: 12)
                configuration.content
            }
            .frame(minHeight: 28)
        }
    }
}

/// A text field cut into the glass; it lights up while it is typed in.
struct GlowFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View { Field(field: configuration) }

    private struct Field<Content: View>: View {
        let field: Content
        @FocusState private var isFocused: Bool
        @Environment(\.skin) private var skin
        var body: some View {
            field
                .textFieldStyle(.plain)
                .focused($isFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(skin.fill(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isFocused ? skin.colour.opacity(0.8) : skin.calm?.line ?? Color.primary.opacity(0.12), lineWidth: isFocused ? 1.5 : 1))
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}
