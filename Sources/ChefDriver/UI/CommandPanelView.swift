import AppKit
import SwiftUI
import ChefCore

/// The command bar: a 220 pt resting capsule that grows to a 520 pt bar with rows (status, field) and,
/// only when there is something to show, a sheet below (a reply, the conversation, a confirmation, an error).
///
/// Every row shares one grid: a 16 pt glyph column at x 14, then the text column at x 40.
struct CommandPanelView: View {
    static var restingSize: CGSize { CGSize(width: CommandBarSurface.restingWidth, height: Island.restingHeight) }
    static let restingRadius: CGFloat = 18
    static let expandedWidth = CommandBarSurface.expandedWidth
    static let rowHeight: CGFloat = 44
    static let steeringTopRowHeight: CGFloat = 40
    static let expandedRadius: CGFloat = 22

    static let leadingPadding: CGFloat = 14
    static let glyphWidth: CGFloat = 16
    static let glyphGap: CGFloat = 10
    static let textColumnX: CGFloat = leadingPadding + glyphWidth + glyphGap
    static let controlTrailing: CGFloat = 8
    static let sheetTextTrailing: CGFloat = 18
    static let buttonRowTrailing: CGFloat = 12
    static let controlGap: CGFloat = 8
    static let sheetBottom: CGFloat = 14
    static let conversationBottom: CGFloat = 16
    static let sheetSpacing: CGFloat = 12
    static let replyMaxHeight: CGFloat = 220
    static let historyMaxHeight: CGFloat = 320
    static let maxHeightFraction: CGFloat = 0.6

    static func radius(for surface: CommandBarSurface) -> CGFloat {
        surface == .resting ? restingRadius : expandedRadius
    }

    static func minimumHeight(for surface: CommandBarSurface) -> CGFloat {
        surface == .resting ? restingSize.height : restingSize.height + rowHeight
    }

    @ObservedObject var model: CommandPanelModel
    let meter: CommandPanelVoiceMeter
    let pointer: CommandBarPointer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    static let tailHeight: CGFloat = 13
    static let bubbleRadius: CGFloat = 22
    private static let iconSide: CGFloat = 56
    private static let iconEdge: CGFloat = 8

    private var iconAlignment: Alignment {
        switch model.anchor {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    /// Where the bubble's tail points: at the middle of the icon.
    private var tailX: CGFloat {
        switch model.anchor {
        case .leading: return Self.iconEdge + Self.iconSide / 2
        case .center: return model.width / 2
        case .trailing: return model.width - Self.iconEdge - Self.iconSide / 2
        }
    }

    var body: some View {
        if model.isCalm { CalmBarView(model: model, meter: meter) } else { playful }
    }

    private var playful: some View {
        let surface = model.surface
        let fill = Self.islandFill(model.glowColors)
        let shape = BubbleShape(tailX: tailX, radius: Self.bubbleRadius, tail: Self.tailHeight)
        return VStack(spacing: 0) {
            ChefIcon(model: model, side: Self.iconSide, reduceMotion: reduceMotion)
                .padding(.horizontal, Self.iconEdge)
                .frame(width: model.width, height: Island.restingHeight, alignment: iconAlignment)
                .zIndex(1)
            if surface != .resting {
                VStack(spacing: 0) {
                    CommandBarRows(model: model, meter: meter)
                    if model.sheetIsVisible {
                        CommandBarSheet(model: model, meter: meter)
                            .transition(.opacity.animation(reduceMotion ? .linear(duration: 0.1) : .easeOut(duration: 0.16)))
                    }
                    if let live = model.live { LiveLine(sign: live, isArabic: model.isArabic, ink: .primary, soft: .secondary, on: .secondary).padding(.horizontal, 20).padding(.bottom, 11) }
                }
                .id(model.isArabic) // another language: every word is written again
                .environment(\.layoutDirection, model.isArabic ? .rightToLeft : .leftToRight)
                .padding(.top, Self.tailHeight)
                .frame(width: model.width)
                .background { ZStack { fill; LinearGradient(colors: [Color.white.opacity(0.10), Color.clear], startPoint: .top, endPoint: .bottom) } }
                .clipShape(shape)
                .background { BubbleSlab(shape: shape, color: Self.bubbleNSColor(model.glowColors), still: reduceMotion) }
                .padding(.top, -10)
                .transition(reduceMotion ? .opacity : .unfold(anchor: UnitPoint(x: tailX / max(1, model.width), y: 0)))
            }
        }
        .padding(.horizontal, Island.glowMargin)
        .padding(.bottom, Island.glowMargin)
        .fixedSize(horizontal: false, vertical: true)
        // The window follows this height (a preference key never reached the window here).
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
            model.onContentHeightChange(height)
        }
        .scaleEffect(model.presentScale, anchor: model.anchor.unitPoint)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.66), value: surface)
        // minHeight 0: until the window has grown, overflow goes below instead of the content
        // being centered and cut off at the top.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: model.anchor.alignment)
        .coordinateSpace(name: CommandBarPointer.space)
        .environmentObject(pointer)
        .environment(\.commandBarDebugBackdrop, model.debugBackdrop)
        .environment(\.commandBarAnimates, model.isOnScreen)
        .environment(\.colorScheme, Self.bubbleIsLight(model.glowColors) ? .light : .dark)
    }

    /// The island's outline and glow: the colours of the agents that came through the bar (the bar's own accent when none did).
    static func glowGradient(_ colors: [Color]) -> LinearGradient {
        let palette = colors.isEmpty ? [Color.uiAccent] : colors
        return LinearGradient(colors: palette.count == 1 ? [palette[0], palette[0]] : palette, startPoint: .leading, endPoint: .trailing)
    }

    /// The bubble wears the agent's own colour (the colour of the speech bubbles): the agent that last came through
    /// the bar, or this agent's colour.
    static func bubbleNSColor(_ colors: [Color]) -> NSColor {
        let base = colors.first.map { NSColor($0) } ?? AgentIdentity.accent
        return base.usingColorSpace(.sRGB) ?? base
    }

    static func islandFill(_ colors: [Color]) -> Color { Color(nsColor: bubbleNSColor(colors)) }

    /// Light colours get dark text, dark ones white text.
    static func bubbleIsLight(_ colors: [Color]) -> Bool {
        let c = bubbleNSColor(colors)
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent > 0.5
    }

    static func barShape(_ r: CGFloat) -> AnyShape {
        if Island.enabled {
            return AnyShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: r, bottomTrailingRadius: r,
                                                   topTrailingRadius: 0, style: .continuous))
        }
        return AnyShape(RoundedRectangle(cornerRadius: r, style: .continuous))
    }
}

struct BarGulp {
    var x: Double = 1
    var y: Double = 1
    var ring: Double = 0
}

// MARK: - Rows

/// The top row (resting, listening, transcribing or a status headline) and the field row. They sit in
/// two fixed slots, so the text field keeps its identity (and focus) as the top row comes and goes.
private struct CommandBarRows: View {
    @ObservedObject var model: CommandPanelModel
    let meter: CommandPanelVoiceMeter

    private enum TopRow { case resting, listening, transcribing, status }

    private struct FieldRow {
        var glyph: CommandBarGlyphKind
        var placeholder: String
        var isFirst: Bool
        var showsModelMenu: Bool
    }

