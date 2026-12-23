import Foundation

/// The formula functions. They work like Excel's: lists (table columns, ranges, groups) are
/// flattened, and text inside a list is skipped by the maths functions.
public enum Functions {
    typealias Impl = ([Value]) -> Value

    /// One-line help for every function, shown to agents and in the app.
    public static let help: [(name: String, usage: String)] = [
        ("SUM", "SUM(a, b, list…) adds numbers"),
        ("AVERAGE", "AVERAGE(list…) mean (also AVG, MEAN)"),
        ("MEDIAN", "MEDIAN(list…)"),
        ("MIN", "MIN(list…)"), ("MAX", "MAX(list…)"),
        ("COUNT", "COUNT(list…) how many numbers"), ("COUNTA", "COUNTA(list…) how many non-empty"),
        ("PRODUCT", "PRODUCT(list…)"),
        ("STDEV", "STDEV(list…) sample standard deviation (STDEVP: population)"),
        ("VAR", "VAR(list…) sample variance (VARP: population)"),
        ("SUMPRODUCT", "SUMPRODUCT(list1, list2)"),
        ("PERCENTILE", "PERCENTILE(list, 0.9)"), ("LARGE", "LARGE(list, k)"), ("SMALL", "SMALL(list, k)"),
        ("ROUND", "ROUND(x, digits=0)"), ("ROUNDUP", "ROUNDUP(x, digits=0)"), ("ROUNDDOWN", "ROUNDDOWN(x, digits=0)"),
        ("INT", "INT(x)"), ("ABS", "ABS(x)"), ("SQRT", "SQRT(x)"), ("POWER", "POWER(x, y)"), ("EXP", "EXP(x)"),
        ("LN", "LN(x)"), ("LOG", "LOG(x, base=10)"), ("MOD", "MOD(x, y)"), ("SIGN", "SIGN(x)"), ("PI", "PI()"),
        ("FLOOR", "FLOOR(x, step=1)"), ("CEILING", "CEILING(x, step=1)"), ("CLAMP", "CLAMP(x, low, high)"),
        ("CHANGE", "CHANGE(old, new) relative change: (new-old)/old"),
        ("CAGR", "CAGR(start, end, years) compound annual growth rate"),
        ("IF", "IF(condition, then, else)"), ("IFERROR", "IFERROR(x, fallback)"),
        ("AND", "AND(a, b…)"), ("OR", "OR(a, b…)"), ("NOT", "NOT(x)"), ("XOR", "XOR(a, b…)"),
        ("CONCAT", "CONCAT(a, b…) joins text (or use a & b)"), ("TEXTJOIN", "TEXTJOIN(separator, list…)"),
        ("LEN", "LEN(text)"), ("UPPER", "UPPER(text)"), ("LOWER", "LOWER(text)"), ("PROPER", "PROPER(text)"),
        ("TRIM", "TRIM(text)"), ("LEFT", "LEFT(text, n=1)"), ("RIGHT", "RIGHT(text, n=1)"), ("MID", "MID(text, start, n)"),
        ("SUBSTITUTE", "SUBSTITUTE(text, old, new)"), ("FIND", "FIND(needle, text) position or #VALUE!"),
        ("CONTAINS", "CONTAINS(text, needle) TRUE/FALSE, ignoring case"), ("REPT", "REPT(text, n)"),
        ("TEXT", "TEXT(x, \"0.0%\" | \"$#,##0\" | \"percent\" | \"currency\" | \"compact\")"),
        ("FIXED", "FIXED(x, decimals=2) number as text with commas"),
        ("VALUE", "VALUE(text) text to number"),
        ("ISNUMBER", "ISNUMBER(x)"), ("ISTEXT", "ISTEXT(x)"), ("ISBLANK", "ISBLANK(x)"), ("ISERROR", "ISERROR(x)"),
        ("COUNTIF", "COUNTIF(list, \">5\")"), ("SUMIF", "SUMIF(list, criteria, sum_list?)"),
        ("AVERAGEIF", "AVERAGEIF(list, criteria, average_list?)"),
        ("XLOOKUP", "XLOOKUP(key, lookup_list, return_list, if_not_found?)"),
        ("MATCH", "MATCH(key, list) position (1-based) or #N/A"), ("INDEX", "INDEX(list, n)"),
        ("ROWS", "ROWS(list) how many items"),
    ]

