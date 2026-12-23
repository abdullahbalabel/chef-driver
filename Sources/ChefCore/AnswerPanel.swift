import Foundation

/// An answer to look at: a few ready parts the app draws itself. The model fills them with data as JSON; it never sends
/// anything that runs. Every number has to come from something the model has really read, or is worked out here from
/// such numbers, and the panel says where they are from.
public struct AnswerPanel: Codable, Equatable, Sendable {
    public struct Source: Codable, Equatable, Sendable {
        public var text: String
        /// http or https only.
        public var url: String?
    }
    public struct Series: Codable, Equatable, Sendable {
        public var name: String
        /// One for each label; nil where there is none.
        public var values: [Double?]
    }
    public struct Card: Codable, Equatable, Sendable {
        public var label: String
        public var value: String
        public var note: String?
    }
    /// For a drawing, in a space of 100 by 60 with 0,0 at the top left.
    public struct Shape: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case box, circle, line, arrow, text }
        public var kind: Kind
        public var x: Double
        public var y: Double
        /// Width and height; for a line or an arrow, where it ends.
        public var w: Double
        public var h: Double
        public var text: String?
        /// One of the look's own colours: 0 to 4.
        public var color: Int
    }
    public struct Part: Codable, Equatable, Sendable {
        /// `text` is only written by the app itself, for what a task came to.
        public enum Kind: String, Codable, Sendable { case bars, line, pie, table, cards, steps, drawing, text }
        public var kind: Kind
        public var title: String?
        /// Stands behind the numbers: "ر.س", "%".
        public var unit: String?
        public var labels: [String] = []
        public var series: [Series] = []
        public var columns: [String] = []
        public var rows: [[String]] = []
        public var cards: [Card] = []
        public var steps: [String] = []
        /// Which step it is about, from 1.
        public var at: Int?
        public var shapes: [Shape] = []
        /// Paragraphs, for `text`.
        public var lines: [String] = []

        init(_ kind: Kind) { self.kind = kind }
    }

    public var title: String
    public var parts: [Part]
    public var sources: [Source]
    /// Some numbers were worked out from others here.
    public var computed = false
    /// The model read a picture of the screen, so the app can't check every number itself.
    public var fromPicture = false
    /// What a task came to, in Chef's own words, not an answer the model laid out. `about`: what he was asked.
    public var isResult = false
    public var about: String?

    public static let maxParts = 3, maxPoints = 40, maxSeries = 4, maxRows = 30, maxColumns = 6, maxCards = 8, maxSteps = 10, maxShapes = 30, maxText = 160

    public static let rules = """
    # Showing an answer
    When the answer is easier to see than to hear (a comparison, a trend, several values, steps, how something is laid out), show it in a small panel and add one short `say` with the point of it. Not for a plain yes, a single fact, or when the user wants something done.
    show {"title":"…","parts":[…],"sources":[{"text":"costs.xlsx, Sheet1","url":"https://…"}]}     all on one line; url only when there is one
    Up to 3 parts, each one of:
    {"kind":"bars","unit":"SAR","labels":["Oct","Nov"],"series":[{"name":"Sales","values":[120,150]}]}     also "line" (over time) and "pie" (shares, one series)
    {"kind":"table","columns":["Hotel","Price"],"rows":[["Diwan","5216"],["Ruh","4050"]]}
    {"kind":"cards","cards":[{"label":"Total","value":"18220","note":"6 invoices"}]}
    {"kind":"steps","steps":["Open Settings","Choose Sound"],"at":1}
    {"kind":"drawing","shapes":[{"kind":"box","x":5,"y":5,"w":30,"h":15,"text":"Door","color":0},{"kind":"arrow","x":35,"y":12,"w":60,"h":12}]}     space 100 x 60; box, circle, line, arrow (w,h is where it ends), text
    - Numbers only from what you have read here: the screen, a file, a page, the user. Look them up first; never from memory, never estimated. The app checks each one and refuses the panel otherwise.
    - Don't calculate. Write {"sum":[…]}, {"average":[…]}, {"minus":[a,b]}, {"times":[a,b]} or {"percent":[part,whole]} in place of a number and the app works it out.
    - `sources` says where the numbers are from.
    - There is one panel. `show` again changes it: when the user wants it as a table, sorted, or with something added, send the whole panel new. An open one comes to you as <panel>.
    """

    /// What is wrong with it, for the model.
    public struct Problem: Error, Equatable { public let message: String }

    // MARK: Reading

    /// Reads what the model wrote, works out what it left to the app, and checks every number against what it has read.
    public static func read(_ json: String, known: KnownFacts) throws -> AnswerPanel {
        guard let data = json.data(using: .utf8), let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem(message: "the JSON after show can't be read; it must be one line of valid JSON")
        }
        var reader = Reader(known: known)
        var panel = AnswerPanel(title: Reader.text(raw["title"]) ?? "", parts: [], sources: [])
        guard !panel.title.isEmpty else { throw Problem(message: "the panel needs a title") }
        let parts = raw["parts"] as? [[String: Any]] ?? (raw["kind"] != nil ? [raw] : [])
        guard !parts.isEmpty else { throw Problem(message: "the panel has no parts") }
        guard parts.count <= maxParts else { throw Problem(message: "a panel has at most \(maxParts) parts") }
        panel.parts = try parts.map { try reader.part($0) }
        for source in raw["sources"] as? [Any] ?? [] {
            let fields = source as? [String: Any]
            guard let text = Reader.text(fields?["text"] ?? source), !text.isEmpty else { continue }
            let url = (fields?["url"] as? String).flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil ? $0.absoluteString : nil }
            panel.sources.append(Source(text: text, url: url))
        }
        if !reader.unknown.isEmpty {
            throw Problem(message: "these numbers are in nothing you have read here: \(reader.unknown.prefix(8).joined(separator: ", ")). Read them first (open the page or the file), or let the app work them out with sum, average, minus, times or percent")
        }
        if reader.hasNumbers {
            guard !panel.sources.isEmpty else { throw Problem(message: "the panel shows numbers, so it needs `sources`: where they are from") }
            guard known.sawPicture || panel.sources.contains(where: { known.mentions($0.text) || known.mentions($0.url ?? "") }) else { throw Problem(message: "none of the sources is something you have read here; name the file, page or app the numbers are really from") }
        }
        panel.computed = reader.computed
        panel.fromPicture = reader.unsure
        return panel
    }

    // MARK: What a task came to

    /// The result of a task as a card: each agent's words on their own, and the links in them to click on. nil: there is nothing to
    /// show. `withSmall`: also "I opened Safari."
    public static func result(_ said: String, of task: String, withSmall: Bool = true) -> AnswerPanel? {
        let text = said.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: { $0.isLetter || $0.isNumber }), withSmall || !isSmall(text), !isQuestion(text) else { return nil }
        let arabic = InArabic.isArabic(LiveWords.withoutLabel(text))
        var panel = AnswerPanel(title: arabic ? "النتيجة" : "The result", parts: [], sources: [])
        panel.isResult = true
        let asked = task.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        panel.about = asked.isEmpty ? nil : asked.count > 110 ? String(asked.prefix(109)) + "…" : asked
        var links: [String] = []
        /// A link is named by its place, unless it came with a name; the address itself is long, and says nothing.
        func linked(_ line: String) -> String {
            line.replacing(namedLink) { match in
                let (name, url) = (String(match.output.1), String(match.output.2))
                if !links.contains(url), URL(string: url)?.host != nil { links.append(url); panel.sources.append(Source(text: name, url: url)) }
                return name
            }.replacing(linkInText) { match in
                let raw = String(match.output), url = address(raw)
                guard let host = URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") else { return raw }
                if !links.contains(url) {
                    links.append(url)
                    let same = links.filter { URL(string: $0)?.host?.replacingOccurrences(of: "www.", with: "") == host }.count
                    panel.sources.append(Source(text: same > 1 ? "\(host) \(same)" : host, url: url))
                }
                return (panel.sources.first { $0.url == url }?.text ?? host) + raw.dropFirst(url.count)
            }
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).map({ $0.trimmingCharacters(in: .whitespaces) }) where line.contains(where: { $0.isLetter || $0.isNumber }) {
            let rest = LiveWords.withoutLabel(line)
            if rest != line || panel.parts.isEmpty {
                var part = Part(.text)
                if rest != line { part.title = line.split(separator: ":", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } }
                panel.parts.append(part)
            }
            let clean = LiveWords.withoutForm(linked(rest))
            if !clean.isEmpty { panel.parts[panel.parts.count - 1].lines.append(clean) }
        }
        panel.parts.removeAll(where: \.lines.isEmpty)
        return panel.parts.isEmpty ? nil : panel
    }

    /// He only asks something back: that is no result.
    static func isQuestion(_ text: String) -> Bool { text.count <= 200 && !text.contains("\n") && !text.contains("http") && (text.hasSuffix("?") || text.hasSuffix("؟")) && LiveWords.sentences(text).count == 1 }
    nonisolated(unsafe) private static let namedLink = #/!?\[([^\]\n]+)\]\((https?://(?:[^()\s]|\([^()\s]*\))+)\)/#
    nonisolated(unsafe) private static let linkInText = #/https?://[^\s<>«»“”"،؛|]+/#
    /// Without what belongs to the sentence around it. A bracket that was opened inside the address is a part of it.
    private static func address(_ raw: String) -> String {
        var url = Substring(raw)
        while let last = url.last, ".,;:!?؟]}'*".contains(last) || last == ")" && url.filter({ $0 == ")" }).count > url.filter({ $0 == "(" }).count { url.removeLast() }
        return String(url)
    }

    /// "I opened a new tab.": done, and nothing to look at.
    static func isSmall(_ text: String) -> Bool { text.count <= 90 && !text.contains("\n") && !text.contains(where: \.isNumber) && !text.contains("http") }

    /// The panel as the model gets it back when the user wants something changed.
    public var forModel: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return "<panel> (open on the screen now; `show` changes it)\n\(json.replacingOccurrences(of: "<", with: "‹"))\n</panel>"
    }

    private struct Reader {
        let known: KnownFacts
        var unknown: [String] = [], hasNumbers = false, computed = false, unsure = false

        static func text(_ value: Any?) -> String? {
            guard let text = value as? String ?? (value as? NSNumber).map({ AnswerPanel.plain($0.doubleValue) }) else { return nil }
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return line.count > maxText ? String(line.prefix(maxText - 1)) + "…" : line
        }

        /// A number as it is written, or a sum the app works out.
        mutating func number(_ value: Any?) throws -> Double? {
            if value == nil || value is NSNull { return nil }
            if let work = value as? [String: Any] { return try calculate(work) }
            guard let number = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap({ KnownFacts.numbers(in: $0).first }) else { throw Problem(message: "“\(Self.text(value) ?? "?")” is not a number") }
            check(number, as: AnswerPanel.plain(number))
            return number
        }

        private mutating func check(_ number: Double, as written: String) {
            hasNumbers = true
            guard !known.has(number) else { return }
            if known.sawPicture { unsure = true } else { unknown.append(written) }
        }

        private mutating func calculate(_ work: [String: Any]) throws -> Double {
            guard work.count == 1, let (name, raw) = work.first, let list = raw as? [Any], !list.isEmpty, list.count <= 200 else { throw Problem(message: "write a calculation like {\"sum\":[1,2]}") }
            let values = try list.compactMap { try number($0) }
            computed = true
            let result: Double
            switch (name, values.count) {
            case ("sum", _): result = values.reduce(0, +)
            case ("average", 1...): result = values.reduce(0, +) / Double(values.count)
            case ("minus", 2): result = values[0] - values[1]
            case ("times", 2): result = values[0] * values[1]
            case ("percent", 2) where values[1] != 0: result = values[0] / values[1] * 100
            default: throw Problem(message: "\(name) can't be worked out from \(values.count) numbers")
            }
            guard result.isFinite else { throw Problem(message: "\(name) has no result") }
            return (result * 100).rounded() / 100
        }

        /// A cell or a value: a text, with every number in it checked, or a calculation.
        mutating func cell(_ value: Any?) throws -> String {
            if let work = value as? [String: Any] { return AnswerPanel.shown(try calculate(work)) }
            if let number = value as? NSNumber, !(value is String) { check(number.doubleValue, as: AnswerPanel.plain(number.doubleValue)); return AnswerPanel.shown(number.doubleValue) }
            let text = Self.text(value) ?? ""
            for ways in KnownFacts.written(in: text) { check(ways.first(where: known.has) ?? ways[0], as: AnswerPanel.plain(ways[0])) }
            // "5216" alone is easier to read as "5,216"; a year stays a year.
            if let number = Double(text), abs(number) >= 10000 { return AnswerPanel.shown(number) }
            return text
        }

        mutating func part(_ raw: [String: Any]) throws -> Part {
            let names = ["bar": "bars", "chart": "bars", "column": "bars", "columns": "bars", "facts": "cards", "list": "steps"]
            let name = (raw["kind"] as? String ?? raw["type"] as? String ?? "").lowercased()
            guard let kind = Part.Kind(rawValue: names[name] ?? name), kind != .text else { throw Problem(message: "there is no part “\(name)”; use bars, line, pie, table, cards, steps or drawing") }
            var part = Part(kind)
            part.title = Self.text(raw["title"])
            part.unit = Self.text(raw["unit"]).map { String($0.prefix(12)) }
            func needs(_ fine: Bool, _ what: String) throws { if !fine { throw Problem(message: "\(kind.rawValue) needs \(what)") } }
            switch kind {
            case .bars, .line, .pie:
                part.labels = (raw["labels"] as? [Any] ?? []).compactMap(Self.text)
                let lists = raw["series"] as? [[String: Any]] ?? (raw["values"] != nil ? [["values": raw["values"]!]] : [])
                try needs(!part.labels.isEmpty && part.labels.count <= maxPoints, "1 to \(maxPoints) labels")
                try needs((1...(kind == .pie ? 1 : maxSeries)).contains(lists.count), kind == .pie ? "one series" : "1 to \(maxSeries) series")
                for list in lists {
                    let values = try (list["values"] as? [Any] ?? []).map { try number($0) }
                    try needs(values.count == part.labels.count, "one value for each label")
                    try needs(kind != .pie || values.allSatisfy { ($0 ?? -1) >= 0 } && values.contains { ($0 ?? 0) > 0 }, "values that aren't negative")
                    part.series.append(Series(name: Self.text(list["name"]) ?? "", values: values))
                }
            case .table:
                part.columns = (raw["columns"] as? [Any] ?? []).compactMap(Self.text)
                let rows = raw["rows"] as? [[Any]] ?? []
                try needs((1...maxColumns).contains(part.columns.count), "1 to \(maxColumns) columns")
                try needs((1...maxRows).contains(rows.count), "1 to \(maxRows) rows")
                part.rows = try rows.map { row in try needs(row.count == part.columns.count, "as many cells in each row as there are columns"); return try row.map { try cell($0) } }
            case .cards:
                let cards = raw["cards"] as? [[String: Any]] ?? []
                try needs((1...maxCards).contains(cards.count), "1 to \(maxCards) cards")
                part.cards = try cards.map { Card(label: Self.text($0["label"] ?? $0["title"]) ?? "", value: try cell($0["value"]), note: try $0["note"].map { try cell($0) }) }
            case .steps:
                part.steps = (raw["steps"] as? [Any] ?? []).compactMap(Self.text)
                try needs((1...maxSteps).contains(part.steps.count), "1 to \(maxSteps) steps")
                part.at = (raw["at"] as? NSNumber)?.intValue
            case .drawing:
                let shapes = raw["shapes"] as? [[String: Any]] ?? []
                try needs((1...maxShapes).contains(shapes.count), "1 to \(maxShapes) shapes")
                part.shapes = try shapes.map { shape in
                    guard let kind = (shape["kind"] as? String ?? shape["shape"] as? String).flatMap(Shape.Kind.init(rawValue:)) else { throw Problem(message: "a shape is a box, circle, line, arrow or text") }
                    func at(_ key: String, _ most: Double) -> Double { min(max((shape[key] as? NSNumber)?.doubleValue ?? 0, 0), most) }
                    return Shape(kind: kind, x: at("x", 100), y: at("y", 60), w: at("w", 100), h: at("h", 60), text: Self.text(shape["text"]), color: Int(at("color", 4)))
                }
            case .text: break
            }
            return part
        }
    }

    // MARK: Writing numbers

    /// "18220", "0.5".
    static func plain(_ number: Double) -> String { number == number.rounded() && abs(number) < 1e15 ? String(Int64(number)) : String(number) }

    /// "18,220", "0.5".
    public static func shown(_ number: Double) -> String {
        let text = plain((number * 100).rounded() / 100)
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard abs(number) >= 1000, abs(number) < 1e15, let whole = parts.first else { return text }
        var out = ""
        for (i, digit) in whole.reversed().enumerated() { if i > 0, i % 3 == 0, digit != "-" { out.append(",") }; out.append(digit) }
        return String(out.reversed()) + (parts.count > 1 ? "." + parts[1] : "")
    }
}