    private var topRow: TopRow? {
        switch model.surface {
        case .resting: return .resting
        case .listening: return .listening
        case .transcribing: return .transcribing
        case .working, .steering, .confirming, .finished: return .status
        case .error: return model.panelIsKey ? nil : .status
        case .typing, .conversation: return nil
        }
    }

    private var fieldRow: FieldRow? {
        let idle = !model.phase.isBusy
        switch model.surface {
        case .typing, .conversation:
            return FieldRow(glyph: .ember, placeholder: L("What should I do?", "أعمل لك إيه؟"), isFirst: true, showsModelMenu: idle)
        case .error where model.panelIsKey:
            return FieldRow(glyph: .error, placeholder: L("What should I do?", "أعمل لك إيه؟"), isFirst: true, showsModelMenu: false)
        case .steering:
            return FieldRow(glyph: .none, placeholder: L("Add to the task…", "زوّد على المهمة"), isFirst: false, showsModelMenu: false)
        default:
            return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let topRow {
                switch topRow {
                case .resting: CommandBarRestingRow(model: model)
                case .listening: CommandBarListeningRow(model: model, meter: meter)
                case .transcribing: CommandBarTranscribingRow(model: model)
                case .status: CommandBarStatusRow(model: model)
                }
            }
            if let fieldRow {
                CommandBarFieldRow(model: model, meter: meter, glyph: fieldRow.glyph, placeholder: fieldRow.placeholder,
                                   isFirst: fieldRow.isFirst, showsModelMenu: fieldRow.showsModelMenu)
            }
        }
    }
}

/// One row on the shared grid: glyph column (which turns into the minimize X on hover), text column,
/// trailing controls. Empty areas drag the bar; a click without a drag focuses the field.
private struct CommandBarRow<TextColumn: View, Trailing: View>: View {
    @ObservedObject var model: CommandPanelModel
    var height: CGFloat = CommandPanelView.rowHeight
    var glyph: CommandBarGlyphKind
    /// The first row hosts the minimize X while hovered (never on the confirmation).
    var allowsMinimize: Bool
    var trailingPadding: CGFloat = CommandPanelView.controlTrailing
    @ViewBuilder var text: () -> TextColumn
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        let showsX = allowsMinimize && model.isHovered && model.surface != .confirming
        HStack(spacing: 0) {
            ZStack {
                CommandBarGlyph(kind: glyph)
                    .opacity(showsX ? 0 : 1)
                    .allowsHitTesting(false)
                if showsX {
                    CommandBarMinimizeButton(hotKeyName: model.hotKeyName) { model.onMinimize() }
                        .transition(.opacity)
                }
            }
            .frame(width: CommandPanelView.glyphWidth, height: height)
            .animation(.easeOut(duration: 0.12), value: showsX)
            .padding(.leading, CommandPanelView.leadingPadding)
            .padding(.trailing, CommandPanelView.glyphGap)
            text()
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
                .padding(.leading, CommandPanelView.controlGap)
        }
        .padding(.trailing, trailingPadding)
        .frame(height: height)
        .background(CommandPanelDragArea(onClick: { model.onRowClicked() }, onDragStarted: { model.onDragStarted() },
                                         onDragEnded: { model.onDragEnded() }))
    }
}

private struct CommandBarRestingRow: View {
    @ObservedObject var model: CommandPanelModel

    var body: some View {
        if Island.enabled {
            // Just the agent's face in a white badge; the text box opens when the pointer reaches it.
            let h = CommandPanelView.restingSize.height
            HStack {
                Spacer(minLength: 0)
                ZStack {
                    Circle().fill(Color.white.opacity(0.96))
                    SettingsFace(size: 23)
                }
                .frame(width: 28, height: 28)
                .overlay(alignment: .bottomTrailing) {
                    if model.waitsForName || model.isListening {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 13, height: 13)
                            .background(Circle().fill(model.isListening ? Color.orange : Color(white: 0.25)))
                            .overlay(Circle().strokeBorder(.white, lineWidth: 1))
                            .offset(x: 3, y: 3)
                            .accessibilityLabel(L("The microphone is on", "الميكروفون شغال"))
                    }
                }
                .shadow(color: .black.opacity(0.25), radius: 0, x: 0, y: 1.5)
                Spacer(minLength: 0)
            }
            .frame(height: h)
            .background(CommandPanelDragArea(onClick: { model.onRowClicked() }, onDragStarted: { model.onDragStarted() },
                                             onDragEnded: { model.onDragEnded() }))
            .help(L("Ask Chef Driver", "اطلب من شيف"))
        } else {
            plainRow
        }
    }

    private var plainRow: some View {
        CommandBarRow(model: model, height: CommandPanelView.restingSize.height,
                      glyph: model.setupHint != nil ? .ring : .ember, allowsMinimize: true, trailingPadding: 6) {
            Text(L("Ask Chef Driver", "اطلب من شيف"))
                .font(AgentOptions.playfulBar ? .system(size: 13, weight: .semibold, design: .rounded) : .system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .allowsHitTesting(false)
        } trailing: {
            CommandBarMicButton(isListening: false, diameter: 24, meter: nil) { model.onToggleVoice() }
        }
        .help(model.hotKeyName.isEmpty ? L("Ask Chef Driver", "اطلب من شيف") : L("Ask Chef Driver (\(model.hotKeyName))", "اطلب من شيف (\(model.hotKeyName))"))
    }
}

private struct CommandBarListeningRow: View {
    @ObservedObject var model: CommandPanelModel
    let meter: CommandPanelVoiceMeter

    var body: some View {
        CommandBarRow(model: model, glyph: .emberBreathing, allowsMinimize: true) {
            CommandBarTranscript(text: model.liveTranscript)
                .allowsHitTesting(false)
        } trailing: {
            CommandBarMicButton(isListening: true, diameter: 28, meter: meter) { model.onToggleVoice() }
        }
    }
}

/// Live words in the text column, newest visible; L("Listening…", "بسمعك…") before any arrive.
private struct CommandBarTranscript: View {
    let text: String?

    var body: some View {
        if let text, !text.isEmpty {
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.head)
        } else {
            Text(L("Listening…", "بسمعك…"))
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct CommandBarTranscribingRow: View {
    @ObservedObject var model: CommandPanelModel

    var body: some View {
        CommandBarRow(model: model, glyph: .ember, allowsMinimize: true) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(model.settlingTranscript ?? "")
                    .font(.system(size: 15))
                    .foregroundStyle(.primary)
                    .opacity(0.6)
                    .lineLimit(1)
                    .truncationMode(.head)
                CommandBarEllipsis()
            }
            .allowsHitTesting(false)
        } trailing: {
            CommandBarTranscribingDots()
        }
    }
}

/// Working, the steering top row, confirming, error (not key) and finished: glyph, headline, and while
/// busy the elapsed time and Stop.
private struct CommandBarStatusRow: View {
    @ObservedObject var model: CommandPanelModel

    private var glyph: CommandBarGlyphKind {
        switch model.surface {
        case .confirming: return .hand
        case .error: return .error
        case .finished: return model.outcome == .stopped ? .stopped : .check
        default:
            switch model.phase {
            case .acting: return .arc
            case .paused: return .pause
            default: return .emberBreathing
            }
        }
    }