    static let aliases: [String: String] = [
        "AVG": "AVERAGE", "MEAN": "AVERAGE", "CONCATENATE": "CONCAT", "POW": "POWER",
        "STDEV.S": "STDEV", "STDEVS": "STDEV", "STDEV.P": "STDEVP", "VAR.S": "VAR", "VAR.P": "VARP",
        "PCTCHANGE": "CHANGE", "PERCENTCHANGE": "CHANGE", "GROWTHRATE": "CHANGE", "LEN.": "LEN",
        "PERCENTILE.INC": "PERCENTILE", "ROUNDDN": "ROUNDDOWN", "TRUNC": "INT", "NUMBERVALUE": "VALUE",
        "LOOKUP": "XLOOKUP", "VLOOKUP": "XLOOKUP_V", "COUNTBLANK": "COUNTBLANK", "ISBLANK": "ISBLANK", "CEIL": "CEILING",
        "SEARCH": "FIND_I", "LOGICAL": "ISLOGICAL", "ISLOGICAL": "ISLOGICAL", "NUM": "VALUE", "LENGTH": "LEN",
    ]

    public static var names: [String] { help.map(\.name) }

    public static func call(_ rawName: String, _ args: [Value]) -> Value {
        let name = aliases[rawName] ?? rawName
        guard let f = table[name] else {
            let near = (table.keys.map { ($0, Slug.distance($0, name)) }.filter { $0.1 <= 2 }.min { $0.1 < $1.1 })?.0
            return .error(.name("no function \(rawName)" + (near.map { " (did you mean \($0)?)" } ?? "")))
        }
        return f(args)
    }

    // MARK: Helpers

    static func firstError(_ args: [Value]) -> FormulaError? {
        for a in args {
            switch a {
            case .error(let e): return e
            case .list(let l): if let e = firstError(l) { return e }
            default: continue
            }
        }
        return nil
    }

    static func flatten(_ args: [Value]) -> [Value] {
        var out: [Value] = []
        for a in args {
            if case .list(let l) = a { out += flatten(l) } else { out.append(a) }
        }
        return out
    }

    /// The numbers in the arguments: lists give their numbers; a direct argument must be a number.
    static func numbers(_ args: [Value], _ fn: String) -> Result<[Double], FormulaError> {
        var out: [Double] = []
        for a in args {
            switch a {
            case .error(let e): return .failure(e)
            case .number(let d): out.append(d)
            case .bool(let b): out.append(b ? 1 : 0)
            case .empty: continue
            case .text(let s):
                guard let d = Literal.number(s) else { return .failure(.value("\(fn) needs numbers, got \"\(s)\"")) }
                out.append(d)
            case .list(let l):
                for v in flatten(l) {
                    switch v {
                    case .number(let d): out.append(d)
                    case .error(let e): return .failure(e)
                    default: continue
                    }
                }
            }
        }
        return .success(out)
    }

    static func num(_ v: Value, _ fn: String) -> Result<Double, FormulaError> {
        switch v {
        case .number(let d): return .success(d)
        case .bool(let b): return .success(b ? 1 : 0)
        case .empty: return .success(0)
        case .error(let e): return .failure(e)
        case .text(let s):
            if let d = Literal.number(s) { return .success(d) }
            return .failure(.value("\(fn) needs a number, got \"\(s)\""))
        case .list(let l):
            if l.count == 1 { return num(l[0], fn) }
            return .failure(.value("\(fn) needs one number, got a list of \(l.count)"))
        }
    }

    static func text(_ v: Value) -> Result<String, FormulaError> {
        switch v {
        case .error(let e): return .failure(e)
        case .text(let s): return .success(s)
        case .number(let d): return .success(plain(d))
        case .bool(let b): return .success(b ? "TRUE" : "FALSE")
        case .empty: return .success("")
        case .list(let l): return .success(l.map { (try? text($0).get()) ?? "" }.joined(separator: ", "))
        }
    }

