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
        case .general: return "General"
        case .look: return "Look"
        case .behavior: return "Behavior"
        case .hands: return "Hand · الإيد"
        case .routines: return "Routines"
        case .agents: return "Agents"
        case .voice: return "Voice"
        case .connections: return "Connections"
        case .permissions: return "Permissions"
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
            .help("Copy")
        }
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
        Section("Memory") {
            SettingsToggleRow(
                title: "Remember between tasks",
                detail: "Chef keeps what you ask him to remember, and your last tasks, so “the same as last time” works. It stays in a file on this Mac and goes to your AI model with a task. Passwords and codes are never kept.",
                isOn: $isOn)
            ForEach(Array(content.notes.enumerated()), id: \.offset) { _, note in
                HStack(spacing: 10) {
                    Text(InArabic.sided(note.text)).font(.system(size: 12.5)).multilineTextAlignment(InArabic.isArabic(note.text) ? .trailing : .leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: InArabic.isArabic(note.text) ? .trailing : .leading)
                    Button {
                        AgentOptions.memoryFile.remove(note)
                        content = AgentOptions.memoryFile.load()
                    } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(.borderless)
                        .help("Forget this")
                        .accessibilityLabel("Forget: \(note.text)")
                }
            }
            HStack {
                Text(summary).font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                if !content.notes.isEmpty || !content.tasks.isEmpty { Button("Forget everything") { confirmClear = true } }
            }
        }
        .onAppear { content = AgentOptions.memoryFile.load() }
        .confirmationDialog("Forget everything?", isPresented: $confirmClear) {
            Button("Forget everything", role: .destructive) {
                AgentOptions.memoryFile.clear()
                content = AgentOptions.memoryFile.load()
            }
        } message: {
            Text("Chef's notes and your last tasks are deleted from this Mac.")
        }
    }

    private var summary: String {
        if content.notes.isEmpty && content.tasks.isEmpty { return "Nothing yet. Say for example “remember that my reports go in Excel”." }
        return content.tasks.isEmpty ? "" : content.tasks.count == 1 ? "And your last task with its result." : "And your last \(content.tasks.count) tasks with their results."
    }
}

// MARK: - The card with an answer, and the drawings