    var body: some View {
        let isSteeringTop = model.surface == .steering
        let headline = model.headline
        CommandBarRow(model: model,
                      height: isSteeringTop ? CommandPanelView.steeringTopRowHeight : CommandPanelView.rowHeight,
                      glyph: glyph, allowsMinimize: true) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                CommandBarHeadline(text: headline.text, emphasized: headline.emphasized, quietStyle: isSteeringTop)
                if model.surface == .finished, let latency = model.latencyText {
                    Text(InArabic.sided(" · \(latency)"))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .allowsHitTesting(false)
        } trailing: {
            if model.phase.isBusy {
                HStack(spacing: CommandPanelView.controlGap) {
                    CommandBarElapsed(startedAt: model.taskStartedAt, escapeArmed: model.escapeArmed,
                                      tooltip: model.latencyText)
                    CommandBarStopButton { model.onStop() }
                }
            }
        }
        .help(model.surface == .working || model.surface == .steering
              ? (model.messages.first(where: { $0.role == .user })?.text ?? "") : "")
    }
}

private struct CommandBarHeadline: View {
    let text: String
    let emphasized: Bool
    /// The steering top row: always 13 pt secondary.
    let quietStyle: Bool

    var body: some View {
        Text(InArabic.sided(text))
            .font(.system(size: quietStyle ? 13 : 13.5, weight: emphasized && !quietStyle ? .medium : .regular))
            .foregroundStyle(emphasized && !quietStyle ? HierarchicalShapeStyle.primary : .secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.18), value: text)
    }
}

private struct CommandBarFieldRow: View {
    @ObservedObject var model: CommandPanelModel
    let meter: CommandPanelVoiceMeter
    let glyph: CommandBarGlyphKind
    let placeholder: String
    let isFirst: Bool
    let showsModelMenu: Bool

    var body: some View {
        CommandBarRow(model: model, glyph: glyph, allowsMinimize: isFirst) {
            if model.isListening {
                CommandBarTranscript(text: model.liveTranscript)
                    .allowsHitTesting(false)
            } else {
                CommandPanelTextField(
                    text: $model.input,
                    placeholder: placeholder,
                    fontSize: 15,
                    rightToLeft: model.isArabic,
                    onReturn: { model.onReturn() },
                    onEscape: { model.onEscape() },
                    onEdit: { model.onTextEdited() },
                    onCreate: {
                        model.textField = $0
                        model.onFieldCreated()
                    }
                )
            }
        } trailing: {
            HStack(spacing: CommandPanelView.controlGap) {
                if showsModelMenu && !model.isListening {
                    CommandBarTeamButton()
                    CommandBarModelMenu(model: model)
                }
                CommandBarMicButton(isListening: model.isListening, diameter: 28,
                                    meter: model.isListening ? meter : nil) { model.onToggleVoice() }
            }
        }
    }
}

// MARK: - Glyphs

private enum CommandBarGlyphKind: Equatable {
    case none, ember, emberBreathing, ring, arc, hand, check, stopped, error, pause, info
}

/// The glyph column: Chef Driver's ember (still or breathing), the acting arc, and state symbols.
private struct CommandBarGlyph: View {
    let kind: CommandBarGlyphKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.commandBarAnimates) private var animates

    var body: some View {
        Group {
            switch kind {
            case .none:
                Color.clear.frame(width: 1, height: 1)
            case .ember:
                CommandBarAgentFace(excited: false)
            case .emberBreathing:
                CommandBarAgentFace(excited: true)
            case .ring:
                Circle().strokeBorder(Color.uiAccent, lineWidth: 1.5).frame(width: 7, height: 7)
            case .arc:
                CommandBarArc()
            case .hand:
                Image(systemName: "hand.raised.fill").font(.system(size: 12)).foregroundStyle(Color.uiAccent)
            case .check:
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(Color.uiAccent)
            case .stopped:
                ZStack {
                    Circle().fill(Color.primary.opacity(0.08))
                    Image(systemName: "stop.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .frame(width: 16, height: 16)
            case .error:
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 14))
                    .foregroundStyle(Color(nsColor: .systemRed))
            case .pause:
                Image(systemName: "pause.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            case .info:
                Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Self.label(for: kind))
        .accessibilityHidden(kind == .none)
    }

    private static func label(for kind: CommandBarGlyphKind) -> String {
        switch kind {
        case .none, .ember, .ring: return L("Ready", "جاهز")
        case .emberBreathing: return L("Thinking", "بيفكّر")
        case .arc: return L("Working", "شغال")
        case .hand: return L("Waiting for your OK", "مستني موافقتك")
        case .check: return L("Done", "خلص")
        case .stopped: return L("Stopped", "وقف")
        case .error: return L("Error", "مشكلة")
        case .pause: return L("Paused", "مستني")
        case .info: return L("Hint", "ملحوظة")
        }
    }
}

/// Three quarters of a ring, turning once every 0.9 s; a still, faint full ring under Reduce Motion.
private struct CommandBarArc: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.commandBarAnimates) private var animates

    var body: some View {
        if reduceMotion {
            Circle()
                .stroke(Color.uiAccent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 12, height: 12)
        } else {
            TimelineView(.animation(minimumInterval: nil, paused: !animates)) { context in
                let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(Color.uiAccent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: 12, height: 12)
                    .rotationEffect(.degrees(turn * 360))
            }
        }
    }
}

/// Three dots that pulse in turn after committed words; a still "…" under Reduce Motion. They sit on the
/// text baseline like a real ellipsis and share the words' dimmed tone (never brighter than the text).
private struct CommandBarEllipsis: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.commandBarAnimates) private var animates
    /// The committed words are primary at 60%; the dots peak at the same tone.
    private static let tone: Double = 0.6

    var body: some View {
        if reduceMotion {
            Text("…").font(.system(size: 15)).foregroundStyle(.primary).opacity(Self.tone)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animates)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { index in
                        let phase = ((t - Double(index) * 0.15) / 0.9).truncatingRemainder(dividingBy: 1)
                        let wave = 0.5 - 0.5 * cos(2 * .pi * (phase < 0 ? phase + 1 : phase))
                        Circle()
                            .fill(Color.primary)
                            .frame(width: 3, height: 3)
                            .opacity(Self.tone * (0.3 + 0.7 * wave))
                    }
                }
                // Bottom of the dots on the words' baseline (a shape's baseline is its bottom edge).
                .alignmentGuide(.lastTextBaseline) { $0[.bottom] }
                .accessibilityHidden(true)
            }
        }
    }
}

/// Where the waveform was, while committed words wait for the task to start.
private struct CommandBarTranscribingDots: View {
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(Color.uiAccent.opacity(0.4)).frame(width: 4, height: 4)
            }
        }
        .frame(width: 88, height: 28)
        .accessibilityLabel(L("Sending", "ببعت"))
    }
}

// MARK: - Controls

/// Reports whether the pointer (from the hosting view's tracking) is over this view.
private struct CommandBarHoverReader<Content: View>: View {
    @EnvironmentObject private var pointer: CommandBarPointer
    @State private var frame: CGRect = .zero
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(pointer.location.map { frame.contains($0) } ?? false)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(CommandBarPointer.space)) }) { frame = $0 }
    }
}

private struct CommandBarIconButtonStyle: ButtonStyle {
    let diameter: CGFloat
    let hovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hovered ? HierarchicalShapeStyle.primary : .secondary)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.14 : hovered ? 0.08 : 0)))
            .contentShape(Circle())
    }
}

