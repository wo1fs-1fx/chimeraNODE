import Foundation

/// What a node, a cell or a formula works out to.
public enum Value: Equatable, Sendable {
    case empty
    case number(Double)
    case text(String)
    case bool(Bool)
    case list([Value])
    case error(FormulaError)

    public var isError: Bool { if case .error = self { return true }; return false }
    public var error: FormulaError? { if case .error(let e) = self { return e }; return nil }
    public var number: Double? { if case .number(let d) = self { return d }; return nil }
    public var isEmpty: Bool { self == .empty }

    /// As JSON, for agents.
    public var json: JSON {
        switch self {
        case .empty: return .null
        case .number(let d): return .number(d)
        case .text(let s): return .string(s)
        case .bool(let b): return .bool(b)
        case .list(let l): return .array(l.map(\.json))
        case .error(let e): return ["error": .string(e.code), "message": .string(e.message)]
        }
    }
}

// MARK: - Literals

/// Reads what someone typed into a cell: "42", "1,250.5", "-$4.5B", "12%", "300k", "132 kWh", "TRUE", "EU".
public enum Literal {
    public static func parse(_ raw: String) -> Value {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .empty }
        switch t.lowercased() {
        case "true": return .bool(true)
        case "false": return .bool(false)
        default: break
        }
        if let n = number(t) { return .number(n) }
        return .text(t)
    }

    /// The number in a text, or nil when the text is not a number (with an optional ~, currency
    /// sign, thousands commas, a %, a k/M/B/T multiplier, or a short unit after a space).
    public static func number(_ text: String) -> Double? { typed(text)?.value }

    /// A number as it was typed: "$4.5B" has a sign and a multiplier, "132 kWh" a unit.
    struct Typed {
        var value: Double
        /// "~" or "≈". It's still the number to count with: a total that skipped "~1,800" would be wrong without a word.
        var about = ""
        var sign: String?
        var percent = false
        var multiplied = false
        var unit: String?
    }

    static func typed(_ text: String) -> Typed? {
        var sign: String?
        var s = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        let about = s.prefix { "~≈".contains($0) }
        s = s.dropFirst(about.count).drop(while: { $0 == " " })
        guard !s.isEmpty, about.count < 2 else { return nil }
        var negative = false
        if s.hasPrefix("("), s.hasSuffix(")") { negative = true; s = s.dropFirst().dropLast() }
        if s.hasPrefix("-") || s.hasPrefix("−") { negative.toggle(); s = s.dropFirst() } else if s.hasPrefix("+") { s = s.dropFirst() }
        s = s.drop(while: { $0 == " " })
        for sym in ["US$", "A$", "C$", "$", "€", "£", "¥", "₹", "₩"] where s.hasPrefix(sym) {
            s = s.dropFirst(sym.count)
            sign = sym
            break
        }
        if s.hasPrefix("-") { negative.toggle(); s = s.dropFirst() }
        s = s.drop(while: { $0 == " " })

        var digits = ""
        var idx = s.startIndex
        while idx < s.endIndex, s[idx].isASCII, s[idx].isNumber || s[idx] == "." || s[idx] == "," {
            digits.append(s[idx])
            idx = s.index(after: idx)
        }
        guard digits.contains(where: \.isNumber), let first = digits.first, first != "," else { return nil }
        // Exponent: 1e6, 2.5E-3
        if idx < s.endIndex, s[idx] == "e" || s[idx] == "E" {
            var j = s.index(after: idx)
            var exp = "e"
            if j < s.endIndex, s[j] == "+" || s[j] == "-" { exp.append(s[j]); j = s.index(after: j) }
            var expDigits = ""
            while j < s.endIndex, s[j].isASCII, s[j].isNumber { expDigits.append(s[j]); j = s.index(after: j) }
            if !expDigits.isEmpty, j == s.endIndex || !(s[j].isLetter) {
                digits += exp + expDigits
                idx = j
            }
        }
        guard let plain = removingThousands(digits), let number = Double(plain) else { return nil }
        var out = Typed(value: number, about: String(about), sign: sign)

        var rest = s[idx...]
        let word = rest.drop(while: { $0.isWhitespace })
        if word.hasPrefix("%") {
            out.value /= 100
            out.percent = true
            rest = word.dropFirst()
        } else if let (m, n) = multiplier(rest) {
            out.value *= m
            out.multiplied = true
            rest = rest.dropFirst(n)
        } else if let m = multiplierWords[word.prefix { $0.isLetter }.lowercased()] {
            out.value *= m
            out.multiplied = true
            rest = word.drop { $0.isLetter }
        }
        if !rest.isEmpty {
            // A unit after a space ("132 kWh", "3 years", "40 $/kWh"): no digits, short.
            guard let f = rest.first, f == " " || f == "/" || f == "\u{00a0}" else { return nil }
            let unit = rest.trimmingCharacters(in: .whitespaces)
            guard isUnit(unit) else { return nil }
            out.unit = unit.nilIfEmpty
        }
        if negative { out.value = -out.value }
        return out
    }

    static let multiplierWords: [String: Double] = ["thousand": 1e3, "million": 1e6, "billion": 1e9, "trillion": 1e12]

    /// Whether what follows a number is its unit: one word ("kWh"), or a few that make one ("sq ft", "MW AC",
    /// "tons per day", "lb each", "ft long"). Not the start of a phrase: "36 t excavator" is text.
    static func isUnit(_ text: String) -> Bool {
        guard text.count <= 18, !text.contains(where: \.isNumber) else { return false }
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count > 1 else { return true }
        return words.contains { ["per", "a", "an", "/"].contains($0) }
            || ["sq", "square", "cu", "cubic", "fl", "short", "long", "metric", "nautical", "us", "uk", "imperial"].contains(words[0])
            || ["ac", "dc", "(ac)", "(dc)", "each", "total", "long", "wide", "deep", "high", "tall", "thick", "apart", "old"].contains(words[words.count - 1])
    }

    /// "1,234,567.5" → "1234567.5"; nil if the commas are not thousands groups.
    static func removingThousands(_ s: String) -> String? {
        guard s.contains(",") else { return s }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let groups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
        guard let head = groups.first, !head.isEmpty, head.count <= 3 else { return nil }
        for g in groups.dropFirst() where g.count != 3 { return nil }
        let intPart = groups.joined()
        return parts.count == 2 ? intPart + "." + parts[1] : intPart
    }

    static func multiplier(_ rest: Substring) -> (Double, Int)? {
        let table: [(String, Double)] = [("bn", 1e9), ("k", 1e3), ("K", 1e3), ("M", 1e6), ("B", 1e9), ("T", 1e12)]
        for (suffix, m) in table where rest.hasPrefix(suffix) {
            let after = rest.dropFirst(suffix.count)
            if let f = after.first, f.isLetter { continue }
            return (m, suffix.count)
        }
        return nil
    }
}