struct SettingsCardSection: View {
    private func chooseFolder() {
        let ask = NSOpenPanel()
        (ask.canChooseFiles, ask.canChooseDirectories, ask.canCreateDirectories, ask.directoryURL) = (false, true, true, AgentOptions.cardFolder)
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
        Section("Cards and drawings on the screen") {
            SettingsToggleRow(title: "Always show the result in a card",
                              detail: "When Chef or his team is done, what they found or did comes up in a card, with its links to click on.",
                              isOn: $showsResults)
            if showsResults {
                SettingsToggleRow(title: "Also after small tasks",
                                  detail: "A card also for “I opened Safari”. Off: only when there is something to read.",
                                  isOn: $showsSmallResults)
                SettingsToggleRow(title: "Keep the words in the bubble, too",
                                  detail: "Off: the speech bubble goes when the card comes, so the same words don't stand twice on the screen.",
                                  isOn: $resultsInBubble)
            }
            SettingsToggleRow(title: "Show answers as charts and tables",
                              detail: "When an answer is easier to see, Chef shows a chart, a table, numbers, steps or a drawing next to his words. Every number says where it is from.",
                              isOn: $showsCard)
            if showsCard || showsResults {
                GlowChoice(title: "The card stays", selection: $cardStays, options: [(30, "30 s"), (60, "1 min"), (180, "3 min"), (0, "Until I close it")])
                GlowChoice(title: "Size", selection: $cardSize, options: [("small", "Small"), ("medium", "Medium"), ("large", "Large")])
                GlowChoice(title: "Place", selection: $cardPlace, options: [("left", "Left"), ("middle", "Middle"), ("right", "Right")])
                LabeledContent("Kept cards are saved in") {
                    HStack(spacing: 8) {
                        Text(cardFolder.isEmpty ? "Pictures › Chef" : (cardFolder as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(AgentOptions.cardFolder.path)
                        Button("Choose…", action: chooseFolder)
                        if !cardFolder.isEmpty { Button("Reset") { cardFolder = "" } }
                        Button("Show") { showFolder() }
                    }
                }
                small("The time starts again when you point at the card or ask about it. “Keep” also saves it as a picture. It is as see-through as the calm bar.")
            }
            SettingsToggleRow(title: "Draw on the screen",
                              detail: "Chef may circle something or point at it with an arrow.",
                              isOn: $showDrawings)
            if showDrawings {
                GlowChoice(title: "Drawings stay", selection: $drawingsStay, options: [(10, "10 s"), (30, "30 s"), (0, "Until I clear them")])
            }
            small("To clear the card and the drawings, choose “Clear the Card and Drawings” in Chef's menu at the top of the screen. A new task clears the drawings as well.")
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
                title: "Split work without asking",
                detail: "Off: one agent does your task, and a team starts only when you say “as a team” or press the three-people button, which counts for the next task only. On: a task that needs several apps may go to several agents by itself.",
                isOn: $splitsAlone)
            SettingsToggleRow(
                title: "Share the screen between agents",
                detail: "When two or more agents work at the same time, each one gets its own part of the screen (halves for two, quarters for four) using macOS window tiling, so they never get in each other's way. Turn off to let every agent use the whole screen.",
                isOn: $splitScreen)
            SettingsToggleRow(
                title: "Work in the background",
                detail: "Agents drive their own app without taking over your mouse and keyboard, so with “Pause when I use the mouse or keyboard” off you can keep working. A Save or Open window still needs the real keyboard for a moment.",
                isOn: $background)
        } header: {
            Text("Working together")
        } footer: {
            Text("These take effect for the next task.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Section("How agents look") {
            SettingsToggleRow(
                title: "Speech bubbles",
                detail: "A small comic bubble under the agent shows in writing what it is doing or what it answers you, in the agent's own colour. Whether he also says it aloud is chosen under Voice.",
                isOn: $speechBubbles)
            SettingsToggleRow(
                title: "Fly into the command bar when done",
                detail: "When an agent has nothing more to do, its icon crouches, swoops up and is swallowed by the bar at the top of the screen. Turn off and it just fades away.",
                isOn: $flyToBar)
            SettingsToggleRow(
                title: "Playful command bar",
                detail: "The bar shows the agent's face, a coloured border and a rounded font, bobs while it waits and gulps (squash and stretch, a flash of the agent's colour) when an agent flies in. Turn off for the plain bar.",
                isOn: $playfulBar)
            SettingsToggleRow(
                title: "Follow my screen",
                detail: "With two or more displays the bar jumps to the one your pointer is on, with a little bounce, so it is always where you are looking.",
                isOn: $followScreen)
            SettingsToggleRow(
                title: "Glow around the window an agent controls",
                detail: "A thin, bright frame in the agent's colour appears around the window it is working in, and moves with the window.",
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
                title: "Let other apps send tasks",
                detail: "Opens a small door that works on this Mac only. Another app, such as OpenBot or any tool that understands MCP or plain web requests, can then hand Chef Driver a task and read the result. It needs the secret token below. Risky steps (sending, paying, deleting) still ask you on the screen. Off by default.",
                isOn: $enabled)
            if enabled {
                LabeledContent("Address") {
                    HStack(spacing: 6) {
                        Text("127.0.0.1:")
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        TextField("Port", value: $port, format: .number.grouping(.never))
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                    }
                }
                LabeledContent("Secret token") {
                    HStack(spacing: 8) {
                        Text(tokenNote.isEmpty ? "hidden" : tokenNote).foregroundStyle(.secondary)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(ConnectorToken.current(), forType: .string)
                            tokenNote = "copied"
                        }
                        Button("Make a new one") { confirmNewToken = true }
                    }
                }
            }
        } header: {
            Text("Connector")
        } footer: {
            Text("The token is a long secret that only apps you give it to can use. Making a new one stops every connected app until you give it the new one.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .confirmationDialog("Make a new token?", isPresented: $confirmNewToken) {
            Button("Make a new token", role: .destructive) {
                ConnectorToken.regenerate()
                tokenNote = "new token made"
            }
        } message: {
            Text("Apps that use the old token will stop working.")
        }
        Section {
            Text("Add Chef Driver as an MCP server in the harness (OpenBot, Claude Code or any other that supports MCP). It gets three tools: run_task, get_status and stop_task.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsCodeBlock(text: "{\n  \"mcpServers\": {\n    \"chef-driver\": {\n      \"command\": \"\(executable)\",\n      \"args\": [\"--mcp-stdio\"]\n    }\n  }\n}")
        } header: {
            Text("Connect an MCP harness")
        }
        Section {
            Text("Any program can send a task with a plain web request. The token is read from its file, so it never appears in the command.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsCodeBlock(text: "curl -H \"Authorization: Bearer $(cat \"\(tokenFile)\")\" \\\n  -d '{\"task\":\"open Safari\"}' http://127.0.0.1:\(port)/v1/tasks")
            SettingsCodeBlock(text: "curl -H \"Authorization: Bearer $(cat \"\(tokenFile)\")\" \\\n  http://127.0.0.1:\(port)/v1/status")
            Text("POST /v1/tasks starts a task (one at a time), GET /v1/status shows the state and the reply, POST /v1/stop stops it, and GET /v1/manifest describes all of this for a program.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Connect with a web request")
        }
    }
}