/// Work as a team: the same switch as in Settings > Agents.
private struct CommandBarTeamButton: View {
    @AppStorage(AgentOptions.Key.splitsAlone, store: AgentOptions.store) private var isOn = false

    var body: some View {
        CommandBarHoverReader { hovered in
            Button { isOn.toggle() } label: {
                Image(systemName: isOn ? "person.3.fill" : "person.3")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isOn ? AnyShapeStyle(Color.uiAccent) : AnyShapeStyle(hovered ? HierarchicalShapeStyle.primary : .secondary))
                    .symbolEffect(.bounce, value: isOn)
            }
            .buttonStyle(CommandBarIconButtonStyle(diameter: 28, hovered: hovered || isOn))
        }
        .help(isOn ? L("The team is on: several agents share a task that can be split", "الفريق شغال: المهام بتتوزع على كذا وكيل") : L("Let several agents work on it together", "خلّي كذا وكيل يشتغلوا مع بعض"))
        .accessibilityLabel(L("Work as a team", "اشتغلوا فريق"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct CommandBarMicButton: View {
    let isListening: Bool
    let diameter: CGFloat
    let meter: CommandPanelVoiceMeter?
    let action: () -> Void

    var body: some View {
        if isListening, let meter {
            CommandBarWaveformButton(meter: meter, action: action)
        } else {
            CommandBarHoverReader { hovered in
                Button(action: action) {
                    Image(systemName: "mic")
                        .font(.system(size: diameter < 28 ? 12 : 13, weight: .medium))
                }
                .buttonStyle(CommandBarIconButtonStyle(diameter: diameter, hovered: hovered))
            }
            .help(L("Speak (⌘D)", "اتكلم (⌘D)"))
            .accessibilityLabel(L("Speak", "اتكلم"))
        }
    }
}

/// 13 accent bars mirrored around the center, driven by the meter's recent levels. It is data, so it
/// stays under Reduce Motion (and does nothing while the room is quiet).
private struct CommandBarWaveformButton: View {
    @ObservedObject var meter: CommandPanelVoiceMeter
    let action: () -> Void

    var body: some View {
        let heights = CommandBarWaveform.heights(history: meter.history)
        Button(action: action) {
            HStack(spacing: 2.5) {
                ForEach(heights.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                        .fill(Color.uiAccent)
                        .frame(width: 2.5, height: heights[index])
                }
            }
            .animation(.easeOut(duration: 0.08), value: heights)
            .frame(width: 88, height: 28)
            .background(Capsule().fill(Color.uiAccent.opacity(0.14)))
            .contentShape(Capsule())
        }
        .buttonStyle(CommandBarPressStyle())
        .help(L("Stop listening (⌘D)", "بطّل تسمع (⌘D)"))
        .accessibilityLabel(L("Stop listening", "بطّل تسمع"))
    }
}

private struct CommandBarPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Stop: a labelled red capsule, shown whenever a task runs.
private struct CommandBarStopButton: View {
    let action: () -> Void

    var body: some View {
        CommandBarHoverReader { hovered in
            Button(action: action) {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill").font(.system(size: 8, weight: .bold))
                    Text(L("Stop", "وقّف")).font(.system(size: 12.5, weight: .semibold))
                }
            }
            .buttonStyle(CommandBarStopStyle(hovered: hovered))
        }
        .help(L("Stop (Esc Esc)", "وقّف (esc مرتين)"))
        .accessibilityLabel(L("Stop task", "وقّف المهمة"))
    }
}

private struct CommandBarStopStyle: ButtonStyle {
    let hovered: Bool
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let base: Double = colorScheme == .dark ? 0.18 : 0.12
        let fill = base + (configuration.isPressed ? 0.14 : hovered ? 0.08 : 0)
        configuration.label
            .foregroundStyle(Color(nsColor: .systemRed))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(Color(nsColor: .systemRed).opacity(fill)))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// The minimize X that replaces the glyph while the pointer rests on the bar. It only hides the bar.
private struct CommandBarMinimizeButton: View {
    let hotKeyName: String
    let action: () -> Void

    var body: some View {
        CommandBarHoverReader { hovered in
            Button(action: action) {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(hovered ? HierarchicalShapeStyle.primary : .secondary)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color.primary.opacity(hovered ? 0.16 : 0.10)))
                    .contentShape(Circle())
            }
            .buttonStyle(CommandBarPressStyle())
        }
        .help(hotKeyName.isEmpty ? L("Minimize", "صغّره") : L("Minimize (\(hotKeyName))", "صغّره (\(hotKeyName))"))
        .accessibilityLabel(L("Minimize", "صغّره"))
    }
}

/// Elapsed task time (m:ss); for a second after the first Esc, how to stop instead.
private struct CommandBarElapsed: View {
    let startedAt: Date?
    let escapeArmed: Bool
    let tooltip: String?
    @Environment(\.commandBarAnimates) private var animates

