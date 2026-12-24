import AVFoundation
import HandCore
import SwiftUI

/// What a hand and a head can do, in the order they are tried.
enum HandLesson: String, CaseIterable, Identifiable {
    case point, click, scroll, palm, lips, flick, maximize, minimize, drag, menu, zoom, thumb, nod, swipe, ear, away
    /// Those that can be switched off.
    var isExtra: Bool { ![.point, .click, .scroll, .palm, .lips].contains(self) }
    var id: String { rawValue }
    private var words: (sign: String, title: String, how: String) {
        switch self {
        case .point: ("hand.point.up.left.fill", "ارفع صباعك", "صباع واحد وباقي الإيد مقفولة، واقفة أو نايمة بالعرض. الدايرة هتمشي معاه.")
        case .click: ("hand.tap.fill", "اقرص عشان تضغط", "لمّ الإبهام على السبابة وافتحهم على طول.")
        case .scroll: ("arrow.up.and.down", "اقرص وحرّك", "خلّي القرصة مقفولة وطلّع إيدك أو نزّلها.")
        case .palm: ("hand.raised.fill", "كف مفتوح", "وش إيدك للكاميرا نص ثانية وشيف شغال: يقف.")
        case .lips: ("speaker.slash.fill", "صباع على البق", "زي «ششش». صوت الجهاز يتقفل، وتكرارها يرجّعه.")
        case .flick: ("arrow.up.arrow.down.square.fill", "زقة لفوق أو لتحت", "كف مفتوح وزقه لفوق: الصفحة تنزل. زقه لتحت: تطلع. وكررها براحتك.")
        case .maximize: ("arrow.up.left.and.arrow.down.right", "قبضة وتفتحها", "اقفل إيدك لحظة وافتحها على الآخر واثبت ثانية: الشباك يملا الشاشة. لو رجّعتها قبل الثانية ما يحصلش حاجة.")
        case .minimize: ("arrow.down.to.line", "كف وتقفله", "افتح إيدك لحظة واقفلها قبضة واثبت ثانية: الشباك ينزل تحت. افتح قبضتك تاني على طول يرجع.")
        case .drag: ("hand.draw.fill", "امسك وانقل", "اقرص واثبت نص ثانية، وبعدها حرّك إيدك. افتح صوابعك مكان ما تحب.")
        case .menu: ("contextualmenu.and.cursorarrow", "صباعين", "وإنت بتشاور، افرد الصباع التاني جنبه. تفتح قايمة الاختيارات.")
        case .zoom: ("plus.magnifyingglass", "كبّر بإيديك الاتنين", "اقرص بالاتنين لحظة، وبعدها بعّدهم عن بعض. قرّبهم عشان تصغّر.")
        case .thumb: ("hand.thumbsup.fill", "إبهام لفوق أو لتحت", "لما شيف يسألك على الخطة: لفوق موافق، ولتحت لأ. الخطوات المهمة زي المسح تتلغي بيه بس.")
        case .nod: ("face.smiling", "هزة الراس", "لنفس السؤال: هز راسك أيوه أو لأ.")
        case .swipe: ("arrow.left.arrow.right", "زقة بالعرض", "كف مفتوح وزقه لليمين أو الشمال. يقفل كارت شيف، ويقلّب الشرايح وإنت بتعرض.")
        case .ear: ("ear.fill", "إيد جنب الودن", "كف مفرود جنب ودنك: شيف يبدأ يسمعك، بدل «يا شيف».")
        case .away: ("figure.walk.departure", "قمت ورجعت", "لو قمت من مكانك وشيف شغال، أول ما ترجع يقول لك وصل لفين.")
        }
    }
    var sign: String { words.sign }
    var title: String { words.title }
    var how: String { words.how }
}