    static func truth(_ v: Value, _ fn: String) -> Result<Bool, FormulaError> {
        switch v {
        case .bool(let b): return .success(b)
        case .number(let d): return .success(d != 0)
        case .empty: return .success(false)
        case .error(let e): return .failure(e)
        case .text(let s):
            switch s.lowercased() {
            case "true", "yes": return .success(true)
            case "false", "no", "": return .success(false)
            default: return .failure(.value("\(fn) needs TRUE or FALSE, got \"\(s)\""))
            }
        case .list(let l):
            if l.count == 1 { return truth(l[0], fn) }
            return .failure(.value("\(fn) needs one TRUE/FALSE, got a list"))
        }
    }

    /// A number as plain text: 3 → "3", 2.5 → "2.5".
    static func plain(_ d: Double) -> String {
        if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        var s = String(format: "%.10g", d)
        if s.contains("e") { s = s.replacingOccurrences(of: "e+", with: "e") }
        return s
    }

    static func arity(_ args: [Value], _ fn: String, _ min: Int, _ max: Int) -> FormulaError? {
        if args.count < min || args.count > max {
            let want = min == max ? "\(min)" : (max == Int.max ? "at least \(min)" : "\(min) to \(max)")
            return .value("\(fn) takes \(want) argument\(max == 1 && min == 1 ? "" : "s"), got \(args.count)")
        }
        return nil
    }

    static func agg(_ fn: String, _ f: @escaping ([Double]) -> Value) -> Impl {
        { args in
            switch numbers(args, fn) {
            case .failure(let e): return .error(e)
            case .success(let xs): return f(xs)
            }
        }
    }

    static func unary(_ fn: String, _ f: @escaping (Double) -> Value) -> Impl {
        { args in
            if let e = arity(args, fn, 1, 1) { return .error(e) }
            if case .list(let l) = args[0] { return .list(l.map { call(fn, [$0]) }) }
            switch num(args[0], fn) {
            case .failure(let e): return .error(e)
            case .success(let x): return f(x)
            }
        }
    }

    static func checked(_ d: Double, _ fn: String) -> Value {
        d.isFinite ? .number(d) : .error(.num("\(fn) result is not a finite number"))
    }

    static func rounder(_ fn: String, _ rule: FloatingPointRoundingRule?) -> Impl {
        { args in
            if let e = arity(args, fn, 1, 2) { return .error(e) }
            let x: Double, digits: Double
            switch num(args[0], fn) { case .failure(let e): return .error(e); case .success(let v): x = v }
            if args.count > 1 {
                switch num(args[1], fn) { case .failure(let e): return .error(e); case .success(let v): digits = v.rounded(.towardZero) }
            } else { digits = 0 }
            let m = pow(10, digits)
            let scaled = x * m
            let r: Double
            switch rule {
            case nil: r = (abs(scaled) + 0.5 + 1e-9).rounded(.down) * (scaled < 0 ? -1 : 1)
            case .some(let rr): r = scaled.rounded(rr)
            }
            return checked(r / m, fn)
        }
    }

    /// Criteria for COUNTIF/SUMIF: ">5", "<=10", "<>x", "=EU", "EU", "a*" (wildcards), or a value.
    static func matcher(_ crit: Value) -> (Value) -> Bool {
        if case .text(let raw) = crit {
            var op = "="
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            for o in [">=", "<=", "<>", "!=", ">", "<", "="] where rest.hasPrefix(o) {
                op = o == "!=" ? "<>" : o
                rest = rest.dropFirst(o.count)
                break
            }
            let target = Literal.parse(String(rest))
            return { v in
                if case .text(let pattern) = target, op == "=" || op == "<>" {
                    let hit = wildcard(pattern, (try? text(v).get()) ?? "")
                    return op == "=" ? hit : !hit
                }
                guard let c = compare(v, target) else { return false }
                switch op {
                case ">": return c > 0
                case ">=": return c >= 0
                case "<": return c < 0
                case "<=": return c <= 0
                case "<>": return c != 0
                default: return c == 0
                }
            }
        }
        return { v in compare(v, crit) == 0 }
    }

