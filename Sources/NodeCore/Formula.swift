import Foundation

/// A formula problem, shown in place of the value: "#REF!", "#DIV/0!", … with a sentence saying why.
public struct FormulaError: Error, Equatable, Sendable, CustomStringConvertible {
    public var code: String
    public var message: String
    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
    public var description: String { "\(code) \(message)" }

    static func parse(_ m: String) -> FormulaError { FormulaError("#PARSE!", m) }
    static func ref(_ m: String) -> FormulaError { FormulaError("#REF!", m) }
    static func value(_ m: String) -> FormulaError { FormulaError("#VALUE!", m) }
    static func name(_ m: String) -> FormulaError { FormulaError("#NAME?", m) }
    static let divZero = FormulaError("#DIV/0!", "division by zero")
    static func num(_ m: String) -> FormulaError { FormulaError("#NUM!", m) }
    static func na(_ m: String) -> FormulaError { FormulaError("#N/A", m) }
}

// MARK: - Tokens

public enum Tok: Equatable, Sendable {
    case num(Double)
    case str(String)
    case ident(String)
    /// [Node title]
    case bracket(String)
    case op(String)
}

public struct Token: Equatable, Sendable {
    public var tok: Tok
    /// Character offsets into the formula text (end exclusive).
    public var start: Int
    public var end: Int
}

public enum Lexer {
    public static func tokens(_ source: String) throws -> [Token] {
        let cs = Array(source)
        var i = 0
        var out: [Token] = []

        func at(_ k: Int) -> Character? { k < cs.count ? cs[k] : nil }
        func isDigit(_ c: Character?) -> Bool { guard let c else { return false }; return c.isASCII && c.isNumber }
        func isIdentStart(_ c: Character) -> Bool { c == "_" || c == "$" || c.isLetter }
        func isIdentPart(_ c: Character) -> Bool { c == "_" || c == "$" || c.isLetter || (c.isASCII && c.isNumber) }
        func previousIsOperand() -> Bool {
            guard let last = out.last else { return false }
            switch last.tok {
            case .ident, .bracket, .num, .str: return true
            case .op(let o): return o == ")"
            }
        }

        while i < cs.count {
            let c = cs[i]
            if c.isWhitespace { i += 1; continue }
            let start = i

            // Numbers: 12, 1.5, .5, 1e6, 2.5E-3
            if isDigit(c) || (c == "." && isDigit(at(i + 1)) && !previousIsOperand()) {
                var s = ""
                while isDigit(at(i)) { s.append(cs[i]); i += 1 }
                if at(i) == "." && isDigit(at(i + 1)) {
                    s.append("."); i += 1
                    while isDigit(at(i)) { s.append(cs[i]); i += 1 }
                } else if at(i) == "." && !isIdentStart(at(i + 1) ?? " ") && s.isEmpty == false && !previousIsOperand() {
                    // "5." – a trailing dot
                    i += 1
                }
                if let e = at(i), e == "e" || e == "E" {
                    var j = i + 1
                    var exp = "e"
                    if let sgn = at(j), sgn == "+" || sgn == "-" { exp.append(sgn); j += 1 }
                    if isDigit(at(j)) {
                        while isDigit(at(j)) { exp.append(cs[j]); j += 1 }
                        s += exp
                        i = j
                    }
                }
                guard let d = Double(s) else { throw FormulaError.parse("bad number '\(s)'") }
                out.append(Token(tok: .num(d), start: start, end: i))
                continue
            }

            // Strings: "text" ("" inside for a quote), 'text', “text”
            if c == "\"" || c == "'" || c == "“" || c == "‘" {
                let close: Character = c == "“" ? "”" : (c == "‘" ? "’" : c)
                i += 1
                var s = ""
                var closed = false
                while i < cs.count {
                    let d = cs[i]
                    if d == "\\", let n = at(i + 1), n == close || n == "\\" { s.append(n); i += 2; continue }
                    if d == close || (close == "\"" && d == "”") {
                        if close == "\"" && at(i + 1) == "\"" { s.append("\""); i += 2; continue }
                        i += 1
                        closed = true
                        break
                    }
                    s.append(d)
                    i += 1
                }
                if !closed { throw FormulaError.parse("text is missing its closing quote") }
                out.append(Token(tok: .str(s), start: start, end: i))
                continue
            }

            // [Node title]
            if c == "[" {
                i += 1
                var s = ""
                while i < cs.count && cs[i] != "]" { s.append(cs[i]); i += 1 }
                guard i < cs.count else { throw FormulaError.parse("'[' is missing its ']'") }
                i += 1
                out.append(Token(tok: .bracket(s.trimmingCharacters(in: .whitespaces)), start: start, end: i))
                continue
            }

            // Identifiers: node ids, function names, cell addresses ($ signs are ignored: $A$1 = A1)
            if isIdentStart(c) && !(c == "$" && !(at(i + 1).map(isIdentPart) ?? false)) {
                var s = ""
                while let d = at(i), isIdentPart(d) {
                    if d != "$" { s.append(d) }
                    i += 1
                }
                if s.isEmpty { throw FormulaError.parse("unexpected '$'") }
                out.append(Token(tok: .ident(s), start: start, end: i))
                continue
            }

            // Operators
            let two = at(i + 1).map { String([c, $0]) } ?? ""
            switch two {
            case "<=", ">=", "<>", "!=", "==":
                out.append(Token(tok: .op(two == "!=" ? "<>" : (two == "==" ? "=" : two)), start: start, end: i + 2))
                i += 2
                continue
            case "**":
                out.append(Token(tok: .op("^"), start: start, end: i + 2))
                i += 2
                continue
            case "&&", "||":
                throw FormulaError.parse("use AND(a, b) or OR(a, b) instead of '\(two)'")
            default:
                break
            }
            let single: String?
            switch c {
            case "+", "-", "*", "/", "^", "&", "%", "=", "<", ">", "(", ")", ",", ":", ".": single = String(c)
            case ";": single = ","
            case "×", "·": single = "*"
            case "÷": single = "/"
            case "−", "–": single = "-"
            case "≤": single = "<="
            case "≥": single = ">="
            case "≠": single = "<>"
            default: single = nil
            }
            guard let op = single else { throw FormulaError.parse("unexpected '\(c)'") }
            out.append(Token(tok: .op(op), start: start, end: i + 1))
            i += 1
        }
        return out
    }
}

