import Foundation

/// What an `open` target is, and whether opening it could run something.
enum OpenTarget: Equatable {
    case web(URL)
    /// A file or folder path.
    case path(String)
    /// `ms-settings:display`, `mailto:…`: whatever program registered the scheme.
    case scheme(String)
    case app(String)

    static func parse(_ raw: String) -> OpenTarget {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return URL(string: text).flatMap { $0.host?.isEmpty == false ? .web($0) : nil } ?? .app(text)
        }
        if isPath(text) { return .path(text) }
        if let colon = text.firstIndex(of: ":"), colon != text.startIndex,
           text[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }),
           !text[..<colon].contains("."), !text.contains(" ") {
            return .scheme(text)
        }
        if looksLikeDomain(text), let url = URL(string: "https://" + text) { return .web(url) }
        return .app(text)
    }

    private static func isPath(_ text: String) -> Bool {
        let c = Array(text.prefix(3))
        if c.count >= 3, c[0].isLetter, c[1] == ":", c[2] == "\\" || c[2] == "/" { return true }
        return text.hasPrefix("\\\\") || text.hasPrefix("~/") || text.hasPrefix("~\\") || text.hasPrefix("%")
    }

    private static func looksLikeDomain(_ text: String) -> Bool {
        guard !text.contains(" "), !text.contains("\\"), let host = text.split(separator: "/").first else { return false }
        let parts = host.split(separator: ":").first?.split(separator: ".", omittingEmptySubsequences: false) ?? []
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }), let tld = parts.last else { return false }
        return (2...12).contains(tld.count) && tld.allSatisfy(\.isLetter) && (webEndings.contains(tld.lowercased()) || !runnable.contains(tld.lowercased()))
    }

    /// Also file types, but a bare name that ends in them is a web site (example.com).
    private static let webEndings: Set<String> = ["com", "py"]

    /// File types that run code when opened, or hold something that does.
    private static let runnable: Set<String> = [
        "exe", "com", "bat", "cmd", "ps1", "psm1", "msi", "msp", "msix", "appx", "vbs", "vbe", "js", "jse", "wsf", "wsh",
        "hta", "scr", "pif", "cpl", "msc", "reg", "lnk", "url", "jar", "py", "pyw", "inf", "gadget", "application", "appref",
        "iso", "img", "vhd", "vhdx", "settingcontent", "library", "search",
    ]

    /// The question to ask first, or nil when opening is harmless: a web page, an app by name, a folder, a document.
    var question: String? {
        switch self {
        case .web: return nil
        case .app(let name):
            // An app name never carries arguments or a script.
            let ext = name.lowercased().split(separator: ".").dropFirst().last.map(String.init) ?? ""
            return Self.runnable.contains(ext) ? "Run “\(name.truncated(60))”?" : nil
        case .scheme(let target):
            return target.lowercased().hasPrefix("ms-settings:") ? nil : "Open “\(target.truncated(60))”? It starts whichever app handles it."
        case .path(let path):
            // Windows drops trailing dots and spaces, and "name.exe::$DATA" still names the program.
            let name = path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? path
            let cleaned = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            let extensions = cleaned.split(whereSeparator: { $0 == "." || $0 == ":" || $0 == " " }).dropFirst().map(String.init)
            if path.hasPrefix("\\\\") { return "Open “\(path.truncated(60))”? It is on another computer." }
            return extensions.contains(where: Self.runnable.contains) ? "Run “\(name.truncated(60))”? Opening it can run a program." : nil
        }
    }
}

extension String {
    func truncated(_ max: Int) -> String { count > max ? prefix(max - 1) + "…" : self }
}
