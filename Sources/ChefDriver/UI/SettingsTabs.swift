import AppKit
import ChefCore
import SwiftUI

// The Settings window is split into tabs, each with plain explanations, so it is clear what a switch does before it is
// changed. This file holds the tab bar and the two tabs that cover how agents look and work together (Agents) and how
// other apps connect to Chef Driver (Connections).

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, look, behavior, hands, routines, agents, voice, connections, permissions
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("General", "عام")
        case .look: return L("Look & language", "الشكل واللغة")
        case .behavior: return L("Behavior", "طريقة الشغل")
        case .hands: return L("Hand", "الإيد")
        case .routines: return L("Routines", "الروتين")
        case .agents: return L("Agents", "الوكلاء")
        case .voice: return L("Voice", "الصوت")
        case .connections: return L("Connections", "الربط")
        case .permissions: return L("Permissions", "الأذونات")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .look: return "paintpalette.fill"
        case .behavior: return "hand.point.up.left.fill"
        case .hands: return "hand.raised.fill"
        case .routines: return "arrow.triangle.2.circlepath"
        case .agents: return "person.2.fill"
        case .voice: return "waveform"
        case .connections: return "link"
        case .permissions: return "lock.shield.fill"
        }
    }
}

/// A switch with a title and a plain explanation under it.
struct SettingsToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    @Environment(\.skin) private var skin

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold, design: skin.design))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(GlowToggleStyle())
        .padding(.vertical, 3)
    }
}

/// A short block of text or code the user can copy.
struct SettingsCodeBlock: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help(L("Copy", "انسخ"))
        }
        .environment(\.layoutDirection, .leftToRight) // code
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

// MARK: - Memory

/// The switch, and what is kept now: every note can be removed, or everything at once.
struct SettingsMemorySection: View {
    @AppStorage(AgentOptions.Key.memory, store: AgentOptions.store) private var isOn = true
    @State private var content = AgentOptions.memoryFile.load()
    @State private var confirmClear = false

    var body: some View {
        Section(L("Memory", "الذاكرة")) {
            SettingsToggleRow(
                title: L("Remember between tasks", "افتكر من مهمة للتانية"),
                detail: L("Chef keeps what you ask him to remember, and your last tasks, so “the same as last time” works. It stays in a file on this Mac and goes to your AI model with a task. Passwords and codes are never kept.", "شيف بيحفظ اللي تطلب منه يفتكره، وآخر مهامك، عشان «زي المرة اللي فاتت» تنفع. ده بيفضل في ملف على جهازك، وبيروح للموديل مع المهمة. كلمات السر والأكواد عمرها ما بتتحفظ."),
                isOn: $isOn)
            ForEach(Array(content.notes.enumerated()), id: \.offset) { _, note in
                HStack(spacing: 10) {
                    Text(InArabic.sided(note.text)).font(.system(size: 12.5)).multilineTextAlignment(InArabic.isArabic(note.text) == CalmLook.isArabic ? .leading : .trailing).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: InArabic.isArabic(note.text) == CalmLook.isArabic ? .leading : .trailing)
                    Button {
                        AgentOptions.memoryFile.remove(note)
                        content = AgentOptions.memoryFile.load()
                    } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(.borderless)
                        .help(L("Forget this", "انسى دي"))
                        .accessibilityLabel(L("Forget: \(note.text)", "انسى: \(note.text)"))
                }
            }
            HStack {
                Text(summary).font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                if !content.notes.isEmpty || !content.tasks.isEmpty { Button(L("Forget everything", "انسى كل حاجة")) { confirmClear = true } }
            }
        }
        .onAppear { content = AgentOptions.memoryFile.load() }
        .confirmationDialog(L("Forget everything?", "أنسى كل حاجة؟"), isPresented: $confirmClear) {
            Button(L("Forget everything", "انسى كل حاجة"), role: .destructive) {
                AgentOptions.memoryFile.clear()
                content = AgentOptions.memoryFile.load()
            }
            Button(L("Cancel", "إلغاء"), role: .cancel) {}
        } message: {
            Text(L("Chef's notes and your last tasks are deleted from this Mac.", "ملاحظات شيف وآخر مهامك هتتحذف من الجهاز ده."))
        }
    }

    private var summary: String {
        if content.notes.isEmpty && content.tasks.isEmpty { return L("Nothing yet. Say for example “remember that my reports go in Excel”.", "مفيش حاجة لسه. قول مثلًا «افتكر إن تقاريري بتتكتب في الإكسيل».") }
        return content.tasks.isEmpty ? "" : content.tasks.count == 1 ? L("And your last task with its result.", "ومعاهم آخر مهمة ليك ونتيجتها.") : L("And your last \(content.tasks.count) tasks with their results.", "ومعاهم آخر \(counted(content.tasks.count, "", one: "مهمة", two: "مهمتين", few: "مهام", many: "مهمة")) ليك ونتايجها.")
    }
}