// MARK: - Syntax tree

public indirect enum Expr: Equatable, Sendable {
    case num(Double)
    case str(String)
    case bool(Bool)
    /// A bare name: a node id, or a cell address inside a table.
    case name(String)
    /// [Node title]
    case title(String)
    /// node.member: a table column or cell, a group's member, or a property.
    case member(Expr, String)
    /// A1:B3, or table.A1:B3.
    case range(Expr?, String, String)
    case unary(String, Expr)
    case binary(String, Expr, Expr)
    case percent(Expr)
    case call(String, [Expr])
}

struct Parser {
    let toks: [Token]
    var pos = 0

    init(_ toks: [Token]) { self.toks = toks }

    var peek: Tok? { pos < toks.count ? toks[pos].tok : nil }

    mutating func next() -> Tok? {
        guard pos < toks.count else { return nil }
        defer { pos += 1 }
        return toks[pos].tok
    }

    func isOp(_ s: String) -> Bool { if case .op(let o) = peek { return o == s }; return false }

    mutating func expect(_ s: String) throws {
        guard isOp(s) else {
            if let p = peek { throw FormulaError.parse("expected '\(s)' but found \(Parser.describe(p))") }
            throw FormulaError.parse("expected '\(s)' at the end")
        }
        pos += 1
    }