// MARK: - Display

/// How values read on the canvas and in agent output. Always "1,234.5" style, whatever the locale,
/// so that people and agents see the same text.
public enum Display {
    private static var formatters: [Int: NumberFormatter] = [:]
    private static let lock = NSLock()

    static func formatter(min: Int, max: Int, grouping: Bool) -> NumberFormatter {
        let key = min * 1000 + max * 10 + (grouping ? 1 : 0)
        lock.lock(); defer { lock.unlock() }
        if let f = formatters[key] { return f }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = grouping
        f.groupingSeparator = ","
        f.groupingSize = 3
        f.decimalSeparator = "."
        f.minimumFractionDigits = min
        f.maximumFractionDigits = max
        f.roundingMode = .halfUp
        formatters[key] = f
        return f
    }

    public static func grouped(_ d: Double, decimals maxD: Int, minDecimals minD: Int = 0, grouping: Bool = true) -> String {
        let f = formatter(min: Swift.min(minD, maxD), max: maxD, grouping: grouping)
        let s = f.string(from: NSNumber(value: d)) ?? String(d)
        return s == "-0" ? "0" : s
    }

    public static func string(_ v: Value, format: ValueFormat = .auto, decimals: Int? = nil, unit: String? = nil) -> String {
        switch v {
        case .empty: return "—"
        case .number(let d): return number(d, format: format, decimals: decimals, unit: unit)
        case .text(let s): return s
        case .bool(let b): return b ? "TRUE" : "FALSE"
        case .error(let e): return e.code
        case .list(let items):
            let shown = items.prefix(5).map { string($0, format: format, decimals: decimals, unit: unit) }
            let more = items.count > 5 ? ", … \(items.count) items" : ""
            return "[" + shown.joined(separator: ", ") + more + "]"
        }
    }

