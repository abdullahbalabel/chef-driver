import AppKit
import Darwin

/// Makes one window of an app its key window WITHOUT activating the app or raising the window, the way
/// cua-driver does it (SkyLight records posted to the app's process). With that, keys and clicks posted to a
/// background app are accepted even by apps that only take input in their key window (Word, Save dialogs),
/// and several agents can work in different apps at the same time without taking focus from each other.
/// All symbols are looked up at run time; when one is missing nothing happens and the old path is used.
enum KeyWindow {
    private typealias PostRecordFn = @convention(c) (UnsafeRawPointer, UnsafePointer<UInt8>) -> Int32
    private typealias PIDToPSNFn = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32

    private static let handles: (post: PostRecordFn, psn: PIDToPSNFn)? = {
        _ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        _ = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
        guard let post = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SLPSPostEventRecordTo"),
              let psn = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessForPID") else { return nil }
        return (unsafeBitCast(post, to: PostRecordFn.self), unsafeBitCast(psn, to: PIDToPSNFn.self))
    }()

    private static var lastMade: (pid: pid_t, window: UInt32, at: TimeInterval)?

    /// The topmost normal window of `pid` on screen.
    static func topWindow(pid: pid_t) -> UInt32? {
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        for info in windows where (info[kCGWindowOwnerPID as String] as? Int) == Int(pid) && (info[kCGWindowLayer as String] as? Int) == 0 {
            if let number = info[kCGWindowNumber as String] as? Int { return UInt32(number) }
        }
        return nil
    }

    /// Posts the focus and key-window records for `window` of `pid`. Returns false when the SPI is not available.
    @discardableResult
    static func makeKey(pid: pid_t, window: UInt32? = nil) -> Bool {
        guard let h = handles, let wid = window ?? topWindow(pid: pid) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastMade, last.pid == pid, last.window == wid, now - last.at < 1.5 { return true }
        var psn = [UInt8](repeating: 0, count: 8)
        guard psn.withUnsafeMutableBytes({ h.psn(pid, $0.baseAddress!) }) == 0 else { return false }

        func record(kind: UInt8, key: Bool) -> [UInt8] {
            var r = [UInt8](repeating: 0, count: 0xF8)
            r[0x04] = 0xF8
            r[0x08] = kind
            if key {
                r[0x3A] = 0x10
                for i in 0x20..<0x30 { r[i] = 0xFF }
            }
            let w = wid.littleEndian
            r[0x3C] = UInt8(w & 0xFF); r[0x3D] = UInt8((w >> 8) & 0xFF); r[0x3E] = UInt8((w >> 16) & 0xFF); r[0x3F] = UInt8((w >> 24) & 0xFF)
            return r
        }
        func send(_ bytes: [UInt8]) -> Bool {
            psn.withUnsafeBytes { p in bytes.withUnsafeBufferPointer { h.post(p.baseAddress!, $0.baseAddress!) } } == 0
        }
        var focus = record(kind: 0x0D, key: false)
        focus[0x8A] = 0x01
        var ok = send(focus)
        usleep(120_000)
        for kind: UInt8 in [0x01, 0x02] { ok = send(record(kind: kind, key: true)) && ok }
        usleep(60_000)
        if ProcessInfo.processInfo.environment["CHEF_DEBUG_KEY"] != nil { FileHandle.standardError.write(Data("[keywindow] pid \(pid) window \(wid) ok \(ok)\n".utf8)) }
        if ok { lastMade = (pid, wid, now) }
        return ok
    }
}
