import Foundation

/// Which currencies a text names, and how surely. A limit is in one currency, and "ريال", "$" or "£" alone could be another one: whoever pays
/// alone has to be certain. Every doubt ends in a question to the user.
enum Money {
    enum Mark: Equatable {
        /// It can only be this one: its code, its full name, or a sign of its own.
        case certain(String)
        /// It could be one of these, or something else altogether.
        case vague(Set<String>)
    }

    /// The code of what a routine was saved with: a code, or the name in Arabic that the Windows app once kept.
    static func code(_ kept: String) -> String? {
        if kept == "دولار" { return "USD" } // so it stood in the list
        guard case .certain(let code)? = marks(in: kept).first, marks(in: kept).allSatisfy({ fits($0, code) }) else { return nil }
        return code
    }
    /// It names this currency for sure, and no other.
    static func isCertainly(_ code: String, _ text: String) -> Bool { marks(in: text).contains(.certain(code)) && names(code, text) }
    /// It names this currency, maybe with a word for several, and no other.
    static func names(_ code: String, _ text: String) -> Bool { let all = marks(in: text); return !all.isEmpty && all.allSatisfy { fits($0, code) } }
    private static func fits(_ mark: Mark, _ code: String) -> Bool { switch mark { case .certain(let one): one == code; case .vague(let some): some.contains(code) } }

    // MARK: Reading

    /// A run of letters or digits, or one sign. `raw` as it was written, `word` as `SpokenWords` writes it, `isGlued`:
    /// no space before it.
    private struct Piece { enum Kind { case letters, digits, money, other }; var kind: Kind; var raw: String; var isGlued = false; var word = "" }

