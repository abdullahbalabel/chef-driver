import ChefCore
import Foundation

/// The desktop app around the engine (on Windows, the C# app). The engine decides what to do; the host reads
/// the screen and carries out single steps. Method names and fields are listed in docs/WINDOWS.md.
@MainActor
public protocol DesktopHost: AnyObject {
    /// Asks the host for something and waits for its answer. Throws `HostError` when the host reports one.
    func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any]
    /// Tells the host something; no answer.
    func notify(_ event: String, _ params: [String: Any])
}

public struct HostError: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Reading loosely typed JSON.
enum JSON {
    static func double(_ value: Any?) -> Double? {
        switch value {
        case let v as Double: return v
        case let v as Int: return Double(v)
        case let v as NSNumber: return v.doubleValue
        default: return nil
        }
    }

    static func int(_ value: Any?) -> Int? { double(value).flatMap { $0.isFinite && abs($0) < 1e15 ? Int($0.rounded()) : nil } }

    /// `[x, y, width, height]`.
    static func rect(_ value: Any?) -> CGRect? {
        guard let numbers = (value as? [Any])?.compactMap(double), numbers.count == 4 else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }

    /// `[x, y]`.
    static func point(_ value: Any?) -> CGPoint? {
        guard let numbers = (value as? [Any])?.compactMap(double), numbers.count == 2 else { return nil }
        return CGPoint(x: numbers[0], y: numbers[1])
    }

    static func array(_ rect: CGRect) -> [Double] {
        [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)]
    }

    static func element(_ value: Any?, id: Int? = nil) -> UIElementInfo? {
        guard let e = value as? [String: Any], let role = e["role"] as? String else { return nil }
        return UIElementInfo(id: id ?? int(e["id"]) ?? 0, role: role, subrole: e["subrole"] as? String,
                             label: e["label"] as? String ?? "", value: e["value"] as? String,
                             frame: rect(e["frame"]) ?? .zero, enabled: e["enabled"] as? Bool ?? true,
                             focused: e["focused"] as? Bool ?? false, selected: e["selected"] as? Bool ?? false,
                             layer: (e["layer"] as? String).flatMap(ElementLayer.init(rawValue:)),
                             dialog: e["dialog"] as? String, valueLength: int(e["valueLength"]))
    }
}

/// `Perceiving` over a `DesktopHost`.
@MainActor
public final class HostPerception: Perceiving {
    private let host: DesktopHost
    /// The longer edge of what the model sees, in pixels.
    public var canvasLongEdge = 1280
    /// What the model saw last; commands refer to it.
    public private(set) var last: ScreenObservation?

    public init(host: DesktopHost) { self.host = host }

    public func observe(includeScreenshot: Bool) async -> ScreenObservation {
        await observe(includeScreenshot: includeScreenshot, wholeDisplay: false)
    }

    public func observe(includeScreenshot: Bool, wholeDisplay: Bool) async -> ScreenObservation {
        let started = ContinuousClock.now
        let answer = try? await host.call("observe", ["screenshot": includeScreenshot, "wholeDisplay": wholeDisplay,
                                                      "longEdge": canvasLongEdge])
        let observation = Self.observation(from: answer ?? [:], longEdge: canvasLongEdge, milliseconds: Self.milliseconds(since: started))
        last = observation
        return observation
    }

    public func forget() { last = nil }

    static func observation(from o: [String: Any], longEdge: Int = 1280, milliseconds: Int) -> ScreenObservation {
        let display = JSON.rect(o["display"]) ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let jpeg = (o["jpeg"] as? String).flatMap { Data(base64Encoded: $0) }
        return ScreenObservation(
            appName: o["app"] as? String ?? "Unknown", bundleID: o["bundle"] as? String,
            pid: Int32(truncatingIfNeeded: JSON.int(o["pid"]) ?? 0), windowTitle: o["title"] as? String,
            canvas: .fitting(display: display, maxLongEdge: longEdge),
            elements: (o["elements"] as? [Any] ?? []).compactMap { JSON.element($0) },
            cursor: JSON.point(o["cursor"]) ?? .zero, screenshotJPEG: jpeg,
            runningApps: o["running"] as? [String] ?? [], truncated: o["truncated"] as? Bool ?? false,
            accessibilityAvailable: o["accessible"] as? Bool ?? !o.isEmpty,
            screenRecordingAvailable: o["canCapture"] as? Bool ?? true, captureMilliseconds: milliseconds)
    }

    static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let parts = start.duration(to: .now).components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }
}
