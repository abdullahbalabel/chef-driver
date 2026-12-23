import AppKit
import ChefCore
import Foundation
import WebKit

/// The sound of a live conversation through the web engine of macOS, in a window that nobody sees: it has the live connection (WebRTC).
/// The page is the same as on Windows. The microphone stays with `SpeechListener`, which hands its sound in, so the web engine
/// never asks for one.
@MainActor
final class WebLiveSound: NSObject, LiveSound, WKScriptMessageHandler, WKNavigationDelegate {
    var connected: (() -> Void)?
    var lost: ((String) -> Void)?
    var speaks: ((Bool) -> Void)?
    var heard: (([Float]) -> Void)?

    private var view: WKWebView?
    /// macOS lets a page make sound only when it is in a window: outside of one its sound never starts, and the line never opens.
    private var home: NSWindow?
    private var isHere = false, isOpen = false, micOn = false
    /// Which opening it is: what still comes from an earlier one, or was closed while it began, doesn't count.
    private var turn = 0
    private var waiting: (turn: Int, answer: CheckedContinuation<String, Error>)?

    // MARK: The page

    /// Beside the app's other resources; next to the source in a build without a bundle.
    private static func file(_ name: String) throws -> String {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../windows/ChefDriver/Live")
        for folder in [Bundle.main.resourceURL?.appendingPathComponent("Live"), source].compactMap({ $0 }) {
            if let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) { return text }
        }
        throw LiveProblem(.sound, "\(name) is missing")
    }

    /// In one piece: a page without a server can't load its other files.
    private static func page() throws -> String {
        let worklet = String(decoding: try JSONEncoder().encode(try file("live-worklet.js")), as: UTF8.self)
        var script = try file("live.js").replacingOccurrences(of: "'live-worklet.js'", with: "chefWorklet")
        if ProcessInfo.processInfo.environment["CHEF_MUTE"] == "1" { // for checks: everything goes on, and nobody hears it
            script = script.replacingOccurrences(of: ".connect(context.destination)", with: ".connect((g => (g.gain.value = 0, g.connect(context.destination), g))(context.createGain()))")
        }
        return """
            <!doctype html><meta charset="utf-8"><audio id="kept" muted autoplay></audio>
            <script>
            const chefWorklet = URL.createObjectURL(new Blob([\(worklet)], { type: 'text/javascript' }));
            window.chrome = { webview: { postMessage: m => webkit.messageHandlers.chef.postMessage(m), addEventListener: (_, f) => { window.chefHear = data => { f({ data }); }; } } };
            </script>
            <script>
            \(script)
            </script>
            """
    }

    private func start() throws {
        guard view == nil else { return }
        let page = try Self.page()
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.mediaTypesRequiringUserActionForPlayback = []
        setup.preferences.inactiveSchedulingPolicy = .none // nobody ever sees it, and it must not be put to sleep for that
        setup.userContentController.add(self, name: "chef")
        let made = WKWebView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), configuration: setup)
        made.navigationDelegate = self
        view = made
        home = Self.window(made)
        isHere = false
        made.loadHTMLString(page, baseURL: URL(string: "https://chef.live/")) // a secure address: sound worklets need one
    }

    /// Outside of every screen, see-through and never in the way.
    private static func window(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        (window.alphaValue, window.ignoresMouseEvents, window.hasShadow, window.sharingType) = (0, true, false, .none)
        (window.canHide, window.isExcludedFromWindowsMenu) = (false, true)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.setAccessibilityElement(false)
        window.contentView = view
        window.orderBack(nil)
        return window
    }

    private func drop() {
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "chef")
        view?.navigationDelegate = nil
        view?.stopLoading()
        home?.close()
        (view, home) = (nil, nil)
        isHere = false
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        decisionHandler(url?.host == "chef.live" || url?.absoluteString == "about:blank" ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === view else { return }
        drop()
        fail(LiveProblem(.sound, "the web engine ended"))
    }

    // MARK: Messages

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let p = message.body as? [String: Any], let what = p["what"] as? String else { return }
        if what == "here" { isHere = true; return }
        guard (p["turn"] as? NSNumber)?.intValue == turn else { return }
        switch what {
        case "offer": ended(.success(p["sdp"] as? String ?? ""))
        case "connected": if isOpen { connected?() }
        case "lost": if isOpen { lost?(p["why"] as? String ?? "") }
        case "speaks": speaks?((p["on"] as? NSNumber)?.boolValue == true)
        case "failed": fail(LiveProblem(.sound, "\(p["step"] as? String ?? ""): \(p["why"] as? String ?? "")"))
        default: break
        }
    }

    private func fail(_ problem: LiveProblem) {
        if waiting != nil { ended(.failure(problem)) } else if isOpen { lost?(problem.details) }
    }

    private func ended(_ result: Result<String, Error>) {
        guard let waiting else { return }
        self.waiting = nil
        waiting.answer.resume(with: result)
    }

    private func tell(_ what: String, _ more: [String: Any] = [:]) {
        guard let view, let data = try? JSONSerialization.data(withJSONObject: more.merging(["what": what, "turn": turn]) { $1 }) else { return }
        view.evaluateJavaScript("chefHear(\(String(decoding: data, as: UTF8.self))); 0") { _, _ in }
    }

    // MARK: LiveSound

    func open(isFed: Bool) async throws -> String {
        guard isFed else { throw LiveProblem(.microphone, "the ears here hand the sound in") }
        turn += 1
        let mine = turn
        ended(.failure(LiveProblem(.sound, "closed")))
        do { try start() } catch { throw error as? LiveProblem ?? LiveProblem(.sound, error.localizedDescription) }
        for _ in 0..<150 where !isHere && mine == turn && view != nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard mine == turn else { throw LiveProblem(.sound, "closed") }
        guard isHere else { drop(); throw LiveProblem(.sound, "the page didn't load") }
        (isOpen, micOn) = (true, false)
        let limit = Task { [weak self] in
            try await Task.sleep(for: .seconds(12))
            if self?.waiting?.turn == mine { self?.ended(.failure(LiveProblem(.sound, "no offer"))) }
        }
        defer { limit.cancel() }
        return try await withCheckedThrowingContinuation {
            waiting = (mine, $0)
            tell("open", ["microphone": false])
        }
    }

    func answer(_ sdp: String) { tell("answer", ["sdp": sdp]) }
    func mic(_ on: Bool) { micOn = on; tell("mic", ["on": on]) }
    func gate(_ on: Bool) { tell("gate", ["on": on]) }

    func feed(_ sound: [Float]) {
        guard isOpen, micOn, !sound.isEmpty else { return }
        let small = sound.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        tell("feed", ["sound": small.withUnsafeBytes { Data($0) }.base64EncodedString()])
    }

    func shut() {
        (isOpen, micOn) = (false, false)
        turn += 1
        tell("shut")
        ended(.failure(LiveProblem(.sound, "closed")))
    }

    func stop() { shut(); drop() }
}