    static func wildcard(_ pattern: String, _ s: String) -> Bool {
        let p = Array(pattern.lowercased()), t = Array(s.lowercased())
        if !p.contains("*") && !p.contains("?") { return p == t }
        var dp = [[Bool]](repeating: [Bool](repeating: false, count: t.count + 1), count: p.count + 1)
        dp[0][0] = true
        for i in 1...max(1, p.count) where i <= p.count && p[i - 1] == "*" { dp[i][0] = dp[i - 1][0] }
        if p.isEmpty { return t.isEmpty }
        for i in 1...p.count {
            for j in 0...t.count {
                if p[i - 1] == "*" { dp[i][j] = dp[i - 1][j] || (j > 0 && dp[i][j - 1]) }
                else if j > 0 && (p[i - 1] == "?" || p[i - 1] == t[j - 1]) { dp[i][j] = dp[i - 1][j - 1] }
            }
        }
        return dp[p.count][t.count]
    }

    /// Orders two values: numbers by size, text ignoring case, numbers before text.
    public static func compare(_ a: Value, _ b: Value) -> Int? {
        func n(_ v: Value) -> Double? {
            switch v {
            case .number(let d): return d
            case .bool(let x): return x ? 1 : 0
            case .empty: return 0
            case .text(let s): return Literal.number(s)
            default: return nil
            }
        }
        if case .error = a { return nil }
        if case .error = b { return nil }
        if case .text = a, case .text = b {
            let x = (try? text(a).get())?.lowercased() ?? "", y = (try? text(b).get())?.lowercased() ?? ""
            return x == y ? 0 : (x < y ? -1 : 1)
        }
        if let x = n(a), let y = n(b) { return x == y ? 0 : (x < y ? -1 : 1) }
        if case .empty = a, case .text(let s) = b { return s.isEmpty ? 0 : -1 }
        if case .text(let s) = a, case .empty = b { return s.isEmpty ? 0 : 1 }
        // A number is less than a text.
        if n(a) != nil { return -1 }
        if n(b) != nil { return 1 }
        return nil
    }

    static func listArg(_ v: Value) -> [Value] {
        if case .list(let l) = v { return flatten(l) }
        return [v]
    }

    static func percentile(_ xs: [Double], _ p: Double) -> Value {
        guard !xs.isEmpty else { return .error(.num("PERCENTILE of an empty list")) }
        guard p >= 0, p <= 1 else { return .error(.num("PERCENTILE needs a fraction from 0 to 1")) }
        let s = xs.sorted()
        let pos = p * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Int(pos.rounded(.up))
        return .number(s[lo] + (s[hi] - s[lo]) * (pos - Double(lo)))
    }

    /// TEXT(x, format): "0", "0.00", "#,##0", "0.0%", "$#,##0.00", or a format name.
    static func textFormat(_ d: Double, _ f: String) -> String {
        if let named = ValueFormat.parse(f), f.count > 1 { return Display.number(d, format: named) }
        let percent = f.hasSuffix("%")
        let currency = f.hasPrefix("$") || f.hasPrefix("€") || f.hasPrefix("£")
        let grouping = f.contains(",")
        var decimals = 0
        if let dot = f.firstIndex(of: ".") {
            decimals = f[f.index(after: dot)...].filter { $0 == "0" || $0 == "#" }.count
        }
        let v = percent ? d * 100 : d
        var s = Display.grouped(abs(v), decimals: decimals, minDecimals: decimals, grouping: grouping)
        if currency { s = String(f.first!) + s }
        if v < 0 { s = "-" + s }
        return percent ? s + "%" : s
    }

    // MARK: The table