    var body: some View {
        Group {
            if escapeArmed {
                Text(L("Esc again to stop", "دوس esc كمان مرة عشان يقف"))
                    .foregroundStyle(.secondary)
            } else if let startedAt, !animates {
                Text(CommandBarTiming.elapsedText(Date().timeIntervalSince(startedAt)))
                    .foregroundStyle(.tertiary)
            } else if let startedAt {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    Text(CommandBarTiming.elapsedText(context.date.timeIntervalSince(startedAt)))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        .help(tooltip ?? "")
    }
}

/// The model picker: plain tertiary text and a small chevron, no pill.
private struct CommandBarModelMenu: View {
    @ObservedObject var model: CommandPanelModel

    var body: some View {
        CommandBarHoverReader { hovered in
            Menu {
                let selection = Binding(get: { model.modelID }, set: { model.onSelectModel($0) })
                ForEach(model.modelSections) { section in
                    Section(section.title) {
                        Picker(section.title, selection: selection) {
                            ForEach(section.choices) { choice in
                                Text(choice.menuTitle).tag(choice.id)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                }
                Divider()
                Button(L("New Conversation", "محادثة جديدة")) { model.onNewConversation() }
                Button(L("Clear the Card and Drawings", "امسح الكارت والرسم")) { model.onClearScreen() }
                Button(L("Use My Hand as the Mouse", "إيدي بدل الماوس")) { HandModel.shared.turn(!HandModel.shared.isOn) }
                Button(L("Settings…", "الإعدادات")) { model.onSettings() }
            } label: {
                HStack(spacing: 3) {
                    Text(Self.label(for: model.modelID))
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        // The name gets the full 120 pt; the chevron sits outside it.
                        .frame(maxWidth: 120)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .semibold))
                }
                .foregroundStyle(hovered ? HierarchicalShapeStyle.secondary : .tertiary)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L("Model", "الموديل"))
            .accessibilityValue(ModelChoice.named(model.modelID).name)
        }
        .help(ModelChoice.named(model.modelID).detail)
    }

    /// The model's short name without a trailing "-free" / ":free" (the tooltip and the menu still say it is
    /// free), so long free model ids stay readable in the 120 pt label.
    static func label(for id: String) -> String {
        var name = ModelChoice.named(id).name
        for suffix in ["-free", ":free"] where name.count > suffix.count && name.lowercased().hasSuffix(suffix) {
            name.removeLast(suffix.count)
            break
        }
        return name
    }
}

/// Text buttons in sheets: 28 pt, secondary (neutral fill) or prominent (accent fill).
private struct CommandBarButtonStyle: ButtonStyle {
    let prominent: Bool
    var hovered = false
    private static let prominentText = Color(nsColor: OverlayDrawing.legibleTextColor(on: Brand.accent))

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .medium))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(prominent ? Self.prominentText : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(prominent ? Color.uiAccent : Color.primary.opacity(hovered ? 0.13 : 0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(prominent && hovered ? 0.08 : 0))
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

private struct CommandBarTextButton: View {
    let title: String
    let prominent: Bool
    var key: String?
    let action: () -> Void

    var body: some View {
        CommandBarHoverReader { hovered in
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(title)
                    if let key {
                        Text(key).font(.system(size: 11)).opacity(0.55)
                    }
                }
            }
            .buttonStyle(CommandBarButtonStyle(prominent: prominent, hovered: hovered))
        }
    }
}

// MARK: - Sheet

/// What shows below the rows: the setup hint, the latest reply, the conversation, the confirmation or the error.
private struct CommandBarSheet: View {
    @ObservedObject var model: CommandPanelModel
    let meter: CommandPanelVoiceMeter

    var body: some View {
        Group {
            if model.showsHistory {
                CommandBarHistory(model: model)
                    .padding(.bottom, CommandPanelView.conversationBottom)
            } else {
                switch model.surface {
                case .typing:
                    if let hint = model.setupHint {
                        CommandBarHint(text: hint)
                            .padding(.bottom, CommandPanelView.sheetBottom)
                    }
                case .confirming:
                    if let question = model.question {
                        VStack(spacing: 0) {
                            CommandBarConfirm(question: question, voice: model.voiceAnswer, showsKeys: model.panelIsKey) { model.onConfirm($0) }
                            if model.panelIsKey {
                                // Typed words answer the card as a steer (it declines, then sends them).
                                CommandBarFieldRow(model: model, meter: meter, glyph: .none,
                                                   placeholder: L("Or tell Chef Driver what to do instead…", "أو قول لشيف يعمل إيه بدالها…"),
                                                   isFirst: false, showsModelMenu: false)
                            }
                        }
                    }
                case .error:
                    if let message = model.newestError {
                        CommandBarErrorBody(message: model.isBroken ? .init(role: .error, text: model.breakText ?? message.text) : message,
                                            retryInstruction: model.isBroken ? model.place?.task : model.retryInstruction,
                                            goesOn: model.isBroken,
                                            onRetry: { model.isBroken ? model.onGoOn() : model.onRetry() },
                                            onSettings: { model.onSettings() })
                    }
                default:
                    if let reply = model.latestReply {
                        CommandBarReply(message: reply)
                            .padding(.bottom, CommandPanelView.sheetBottom)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CommandPanelDragArea(onClick: { model.onRowClicked() }, onDragStarted: { model.onDragStarted() },
                                         onDragEnded: { model.onDragEnded() }))
    }
}

private struct CommandBarHint: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            CommandBarGlyph(kind: .info)
                .frame(width: CommandPanelView.glyphWidth)
                .padding(.leading, CommandPanelView.leadingPadding)
                .padding(.trailing, CommandPanelView.glyphGap)
            Text(CommandPanelCommandText.attributed(InArabic.sided(shownProblem(text), whole: false), baseSize: 12.5))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.trailing, CommandPanelView.sheetTextTrailing)
    }
}

/// The newest reply in a scroll area of up to 220 pt, with a top fade once scrolled.
private struct CommandBarReply: View {
    let message: CommandPanelModel.Message

    var body: some View {
        CommandBarFadingScroll(maxHeight: CommandPanelView.replyMaxHeight, fade: 16, pinnedID: nil) {
            Text(InArabic.sided(message.text, whole: false))
                .font(.system(size: 14))
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, CommandPanelView.textColumnX)
                .padding(.trailing, CommandPanelView.sheetTextTrailing)
                .id(message.id)
                .transition(.opacity)
        }
        .animation(.easeOut(duration: 0.14), value: message.id)
    }
}

/// The current task's history, oldest first, pinned to the newest.
private struct CommandBarHistory: View {
    @ObservedObject var model: CommandPanelModel

    var body: some View {
        let messages = model.messages
        let newestErrorID = model.newestError?.id
        CommandBarFadingScroll(maxHeight: CommandPanelView.historyMaxHeight, fade: 20, pinnedID: messages.last?.id) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    CommandBarHistoryItem(
                        message: message,
                        actions: message.id == newestErrorID
                            ? CommandBarErrorActions(retryInstruction: model.retryInstruction,
                                                     onRetry: { model.onRetry() }, onSettings: { model.onSettings() })
                            : nil)
                        .padding(.top, index == 0 ? 0 : Self.spacing(after: messages[index - 1], before: message))
                        .id(message.id)
                }
            }
        }
    }

    /// 4 pt between a user line and its reply, 12 between turns.
    private static func spacing(after previous: CommandPanelModel.Message, before message: CommandPanelModel.Message) -> CGFloat {
        previous.role == .user && message.role != .user ? 4 : CommandPanelView.sheetSpacing
    }
}

/// Buttons on the newest error: run the task again, or open Settings to fix the provider.
private struct CommandBarErrorActions {
    let retryInstruction: String?
    /// An interrupted task: on from the step it was at.
    var goesOn = false
    let onRetry: () -> Void
    let onSettings: () -> Void
}

private struct CommandBarHistoryItem: View {
    let message: CommandPanelModel.Message
    let actions: CommandBarErrorActions?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                hangingGlyph
                    .frame(width: CommandPanelView.glyphWidth)
                    .padding(.leading, CommandPanelView.leadingPadding)
                    .padding(.trailing, CommandPanelView.glyphGap)
                text
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.trailing, CommandPanelView.sheetTextTrailing)
            if let actions {
                CommandBarErrorButtons(actions: actions)
                    .padding(.top, CommandPanelView.sheetSpacing)
            }
        }
    }

    @ViewBuilder private var hangingGlyph: some View {
        switch message.role {
        case .user where message.isSteer:
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .accessibilityLabel(L("Follow-up", "تكملة"))
        case .error:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: .systemRed))
                .accessibilityLabel(L("Error", "مشكلة"))
        default:
            Color.clear.frame(width: 1, height: 1)
        }
    }

    @ViewBuilder private var text: some View {
        switch message.role {
        case .user:
            Text(InArabic.sided(message.text, whole: false))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        case .agent:
            Text(InArabic.sided(message.text, whole: false))
                .font(.system(size: 14))
                .foregroundStyle(.primary)
                .lineSpacing(3)
        case .error:
            Text(CommandPanelCommandText.attributed(InArabic.sided(message.text, whole: false), baseSize: 13))
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineSpacing(2)
        }
    }
}

private struct CommandBarErrorButtons: View {
    let actions: CommandBarErrorActions

    var body: some View {
        HStack(spacing: CommandPanelView.controlGap) {
            Spacer(minLength: 0)
            CommandBarTextButton(title: L("Settings…", "الإعدادات"), prominent: false) { actions.onSettings() }
            if let instruction = actions.retryInstruction {
                CommandBarTextButton(title: actions.goesOn ? L("Continue", "كمّل") : L("Try Again", "جرّب تاني"), prominent: true) { actions.onRetry() }
                    .help(actions.goesOn ? L("Go on with “\(instruction.truncatedForDisplay(60))”", "كمّل «\(instruction.truncatedForDisplay(60))»") : L("Run “\(instruction.truncatedForDisplay(60))” again", "نفّذ «\(instruction.truncatedForDisplay(60))» تاني"))
            }
        }
        .padding(.trailing, CommandPanelView.buttonRowTrailing)
    }
}

