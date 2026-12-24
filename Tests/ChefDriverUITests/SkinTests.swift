import AppKit
import ChefCore
import SwiftUI
import XCTest
@testable import ChefDriver

/// Setup and Settings wear the look the user chose, and change it without losing what is on the page.
@MainActor
final class SkinTests: XCTestCase {
    override func tearDown() async throws {
        CalmLook.preview = nil
        NSApplication.shared.appearance = nil
    }

    private func light(_ colour: Color) -> Double {
        let c = NSColor(colour).usingColorSpace(.sRGB)!
        func one(_ v: CGFloat) -> Double { let s = Double(v); return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * one(c.redComponent) + 0.7152 * one(c.greenComponent) + 0.0722 * one(c.blueComponent)
    }

    func testEveryWordOfTheCalmLookCanBeRead() {
        for dark in [true, false] {
            let skin = Skin.calm(dark: dark, form: "ring")
            for ground in [skin.calm!.bar, skin.ground!] {
                for (name, words) in [("ink", skin.ink()), ("soft", skin.ink(0.5)), ("accent", skin.accentWords), ("warning", skin.warningWords), ("bad", skin.badWords), ("good", skin.goodWords)] {
                    let (a, b) = (light(words), light(ground))
                    XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5, "\(name), dark: \(dark)")
                }
            }
            let button = (light(skin.calm!.ink), light(skin.onAccent(1)))
            XCTAssertGreaterThanOrEqual((max(button.0, button.1) + 0.05) / (min(button.0, button.1) + 0.05), 4.5)
        }
    }

    func testTheFirstLookKeepsItsColours() {
        XCTAssertEqual(Skin.classic.ink(0.72), .white.opacity(0.72))
        XCTAssertEqual(Skin.classic.fill(0.08), .primary.opacity(0.08))
        XCTAssertEqual(Skin.classic.colour, Look.lime)
        XCTAssertEqual(Skin.classic.radius(22), 22)
        XCTAssertNil(Skin.classic.ground)
    }

    /// What a page inside `Dressed` saw.
    private final class Seen { var skins: [Skin] = []; var ids: Set<UUID> = []; var schemes: [ColorScheme] = [] }
    private struct Probe: View {
        let seen: Seen
        @State private var id = UUID()
        @Environment(\.skin) private var skin
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            let _ = (seen.skins.append(skin), seen.ids.insert(id), seen.schemes.append(scheme))
            Text("page").frame(width: 100, height: 40)
        }
    }

    func testTheLookChangesInPlaceThereAndBack() {
        CalmLook.preview = [CalmLook.Key.style: "classic", CalmLook.Key.tone: "dark"]
        let seen = Seen()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Dressed(isDarkInClassic: true) { Probe(seen: seen) })
        func settle() { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)); window.contentView?.layoutSubtreeIfNeeded() }
        settle()
        XCTAssertEqual(seen.skins.last, .classic)
        for (style, tone, form) in [("calm", "dark", "ring"), ("calm", "light", "arrow"), ("classic", "light", "arrow"), ("calm", "dark", "chef"), ("classic", "dark", "ring"), ("calm", "light", "ring")] {
            CalmLook.preview = [CalmLook.Key.style: style, CalmLook.Key.tone: tone, CalmLook.Key.form: form]
            settle()
            XCTAssertEqual(seen.skins.last, style == "classic" ? .classic : .calm(dark: tone == "dark", form: form))
            XCTAssertEqual(seen.schemes.last, style == "classic" || tone == "dark" ? .dark : .light)
            XCTAssertEqual(window.appearance?.name, style == "classic" || tone == "dark" ? .darkAqua : .aqua)
        }
        XCTAssertEqual(seen.ids.count, 1, "the page was built again, and what was typed is lost")
    }

    /// Settings in the first look and the calm look "like macOS" follow the Mac, also right after the calm look was the other way round.
    func testItFollowsTheMac() {
        let app = NSApplication.shared, seen = Seen()
        CalmLook.preview = [CalmLook.Key.style: "calm", CalmLook.Key.tone: "dark"]
        app.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Dressed { Probe(seen: seen) })
        func settle() { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)); window.contentView?.layoutSubtreeIfNeeded() }
        settle()
        XCTAssertEqual(seen.schemes.last, .dark)
        seen.schemes = []
        CalmLook.preview = [CalmLook.Key.style: "classic", CalmLook.Key.tone: "dark"]
        settle()
        XCTAssertFalse(seen.schemes.contains(.dark), "a flash of the wrong tone")
        XCTAssertEqual(seen.schemes.last, .light)
        CalmLook.preview = [CalmLook.Key.style: "calm", CalmLook.Key.tone: "system"]
        for (name, scheme) in [(NSAppearance.Name.darkAqua, ColorScheme.dark), (.aqua, .light)] {
            app.appearance = NSAppearance(named: name)
            settle()
            XCTAssertEqual(seen.schemes.last, scheme)
            XCTAssertEqual(seen.skins.last, .calm(dark: scheme == .dark, form: "ring"))
        }
        XCTAssertEqual(seen.ids.count, 1)
    }

    /// The real Settings page: a field that somebody is writing in stays, with its words.
    func testWhatWasTypedStays() throws {
        CalmLook.preview = [CalmLook.Key.style: "classic", CalmLook.Key.language: "en"]
        let suite = "app.chefdriver.tests.skin"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let before = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let settings = SettingsWindowController(settings: AppSettings(defaults: defaults), claudeStatus: { ClaudeStatus() }, permissions: DemoPermissions(), autosavesFrame: false, tab: .general)
        settings.debugShowUnseen()
        defer { settings.close() }
        let window = try XCTUnwrap(NSApplication.shared.windows.first { !before.contains(ObjectIdentifier($0)) && $0.title == "Chef Driver Settings" })
        func settle(_ time: Double = 0.2) { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(time)) }
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        settle(0.8)
        let field = try XCTUnwrap(fields(window.contentView!).first { $0.isEditable && ($0.placeholderString ?? $0.placeholderAttributedString?.string ?? "").hasPrefix("Type any") })
        XCTAssertTrue(window.makeFirstResponder(field))
        field.currentEditor()?.insertText("half a na")
        settle()
        for (style, tone) in [("calm", "dark"), ("classic", "dark"), ("calm", "light"), ("calm", "dark"), ("classic", "light"), ("calm", "light")] {
            CalmLook.preview = [CalmLook.Key.style: style, CalmLook.Key.tone: tone, CalmLook.Key.language: "en"]
            settle()
            XCTAssertTrue(fields(window.contentView!).contains { $0 === field }, "\(style) \(tone)")
            XCTAssertEqual(field.stringValue, "half a na", "\(style) \(tone)")
        }
    }

    /// Choosing in the "Pick my look." step goes to the same place the bar reads.
    func testChoosing() {
        CalmLook.preview = [:]
        CalmLook.choose(CalmLook.Key.style, "calm")
        XCTAssertTrue(CalmLook.isOn)
        CalmLook.choose(CalmLook.Key.style, "classic")
        XCTAssertFalse(CalmLook.isOn)
    }
}