/// What the page, the bar and the menu show of the hand. There is always one, also where no hands are followed (`Hands`).
@MainActor
final class HandModel: ObservableObject {
    static let shared = HandModel()
    let mirror = HandMirror()
    @Published var sight: HandSight?
    @Published var done: Set<HandLesson> = []
    /// In use on the whole Mac; and only tried on the page, where nothing is pressed.
    @Published var isOn = false
    @Published var practises = false
    @Published var trouble: String?
    /// A button under what is wrong, when one click helps.
    @Published var help: (title: String, act: () -> Void)?
    @Published var usesVoice = false
    @Published var today: [String: Int] = [:]
    /// Extra gestures he doesn't want; how quick and how calm the pointer is, 1 as it was made.
    @Published var off: Set<String> = []
    @Published var speed = 1.0
    @Published var calm = 1.0
    @Published var scrollsBack = false
    @Published var hasKeys = false
    /// The settings show the page of the hand next.
    @Published var wantsPage = false
    var changed: () -> Void = {}
    var turn: (Bool) -> Void = { _ in }, practise: (Bool) -> Void = { _ in }, voice: (Bool) -> Void = { _ in }, wrong: () -> Void = {}
}

/// Settings > الإيد: the camera, what can be tried, and what is switched off.
struct HandPage: View {
    @ObservedObject var model = HandModel.shared
    @Environment(\.skin) private var skin
    private let green = Color(nsColor: HandOverlay.green)

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Section {
                row("إيدك بدل الماوس", model.isOn ? "شغّالة دلوقتي على الجهاز كله. وإنت بتكتب أو بتحرّك الماوس، الكف بس هو اللي بيتحسب." : "شغّلها من هنا، أو من علامة الإيد في شريط شيف\(model.hasKeys ? "، أو بـ \(Hands.keys)" : "").",
                    Binding(get: { model.isOn }, set: { model.turn($0) }))
                camera
                HStack(spacing: 10) {
                    if !model.isOn { Button(model.practises ? "وقّف التجربة" : "جرّب هنا الأول") { model.practise(!model.practises) } }
                    Button("آخر إشارة كانت غلط") { model.wrong() }.disabled(count == 0)
                    Spacer()
                    Text("النهارده: \(count) إشارة، \(model.today["wrong"] ?? 0) غلط").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                small("صورة الكاميرا بتتحلل على جهازك لحظة بلحظة، وما بتتحفظش ولا بتتبعت.\(model.isOn ? "" : " وفي التجربة مفيش حاجة بتتضغط في جهازك.")")
            }
            Section {
                ForEach(HandLesson.allCases) { lesson($0) }
            } header: { Text("الحركات") }
            Section {
                slider("سرعة المؤشر", $model.speed, 0.5...1.8, "أبطأ", "أسرع")
                slider("ثبات المؤشر", $model.calm, 0.5...2.5, "أخف", "أثبت")
                row("اعكس زقة فوق وتحت", "زقة لفوق تطلّع الصفحة بدل ما تنزّلها.", Binding(get: { model.scrollsBack }, set: { model.scrollsBack = $0; model.changed() }))
                row("اسمعني وأنا بشاور", "شاور على حاجة وقول «افتح ده». كلامك واسم الحاجة دي بيروحوا لشيف عشان ينفّذ.", Binding(get: { model.usesVoice }, set: { model.voice($0) }))
            } header: { Text("المؤشر والصوت") }
        }
        .environment(\.layoutDirection, .rightToLeft)
        // A moment later the camera's view has its window, or has none any more.
        .onAppear { DispatchQueue.main.async { Hands.shared?.pageMoved() } }
        .onDisappear { model.practise(false); DispatchQueue.main.async { Hands.shared?.pageMoved() } }
    }

    private var camera: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(.black)
            HandCamera(mirror: model.mirror).environment(\.layoutDirection, .leftToRight)
            HandBones(sight: model.sight, color: green)
            if let trouble = model.trouble {
                VStack(spacing: 14) {
                    Text(trouble).font(.system(size: 15, weight: .medium)).multilineTextAlignment(.center)
                    if let help = model.help { Button(help.title, action: help.act).buttonStyle(GlowButtonStyle()) }
                }
                .padding(24).foregroundStyle(.white)
            } else if !model.isOn, !model.practises {
                VStack(spacing: 12) { Image(systemName: "hand.raised.fingers.spread.fill").font(.system(size: 44)).foregroundStyle(green); Text("الكاميرا مقفولة").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)) }
            } else {
                VStack { Spacer(); Text(seen).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 7).background(.black.opacity(0.65), in: Capsule()).padding(12) }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var count: Int { model.today.filter { $0.key != "wrong" }.values.reduce(0, +) }

    private var seen: String {
        guard let sight = model.sight, sight.hand != nil else { return "مش شايف إيدك" }
        switch sight.holding {
        case .maximize: return "اثبت ثانية: الشباك هيملا الشاشة"
        case .minimize: return "اثبت ثانية: الشباك هينزل"
        case .grab: return "اثبت لحظة وهمسكها"
        default: break
        }
        switch sight.shape {
        case .palm: return "كف"
        case .point: return sight.isArmed ? "المؤشر معاك" : "صباع"
        case .pinch: return "قرصة"
        case .two: return "صباعين"
        case .thumbUp: return "إبهام لفوق"
        case .thumbDown: return "إبهام لتحت"
        case .other: return "شايف إيدك"
        }
    }

    private func small(_ text: String) -> some View { Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    private func words(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 14, weight: .semibold, design: skin.design)); small(detail) }
    }
    private func row(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        HStack(spacing: 14) { words(title, detail); Spacer(minLength: 8); switchOf(title, isOn) }
    }
    private func switchOf(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(skin.colour).environment(\.layoutDirection, .leftToRight)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ less: String, _ more: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 14, weight: .semibold, design: skin.design))
            Spacer()
            small(less)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; model.changed() }), in: range).frame(maxWidth: 220).accessibilityLabel(title)
            small(more)
        }
    }

    private func lesson(_ lesson: HandLesson) -> some View {
        let isDone = model.done.contains(lesson)
        return HStack(spacing: 12) {
            Image(systemName: isDone ? "checkmark" : lesson.sign).font(.system(size: 14, weight: .semibold)).foregroundStyle(isDone ? .black : skin.accentWords)
                .frame(width: 34, height: 34).background(isDone ? green : skin.colour.opacity(0.14), in: Circle())
            words(lesson.title, lesson.how)
            if lesson.isExtra {
                Spacer(minLength: 8)
                switchOf(lesson.title, Binding(get: { !model.off.contains(lesson.rawValue) }, set: { if $0 { model.off.remove(lesson.rawValue) } else { model.off.insert(lesson.rawValue) }; model.changed() }))
            }
        }
    }
}