/// The error message in primary text (only the glyph is red), then Settings… and Try Again.
private struct CommandBarErrorBody: View {
    let message: CommandPanelModel.Message
    let retryInstruction: String?
    var goesOn = false
    let onRetry: () -> Void
    let onSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CommandPanelCommandText.attributed(InArabic.sided(message.text, whole: false), baseSize: 13))
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, CommandPanelView.textColumnX)
                .padding(.trailing, CommandPanelView.sheetTextTrailing)
            CommandBarErrorButtons(actions: CommandBarErrorActions(retryInstruction: retryInstruction, goesOn: goesOn,
                                                                   onRetry: onRetry, onSettings: onSettings))
                .padding(.top, 14)
        }
        .padding(.bottom, CommandPanelView.sheetBottom)
    }
}

private struct CommandBarConfirm: View {
    let question: String
    let voice: VoiceAnswerHint?
    /// Return / Escape only answer while the panel has keyboard focus; otherwise the keys aren't shown.
    let showsKeys: Bool
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(InArabic.sided(CalmWords.of(question, CalmLook.isArabic)))
                .font(.system(size: 15))
                .foregroundStyle(.primary)
                .lineSpacing(2)
                .lineLimit(12)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, CommandPanelView.textColumnX)
                .padding(.trailing, CommandPanelView.sheetTextTrailing)
            if let voice {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CalmWords.of(voice.text, CalmLook.isArabic)).font(.system(size: 12)).foregroundStyle(.secondary)
                    if let word = voice.word { Text(word).font(.system(size: 20, weight: .bold)) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.16)))
                .padding(.top, 10)
                .padding(.leading, CommandPanelView.textColumnX)
                .padding(.trailing, CommandPanelView.sheetTextTrailing)
            }
            HStack(spacing: CommandPanelView.controlGap) {
                Spacer(minLength: 0)
                CommandBarTextButton(title: L("Cancel", "لأ، استنى"), prominent: false, key: showsKeys ? "esc" : nil) { onAnswer(false) }
                CommandBarTextButton(title: L("Continue", "كمّل"), prominent: true, key: showsKeys ? "↩" : nil) { onAnswer(true) }
            }
            .padding(.top, 14)
            .padding(.trailing, CommandPanelView.buttonRowTrailing)
        }
        .padding(.bottom, CommandPanelView.sheetBottom)
    }
}

/// A scroll area that grows with its content up to `maxHeight`, fades its top edge once scrolled, and
/// optionally stays pinned to the newest item.
private struct CommandBarFadingScroll<Content: View>: View {
    let maxHeight: CGFloat
    let fade: CGFloat
    let pinnedID: UUID?
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0
    @State private var offset: CGFloat = 0
    private let space = "commandBarScroll"

    var body: some View {
        let overflows = contentHeight > maxHeight
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Measured directly: a preference key from inside the scroll view never arrived in this panel,
                    // which left the conversation 1 pt tall (messages, errors included, cut off to a sliver).
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                    .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named(space)).minY }) { offset = $0 }
            }
            .coordinateSpace(name: space)
            .scrollIndicators(overflows ? .automatic : .never)
            .scrollDisabled(!overflows)
            .frame(height: min(max(contentHeight, 1), maxHeight))
            .mask {
                if overflows && offset < -0.5 {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: fade)
                        Color.black
                    }
                } else {
                    Color.black
                }
            }
            .onAppear { scrollToPinned(proxy) }
            .onChange(of: pinnedID) { scrollToPinned(proxy) }
            .onChange(of: contentHeight) { scrollToPinned(proxy) }
        }
    }

    private func scrollToPinned(_ proxy: ScrollViewProxy) {
        guard let pinnedID else { return }
        proxy.scrollTo(pinnedID, anchor: .bottom)
    }
}

// MARK: - Material and edges

private struct CommandBarDebugBackdropKey: EnvironmentKey {
    static let defaultValue = false
}

private struct CommandBarAnimatesKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Snapshot mode: an opaque stand-in for the material (behind-window blur and glass can't be captured offscreen).
    var commandBarDebugBackdrop: Bool {
        get { self[CommandBarDebugBackdropKey.self] }
        set { self[CommandBarDebugBackdropKey.self] = newValue }
    }

    /// False while the bar is off screen: looping animations pause instead of redrawing a hidden window.
    var commandBarAnimates: Bool {
        get { self[CommandBarAnimatesKey.self] }
        set { self[CommandBarAnimatesKey.self] = newValue }
    }
}

extension Color {
    /// The bar's 0.5 pt edge: black 10% in light, white 14% in dark.
    static let commandBarHairline = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.uiIsDark
            ? NSColor.white.withAlphaComponent(0.14)
            : NSColor.black.withAlphaComponent(0.10)
    })
}

/// Liquid Glass where available, else the system popover material; follows light and dark appearance.
private struct CommandBarMaterial: View {
    let radius: CGFloat
    @Environment(\.commandBarDebugBackdrop) private var debugBackdrop

    var body: some View {
        if debugBackdrop {
            Color(nsColor: .windowBackgroundColor).opacity(0.92)
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                Color.clear.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                CommandBarEffectView(radius: radius)
            }
            #else
            CommandBarEffectView(radius: radius)
            #endif
        }
    }
}

/// Behind-window popover material with rounded corners (masked so the blur is clipped too).
private struct CommandBarEffectView: NSViewRepresentable {
    let radius: CGFloat

    final class Coordinator {
        var radius: CGFloat = -1
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = nil
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        guard context.coordinator.radius != radius else { return }
        context.coordinator.radius = radius
        view.maskImage = Self.mask(radius: radius)
    }

    private static func mask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

// MARK: - AppKit bridges

/// Empty space that drags the bar. A click that doesn't move it (3 pt or less) focuses the field instead.
struct CommandPanelDragArea: NSViewRepresentable {
    var onClick: () -> Void = {}
    var onDragStarted: () -> Void = {}
    var onDragEnded: () -> Void = {}

    func makeNSView(context: Context) -> CommandPanelDragView {
        let view = CommandPanelDragView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: CommandPanelDragView, context: Context) {
        view.onClick = onClick
        view.onDragStarted = onDragStarted
        view.onDragEnded = onDragEnded
    }
}

final class CommandPanelDragView: NSView {
    static let clickThreshold: CGFloat = 3
    var onClick: (() -> Void)?
    /// Before the drag loop starts (the controller holds layout until the button is released).
    var onDragStarted: (() -> Void)?
    var onDragEnded: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        // Our own drag loop (not performDrag): the system keeps windows out of the menu bar area and refuses some
        // moves there, and the icon has to be free to go anywhere. Synchronous: returns once the button is released.
        let startMouse = NSEvent.mouseLocation
        let startOrigin = window.frame.origin
        var moved = false
        onDragStarted?()
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                          inMode: .eventTracking, dequeue: true) {
            if next.type == .leftMouseUp { break }
            let now = NSEvent.mouseLocation
            let dx = now.x - startMouse.x, dy = now.y - startMouse.y
            if !moved, hypot(dx, dy) > Self.clickThreshold { moved = true }
            if moved { window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)) }
        }
        if moved { onDragEnded?() } else { onClick?() }
    }
}

