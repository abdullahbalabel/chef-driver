import ChefCore
import SwiftUI

/// The live voice in Settings > Voice: who talks with the user, what leaves this Mac, which voice, and how long a day.
struct LiveVoiceCard: View {
    @ObservedObject var settings: AppSettings
    @State private var account: LiveAccount?

    private var voices: [(value: String, name: String)] {
        let own = account?.voices.first { $0.id == account?.chosen }?.name
        return [("", "As in ChatGPT" + (own.map { " (\($0))" } ?? ""))] + (account?.voices ?? []).map { ($0.id, $0.name) }
            // The chosen one stays in the list while Codex is asked, or can't be.
            + (settings.liveVoiceName.isEmpty || account?.voices.contains { $0.id == settings.liveVoiceName } == true ? [] : [(settings.liveVoiceName, settings.liveVoiceName.capitalized)])
    }

    var body: some View {
        Section("Who talks with you") {
            GlowChoice(title: "Voice", selection: $settings.liveVoice, options: [(false, "This Mac"), (true, "ChatGPT live voice")])
            if settings.liveVoice {
                VStack(alignment: .leading, spacing: 12) {
                    Text(LiveTexts.privacy).fixedSize(horizontal: false, vertical: true)
                    Text(LiveTexts.privacyArabic).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, .rightToLeft)
                }
                .font(.system(size: 13, weight: .medium))
                small(account?.line ?? "Asking Codex…")
                GlowMenu(title: "Speaks as", selection: $settings.liveVoiceName, options: voices)
                GlowChoice(title: "At most, a day", selection: $settings.liveMinutes, options: [(5, "5 min"), (15, "15 min"), (30, "30 min"), (60, "60 min")])
                small("Used today: \(LiveUse(folder: AppDelegate.liveFolder).minutes) of \(settings.liveMinutes) minutes.")
                small(LiveTexts.use)
            } else {
                small("Everything is heard and said on this Mac.")
            }
        }
        .task(id: settings.liveVoice) {
            guard settings.liveVoice else { account = nil; return }
            account = await LiveAccount.look()
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