// MARK: - The card with an answer, and the drawings

struct SettingsCardSection: View {
    private func chooseFolder() {
        let ask = NSOpenPanel()
        (ask.canChooseFiles, ask.canChooseDirectories, ask.canCreateDirectories, ask.directoryURL) = (false, true, true, AgentOptions.cardFolder)
        (ask.prompt, ask.message) = (L("Choose", "اختار"), L("Kept cards are saved in this folder.", "الكروت اللي تحتفظ بيها هتتحفظ في الفولدر ده."))
        if ask.runModal() == .OK, let folder = ask.url { cardFolder = folder.path }
    }
    /// The folder only exists once something was kept.
    private func showFolder() {
        let folder = AgentOptions.cardFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @AppStorage(AgentOptions.Key.visualAnswers, store: AgentOptions.store) private var showsCard = true
    @AppStorage(AgentOptions.Key.cardStays, store: AgentOptions.store) private var cardStays = 180
    @AppStorage(AgentOptions.Key.cardSize, store: AgentOptions.store) private var cardSize = "medium"
    @AppStorage(AgentOptions.Key.cardPlace, store: AgentOptions.store) private var cardPlace = "right"
    @AppStorage(AgentOptions.Key.cardFolder, store: AgentOptions.store) private var cardFolder = ""
    @AppStorage(AgentOptions.Key.showsResults, store: AgentOptions.store) private var showsResults = true
    @AppStorage(AgentOptions.Key.showsSmallResults, store: AgentOptions.store) private var showsSmallResults = true
    @AppStorage(AgentOptions.Key.resultsInBubble, store: AgentOptions.store) private var resultsInBubble = false
    @AppStorage(AgentOptions.Key.showDrawings, store: AgentOptions.store) private var showDrawings = true
    @AppStorage(AgentOptions.Key.drawingsStay, store: AgentOptions.store) private var drawingsStay = AgentOptions.drawingsStayBefore(AgentOptions.store)

    var body: some View {
        Section(L("Cards and drawings on the screen", "الكروت والرسم على الشاشة")) {
            SettingsToggleRow(title: L("Always show the result in a card", "ورّيني النتيجة في كارت دايمًا"),
                              detail: L("When Chef or his team is done, what they found or did comes up in a card, with its links to click on.", "لما شيف أو فريقه يخلّص، اللي لقاه أو عمله بيظهر في كارت، ومعاه لينكاته تدوس عليها."),
                              isOn: $showsResults)
            if showsResults {
                SettingsToggleRow(title: L("Also after small tasks", "وبعد المهام الصغيرة كمان"),
                                  detail: L("A card also for “I opened Safari”. Off: only when there is something to read.", "كارت حتى لو قال «فتحت البرنامج». لو مقفول: بيظهر بس لما يكون فيه حاجة تتقري."),
                                  isOn: $showsSmallResults)
                SettingsToggleRow(title: L("Keep the words in the bubble, too", "سيب الكلام في الفقاعة كمان"),
                                  detail: L("Off: the speech bubble goes when the card comes, so the same words don't stand twice on the screen.", "لو مقفول: الفقاعة بتختفي لما الكارت يظهر، عشان نفس الكلام ما يبقاش مرتين على الشاشة."),
                                  isOn: $resultsInBubble)
            }
            SettingsToggleRow(title: L("Show answers as charts and tables", "ورّيني الإجابات في رسوم وجداول"),
                              detail: L("When an answer is easier to see, Chef shows a chart, a table, numbers, steps or a drawing next to his words. Every number says where it is from.", "لما الإجابة تتفهم أسهل بالعين، شيف بيوريك رسم بياني أو جدول أو أرقام أو خطوات جنب كلامه. وكل رقم مكتوب جه منين."),
                              isOn: $showsCard)
            if showsCard || showsResults {
                GlowChoice(title: L("The card stays", "الكارت بيفضل"), selection: $cardStays, options: [(30, L("30 s", "30 ثانية")), (60, L("1 min", "دقيقة")), (180, L("3 min", "3 دقايق")), (0, L("Until I close it", "لحد ما أقفله"))])
                GlowChoice(title: L("Size", "الحجم"), selection: $cardSize, options: [("small", L("Small", "صغير")), ("medium", L("Medium", "وسط")), ("large", L("Large", "كبير"))])
                GlowChoice(title: L("Place", "المكان"), selection: $cardPlace, options: [("left", L("Left", "شمال")), ("middle", L("Middle", "في النص")), ("right", L("Right", "يمين"))])
                LabeledContent(L("Kept cards are saved in", "الكروت اللي تحتفظ بيها بتتحفظ في")) {
                    HStack(spacing: 8) {
                        Text(cardFolder.isEmpty ? L("Pictures › Chef", "الصور، فولدر Chef") : "\u{200E}" + (cardFolder as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(AgentOptions.cardFolder.path)
                        Button(L("Choose…", "اختار…"), action: chooseFolder)
                        if !cardFolder.isEmpty { Button(L("Reset", "رجّعه")) { cardFolder = "" } }
                        Button(L("Show", "ورّيني")) { showFolder() }
                    }
                }
                small(L("The time starts again when you point at the card or ask about it. “Keep” also saves it as a picture. It is as see-through as the calm bar.", "الوقت بيبدأ من الأول لما تقف على الكارت أو تسأل عنه. «احتفظ بها» بتحفظه صورة كمان. وشفافيته زي شفافية الشريط الهادي."))
            }
            SettingsToggleRow(title: L("Draw on the screen", "ارسم على الشاشة"),
                              detail: L("Chef may circle something or point at it with an arrow.", "شيف ممكن يحط دايرة على حاجة أو يشاور عليها بسهم."),
                              isOn: $showDrawings)
            if showDrawings {
                GlowChoice(title: L("Drawings stay", "الرسم بيفضل"), selection: $drawingsStay, options: [(10, L("10 s", "10 ثواني")), (30, L("30 s", "30 ثانية")), (0, L("Until I clear them", "لحد ما أمسحه"))])
            }
            small(L("To clear the card and the drawings, choose “Clear the Card and Drawings” in Chef's menu at the top of the screen. A new task clears the drawings as well.", "عشان تمسح الكارت والرسم، اختار «امسح الكارت والرسم» من قايمة شيف فوق الشاشة. ومع كل مهمة جديدة الرسم بيتمسح لوحده."))
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Agents tab

struct SettingsAgentsTab: View {
    @AppStorage(AgentOptions.Key.splitScreen, store: AgentOptions.store) private var splitScreen = true
    @AppStorage(AgentOptions.Key.background, store: AgentOptions.store) private var background = true
    @AppStorage(AgentOptions.Key.speechBubbles, store: AgentOptions.store) private var speechBubbles = true
    @AppStorage(AgentOptions.Key.flyToBar, store: AgentOptions.store) private var flyToBar = true
    @AppStorage(AgentOptions.Key.playfulBar, store: AgentOptions.store) private var playfulBar = true
    @AppStorage(AgentOptions.Key.windowGlow, store: AgentOptions.store) private var windowGlow = true
    @AppStorage(AgentOptions.Key.followScreen, store: AgentOptions.store) private var followScreen = true
    @AppStorage(AgentOptions.Key.splitsAlone, store: AgentOptions.store) private var splitsAlone = false

    var body: some View {
        Section {
            SettingsToggleRow(
                title: L("Work as a team", "اشتغلوا فريق"),
                detail: L("On: a task that needs several apps goes to several agents by itself. Off: one agent does your task, unless you say “as a team”. It is the same switch as the three-people button in the bar: change it here or there.", "لو شغال: المهمة اللي محتاجة كذا برنامج بتتوزع على كذا وكيل لوحدها. لو مقفول: وكيل واحد بيعمل شغلك، إلا لو قلت «كفريق». ده هو نفس زرار التلات أشخاص اللي في الشريط: اللي تغيّره هنا بيتغيّر هناك."),
                isOn: $splitsAlone)
            SettingsToggleRow(
                title: L("Share the screen between agents", "قسّم الشاشة بين الوكلاء"),
                detail: L("When two or more agents work at the same time, each one gets its own part of the screen (halves for two, quarters for four) using macOS window tiling, so they never get in each other's way. Turn off to let every agent use the whole screen.", "لما وكيلين أو أكتر يشتغلوا مع بعض، كل واحد بياخد جزء من الشاشة (نص لاتنين، وربع لأربعة)، عشان محدش يعطّل التاني. اقفله لو عايز كل وكيل ياخد الشاشة كلها."),
                isOn: $splitScreen)
            SettingsToggleRow(
                title: L("Work in the background", "اشتغلوا في الخلفية"),
                detail: L("Agents drive their own app without taking over your mouse and keyboard, so with “Pause when I use the mouse or keyboard” off you can keep working. A Save or Open window still needs the real keyboard for a moment.", "كل وكيل بيشتغل في برنامجه من غير ما ياخد منك الماوس والكيبورد. فلو «استنى لما أستخدم الماوس أو الكيبورد» مقفول، تقدر تكمّل شغلك. شباك الحفظ أو الفتح بس بيحتاج الكيبورد لحظة."),
                isOn: $background)
        } header: {
            Text(L("Working together", "الشغل مع بعض"))
        } footer: {
            Text(L("These take effect for the next task.", "دي بتبدأ من المهمة الجاية.")).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Section(L("How agents look", "شكل الوكلاء")) {
            SettingsToggleRow(
                title: L("Speech bubbles", "فقاعات الكلام"),
                detail: L("A small comic bubble under the agent shows in writing what it is doing or what it answers you, in the agent's own colour. Whether he also says it aloud is chosen under Voice.", "فقاعة صغيرة تحت الوكيل مكتوب فيها بيعمل إيه أو بيرد عليك بإيه، بلونه هو. أما هيقولها بصوته ولا لأ، فده من صفحة الصوت."),
                isOn: $speechBubbles)
            SettingsToggleRow(
                title: L("Fly into the command bar when done", "يطير للشريط لما يخلّص"),
                detail: L("When an agent has nothing more to do, its icon crouches, swoops up and is swallowed by the bar at the top of the screen. Turn off and it just fades away.", "لما الوكيل يخلّص شغله، بينط لفوق والشريط اللي فوق الشاشة بيبلعه. لو قفلته بيختفي بهدوء."),
                isOn: $flyToBar)
            SettingsToggleRow(
                title: L("Playful command bar", "شريط مرح"),
                detail: L("The bar shows the agent's face, a coloured border and a rounded font, bobs while it waits and gulps (squash and stretch, a flash of the agent's colour) when an agent flies in. Turn off for the plain bar.", "الشريط عليه وش الوكيل وإطار ملوّن وخط مدوّر، وبيتهز وهو مستني، وبيبلع الوكيل لما يطير له. اقفله لو عايز الشريط العادي."),
                isOn: $playfulBar)
            SettingsToggleRow(
                title: L("Follow my screen", "امشي ورا شاشتي"),
                detail: L("With two or more displays the bar jumps to the one your pointer is on, with a little bounce, so it is always where you are looking.", "لو عندك أكتر من شاشة، الشريط بينط للشاشة اللي الماوس عليها، عشان يبقى دايمًا قدام عينك."),
                isOn: $followScreen)
            SettingsToggleRow(
                title: L("Glow around the window an agent controls", "نور حوالين الشباك اللي الوكيل ماسكه"),
                detail: L("A thin, bright frame in the agent's colour appears around the window it is working in, and moves with the window.", "إطار رفيع ومنوّر بلون الوكيل بيظهر حوالين الشباك اللي بيشتغل فيه، وبيتحرك معاه."),
                isOn: $windowGlow)
        }
    }
}

// MARK: - Connections tab

struct SettingsConnectionsTab: View {
    @AppStorage(AgentOptions.Key.connectorEnabled, store: AgentOptions.store) private var enabled = false
    @AppStorage(AgentOptions.Key.connectorPort, store: AgentOptions.store) private var port = AgentOptions.defaultConnectorPort
    @State private var tokenNote = ""
    @State private var confirmNewToken = false

    private var executable: String { Bundle.main.executablePath ?? "/Applications/ChefDriver.app/Contents/MacOS/ChefDriver" }
    private var tokenFile: String { "$HOME/Library/Application Support/ChefDriver/connector-token" }

    var body: some View {
        Section {
            SettingsToggleRow(
                title: L("Let other apps send tasks", "خلّي برامج تانية تبعت مهام"),
                detail: L("Opens a small door that works on this Mac only. Another app, such as OpenBot or any tool that understands MCP or plain web requests, can then hand Chef Driver a task and read the result. It needs the secret token below. Risky steps (sending, paying, deleting) still ask you on the screen. Off by default.", "بيفتح باب صغير بيشتغل على الجهاز ده بس. ساعتها برنامج تاني، زي OpenBot، يقدر يدّي شيف درايفر مهمة ويقرا نتيجتها. لازم يكون معاه المفتاح السري اللي تحت. الخطوات الخطرة (الإرسال والدفع والحذف) بتسألك على الشاشة برضه. ومقفول من الأساس."),
                isOn: $enabled)
            if enabled {
                LabeledContent(L("Address", "العنوان")) {
                    HStack(spacing: 6) {
                        Text("127.0.0.1:")
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        TextField(L("Port", "رقم المنفذ"), value: $port, format: .number.grouping(.never))
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                    }
                    .environment(\.layoutDirection, .leftToRight) // the number stands behind the address
                }
                LabeledContent(L("Secret token", "المفتاح السري")) {
                    HStack(spacing: 8) {
                        Text(tokenNote.isEmpty ? L("hidden", "مخفي") : tokenNote).foregroundStyle(.secondary)
                        Button(L("Copy", "انسخ")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(ConnectorToken.current(), forType: .string)
                            tokenNote = L("copied", "اتنسخ")
                        }
                        Button(L("Make a new one", "اعمل واحد جديد")) { confirmNewToken = true }
                    }
                }
            }
        } header: {
            Text(L("Connector", "الموصّل"))
        } footer: {
            Text(L("The token is a long secret that only apps you give it to can use. Making a new one stops every connected app until you give it the new one.", "المفتاح ده سر طويل، ومحدش يستخدمه غير البرامج اللي تدّيهولها. لو عملت واحد جديد، كل البرامج المربوطة بتقف لحد ما تاخد الجديد."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .confirmationDialog(L("Make a new token?", "أعمل مفتاح جديد؟"), isPresented: $confirmNewToken) {
            Button(L("Make a new token", "اعمل مفتاح جديد"), role: .destructive) {
                ConnectorToken.regenerate()
                tokenNote = L("new token made", "اتعمل مفتاح جديد")
            }
            Button(L("Cancel", "إلغاء"), role: .cancel) {}
        } message: {
            Text(L("Apps that use the old token will stop working.", "البرامج اللي معاها المفتاح القديم هتقف."))
        }
        Section {
            Text(L("Add Chef Driver as an MCP server in the harness (OpenBot, Claude Code or any other that supports MCP). It gets three tools: run_task, get_status and stop_task.", "انسخ الإعداد ده وحطه في برنامج الوكلاء اللي عندك (زي OpenBot أو Claude Code). بعدها يقدر يبعت لشيف مهمة، ويسأل عن حالتها، ويوقفها."))
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsCodeBlock(text: "{\n  \"mcpServers\": {\n    \"chef-driver\": {\n      \"command\": \"\(executable)\",\n      \"args\": [\"--mcp-stdio\"]\n    }\n  }\n}")
        } header: {
            Text(L("Connect an MCP harness", "اربط برنامج وكلاء"))
        }
        Section {
            Text(L("Any program can send a task with a plain web request. The token is read from its file, so it never appears in the command.", "أي برنامج يقدر يبعت مهمة بطلب ويب عادي. المفتاح بيتقري من ملفه، فمش بيظهر في الأمر."))
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsCodeBlock(text: "curl -H \"Authorization: Bearer $(cat \"\(tokenFile)\")\" \\\n  -d '{\"task\":\"open Safari\"}' http://127.0.0.1:\(port)/v1/tasks")
            SettingsCodeBlock(text: "curl -H \"Authorization: Bearer $(cat \"\(tokenFile)\")\" \\\n  http://127.0.0.1:\(port)/v1/status")
            Text(L("POST /v1/tasks starts a task (one at a time), GET /v1/status shows the state and the reply, POST /v1/stop stops it, and GET /v1/manifest describes all of this for a program.", "الأمر الأول بيبدأ مهمة (واحدة في المرة)، والتاني بيوريك الحالة والرد."))
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } header: {
            Text(L("Connect with a web request", "اربط بطلب ويب"))
        }
    }
}