    static let table: [String: Impl] = {
        var t: [String: Impl] = [:]

        t["SUM"] = agg("SUM") { .number($0.reduce(0, +)) }
        t["AVERAGE"] = agg("AVERAGE") { $0.isEmpty ? .error(.divZero) : .number($0.reduce(0, +) / Double($0.count)) }
        t["MEDIAN"] = agg("MEDIAN") { xs in
            guard !xs.isEmpty else { return .error(.num("MEDIAN of an empty list")) }
            let s = xs.sorted()
            return .number(s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2)
        }
        t["MIN"] = agg("MIN") { .number($0.min() ?? 0) }
        t["MAX"] = agg("MAX") { .number($0.max() ?? 0) }
        t["PRODUCT"] = agg("PRODUCT") { xs in checked(xs.reduce(1, *), "PRODUCT") }
        t["COUNT"] = { args in .number(Double(flatten(args).filter { if case .number = $0 { return true }; return false }.count)) }
        t["COUNTA"] = { args in .number(Double(flatten(args).filter { $0 != .empty && $0 != .text("") }.count)) }
        t["COUNTBLANK"] = { args in .number(Double(flatten(args).filter { $0 == .empty || $0 == .text("") }.count)) }
        t["ROWS"] = { args in .number(Double(flatten(args).count)) }
        func variance(_ xs: [Double], sample: Bool) -> Value {
            let n = Double(xs.count)
            guard n > (sample ? 1 : 0) else { return .error(.divZero) }
            let m = xs.reduce(0, +) / n
            return .number(xs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / (sample ? n - 1 : n))
        }
        t["VAR"] = agg("VAR") { variance($0, sample: true) }
        t["VARP"] = agg("VARP") { variance($0, sample: false) }
        t["STDEV"] = agg("STDEV") { xs in if case .number(let v) = variance(xs, sample: true) { return .number(v.squareRoot()) }; return .error(.divZero) }
        t["STDEVP"] = agg("STDEVP") { xs in if case .number(let v) = variance(xs, sample: false) { return .number(v.squareRoot()) }; return .error(.divZero) }
        t["SUMPRODUCT"] = { args in
            if let e = firstError(args) { return .error(e) }
            let lists = args.map(listArg)
            guard let n = lists.first?.count, lists.allSatisfy({ $0.count == n }) else { return .error(.value("SUMPRODUCT lists must be the same length")) }
            var total = 0.0
            for i in 0..<n {
                var p = 1.0
                for l in lists { p *= l[i].number ?? 0 }
                total += p
            }
            return .number(total)
        }
        t["PERCENTILE"] = { args in
            if let e = arity(args, "PERCENTILE", 2, 2) { return .error(e) }
            guard case .success(let xs) = numbers([args[0]], "PERCENTILE"), case .success(let p) = num(args[1], "PERCENTILE") else { return .error(.value("PERCENTILE(list, fraction)")) }
            return percentile(xs, p)
        }
        func kth(_ fn: String, largest: Bool) -> Impl {
            { args in
                if let e = arity(args, fn, 2, 2) { return .error(e) }
                guard case .success(let xs) = numbers([args[0]], fn), case .success(let k) = num(args[1], fn) else { return .error(.value("\(fn)(list, k)")) }
                let s = largest ? xs.sorted(by: >) : xs.sorted()
                let i = Int(k) - 1
                guard i >= 0, i < s.count else { return .error(.num("\(fn): k is out of range")) }
                return .number(s[i])
            }
        }
        t["LARGE"] = kth("LARGE", largest: true)
        t["SMALL"] = kth("SMALL", largest: false)

        t["ROUND"] = rounder("ROUND", nil)
        t["ROUNDUP"] = rounder("ROUNDUP", .awayFromZero)
        t["ROUNDDOWN"] = rounder("ROUNDDOWN", .towardZero)
        t["INT"] = unary("INT") { .number($0.rounded(.down)) }
        t["ABS"] = unary("ABS") { .number(abs($0)) }
        t["SQRT"] = unary("SQRT") { $0 < 0 ? .error(.num("SQRT of a negative number")) : .number($0.squareRoot()) }
        t["EXP"] = unary("EXP") { checked(Foundation.exp($0), "EXP") }
        t["LN"] = unary("LN") { $0 <= 0 ? .error(.num("LN needs a positive number")) : .number(Foundation.log($0)) }
        t["LOG10"] = unary("LOG10") { $0 <= 0 ? .error(.num("LOG10 needs a positive number")) : .number(Foundation.log10($0)) }
        t["SIGN"] = unary("SIGN") { .number($0 > 0 ? 1 : ($0 < 0 ? -1 : 0)) }
        t["PI"] = { args in args.isEmpty ? .number(Double.pi) : .error(.value("PI takes no arguments")) }
        t["LOG"] = { args in
            if let e = arity(args, "LOG", 1, 2) { return .error(e) }
            guard case .success(let x) = num(args[0], "LOG"), x > 0 else { return .error(.num("LOG needs a positive number")) }
            var base = 10.0
            if args.count == 2 { guard case .success(let b) = num(args[1], "LOG"), b > 0, b != 1 else { return .error(.num("LOG base must be positive and not 1")) }; base = b }
            return .number(Foundation.log(x) / Foundation.log(base))
        }
        func binary(_ fn: String, _ f: @escaping (Double, Double) -> Value) -> Impl {
            { args in
                if let e = arity(args, fn, 2, 2) { return .error(e) }
                switch (num(args[0], fn), num(args[1], fn)) {
                case (.failure(let e), _), (_, .failure(let e)): return .error(e)
                case (.success(let a), .success(let b)): return f(a, b)
                }
            }
        }
        t["POWER"] = binary("POWER") { checked(pow($0, $1), "POWER") }
        t["MOD"] = binary("MOD") { a, b in b == 0 ? .error(.divZero) : .number(a - b * (a / b).rounded(.down)) }
        t["CHANGE"] = binary("CHANGE") { old, new in old == 0 ? .error(.divZero) : .number((new - old) / abs(old)) }
        func stepRound(_ fn: String, _ rule: FloatingPointRoundingRule) -> Impl {
            { args in
                if let e = arity(args, fn, 1, 2) { return .error(e) }
                guard case .success(let x) = num(args[0], fn) else { return .error(.value("\(fn) needs a number")) }
                var step = 1.0
                if args.count == 2 { guard case .success(let s) = num(args[1], fn), s != 0 else { return .error(.divZero) }; step = abs(s) }
                return .number((x / step).rounded(rule) * step)
            }
        }
        t["FLOOR"] = stepRound("FLOOR", .down)
        t["CEILING"] = stepRound("CEILING", .up)
        t["CLAMP"] = { args in
            if let e = arity(args, "CLAMP", 3, 3) { return .error(e) }
            guard case .success(let x) = num(args[0], "CLAMP"), case .success(let lo) = num(args[1], "CLAMP"), case .success(let hi) = num(args[2], "CLAMP") else { return .error(.value("CLAMP needs numbers")) }
            return .number(min(max(x, lo), hi))
        }
        t["CAGR"] = { args in
            if let e = arity(args, "CAGR", 3, 3) { return .error(e) }
            guard case .success(let a) = num(args[0], "CAGR"), case .success(let b) = num(args[1], "CAGR"), case .success(let years) = num(args[2], "CAGR") else { return .error(.value("CAGR(start, end, years) needs numbers")) }
            guard a > 0, b >= 0, years > 0 else { return .error(.num("CAGR needs a positive start, an end ≥ 0 and years > 0")) }
            return .number(pow(b / a, 1 / years) - 1)
        }

        // Logic (IF and IFERROR are handled by the calculator, which evaluates only one branch).
        func logic(_ fn: String, _ f: @escaping ([Bool]) -> Bool) -> Impl {
            { args in
                if let e = arity(args, fn, 1, Int.max) { return .error(e) }
                var bs: [Bool] = []
                for v in flatten(args) {
                    if case .empty = v { continue }
                    switch truth(v, fn) { case .failure(let e): return .error(e); case .success(let b): bs.append(b) }
                }
                return .bool(f(bs))
            }
        }
        t["AND"] = logic("AND") { $0.allSatisfy { $0 } }
        t["OR"] = logic("OR") { $0.contains(true) }
        t["XOR"] = logic("XOR") { $0.filter { $0 }.count % 2 == 1 }
        t["NOT"] = { args in
            if let e = arity(args, "NOT", 1, 1) { return .error(e) }
            switch truth(args[0], "NOT") { case .failure(let e): return .error(e); case .success(let b): return .bool(!b) }
        }
        t["TRUE"] = { _ in .bool(true) }
        t["FALSE"] = { _ in .bool(false) }

        // Text
        t["CONCAT"] = { args in
            if let e = firstError(args) { return .error(e) }
            return .text(flatten(args).map { (try? text($0).get()) ?? "" }.joined())
        }
        t["TEXTJOIN"] = { args in
            if let e = arity(args, "TEXTJOIN", 2, Int.max) { return .error(e) }
            if let e = firstError(args) { return .error(e) }
            let sep = (try? text(args[0]).get()) ?? ", "
            var rest = Array(args.dropFirst())
            // Excel's TEXTJOIN(sep, ignore_empty, …): accept and skip the flag.
            if rest.count > 1, case .bool = rest[0] { rest.removeFirst() }
            let parts = flatten(rest).map { (try? text($0).get()) ?? "" }.filter { !$0.isEmpty }
            return .text(parts.joined(separator: sep))
        }
        func textFn(_ fn: String, _ f: @escaping (String) -> Value) -> Impl {
            { args in
                if let e = arity(args, fn, 1, 1) { return .error(e) }
                if case .list(let l) = args[0] { return .list(l.map { call(fn, [$0]) }) }
                switch text(args[0]) { case .failure(let e): return .error(e); case .success(let s): return f(s) }
            }
        }
        t["LEN"] = textFn("LEN") { .number(Double($0.count)) }
        t["UPPER"] = textFn("UPPER") { .text($0.uppercased()) }
        t["LOWER"] = textFn("LOWER") { .text($0.lowercased()) }
        t["PROPER"] = textFn("PROPER") { .text($0.capitalized) }
        t["TRIM"] = textFn("TRIM") { .text($0.split(whereSeparator: \.isWhitespace).joined(separator: " ")) }
        t["VALUE"] = textFn("VALUE") { s in Literal.number(s).map(Value.number) ?? .error(.value("\"\(s)\" is not a number")) }
        func side(_ fn: String, left: Bool) -> Impl {
            { args in
                if let e = arity(args, fn, 1, 2) { return .error(e) }
                guard case .success(let s) = text(args[0]) else { return .error(firstError(args) ?? .value(fn)) }
                var n = 1
                if args.count == 2 { guard case .success(let k) = num(args[1], fn), k >= 0 else { return .error(.value("\(fn) needs a count ≥ 0")) }; n = Int(k) }
                return .text(String(left ? s.prefix(n) : s.suffix(n)))
            }
        }
        t["LEFT"] = side("LEFT", left: true)
        t["RIGHT"] = side("RIGHT", left: false)
        t["MID"] = { args in
            if let e = arity(args, "MID", 3, 3) { return .error(e) }
            guard case .success(let s) = text(args[0]), case .success(let st) = num(args[1], "MID"), case .success(let n) = num(args[2], "MID"), st >= 1, n >= 0 else { return .error(.value("MID(text, start ≥ 1, count ≥ 0)")) }
            let chars = Array(s)
            let a = min(chars.count, Int(st) - 1), b = min(chars.count, a + Int(n))
            return .text(String(chars[a..<b]))
        }
        t["SUBSTITUTE"] = { args in
            if let e = arity(args, "SUBSTITUTE", 3, 3) { return .error(e) }
            guard case .success(let s) = text(args[0]), case .success(let o) = text(args[1]), case .success(let n) = text(args[2]) else { return .error(firstError(args) ?? .value("SUBSTITUTE")) }
            return .text(o.isEmpty ? s : s.replacingOccurrences(of: o, with: n))
        }
        func finder(_ fn: String, caseInsensitive: Bool) -> Impl {
            { args in
                if let e = arity(args, fn, 2, 3) { return .error(e) }
                guard case .success(let needle) = text(args[0]), case .success(let hay) = text(args[1]) else { return .error(firstError(args) ?? .value(fn)) }
                let opts: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
                guard let r = hay.range(of: needle, options: opts) else { return .error(.value("\"\(needle)\" not found")) }
                return .number(Double(hay.distance(from: hay.startIndex, to: r.lowerBound) + 1))
            }
        }
        t["FIND"] = finder("FIND", caseInsensitive: false)
        t["FIND_I"] = finder("SEARCH", caseInsensitive: true)
        t["CONTAINS"] = { args in
            if let e = arity(args, "CONTAINS", 2, 2) { return .error(e) }
            guard case .success(let hay) = text(args[0]), case .success(let needle) = text(args[1]) else { return .error(firstError(args) ?? .value("CONTAINS")) }
            return .bool(hay.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
        }
        t["REPT"] = { args in
            if let e = arity(args, "REPT", 2, 2) { return .error(e) }
            guard case .success(let s) = text(args[0]), case .success(let n) = num(args[1], "REPT"), n >= 0, n < 10_000 else { return .error(.value("REPT(text, count)")) }
            return .text(String(repeating: s, count: Int(n)))
        }
        t["FIXED"] = { args in
            if let e = arity(args, "FIXED", 1, 2) { return .error(e) }
            guard case .success(let x) = num(args[0], "FIXED") else { return .error(firstError(args) ?? .value("FIXED needs a number")) }
            var d = 2
            if args.count == 2, case .success(let k) = num(args[1], "FIXED") { d = max(0, min(10, Int(k))) }
            return .text(Display.grouped(x, decimals: d, minDecimals: d))
        }
        t["TEXT"] = { args in
            if let e = arity(args, "TEXT", 2, 2) { return .error(e) }
            if let e = firstError(args) { return .error(e) }
            guard case .success(let f) = text(args[1]) else { return .error(.value("TEXT format")) }
            switch num(args[0], "TEXT") {
            case .success(let x): return .text(textFormat(x, f))
            case .failure: return .text((try? text(args[0]).get()) ?? "")
            }
        }

        // Information
        t["ISNUMBER"] = { args in if case .number = args.first ?? .empty { return .bool(true) }; return .bool(false) }
        t["ISTEXT"] = { args in if case .text = args.first ?? .empty { return .bool(true) }; return .bool(false) }
        t["ISBLANK"] = { args in .bool((args.first ?? .empty) == .empty || (args.first ?? .empty) == .text("")) }
        t["ISERROR"] = { args in .bool(args.first?.isError ?? false) }
        t["ISLOGICAL"] = { args in if case .bool = args.first ?? .empty { return .bool(true) }; return .bool(false) }
        t["NA"] = { _ in .error(.na("no value")) }

        // Conditional aggregates
        func ifAgg(_ fn: String, _ f: @escaping ([Double]) -> Value) -> Impl {
            { args in
                if let e = arity(args, fn, 2, 3) { return .error(e) }
                let crit = args[1]
                if case .error(let e) = crit { return .error(e) }
                let test = listArg(args[0])
                let target = args.count == 3 ? listArg(args[2]) : test
                let m = matcher(crit)
                var xs: [Double] = []
                for (i, v) in test.enumerated() where i < target.count && m(v) {
                    if case .number(let d) = target[i] { xs.append(d) }
                    if case .error(let e) = target[i] { return .error(e) }
                }
                return f(xs)
            }
        }
        t["SUMIF"] = ifAgg("SUMIF") { .number($0.reduce(0, +)) }
        t["AVERAGEIF"] = ifAgg("AVERAGEIF") { $0.isEmpty ? .error(.divZero) : .number($0.reduce(0, +) / Double($0.count)) }
        t["COUNTIF"] = { args in
            if let e = arity(args, "COUNTIF", 2, 2) { return .error(e) }
            if case .error(let e) = args[1] { return .error(e) }
            let m = matcher(args[1])
            return .number(Double(listArg(args[0]).filter(m).count))
        }

        // Lookup
        t["XLOOKUP"] = { args in
            if let e = arity(args, "XLOOKUP", 3, 4) { return .error(e) }
            if case .error(let e) = args[0] { return .error(e) }
            let keys = listArg(args[1]), vals = listArg(args[2])
            if let i = keys.firstIndex(where: { Functions.compare($0, args[0]) == 0 }), i < vals.count { return vals[i] }
            return args.count == 4 ? args[3] : .error(.na("XLOOKUP found no match"))
        }
        t["XLOOKUP_V"] = { _ in .error(.name("VLOOKUP needs a sheet range; use XLOOKUP(key, table.col1, table.col2) instead")) }
        t["MATCH"] = { args in
            if let e = arity(args, "MATCH", 2, 3) { return .error(e) }
            if case .error(let e) = args[0] { return .error(e) }
            if let i = listArg(args[1]).firstIndex(where: { Functions.compare($0, args[0]) == 0 }) { return .number(Double(i + 1)) }
            return .error(.na("MATCH found no match"))
        }
        t["INDEX"] = { args in
            if let e = arity(args, "INDEX", 2, 2) { return .error(e) }
            let l = listArg(args[0])
            guard case .success(let k) = num(args[1], "INDEX") else { return .error(.value("INDEX(list, n)")) }
            let i = Int(k) - 1
            guard i >= 0, i < l.count else { return .error(.ref("INDEX \(Int(k)) is outside the list of \(l.count)")) }
            return l[i]
        }
        return t
    }()
}