/// The numbers and words in everything the model has got to read in this conversation.
public struct KnownFacts: Sendable {
    private var numbers: Set<Double> = []
    private var words: Set<String> = []
    /// It also got a picture, and what is in that isn't known here.
    public var sawPicture = false

    public init() {}

    public mutating func add(_ text: String) {
        for number in Self.numbers(in: text) { numbers.insert(Self.key(number)) }
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where word.count >= 3 && word.contains(where: \.isLetter) { words.insert(String(word)) }
    }

    private static func key(_ number: Double) -> Double { (abs(number) * 1e4).rounded() / 1e4 }

    func has(_ number: Double) -> Bool {
        let wanted = Self.key(number)
        // 5.2 for "5.24" and 18 for "18.0": rounding is fine, inventing isn't.
        return numbers.contains(wanted) || numbers.contains { known in [1.0, 10, 100].contains { (known * $0).rounded() / $0 == wanted } }
    }

    func mentions(_ text: String) -> Bool {
        let common: Set<String> = ["the", "and", "from", "www", "com", "https", "http", "org", "net", "web", "page", "site", "file", "screen", "source", "data"]
        return text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0.count >= 3 && !common.contains(String($0)) && words.contains(String($0)) }
    }

    /// Every number in a text, however it is written: 18,220 or 18.220,50 or ١٨٢٢٠.
    static func numbers(in text: String) -> [Double] { written(in: text).flatMap { $0 } }

    /// The same, one number at a time with the ways it can be read ("1.234" is 1.234 or 1234).
    static func written(in text: String) -> [[Double]] {
        var plain = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0660...0x0669: plain.append(Character(UnicodeScalar(scalar.value - 0x0660 + 48)!))
            case 0x06F0...0x06F9: plain.append(Character(UnicodeScalar(scalar.value - 0x06F0 + 48)!))
            case 0x066C: plain.append(",")
            case 0x066B: plain.append(".")
            default: plain.unicodeScalars.append(scalar)
            }
        }
        return plain.matches(of: #/\d+(?:[.,]\d+)*/#).compactMap { match -> [Double]? in
            let raw = String(match.output)
            let commas = raw.filter { $0 == "," }.count, dots = raw.filter { $0 == "." }.count
            let plain = raw.replacingOccurrences(of: ",", with: ""), other = raw.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            let tail = raw.reversed().prefix { $0 != "," && $0 != "." }.count
            let ways: [String]
            switch (commas, dots) {
            case (0, 0): ways = [raw]
            case (0, 1): ways = tail == 3 ? [raw, other] : [raw]
            case (0, _): ways = [other]
            case (1, 0): ways = tail == 3 ? [plain] : [other]
            case (_, 0): ways = [plain]
            default: ways = [raw.lastIndex(of: ".")! > raw.lastIndex(of: ",")! ? plain : other]
            }
            let numbers = ways.compactMap(Double.init)
            return numbers.isEmpty ? nil : numbers
        }
    }
}