/// A borderless single-line NSTextField. Return/Escape go through the field editor's
/// command handling, so input-method composition keeps working.
struct CommandPanelTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 15
    var rightToLeft = false
    var placeholderColor = NSColor.labelColor.withAlphaComponent(0.55)
    let onReturn: () -> Void
    let onEscape: () -> Void
    var onEdit: () -> Void = {}
    let onCreate: (NSTextField) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize, weight: .regular)
        field.textColor = .labelColor
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.setAccessibilityLabel(L("Instruction", "الطلب"))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        applyPlaceholder(to: field, coordinator: context.coordinator)
        onCreate(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        applyPlaceholder(to: field, coordinator: context.coordinator)
        let side: NSTextAlignment = rightToLeft ? .right : .natural
        if field.alignment != side { field.alignment = side }
        // What is being written runs from its own side, also when it starts with an English word.
        let way: NSWritingDirection = (text.contains(where: \.isLetter) ? InArabic.isArabic(text) : rightToLeft) ? .rightToLeft : .leftToRight
        if field.baseWritingDirection != way { field.baseWritingDirection = way }
        if let editor = field.currentEditor(), editor.baseWritingDirection != way { editor.baseWritingDirection = way }
    }

    private func applyPlaceholder(to field: NSTextField, coordinator: Coordinator) {
        guard coordinator.placeholder != placeholder else { return }
        coordinator.placeholder = placeholder
        let side = NSMutableParagraphStyle()
        side.alignment = rightToLeft ? .right : .natural
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: placeholderColor,
            .paragraphStyle: side,
        ])
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandPanelTextField
        var placeholder: String?

        init(parent: CommandPanelTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
            parent.onEdit()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onReturn()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            default:
                return false
            }
        }
    }
}


/// The agent's own picture in the glyph column: it bobs gently while the bar waits and bounces quicker while the
/// agent thinks, so the bar looks like the agents do.
private struct CommandBarAgentFace: View {
    let excited: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.commandBarAnimates) private var animates

    var body: some View {
        if AgentOptions.playfulBar, let skin = AgentIdentity.skin {
            let image = Image(decorative: skin, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)
                .fixedSize()
                .frame(width: 16, height: 16)
            if reduceMotion || !animates {
                image
            } else {
                image.phaseAnimator([0.0, 1.0]) { face, phase in
                    face.offset(y: -phase * (excited ? 2.6 : 1.4))
                        .scaleEffect(x: 1 + phase * 0.04, y: 1 - phase * 0.05, anchor: .bottom)
                } animation: { _ in .easeInOut(duration: excited ? 0.45 : 1.1) }
            }
        } else {
            Circle().fill(Color.uiAccent).frame(width: 7, height: 7)
        }
    }
}

/// The bubble that pops out from under the icon: a rounded body with a small tail pointing up at the icon.
struct BubbleShape: Shape {
    var tailX: CGFloat
    var radius: CGFloat
    var tail: CGFloat

    var animatableData: CGFloat {
        get { tailX }
        set { tailX = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY + tail, width: rect.width, height: max(0, rect.height - tail))
        var path = Path(roundedRect: body, cornerRadius: radius, style: .continuous)
        let x = min(max(tailX, rect.minX + radius + 12), rect.maxX - radius - 12)
        var tip = Path()
        tip.move(to: CGPoint(x: x - 12, y: body.minY + 1))
        tip.addQuadCurve(to: CGPoint(x: x, y: rect.minY + 0.5), control: CGPoint(x: x - 3, y: rect.minY + 3))
        tip.addQuadCurve(to: CGPoint(x: x + 12, y: body.minY + 1), control: CGPoint(x: x + 3, y: rect.minY + 3))
        tip.closeSubpath()
        path.addPath(tip)
        return path
    }
}

private struct IconPose {
    var y: Double = 0
    var rotation: Double = 0
    var sx: Double = 1
    var sy: Double = 1
}

/// The agent, alone and transparent: it sways a little all the time and does a small trick every few seconds.
private struct ChefIcon: View {
    @ObservedObject var model: CommandPanelModel
    let side: CGFloat
    let reduceMotion: Bool
    @Environment(\.commandBarAnimates) private var animates
    @State private var tick = 0
    @State private var hop: Double = 12
    @State private var tilt: Double = 0
    @State private var squash: Double = 0.16

    var body: some View {
        ChefFigure(size: side - 10, still: reduceMotion || !animates)
            .frame(width: side, height: side)
            .phaseAnimator([0.0, 1.0]) { face, phase in
                face.offset(y: reduceMotion ? 0 : -phase * 2.5)
            } animation: { _ in .easeInOut(duration: 1.5) }
            .keyframeAnimator(initialValue: IconPose(), trigger: tick) { face, pose in
                face.scaleEffect(x: pose.sx, y: pose.sy, anchor: .bottom)
                    .rotationEffect(.degrees(pose.rotation), anchor: .bottom)
                    .offset(y: pose.y)
            } keyframes: { _ in
                KeyframeTrack(\.y) {
                    CubicKeyframe(2, duration: 0.1)
                    CubicKeyframe(-hop, duration: 0.2)
                    SpringKeyframe(0, duration: 0.45, spring: .bouncy)
                }
                KeyframeTrack(\.rotation) {
                    CubicKeyframe(0, duration: 0.1)
                    CubicKeyframe(tilt, duration: 0.14)
                    CubicKeyframe(-tilt * 0.8, duration: 0.14)
                    CubicKeyframe(tilt * 0.4, duration: 0.14)
                    SpringKeyframe(0, duration: 0.35, spring: .bouncy)
                }
                KeyframeTrack(\.sx) {
                    CubicKeyframe(1 + squash, duration: 0.1)
                    CubicKeyframe(1 - squash * 0.5, duration: 0.2)
                    SpringKeyframe(1, duration: 0.45, spring: .bouncy)
                }
                KeyframeTrack(\.sy) {
                    CubicKeyframe(1 - squash, duration: 0.1)
                    CubicKeyframe(1 + squash * 0.7, duration: 0.2)
                    SpringKeyframe(1, duration: 0.45, spring: .bouncy)
                }
            }
            .overlay(CommandPanelDragArea(onClick: { model.onRowClicked() }, onDragStarted: { model.onDragStarted() },
                                             onDragEnded: { model.onDragEnded() }))
            .help(L("Ask Chef Driver", "اطلب من شيف"))
            .onChange(of: model.hoverOpen) { _, open in
                if open { perform(hop: 18, tilt: 8, squash: 0.2) }
            }
            .onChange(of: model.gulpTick) { _, _ in perform(hop: 10, tilt: 0, squash: 0.24) }
            .task {
                // A small trick every few seconds while it is resting.
                while !Task.isCancelled {
                    let wait = Double.random(in: 3.2...6.5)
                    do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                    guard !reduceMotion, model.surface == .resting else { continue }
                    switch Int.random(in: 0..<4) {
                    case 0: perform(hop: 16, tilt: 0, squash: 0.18)
                    case 1: perform(hop: 4, tilt: 16, squash: 0.06)
                    case 2: perform(hop: 9, tilt: -9, squash: 0.12)
                    default: perform(hop: 22, tilt: 12, squash: 0.2)
                    }
                }
            }
    }