    static func describe(_ t: Tok) -> String {
        switch t {
        case .num(let d): return "the number \(d)"
        case .str(let s): return "the text \"\(s)\""
        case .ident(let s): return "'\(s)'"
        case .bracket(let s): return "[\(s)]"
        case .op(let o): return "'\(o)'"
        }
    }

    mutating func parseFormula() throws -> Expr {
        guard !toks.isEmpty else { throw FormulaError.parse("the formula is empty") }
        let e = try parseComparison()
        if let p = peek { throw FormulaError.parse("unexpected \(Parser.describe(p))") }
        return e
    }

    mutating func parseComparison() throws -> Expr {
        var left = try parseConcat()
        while case .op(let o) = peek, ["=", "<>", "<", "<=", ">", ">="].contains(o) {
            pos += 1
            left = .binary(o, left, try parseConcat())
        }
        return left
    }

    mutating func parseConcat() throws -> Expr {
        var left = try parseAdditive()
        while isOp("&") {
            pos += 1
            left = .binary("&", left, try parseAdditive())
        }
        return left
    }

    mutating func parseAdditive() throws -> Expr {
        var left = try parseTerm()
        while case .op(let o) = peek, o == "+" || o == "-" {
            pos += 1
            left = .binary(o, left, try parseTerm())
        }
        return left
    }

    mutating func parseTerm() throws -> Expr {
        var left = try parseUnary()
        while case .op(let o) = peek, o == "*" || o == "/" {
            pos += 1
            left = .binary(o, left, try parseUnary())
        }
        return left
    }

    mutating func parseUnary() throws -> Expr {
        if case .op(let o) = peek, o == "-" || o == "+" {
            pos += 1
            return .unary(o, try parseUnary())
        }
        return try parsePower()
    }

    mutating func parsePower() throws -> Expr {
        let base = try parsePostfix()
        if isOp("^") {
            pos += 1
            return .binary("^", base, try parseUnary())
        }
        return base
    }

    mutating func parsePostfix() throws -> Expr {
        var e = try parsePrimary()
        while isOp("%") {
            pos += 1
            e = .percent(e)
        }
        return e
    }

    mutating func parseArgs() throws -> [Expr] {
        try expect("(")
        var args: [Expr] = []
        if isOp(")") { pos += 1; return args }
        while true {
            args.append(try parseComparison())
            if isOp(",") { pos += 1; continue }
            try expect(")")
            return args
        }
    }

    mutating func parsePrimary() throws -> Expr {
        guard let t = next() else { throw FormulaError.parse("the formula ends too early") }
        switch t {
        case .num(let d):
            return .num(d)
        case .str(let s):
            return .str(s)
        case .bracket(let title):
            return try parseSuffixes(.title(title))
        case .ident(let name):
            if isOp("(") { return .call(name.uppercased(), try parseArgs()) }
            switch name.lowercased() {
            case "true": return .bool(true)
            case "false": return .bool(false)
            default: break
            }
            return try parseSuffixes(.name(name))
        case .op("("):
            let e = try parseComparison()
            try expect(")")
            return e
        case .op(let o):
            throw FormulaError.parse("unexpected '\(o)'")
        }
    }

    /// .member and :range after a name.
    mutating func parseSuffixes(_ base: Expr) throws -> Expr {
        var e = base
        while isOp(".") {
            pos += 1
            guard let t = next() else { throw FormulaError.parse("expected a name after '.'") }
            let member: String
            switch t {
            case .ident(let s): member = s
            case .bracket(let s): member = s
            case .num(let d) where d == d.rounded(): member = String(Int(d))
            default: throw FormulaError.parse("expected a column or cell name after '.'")
            }
            // Dotted function names like STDEV.S(…)
            if isOp("("), case .name(let fn) = e {
                return .call("\(fn).\(member)".uppercased(), try parseArgs())
            }
            e = .member(e, member)
        }
        if isOp(":") {
            pos += 1
            guard case .ident(let to)? = next(), TableData.parseAddress(to) != nil else {
                throw FormulaError.parse("a range needs two cell addresses, like A1:B5")
            }
            switch e {
            case .name(let from) where TableData.parseAddress(from) != nil:
                return .range(nil, from, to)
            case .member(let b, let from) where TableData.parseAddress(from) != nil:
                return .range(b, from, to)
            default:
                throw FormulaError.parse("a range needs two cell addresses, like sales.A1:B5")
            }
        }
        return e
    }
}

