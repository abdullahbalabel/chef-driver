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
        case .point: ("hand.point.up.left.fill", L("Raise a finger", "ارفع صباعك"), L("One finger, the rest of the hand closed, upright or lying across. The circle follows it.", "صباع واحد وباقي الإيد مقفولة، واقفة أو نايمة بالعرض. الدايرة هتمشي معاه."))
        case .click: ("hand.tap.fill", L("Pinch to click", "اقرص عشان تضغط"), L("Bring thumb and forefinger together and open them at once.", "لمّ الإبهام على السبابة وافتحهم على طول."))
        case .scroll: ("arrow.up.and.down", L("Pinch and move", "اقرص وحرّك"), L("Keep the pinch closed and move your hand up or down to scroll.", "خلّي القرصة مقفولة وطلّع إيدك أو نزّلها."))
        case .palm: ("hand.raised.fill", L("Open palm", "كف مفتوح"), L("Show your palm to the camera for half a second while Chef works: he stops.", "وش إيدك للكاميرا نص ثانية وشيف شغال: يقف."))
        case .lips: ("speaker.slash.fill", L("Finger on your lips", "صباع على البق"), L("Like “shh”. The sound of the Mac goes off, and on again when you repeat it.", "زي «ششش». صوت الجهاز يتقفل، وتكرارها يرجّعه."))
        case .flick: ("arrow.up.arrow.down.square.fill", L("Push up or down", "زقة لفوق أو لتحت"), HandKeep.store.bool(forKey: "scrollsBack")
            ? L("Push an open palm up, from the wrist or with your arm: the page goes up. Push it down: it goes down. Quickly there, slowly back, as often as you like.", "كف مفتوح وزقه لفوق، بالرسغ أو بدراعك: الصفحة تطلع. زقه لتحت: تنزل. الزقة بسرعة والرجوع براحة، وكررها زي ما تحب.")
            : L("Push an open palm up, from the wrist or with your arm: the page goes down. Push it down: it goes up. Quickly there, slowly back, as often as you like.", "كف مفتوح وزقه لفوق، بالرسغ أو بدراعك: الصفحة تنزل. زقه لتحت: تطلع. الزقة بسرعة والرجوع براحة، وكررها زي ما تحب."))
        case .maximize: ("arrow.up.left.and.arrow.down.right", L("Open your fist", "قبضة وتفتحها"), L("Close your hand a moment, open it wide and hold a second: the window fills the screen. Close it again before that and nothing happens.", "اقفل إيدك لحظة وافتحها على الآخر واثبت ثانية: الشباك يملا الشاشة. لو رجّعتها قبل الثانية ما يحصلش حاجة."))
        case .minimize: ("arrow.down.to.line", L("Close your palm", "كف وتقفله"), L("Open your hand a moment, make a fist and hold a second: the window goes down. Open the fist right away and it comes back.", "افتح إيدك لحظة واقفلها قبضة واثبت ثانية: الشباك ينزل تحت. افتح قبضتك تاني على طول يرجع."))
        case .drag: ("hand.draw.fill", L("Take and carry", "امسك وانقل"), L("Pinch, hold half a second, then move your hand. Open your fingers where you want it.", "اقرص واثبت نص ثانية، وبعدها حرّك إيدك. افتح صوابعك مكان ما تحب."))
        case .menu: ("contextualmenu.and.cursorarrow", L("Two fingers", "صباعين"), L("While you point, stretch the second finger too, a little apart from the first. The menu of choices opens.", "وإنت بتشاور، افرد الصباع التاني كمان وابعده شوية عن الأول. تفتح قايمة الاختيارات."))
        case .zoom: ("plus.magnifyingglass", L("Zoom with both hands", "كبّر بإيديك الاتنين"), L("Pinch with both a moment, then move them apart. Bring them together to zoom out.", "اقرص بالاتنين لحظة، وبعدها بعّدهم عن بعض. قرّبهم عشان تصغّر."))
        case .thumb: ("hand.thumbsup.fill", L("Thumb up or down", "إبهام لفوق أو لتحت"), L("When Chef asks about his plan: up is yes, down is no. Risky steps such as deleting can only be refused with it.", "لما شيف يسألك على الخطة: لفوق موافق، ولتحت لأ. الخطوات المهمة زي المسح تتلغي بيه بس."))
        case .nod: ("face.smiling", L("A nod", "هزة الراس"), L("For the same question: nod for yes, shake your head for no.", "لنفس السؤال: هز راسك أيوه أو لأ."))
        case .swipe: ("arrow.left.arrow.right", L("Push sideways", "زقة بالعرض"), L("Push an open palm left or right. It closes Chef's card, and turns the slides while you present.", "كف مفتوح وزقه لليمين أو الشمال. يقفل كارت شيف، ويقلّب الشرايح وإنت بتعرض."))
        case .ear: ("ear.fill", L("Hand beside your ear", "إيد جنب الودن"), L("A flat palm beside your ear: Chef starts to listen, in place of “Hey Chef”.", "كف مفرود جنب ودنك: شيف يبدأ يسمعك، بدل «يا شيف»."))
        case .away: ("figure.walk.departure", L("You left and came back", "قمت ورجعت"), L("If you leave while Chef works, he tells you how far he is when you are back.", "لو قمت من مكانك وشيف شغال، أول ما ترجع يقول لك وصل لفين."))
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
    /// What was wrong was said in the other language: it is found again with the next try.
    private var words: Any?
    private init() {
        words = NotificationCenter.default.addObserver(forName: CalmLook.languageChanged, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.trouble = nil; self?.help = nil } }
    }
    var changed: () -> Void = {}
    var turn: (Bool) -> Void = { _ in }, practise: (Bool) -> Void = { _ in }, voice: (Bool) -> Void = { _ in }, wrong: () -> Void = {}
}