    /// `sign` is the currency sign the number was typed with, if it was.
    public static func number(_ d: Double, format: ValueFormat = .auto, decimals: Int? = nil, unit: String? = nil, sign: String? = nil) -> String {
        guard d.isFinite else { return d.isNaN ? "#NUM!" : (d > 0 ? "∞" : "-∞") }
        let unit = unit?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        if let sign, format != .percent, !(unit.map(isCurrencySymbol) ?? false) {
            // "$115" with the unit /kWh: $115/kWh. "$725B" made compact: $725B.
            let body = format == .currency ? currencyDigits(d, decimals) : number(abs(d), format: format, decimals: decimals)
            return (d < 0 ? "-" : "") + withUnit(sign + body, unit)
        }
        switch format {
        case .auto:
            return withUnit(auto(d, decimals: decimals), unit)
        case .number:
            return withUnit(grouped(d, decimals: decimals ?? (d == d.rounded() ? 0 : 2), minDecimals: decimals ?? 0), unit)
        case .percent:
            let p = d * 100
            let dec = decimals ?? (abs(p - p.rounded()) < 1e-9 ? 0 : 1)
            return grouped(p, decimals: dec, minDecimals: dec) + "%"
        case .currency:
            return (d < 0 ? "-" : "") + currencyWrap(currencyDigits(d, decimals), unit)
        case .compact:
            let body = compact(abs(d), decimals: decimals)
            if let u = unit, isCurrencySymbol(u) { return (d < 0 ? "-" : "") + u + body }
            return withUnit((d < 0 ? "-" : "") + body, unit)
        case .scientific:
            return withUnit(scientific(d, decimals: decimals ?? 2), unit)
        }
    }

    static func currencyDigits(_ d: Double, _ decimals: Int?) -> String {
        let dec = decimals ?? (abs(d - d.rounded()) < 1e-9 ? 0 : 2)
        return grouped(abs(d), decimals: dec, minDecimals: dec)
    }

    static func auto(_ d: Double, decimals: Int?) -> String {
        if let dec = decimals { return grouped(d, decimals: dec, minDecimals: dec) }
        if d == 0 { return "0" }
        let a = abs(d)
        if a >= 1e15 || a < 1e-6 { return scientific(d, decimals: 3) }
        if d == d.rounded() { return grouped(d, decimals: 0) }
        let maxD = a >= 1000 ? 2 : (a >= 1 ? 4 : 6)
        return grouped(d, decimals: maxD)
    }

