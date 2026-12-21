import AppKit
import SwiftUI

// The Settings window is split into tabs, each with plain explanations, so it is clear what a switch does before it is
// changed. This file holds the tab bar and the two tabs that cover how agents look and work together (Agents) and how
// other apps connect to Chef Driver (Connections).

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, behavior, agents, voice, connections, permissions
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .behavior: return "Behavior"
        case .agents: return "Agents"
        case .voice: return "Voice"
        case .connections: return "Connections"
        case .permissions: return "Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .behavior: return "hand.point.up.left.fill"
        case .agents: return "person.2.fill"
        case .voice: return "waveform"
        case .connections: return "link"
        case .permissions: return "lock.shield.fill"
        }
    }
}

/// The agent's face, the name of the app and the tab buttons.
struct SettingsHeader: View {
    @Binding var tab: SettingsTab

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                face
                    .shadow(color: .black.opacity(0.35), radius: 0, x: 2, y: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Chef Driver")
                        .font(.system(size: 24, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Your agents, how they look and how they work")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
            }
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { item in
                    Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { tab = item } } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.symbol).font(.system(size: 15, weight: .semibold))
                            Text(item.title).font(.system(size: 10.5, weight: .bold, design: .rounded)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.black.opacity(0.55))
                                    .offset(x: 0, y: tab == item ? 3 : 2)
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(tab == item ? Color.white : Color.white.opacity(0.22))
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.black.opacity(0.55), lineWidth: 2)
                            }
                        )
                        .foregroundStyle(tab == item ? Color.black.opacity(0.85) : Color.white)
                        .scaleEffect(tab == item ? 1.05 : 1)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background(Color.uiAccent)
    }

    @ViewBuilder private var face: some View {
        if let skin = AgentIdentity.skin {
            Image(decorative: skin, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 52, height: 52)
        } else {
            Circle().fill(Color.uiAccent).frame(width: 30, height: 30)
        }
    }
}

/// A switch with a title and a plain explanation under it.
struct SettingsToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13.5, weight: .heavy, design: .rounded))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .tint(Color.uiAccent)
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

// MARK: - Agents tab

struct SettingsAgentsTab: View {
    @AppStorage(AgentOptions.Key.splitScreen, store: AgentOptions.store) private var splitScreen = true
    @AppStorage(AgentOptions.Key.background, store: AgentOptions.store) private var background = true
    @AppStorage(AgentOptions.Key.speechBubbles, store: AgentOptions.store) private var speechBubbles = true
    @AppStorage(AgentOptions.Key.flyToBar, store: AgentOptions.store) private var flyToBar = true
    @AppStorage(AgentOptions.Key.playfulBar, store: AgentOptions.store) private var playfulBar = true
    @AppStorage(AgentOptions.Key.islandBar, store: AgentOptions.store) private var islandBar = true

    var body: some View {
        Section {
            SettingsToggleRow(
                title: "Share the screen between agents",
                detail: "When two or more agents work at the same time, each one gets its own part of the screen (halves for two, quarters for four) using macOS window tiling, so they never get in each other's way. Turn off to let every agent use the whole screen.",
                isOn: $splitScreen)
            SettingsToggleRow(
                title: "Work in the background",
                detail: "Agents drive their own app without taking over your mouse and keyboard, so you can keep working. A Save or Open window still needs the real keyboard for a moment. Turn off and the agent uses your real pointer, and any move you make stops it.",
                isOn: $background)
        } header: {
            Text("Working together")
        } footer: {
            Text("These two take effect for the next task.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Section("How agents look") {
            SettingsToggleRow(
                title: "Speech bubbles",
                detail: "A small comic bubble under the agent says what it is doing or what it answers you, in the agent's own colour.",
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
                title: "Island bar",
                detail: "The bar sits in the very top edge of the screen like the Dynamic Island: it wraps around the camera notch, stays small while idle and drops down when you talk to it. Turn off to float the bar below the menu bar. Takes effect after you reopen the app.",
                isOn: $islandBar)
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