    private func perform(hop: Double, tilt: Double, squash: Double) {
        guard !reduceMotion else { return }
        self.hop = hop
        self.tilt = tilt
        self.squash = squash
        tick += 1
    }
}

// MARK: - Depth

/// The bubble's thickness: slices of its side, which shift against the front as the pointer moves over it, and a
/// soft shadow behind. The front stays still, so its text stays sharp.
private struct BubbleSlab: View {
    let shape: BubbleShape
    let color: NSColor
    let still: Bool
    @EnvironmentObject private var pointer: CommandBarPointer

    var body: some View {
        GeometryReader { area in
            let at = still ? nil : pointer.location
            let dx = at.map { 0.75 - ($0.x / max(1, area.size.width) - 0.5) * 1.3 } ?? 0.75
            let dy = at.map { 1 - ($0.y / max(1, area.size.height) - 0.5) * 0.5 } ?? 1
            ZStack {
                shape.fill(.black.opacity(0.4)).blur(radius: 8).offset(x: dx * 7, y: dy * 7)
                ForEach([6, 5, 4, 3, 2, 1], id: \.self) { depth in
                    shape.fill(Color(nsColor: color.blended(withFraction: 0.35 + Double(depth) * 0.04, of: .black) ?? color))
                        .offset(x: dx * Double(depth), y: dy * Double(depth))
                }
            }
            .animation(.easeOut(duration: 0.18), value: at)
        }
        .allowsHitTesting(false)
    }
}

private struct Unfold: ViewModifier {
    let closed: Double
    let anchor: UnitPoint
    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - 0.5 * closed, anchor: anchor)
            .rotation3DEffect(.degrees(-78 * closed), axis: (x: 1, y: 0.25, z: 0), anchor: anchor, perspective: 0.3)
            .opacity(1 - closed)
    }
}

private extension AnyTransition {
    /// Swings open from the icon, like a card on a hinge.
    static func unfold(anchor: UnitPoint) -> AnyTransition {
        .modifier(active: Unfold(closed: 1, anchor: anchor), identity: Unfold(closed: 0, anchor: anchor))
    }
}

/// Chef on the icon, solid: he turns to watch the pointer. Falls back to the picture when there is no figure.
struct ChefFigure: View {
    let size: CGFloat
    var still = false
    /// nil: this agent's own colour, the app's mood, and eyes that follow the pointer.
    var hue: Double?
    var mood: ChefMood?
    var gaze: CGVector?

    var body: some View {
        if let hue = hue ?? AgentIdentity.figureHue {
            FigureLayer(side: size * 2.3, hue: hue, still: still, mood: mood, gaze: gaze)
                .frame(width: size * 2.3, height: size * 2.3)
                .shadow(color: .black.opacity(0.4), radius: 4, x: 3, y: 5)
                .frame(width: size, height: size)
        } else {
            SettingsFace(size: size).shadow(color: .black.opacity(0.42), radius: 0, x: 2, y: 3)
        }
    }

    private struct FigureLayer: NSViewRepresentable {
        let side: CGFloat
        let hue: Double
        let still: Bool
        let mood: ChefMood?
        let gaze: CGVector?
        func makeNSView(context: Context) -> FigureView { FigureView(side: side, hue: hue) }
        func updateNSView(_ view: FigureView, context: Context) {
            view.mood = mood
            view.gaze = gaze
            view.still = still
        }
        static func dismantleNSView(_ view: FigureView, coordinator: ()) { view.still = true }
    }
}

final class FigureView: NSView {
    var mood: ChefMood? { didSet { if mood != oldValue { wake() } } }
    var gaze: CGVector? { didSet { if gaze != oldValue { wake() } } }
    private let canvas: ChefCanvas?
    private var pose = ChefPose.rest
    private var goal = ChefPose.rest
    private var look: Timer?
    private lazy var clock = FrameClock { [weak self] in self?.step() }

    var still = true {
        didSet {
            guard still != oldValue else { return }
            look?.invalidate()
            look = nil
            if still {
                clock.stop()
            } else {
                // A slow check; the frame clock runs only while he is turning.
                let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.watchPointer() } }
                timer.tolerance = 0.05
                RunLoop.main.add(timer, forMode: .common)
                look = timer
            }
        }
    }

    init(side: CGFloat, hue: Double) {
        canvas = ChefCanvas(side: side, resolution: (NSScreen.screens.map(\.backingScaleFactor).max() ?? 2) * 1.25, hue: hue)
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        if let canvas { layer = canvas.layer }
        wantsLayer = true
        canvas?.draw(pose)
        feelings = NotificationCenter.default.addObserver(forName: ChefFeelings.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake() }
        }
    }

    deinit { if let feelings { NotificationCenter.default.removeObserver(feelings) } }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        canvas?.draw(pose)
    }

    private var lastFrame: CFTimeInterval = 0
    private var wasAt: CGPoint?
    private var feelings: NSObjectProtocol?

    private func wake() {
        guard !still, let window, window.isVisible else { return }
        clock.run(on: window.screen)
    }

    private func watchPointer() {
        guard let window, window.isVisible else { return }
        if let life = canvas?.chef.life, life.wantsBlink || !life.atRest || mood == .talking { wake() }
        if wasAt != window.frame.origin { wake() }
        let mouse = NSEvent.mouseLocation, me = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
        let dx = gaze.map { Double($0.dx) * 420 } ?? Double(mouse.x - me.x), dy = gaze.map { Double($0.dy) * 420 } ?? Double(mouse.y - me.y)
        let distance = hypot(dx, dy)
        var next = ChefPose.rest
        if distance > 1 {
            let pull = min(1, distance / 420)
            next.yaw = dx / distance * 42 * pull
            next.pitch = -dy / distance * 30 * pull
            (next.lookX, next.lookY) = (dx / distance * pull, dy / distance * pull)
        }
        goal = next
        if abs(goal.yaw - pose.yaw) + abs(goal.pitch - pose.pitch) > 1.5 { wake() }
    }

    private func step() {
        let now = CACurrentMediaTime()
        let gap = now - lastFrame
        guard gap > 0.015 else { return }
        lastFrame = now
        let dt = min(gap, 0.05)
        if gap > 0.5 { canvas?.chef.skip(gap - dt) } // he slept between two frames
        let k = 1 - exp(-dt * 9)
        pose.yaw += (goal.yaw - pose.yaw) * k
        pose.pitch += (goal.pitch - pose.pitch) * k
        pose.lookX += (goal.lookX - pose.lookX) * min(1, k * 2)
        pose.lookY += (goal.lookY - pose.lookY) * min(1, k * 2)
        // Being dragged around ruffles him too.
        var speed = CGVector.zero
        let place = window?.frame.origin
        if let place, let wasAt { speed = CGVector(dx: (place.x - wasAt.x) / dt, dy: -(place.y - wasAt.y) / dt) }
        let moved = place != wasAt
        wasAt = place
        canvas?.chef.advance(dt, pose: pose, mood: mood ?? ChefFeelings.mood, speed: speed)
        canvas?.draw(pose)
        if !moved, mood != .talking, canvas?.chef.life.atRest ?? true, abs(goal.yaw - pose.yaw) + abs(goal.pitch - pose.pitch) < 0.3 { clock.stop() }
    }
}