// MARK: - Formula helpers

public enum Formula {
    /// The expression of an input that starts with "=" ("=a+b" → "a+b"), or nil for a literal.
    public static func expression(of input: String?) -> String? {
        guard let t = input?.trimmingCharacters(in: .whitespacesAndNewlines), t.hasPrefix("=") else { return nil }
        return String(t.dropFirst())
    }

    public static func parse(_ expression: String) -> Result<Expr, FormulaError> {
        do {
            var p = Parser(try Lexer.tokens(expression))
            return .success(try p.parseFormula())
        } catch let e as FormulaError {
            return .failure(e)
        } catch {
            return .failure(.parse("\(error)"))
        }
    }

    /// Rewrites references to node `old` as `new` in a cell input or formula ("=old*2" → "=new*2").
    /// Text that is not a formula comes back unchanged. Function names and table columns stay.
    public static func renameId(in input: String, from old: String, to new: String) -> String {
        guard let eq = input.firstIndex(of: "="), input[..<eq].allSatisfy(\.isWhitespace) else { return input }
        let prefix = String(input[...eq])
        let expr = String(input[input.index(after: eq)...])
        return prefix + renameIdInExpression(expr, from: old, to: new)
    }

    static func renameIdInExpression(_ expr: String, from old: String, to new: String) -> String {
        guard let toks = try? Lexer.tokens(expr) else { return expr }
        var chars = Array(expr)
        let lowered = old.lowercased()
        for (k, t) in toks.enumerated().reversed() {
            guard case .ident(let name) = t.tok, name.lowercased() == lowered else { continue }
            if k + 1 < toks.count, toks[k + 1].tok == .op("(") { continue }  // a function
            if k > 0, toks[k - 1].tok == .op(".") { continue }               // a member
            chars.replaceSubrange(t.start..<t.end, with: Array(new))
        }
        return String(chars)
    }

    /// Rewrites [Old title] references as [New title].
    public static func renameTitle(in input: String, from old: String, to new: String) -> String {
        guard let eq = input.firstIndex(of: "="), input[..<eq].allSatisfy(\.isWhitespace) else { return input }
        let prefix = String(input[...eq])
        let expr = String(input[input.index(after: eq)...])
        guard let toks = try? Lexer.tokens(expr) else { return input }
        var chars = Array(expr)
        for t in toks.reversed() {
            if case .bracket(let s) = t.tok, s.lowercased() == old.lowercased() {
                chars.replaceSubrange(t.start..<t.end, with: Array("[\(new)]"))
            }
        }
        return prefix + String(chars)
    }

    /// The {{ … }} parts of a text: their ranges and the expressions inside.
    public static func templates(in text: String) -> [(range: Range<String.Index>, expression: String)] {
        var out: [(Range<String.Index>, String)] = []
        var search = text.startIndex
        while let open = text.range(of: "{{", range: search..<text.endIndex),
              let close = text.range(of: "}}", range: open.upperBound..<text.endIndex) {
            let inner = String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
            out.append((open.lowerBound..<close.upperBound, inner.hasPrefix("=") ? String(inner.dropFirst()) : inner))
            search = close.upperBound
        }
        return out
    }

    /// Renames ids inside {{ … }} parts of a text.
    public static func renameIdInTemplates(_ text: String, from old: String, to new: String) -> String {
        var result = text
        for t in templates(in: text).reversed() {
            let renamed = renameIdInExpression(t.expression, from: old, to: new)
            if renamed != t.expression { result.replaceSubrange(t.range, with: "{{\(renamed)}}") }
        }
        return result
    }
}