/// Settings > Hand: the camera, what can be tried, and what is switched off.
struct HandPage: View {
    @ObservedObject var model = HandModel.shared
    /// The film that is shown, if one is.
    @State private var shown: HandLesson?
    @Environment(\.skin) private var skin
    private let green = Color(nsColor: HandOverlay.green)

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Section {
                row(L("Your hand in place of the mouse", "إيدك بدل الماوس"), model.isOn ? L("On, everywhere on this Mac. While you type or move the mouse, only the open palm counts.", "شغّالة دلوقتي على الجهاز كله. وإنت بتكتب أو بتحرّك الماوس، الكف بس هو اللي بيتحسب.") : L("Turn it on here, or with the hand in Chef's bar\(model.hasKeys ? ", or with \(Hands.keys)" : "").", "شغّلها من هنا، أو من علامة الإيد في شريط شيف\(model.hasKeys ? "، أو بـ \(Hands.keys)" : "")."),
                    Binding(get: { model.isOn }, set: { model.turn($0) }))
                camera
                HStack(spacing: 10) {
                    if !model.isOn { Button(model.practises ? L("Stop trying", "وقّف التجربة") : L("Try it here first", "جرّب هنا الأول")) { model.practise(!model.practises) } }
                    Button(L("The last one was wrong", "آخر إشارة كانت غلط")) { model.wrong() }.disabled(count == 0)
                    Spacer()
                    Text(L("Today: \(count) gestures, \(model.today["wrong"] ?? 0) wrong", "النهارده: \(count) إشارة، \(model.today["wrong"] ?? 0) غلط")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                small(L("The picture of the camera is read on this Mac as it comes, and is neither kept nor sent.\(model.isOn ? "" : " While you try, nothing is pressed on your Mac.")", "صورة الكاميرا بتتحلل على جهازك لحظة بلحظة، وما بتتحفظش ولا بتتبعت.\(model.isOn ? "" : " وفي التجربة مفيش حاجة بتتضغط في جهازك.")"))
            }
            Section {
                if HandFilms.folder != nil {
                    HStack(spacing: 12) {
                        Button { shown = .point } label: { Label(L("Show me how", "وريني إزاي"), systemImage: "play.fill") }.buttonStyle(GlowButtonStyle())
                        small(L("A short film of every gesture. Or click the round sign beside one of them.", "فيلم قصير لكل حركة. أو دوس على العلامة المدورة جنب أي حركة."))
                    }
                }
                ForEach(HandLesson.allCases) { lesson($0) }
            } header: { Text(L("Gestures", "الحركات")) }
            Section {
                slider(L("Pointer speed", "سرعة المؤشر"), $model.speed, 0.5...1.8, L("Slower", "أبطأ"), L("Faster", "أسرع"))
                slider(L("Pointer steadiness", "ثبات المؤشر"), $model.calm, 0.5...2.5, L("Lighter", "أخف"), L("Steadier", "أثبت"))
                row(L("Turn the push up and down around", "اعكس زقة فوق وتحت"), L("A push up moves the page up instead of down.", "زقة لفوق تطلّع الصفحة بدل ما تنزّلها."), Binding(get: { model.scrollsBack }, set: { model.scrollsBack = $0; model.changed() }))
                row(L("Listen while I point", "اسمعني وأنا بشاور"), L("Point at something and say “open this”. Your words and the name of that thing go to Chef, who does it.", "شاور على حاجة وقول «افتح ده». كلامك واسم الحاجة دي بيروحوا لشيف عشان ينفّذ."), Binding(get: { model.usesVoice }, set: { model.voice($0) }))
            } header: { Text(L("Pointer and voice", "المؤشر والصوت")) }
        }
        .sheet(isPresented: Binding(get: { shown != nil }, set: { if !$0 { shown = nil } })) { Dressed { HandTutorial(lesson: $shown, turned: model.scrollsBack).padding(24).frame(width: 760) } }
        // A moment later the camera's view has its window, or has none any more.
        .onAppear {
            DispatchQueue.main.async { Hands.shared?.pageMoved() }
            #if DEBUG
            shown = ProcessInfo.processInfo.environment["HANDS_FILM"].flatMap(HandLesson.init)
            #endif
        }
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
                VStack(spacing: 12) { Image(systemName: "hand.raised.fingers.spread.fill").font(.system(size: 44)).foregroundStyle(green); Text(L("The camera is off", "الكاميرا مقفولة")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)) }
            } else {
                VStack { Spacer(); Text(seen).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 7).background(.black.opacity(0.65), in: Capsule()).padding(12) }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var count: Int { model.today.filter { $0.key != "wrong" }.values.reduce(0, +) }

    private var seen: String {
        guard let sight = model.sight, sight.hand != nil else { return L("I don't see your hand", "مش شايف إيدك") }
        switch sight.holding {
        case .maximize: return L("Hold a second: the window will fill the screen", "اثبت ثانية: الشباك هيملا الشاشة")
        case .minimize: return L("Hold a second: the window will go down", "اثبت ثانية: الشباك هينزل")
        case .grab: return L("Hold a moment and I take it", "اثبت لحظة وهمسكها")
        default: break
        }
        switch sight.shape {
        case .palm: return L("Palm", "كف")
        case .point: return sight.isArmed ? L("You have the pointer", "المؤشر معاك") : L("One finger", "صباع")
        case .pinch: return L("Pinch", "قرصة")
        case .two: return L("Two fingers", "صباعين")
        case .thumbUp: return L("Thumb up", "إبهام لفوق")
        case .thumbDown: return L("Thumb down", "إبهام لتحت")
        case .other: return L("I see your hand", "شايف إيدك")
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
        Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(skin.colour)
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
            Button { if HandFilms.folder != nil { shown = lesson } } label: {
                Image(systemName: isDone ? "checkmark" : lesson.sign).font(.system(size: 14, weight: .semibold)).foregroundStyle(isDone ? .black : skin.accentWords)
                    .frame(width: 34, height: 34).background(isDone ? green : skin.colour.opacity(0.14), in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain).help(L("Show me how", "وريني إزاي")).accessibilityLabel(L("Show me: \(lesson.title)", "وريني: \(lesson.title)")).accessibilityValue(isDone ? L("Done", "اتعملت") : "")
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