    private static func pieces(of text: String) -> [Piece] {
        var all: [Piece] = [], isApart = true
        for scalar in text.unicodeScalars {
            let kind: Piece.Kind
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .format: continue // marks over letters, and signs for the direction
            case .currencySymbol: kind = .money
            case .decimalNumber: kind = .digits
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: kind = .letters
            case .spaceSeparator, .lineSeparator, .paragraphSeparator, .control: isApart = true; continue
            default: kind = .other
            }
            if !isApart, kind == .letters || kind == .digits, all.last?.kind == kind { all[all.count - 1].raw.unicodeScalars.append(scalar) } else { all.append(Piece(kind: kind, raw: String(scalar), isGlued: !isApart)) }
            isApart = false
        }
        return all.map { one in var one = one; if one.kind == .letters { one.word = SpokenWords.of(one.raw).joined() }; return one }
    }

    static func marks(in text: String) -> [Mark] {
        let all = pieces(of: text.replacing(#/\b([Uu])\.\s?([Ss])\b\.?/#) { "\($0.output.1)\($0.output.2)" })
        var found: [Mark] = [], i = 0
        func piece(_ at: Int) -> Piece? { all.indices.contains(at) ? all[at] : nil }
        /// The words before and after, in the same phrase.
        func word(_ at: Int) -> String { piece(at).flatMap { $0.kind == .letters ? $0.word : nil } ?? "" }
        while i < all.count {
            defer { i += 1 }
            let one = all[i]
            if one.kind == .money {
                // US$, CA$, E£: letters right at the sign.
                let before = one.isGlued && piece(i - 1)?.kind == .letters ? piece(i - 1)?.raw ?? "" : ""
                switch one.raw {
                case "$": found.append(before == "US" ? .certain("USD") : .vague(before.isEmpty ? ["USD"] : []))
                case "£": found.append(.vague(before == "E" || before == "LE" || piece(i + 1).map { $0.isGlued && $0.raw == "E" } == true ? ["EGP"] : before.isEmpty ? ["GBP"] : []))
                case "€": found.append(.certain("EUR"))
                case "﷼": found.append(.vague(["SAR"]))
                default: found.append(.vague([]))
                }
                continue
            }
            guard one.kind == .letters else { continue }
            // ر.س, ج.م, د.إ: one letter, a dot, and one letter. With and without the hamza they are two currencies: only as it is written.
            if one.raw.count == 1, piece(i + 1)?.raw == ".", let next = piece(i + 2), next.kind == .letters, next.raw.count == 1, let mark = signs["\(one.raw).\(next.raw)"] {
                // "د.م." is a doctor too: those that are none of the six count at a number, or in brackets.
                let end = piece(i + 3)?.raw == "." ? i + 4 : i + 3
                if mark != .vague([]) || piece(i - 1)?.kind == .digits || piece(end)?.kind == .digits || piece(i - 1)?.raw == "(" { found.append(mark) }
                i += 2
                continue
            }
            let isBeside = piece(i - 1)?.kind == .digits || piece(i + 1)?.kind == .digits, code = one.raw.uppercased()
            // Many codes are words too (ALL, TRY, TOP): then they count in capitals, or after a number.
            if codes.contains(code), one.raw == code || piece(i - 1)?.kind == .digits || plainCodes.contains(code) { found.append(.certain(code)); continue }
            if isBeside, let some = short[code] { found.append(.vague(some)); continue }
            if isBeside, doubtful.contains(one.word) { found.append(.vague([])); continue }
            guard let name = roots(one.word).lazy.compactMap({ names[$0] }).first else { continue }
            let after = roots(word(i + 1)), before = piece(i - 1)?.raw == "us" ? "" : word(i - 1) // "give us dollars"
            if let whose = after.lazy.compactMap({ kinds[$0] }).first ?? kinds[before] ?? (word(i - 2) + " " + before == "saudi arabian" ? "SAR" : word(i - 2) + " " + before == "arab emirates" ? "AED" : nil) {
                // "ريال سعودي" and "Saudi riyals" are certain; "ريال عماني" is another one.
                found.append(name.contains(whose) ? .certain(whose) : .vague([]))
            } else if name == ["EUR"] { found.append(.certain("EUR")) } else { found.append(.vague(name)) }
        }
        return found
    }

    /// "بالريال", "والدينار", "ريالات", "جنيها": the word itself may be in them.
    private static func roots(_ word: String) -> [String] {
        guard let first = word.unicodeScalars.first, first.value > 0x5FF else { return [word] }
        var heads = [word]
        for lead in ["وبال", "بال", "وال", "فال", "كال", "لل", "ال", "ب", "ل", "و", "ف"] where word.hasPrefix(lead) && word.count - lead.count >= 3 { heads.append(String(word.dropFirst(lead.count))) }
        return heads + heads.flatMap { head in ["ات", "ين", "ا", "ه"].filter { head.hasSuffix($0) && head.count - $0.count >= 3 }.map { String(head.dropLast($0.count)) } }
    }

    // MARK: What there is

    private static let signs: [String: Mark] = {
        var all: [String: Mark] = ["ر.س": .certain("SAR"), "ج.م": .certain("EGP"), "د.إ": .certain("AED"), "د.ا": .vague(["AED"])]
        for other in ["ر.ع", "ر.ق", "ر.ي", "ر.ى", "د.ك", "د.ب", "د.أ", "د.ع", "د.ل", "د.ت", "د.ج", "د.م", "ج.س", "ل.ل", "ل.س", "ل.ت"] { all[other] = .vague([]) }
        return all
    }()
    /// Words for money, as `SpokenWords` writes them, and which of the six they can be.
    private static let names: [String: Set<String>] = {
        var all: [String: Set<String>] = [:]
        func add(_ words: String, _ some: Set<String>) { for word in words.split(separator: " ") { all[String(word)] = some } }
        add("ريال riyal riyals rial rials", ["SAR"])
        add("جنيه pound pounds quid", ["EGP", "GBP"])
        add("استرليني sterling", ["GBP"])
        add("درهم دراهم dirham dirhams", ["AED"])
        add("دولار dollar dollars buck bucks", ["USD"])
        add("يورو euro euros", ["EUR"])
        add("دينار دنانير dinar dinars ليره ليرات ليرا lira liras lire روبيه روبيات rupee rupees rupiah يوان yuan renminbi rmb yen روبل ruble rubles rouble roubles فرنك فرنكات franc francs krona kronor krone kroner شيكل شواكل shekel shekels بيزو peso pesos baht ringgit zloty forint تومان toman tomans شلن shilling shillings بيتكوين bitcoin bitcoins btc usdt crypto ethereum", [])
        return all
    }()
    /// Whose it is, right after the word in Arabic and right before it in English ("pounds sterling" too). "": of a country that isn't one of the six.
    private static let kinds: [String: String] = {
        var all = ["سعودي": "SAR", "saudi": "SAR", "مصري": "EGP", "egyptian": "EGP", "اماراتي": "AED", "emirati": "AED", "uae": "AED", "امريكي": "USD", "امريكاني": "USD", "american": "USD", "us": "USD", "states": "USD", "استرليني": "GBP", "sterling": "GBP", "british": "GBP"]
        for other in "عماني قطري يمني ايراني برازيلي سوداني سوري لبناني تركي كندي استرالي سنغافوري نيوزيلندي تايواني جامايكي مغربي كويتي بحريني اردني عراقي ليبي تونسي جزائري صربي انجليزي بريطاني فلسطيني omani qatari yemeni iranian brazilian sudanese syrian lebanese turkish cypriot canadian australian singapore singaporean kong zealand taiwan taiwanese jamaican moroccan kuwaiti bahraini jordanian iraqi libyan tunisian algerian serbian irish falkland gibraltar swiss".split(separator: " ") { all[String(other)] = "" }
        return all
    }()
    /// Shorter ones, beside a number: a QR code is no money.
    private static let short: [String: Set<String>] = ["SR": ["SAR"], "LE": ["EGP"], "DHS": ["AED"], "DH": ["AED"], "KD": [], "BD": [], "QR": [], "RO": [], "JD": [], "RS": [], "TL": [], "NIS": []]
    /// Other words as well: money only beside a number.
    private static let doubtful: Set<String> = ["won", "real", "reais", "rand", "mark", "marks", "sol", "soles", "ين", "eth"]
    /// ISO 4217, and what is used beside it.
    private static let codes = Set("""
    AED AFN ALL AMD ANG AOA ARS AUD AWG AZN BAM BBD BDT BGN BHD BIF BMD BND BOB BRL BSD BTN BWP BYN BZD CAD CDF CHF CLF CLP CNH CNY COP CRC CUC CUP CVE CZK DJF DKK DOP DZD EGP ERN ETB EUR FJD FKP GBP GEL
    GHS GIP GMD GNF GTQ GYD HKD HNL HRK HTG HUF IDR ILS INR IQD IRR ISK JMD JOD JPY KES KGS KHR KMF KPW KRW KWD KYD KZT LAK LBP LKR LRD LSL LYD MAD MDL MGA MKD MMK MNT MOP MRU MUR MVR MWK MXN MYR MZN NAD NGN
    NIO NOK NPR NZD OMR PAB PEN PGK PHP PKR PLN PYG QAR RON RSD RUB RWF SAR SBD SCR SDG SEK SGD SHP SLE SLL SOS SRD SSP STN SVC SYP SZL THB TJS TMT TND TOP TRY TTD TWD TZS UAH UGX USD USN UYU UZS VED VES VND VUV
    WST XAF XAG XAU XCD XCG XOF XPF YER ZAR ZMW ZWL ZWG
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// These are no words: they count however they are written.
    private static let plainCodes: Set<String> = ["SAR", "EGP", "AED", "USD", "EUR", "GBP", "KWD", "QAR", "OMR", "BHD", "JOD", "YER", "IRR", "IQD", "LBP", "SYP", "SDG", "LYD", "TND", "DZD", "ILS", "JPY", "CNY", "CHF", "CAD", "AUD", "NZD", "INR", "PKR", "RUB", "SEK", "NOK", "DKK", "SGD", "HKD", "KRW", "ZAR", "BRL"]
}