/// Where the user sees himself.
@MainActor
final class HandMirror {
    let layer = CALayer()
    /// The view it is shown in, while there is one.
    fileprivate(set) weak var view: NSView?
    init() { layer.contentsGravity = .resizeAspectFill; layer.masksToBounds = true }
    func show(_ image: CGImage?) { CATransaction.begin(); CATransaction.setDisableActions(true); layer.contents = image; CATransaction.commit() }
}

private struct HandCamera: NSViewRepresentable {
    let mirror: HandMirror
    func makeNSView(context: Context) -> NSView { let view = NSView(); view.layer = mirror.layer; view.wantsLayer = true; mirror.view = view; return view }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct HandBones: View {
    let sight: HandSight?, color: Color
    var body: some View {
        Canvas { context, size in
            guard let sight, let hand = sight.hand else { return }
            func at(_ joint: Joint) -> CGPoint? { hand[joint].map { CGPoint(x: $0.x / sight.width * size.width, y: $0.y * size.height) } }
            let isLive = sight.shape != .other || sight.holding != nil, ink = isLive ? color : .white.opacity(0.75)
            for start in [1, 5, 9, 13, 17] {
                var path = Path(), begun = false
                for joint in [0] + Array(start..<(start + 4)) { if let p = at(Joint(rawValue: joint)!) { if begun { path.addLine(to: p) } else { path.move(to: p); begun = true } } }
                context.stroke(path, with: .color(ink), style: .init(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            }
            for joint in Joint.allCases { if let p = at(joint) { context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.white)) } }
        }.environment(\.layoutDirection, .leftToRight).allowsHitTesting(false)
    }
}