    static func compact(_ a: Double, decimals: Int?) -> String {
        let steps: [(Double, String)] = [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")]
        for (m, s) in steps where a >= m * 0.9995 {
            return grouped(a / m, decimals: decimals ?? 1, minDecimals: decimals ?? 0) + s
        }
        return grouped(a, decimals: decimals ?? (a == a.rounded() ? 0 : 2), minDecimals: decimals ?? 0)
    }

    static func scientific(_ d: Double, decimals: Int) -> String {
        let s = String(format: "%.\(max(0, min(12, decimals)))e", d)
        // 1.23e+06 → 1.23e6
        guard let e = s.firstIndex(of: "e") else { return s }
        let mantissa = s[..<e]
        var exp = String(s[s.index(after: e)...])
        let sign = exp.hasPrefix("-") ? "-" : ""
        exp = String(exp.drop(while: { $0 == "+" || $0 == "-" || $0 == "0" }))
        return "\(mantissa)e\(sign)\(exp.isEmpty ? "0" : exp)"
    }

    static func isCurrencySymbol(_ u: String) -> Bool { ["$", "€", "£", "¥", "₹", "₩", "US$", "A$", "C$", "CHF"].contains(u) }

    static func currencyWrap(_ body: String, _ unit: String?) -> String {
        guard let u = unit else { return "$" + body }
        if isCurrencySymbol(u) || u.count == 1 { return u + body }
        // "/kWh" is $115/kWh, and "€/kWh" is €115/kWh.
        if let slash = u.firstIndex(of: "/"), slash == u.startIndex || isCurrencySymbol(String(u[..<slash])) {
            return (slash == u.startIndex ? "$" : String(u[..<slash])) + body + u[slash...]
        }
        return body + " " + u
    }

    static func withUnit(_ s: String, _ unit: String?) -> String {
        guard let u = unit else { return s }
        // "~540" with the unit "$" is "~$540".
        if let c = s.first, "~≈".contains(c) {
            let number = s.dropFirst().drop { $0 == " " }
            return s.prefix(s.count - number.count) + withUnit(String(number), u)
        }
        if u == "%" || u.hasPrefix("/") || u == "×" || u == "x" { return s + u }
        // The sign may be there already: "$115" with the unit "$" or "$/kWh".
        let slash = u.firstIndex(of: "/") ?? u.endIndex, sign = String(u[..<slash])
        if isCurrencySymbol(sign), s.hasPrefix(sign) { return s + u[slash...] }
        if isCurrencySymbol(u) { return u + s }
        return s + " " + u
    }

    /// What can follow "in" when it means inches.
    static let sizeWords: Set<String> = ["deep", "depth", "long", "length", "wide", "width", "high", "height", "tall", "thick", "thickness", "diameter", "apart", "of", "per"]

    /// Units written out: "888 mi" before "miles" is "888 miles". Only what is surely the same (a "t" may not be a "ton").
    static let unitWords: [String: [String]] = [
        "mi": ["mile"], "ft": ["foot", "feet"], "in": ["inch", "inches"], "yd": ["yard"], "km": ["kilometer", "kilometre"], "m": ["meter", "metre"],
        "cm": ["centimeter", "centimetre"], "mm": ["millimeter", "millimetre"], "lb": ["pound"], "lbs": ["pound"], "kg": ["kilogram", "kilo"], "t": ["tonne"],
        "gal": ["gallon"], "h": ["hour"], "hr": ["hour"], "hrs": ["hour"], "min": ["minute"], "sec": ["second"], "yr": ["year"], "yrs": ["year"], "mo": ["month"],
        "%": ["percent", "per cent"], "gw": ["gigawatt"], "mw": ["megawatt"], "kw": ["kilowatt"], "kv": ["kilovolt"], "hp": ["horsepower"], "ac": ["acre"],
    ]

    /// A value inside a sentence, without what the sentence says itself: "{{mats}} mats" is "1,320 mats" and "${{cost}}"
    /// is "$540", not "1,320 mats mats" and "$$540".
    static func inSentence(_ shown: String, before: Substring, after: Substring) -> String {
        var s = Substring(shown)
        if let sign = s.first, sign.isCurrencySymbol || "~≈".contains(sign), before.last == sign { s = s.dropFirst() }
        guard let digit = s.lastIndex(where: { $0.isASCII && $0.isNumber }) else { return String(s) }
        let unit = s[s.index(after: digit)...].trimmingCharacters(in: .whitespaces).lowercased()
        guard let first = unit.first, first.isLetter || "%°/".contains(first), !["a", "at", "as"].contains(unit) else { return String(s) }
        let next = (after.first == "-" ? after.dropFirst() : after.drop { $0 == " " || $0 == "\u{a0}" }).prefix(40).lowercased()
        // Only what is surely the unit again: "12 in in depth" doesn't need both, "3 in in two days" does.
        if unit == "in", next.hasPrefix("in "), !sizeWords.contains(String(next.dropFirst(3).prefix { $0.isLetter })) { return String(s) }
        let forms = [unit, unit + "s"] + (unit.count > 3 && unit.hasSuffix("s") ? [String(unit.dropLast())] : []) + (unitWords[unit] ?? []).flatMap { [$0, $0 + "s"] }
        let said = forms.contains { f in next.hasPrefix(f) && !(next.dropFirst(f.count).first.map { $0.isLetter || $0.isNumber } ?? false) }
        return String(said ? s[...digit] : s)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
