import Foundation

/// Parsed formulas, kept between recalculations.
public final class FormulaCache: @unchecked Sendable {
    public static let shared = FormulaCache()
    private var parsed: [String: Result<Expr, FormulaError>] = [:]
    private let lock = NSLock()

    public init() {}

    public func expr(_ text: String) -> Result<Expr, FormulaError> {
        lock.lock()
        if let r = parsed[text] { lock.unlock(); return r }
        lock.unlock()
        let r = Formula.parse(text)
        lock.lock()
        if parsed.count > 20_000 { parsed.removeAll() }
        parsed[text] = r
        lock.unlock()
        return r
    }
}

/// Works out every value on a board, like a spreadsheet recalculation: value nodes (literals and
/// formulas), table cells, groups (the values inside them) and {{ … }} parts of notes. It also
/// finds the formula links (which nodes each formula reads) that the canvas draws as wires.
public final class Calculator {
    public let board: Board
    let cache: FormulaCache

    private var byId: [String: Int] = [:]
    private var byTitle: [String: Int] = [:]
    private var bySlugTitle: [String: Int] = [:]
    private var nodeValues: [Int: Value] = [:]
    private var cellValues: [CellKey: Value] = [:]
    private var visiting: Set<CellKey> = []

    /// For each node id, the ids of the nodes its formulas read (in order, no repeats, not itself).
    public private(set) var references: [String: [String]] = [:]
    /// For each node id, names its formulas use that match no node.
    public private(set) var unknownNames: [String: [String]] = [:]

    struct CellKey: Hashable {
        let node: Int
        let row: Int
        let col: Int
        static func whole(_ i: Int) -> CellKey { CellKey(node: i, row: -1, col: -1) }
    }

    enum Scope {
        case board
        case node(Int)
        case cell(Int, Int, Int)

        var table: Int? { if case .cell(let t, _, _) = self { return t }; return nil }
    }

    public init(board: Board, cache: FormulaCache = .shared) {
        self.board = board
        self.cache = cache
        for (i, n) in board.nodes.enumerated() {
            let id = n.id.lowercased()
            if byId[id] == nil { byId[id] = i }
            let t = n.title.lowercased().trimmingCharacters(in: .whitespaces)
            if !t.isEmpty && byTitle[t] == nil { byTitle[t] = i }
            let s = Slug.make(n.title)
            if bySlugTitle[s] == nil { bySlugTitle[s] = i }
        }
        findReferences()
    }

    // MARK: Values

    public func value(of id: String) -> Value {
        guard let i = byId[id.lowercased()] else { return .error(.ref("no node named '\(id)'")) }
        return value(at: i)
    }

    public func value(at i: Int) -> Value {
        if let v = nodeValues[i] { return v }
        let key = CellKey.whole(i)
        if visiting.contains(key) {
            return .error(FormulaError("#CYCLE!", "circular reference: '\(board.nodes[i].id)' depends on itself"))
        }
        visiting.insert(key)
        defer { visiting.remove(key) }
        let n = board.nodes[i]
        let v: Value
        switch n.kind {
        case .value:
            if let e = Formula.expression(of: n.input) {
                v = evaluate(e, .node(i))
            } else {
                v = Literal.parse(n.input ?? "")
            }
        case .note:
            let b = n.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            v = .text(b.isEmpty ? n.title : b)
        case .source:
            v = .text(n.url ?? n.title)
        case .image:
            v = .text(n.title)
        case .table:
            guard let t = n.table else { v = .list([]); break }
            var out: [Value] = []
            let columns = t.columnCount
            for r in 0..<t.rowCount { for c in 0..<columns { out.append(cell(i, r, c)) } }
            v = .list(out)
        case .group:
            v = .list(groupMembers(i).map { value(at: $0) })
        }
        nodeValues[i] = v
        return v
    }

    /// The value and table nodes directly inside a group, top to bottom, left to right.
    func groupMembers(_ i: Int) -> [Int] {
        let gid = board.nodes[i].id
        return board.nodes.indices
            .filter { board.nodes[$0].group == gid && (board.nodes[$0].kind == .value || board.nodes[$0].kind == .table || board.nodes[$0].kind == .group) }
            .sorted { a, b in
                let na = board.nodes[a], nb = board.nodes[b]
                return na.y == nb.y ? na.x < nb.x : na.y < nb.y
            }
    }

    /// A table cell's value (0-based row and column).
    public func cell(_ i: Int, _ r: Int, _ c: Int) -> Value {
        guard i >= 0, i < board.nodes.count, let t = board.nodes[i].table else { return .error(.ref("not a table")) }
        guard r >= 0, c >= 0, r < t.rowCount, c < t.rows[r].count else { return .empty }
        let key = CellKey(node: i, row: r, col: c)
        if let v = cellValues[key] { return v }
        if visiting.contains(key) {
            return .error(FormulaError("#CYCLE!", "circular reference in \(board.nodes[i].id).\(TableData.columnName(c))\(r + 1)"))
        }
        visiting.insert(key)
        defer { visiting.remove(key) }
        let raw = t.cell(r, c)
        let v: Value
        if let e = Formula.expression(of: raw) { v = evaluate(e, .cell(i, r, c)) } else { v = Literal.parse(raw) }
        cellValues[key] = v
        return v
    }

    public func cell(of id: String, _ r: Int, _ c: Int) -> Value {
        guard let i = byId[id.lowercased()] else { return .error(.ref("no node named '\(id)'")) }
        return cell(i, r, c)
    }

    /// Evaluates an expression against the board ("=" in front is optional).
    public func evaluate(expression: String) -> Value {
        let e = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        return evaluate(e.hasPrefix("=") ? String(e.dropFirst()) : e, .board)
    }

    /// Works out every value now (otherwise values are worked out when first asked for).
    public func runAll() {
        for i in board.nodes.indices {
            _ = value(at: i)
            if let t = board.nodes[i].table {
                let columns = t.columnCount
                for r in 0..<t.rowCount { for c in 0..<columns { _ = cell(i, r, c) } }
            }
        }
    }

    // MARK: Display

    /// How a node's value reads on the canvas: what was typed for literals, the formatted result
    /// for formulas.
    public func display(_ n: Node) -> String {
        guard let i = byId[n.id.lowercased()] else { return "" }
        let format = ValueFormat.parse(n.format) ?? .auto
        if n.kind == .value, !n.isFormula {
            let raw = n.input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let unit = n.unit?.trimmingCharacters(in: .whitespaces).nilIfEmpty
            var isText = false
            if case .text = value(at: i) { isText = true }
            if isText || (format == .auto && n.decimals == nil) {
                if raw.isEmpty { return "—" }
                // A range takes its unit too ("12-18 in"); words don't ("TBD").
                if let u = unit, !raw.lowercased().hasSuffix(u.lowercased()), raw.last?.isNumber == true || !isText { return Display.withUnit(raw, u) }
                return raw
            }
            // Typed, then given a format or decimals: what was typed around the number stays ("$725B" compact is $725B).
            if let t = Literal.typed(raw) {
                let kept: ValueFormat = format != .auto ? format : (t.percent ? .percent : (t.multiplied ? .compact : .auto))
                return t.about + Display.number(t.value, format: kept, decimals: n.decimals, unit: unit ?? t.unit, sign: t.sign)
            }
        }
        return Display.string(value(at: i), format: format, decimals: n.decimals, unit: n.unit)
    }

    /// How a table cell reads: what was typed, or a formula's result.
    public func displayCell(_ n: Node, _ r: Int, _ c: Int) -> String {
        guard let i = byId[n.id.lowercased()], let t = n.table else { return "" }
        let raw = t.cell(r, c)
        if Formula.expression(of: raw) == nil { return raw.trimmingCharacters(in: .whitespaces) }
        return Display.string(cell(i, r, c))
    }

    /// A note or source text with its {{ … }} parts worked out.
    public func renderText(_ text: String, in node: Node) -> String {
        let parts = Formula.templates(in: text)
        guard !parts.isEmpty else { return text }
        let scope: Scope = byId[node.id.lowercased()].map { .node($0) } ?? .board
        var result = text
        for p in parts.reversed() {
            let shown: String
            let trimmed = p.expression.trimmingCharacters(in: .whitespaces)
            if Slug.isIdentifier(trimmed), let j = byId[trimmed.lowercased()] {
                shown = display(board.nodes[j])
            } else {
                shown = Display.string(evaluate(trimmed, scope))
            }
            result.replaceSubrange(p.range, with: Display.inSentence(shown, before: text[..<p.range.lowerBound], after: text[p.range.upperBound...]))
        }
        return result
    }

    /// What doesn't work out in a node, in words: its error, or the names in it that match no node.
    public func complaint(_ n: Node) -> String? {
        if let p = problem(n) { return "\(p.code) \(p.message)" }
        if let u = unknownNames[n.id], !u.isEmpty { return "unknown names \(u.joined(separator: ", "))" }
        return nil
    }

    /// Error message for a node whose value is an error, else nil.
    public func problem(_ n: Node) -> FormulaError? {
        guard let i = byId[n.id.lowercased()] else { return nil }
        if n.kind == .value { return value(at: i).error }
        if n.kind == .table, let t = n.table {
            let columns = t.columnCount
            for r in 0..<t.rowCount { for c in 0..<columns { if let e = cell(i, r, c).error { return FormulaError(e.code, "\(TableData.columnName(c))\(r + 1): \(e.message)") } } }
        }
        return nil
    }

    // MARK: Evaluation

    func evaluate(_ expression: String, _ scope: Scope) -> Value {
        switch cache.expr(expression) {
        case .failure(let e): return .error(e)
        case .success(let e): return eval(e, scope)
        }
    }

    func nodeIndex(_ e: Expr) -> Int? {
        switch e {
        case .name(let n): return byId[n.lowercased()] ?? bySlugTitle[n.lowercased()]
        case .title(let t): return byTitle[t.lowercased()] ?? byId[t.lowercased()] ?? byId[Slug.make(t)]
        default: return nil
        }
    }

    func hint(_ name: String) -> String {
        let s = board.suggestions(for: name, limit: 1)
        return s.first.map { " (did you mean '\($0)'?)" } ?? ""
    }

    func eval(_ e: Expr, _ scope: Scope) -> Value {
        switch e {
        case .num(let d): return .number(d)
        case .str(let s): return .text(s)
        case .bool(let b): return .bool(b)
        case .name(let n):
            if let t = scope.table, let a = TableData.parseAddress(n) { return cell(t, a.row, a.col) }
            if let i = nodeIndex(e) { return value(at: i) }
            return .error(.ref("no node named '\(n)'" + hint(n)))
        case .title(let t):
            if let i = nodeIndex(e) { return value(at: i) }
            return .error(.ref("no node titled '\(t)'" + hint(t)))
        case .member(let base, let m):
            guard let i = nodeIndex(base) else { return eval(base, scope).isError ? eval(base, scope) : .error(.ref("'.\(m)' needs a node before it")) }
            return member(i, m)
        case .range(let base, let from, let to):
            let t: Int
            if let base {
                guard let i = nodeIndex(base) else { return .error(.ref("no table for the range \(from):\(to)")) }
                t = i
            } else if let st = scope.table {
                t = st
            } else {
                return .error(.ref("a range like \(from):\(to) needs a table in front: sales.\(from):\(to)"))
            }
            return range(t, from, to)
        case .unary(let op, let x):
            let v = eval(x, scope)
            return op == "-" ? Calculator.arith(v, .number(-1), "*") : Calculator.arith(v, .number(1), "*")
        case .percent(let x):
            return Calculator.arith(eval(x, scope), .number(100), "/")
        case .binary(let op, let l, let r):
            let a = eval(l, scope), b = eval(r, scope)
            switch op {
            case "+", "-", "*", "/", "^": return Calculator.arith(a, b, op)
            case "&": return Calculator.concat(a, b)
            default: return Calculator.comparison(a, b, op)
            }
        case .call(let name, let args):
            return call(name, args, scope)
        }
    }

    func call(_ name: String, _ args: [Expr], _ scope: Scope) -> Value {
        switch name {
        case "IF":
            guard args.count == 2 || args.count == 3 else { return .error(.value("IF takes 2 or 3 arguments, got \(args.count)")) }
            let c = eval(args[0], scope)
            if case .error = c { return c }
            switch Functions.truth(c, "IF") {
            case .failure(let e): return .error(e)
            case .success(let b): return b ? eval(args[1], scope) : (args.count == 3 ? eval(args[2], scope) : .bool(false))
            }
        case "IFERROR", "IFNA":
            guard args.count == 2 else { return .error(.value("\(name) takes 2 arguments")) }
            let v = eval(args[0], scope)
            if let e = v.error, name == "IFERROR" || e.code == "#N/A" { return eval(args[1], scope) }
            return v
        case "IFS":
            guard args.count >= 2, args.count % 2 == 0 else { return .error(.value("IFS(condition1, value1, condition2, value2, …)")) }
            for k in stride(from: 0, to: args.count, by: 2) {
                let c = eval(args[k], scope)
                if case .error = c { return c }
                if case .success(true) = Functions.truth(c, "IFS") { return eval(args[k + 1], scope) }
            }
            return .error(.na("IFS: no condition was TRUE"))
        default:
            return Functions.call(name, args.map { eval($0, scope) })
        }
    }

    func member(_ i: Int, _ m: String) -> Value {
        let n = board.nodes[i]
        let lm = m.lowercased()
        switch n.kind {
        case .table:
            let t = n.table ?? TableData()
            if let c = t.column(named: m) { return column(i, c) }
            if let a = t.address(m), a.row >= 0 { return cell(i, a.row, a.col) }
            if let c = TableData.columnIndex(m), c < t.columnCount { return column(i, c) }
            if lm == "rows" || lm == "count" { return .number(Double(t.rowCount)) }
            let cols = t.columns.enumerated().map { Slug.usable($1) ?? TableData.columnName($0) }.joined(separator: ", ")
            return .error(.ref("table '\(n.id)' has no column '\(m)' (columns: \(cols))"))
        case .group:
            let sm = Slug.make(m)
            if let j = board.nodes.indices.first(where: { board.nodes[$0].group == n.id && (board.nodes[$0].id.lowercased() == lm || Slug.make(board.nodes[$0].title) == sm) }) {
                return value(at: j)
            }
            return .error(.ref("group '\(n.id)' has no member '\(m)'"))
        default:
            switch lm {
            case "title": return .text(n.title)
            case "body", "text": return .text(n.body ?? "")
            case "url": return .text(n.url ?? "")
            case "value": return value(at: i)
            default: return .error(.ref("'\(n.id)' is a \(n.kind.rawValue); '.\(m)' works on tables and groups"))
            }
        }
    }

    func column(_ i: Int, _ c: Int) -> Value {
        guard let t = board.nodes[i].table else { return .list([]) }
        return .list((0..<t.rowCount).map { cell(i, $0, c) })
    }

    func range(_ t: Int, _ from: String, _ to: String) -> Value {
        guard board.nodes[t].kind == .table else { return .error(.ref("'\(board.nodes[t].id)' is not a table")) }
        guard let a = TableData.parseAddress(from), let b = TableData.parseAddress(to) else { return .error(.ref("bad range \(from):\(to)")) }
        let r0 = min(a.row, b.row), r1 = max(a.row, b.row), c0 = min(a.col, b.col), c1 = max(a.col, b.col)
        guard (r1 - r0 + 1) * (c1 - c0 + 1) <= 200_000 else { return .error(.ref("range \(from):\(to) is too big")) }
        var out: [Value] = []
        for r in r0...r1 { for c in c0...c1 { out.append(cell(t, r, c)) } }
        return .list(out)
    }

    // MARK: Operators

    static func arith(_ a: Value, _ b: Value, _ op: String) -> Value {
        switch (a, b) {
        case (.error, _): return a
        case (_, .error): return b
        case (.list(let xs), .list(let ys)):
            if xs.count == ys.count { return .list(zip(xs, ys).map { arith($0, $1, op) }) }
            if xs.count == 1 { return arith(xs[0], b, op) }
            if ys.count == 1 { return arith(a, ys[0], op) }
            return .error(.value("lists of different lengths (\(xs.count) and \(ys.count))"))
        case (.list(let xs), _): return .list(xs.map { arith($0, b, op) })
        case (_, .list(let ys)): return .list(ys.map { arith(a, $0, op) })
        default: break
        }
        let x: Double, y: Double
        switch Functions.num(a, op) { case .failure(let e): return .error(e); case .success(let v): x = v }
        switch Functions.num(b, op) { case .failure(let e): return .error(e); case .success(let v): y = v }
        let r: Double
        switch op {
        case "+": r = x + y
        case "-": r = x - y
        case "*": r = x * y
        case "/":
            if y == 0 { return .error(.divZero) }
            r = x / y
        default:
            r = pow(x, y)
        }
        return r.isFinite ? .number(r) : .error(.num("the result is not a finite number"))
    }

    static func concat(_ a: Value, _ b: Value) -> Value {
        switch (a, b) {
        case (.error, _): return a
        case (_, .error): return b
        case (.list(let xs), .list(let ys)) where xs.count == ys.count: return .list(zip(xs, ys).map { concat($0, $1) })
        case (.list(let xs), _): return .list(xs.map { concat($0, b) })
        case (_, .list(let ys)): return .list(ys.map { concat(a, $0) })
        default:
            return .text(((try? Functions.text(a).get()) ?? "") + ((try? Functions.text(b).get()) ?? ""))
        }
    }

    static func comparison(_ a: Value, _ b: Value, _ op: String) -> Value {
        if case .error = a { return a }
        if case .error = b { return b }
        if case .list(let xs) = a { return .list(xs.map { comparison($0, b, op) }) }
        if case .list(let ys) = b { return .list(ys.map { comparison(a, $0, op) }) }
        guard let c = Functions.compare(a, b) else { return .error(.value("can't compare these")) }
        switch op {
        case "=": return .bool(c == 0)
        case "<>": return .bool(c != 0)
        case "<": return .bool(c < 0)
        case "<=": return .bool(c <= 0)
        case ">": return .bool(c > 0)
        default: return .bool(c >= 0)
        }
    }

    // MARK: References (the wires)

    func findReferences() {
        for (i, n) in board.nodes.enumerated() {
            var refs: [String] = []
            var unknown: [String] = []
            func add(_ expression: String, _ scope: Scope) {
                if case .success(let e) = cache.expr(expression) { collect(e, scope, &refs, &unknown) }
            }
            switch n.kind {
            case .value:
                if let e = Formula.expression(of: n.input) { add(e, .node(i)) }
            case .table:
                if let t = n.table {
                    for (r, row) in t.rows.enumerated() {
                        for (c, raw) in row.enumerated() {
                            if let e = Formula.expression(of: raw) { add(e, .cell(i, r, c)) }
                        }
                    }
                }
            case .note, .source, .image:
                for p in Formula.templates(in: n.body ?? "") { add(p.expression, .node(i)) }
            case .group:
                break
            }
            var seen = Set<String>()
            refs = refs.filter { $0 != n.id && seen.insert($0).inserted }
            if !refs.isEmpty { references[n.id] = refs }
            if !unknown.isEmpty { unknownNames[n.id] = Array(Set(unknown)).sorted() }
        }
    }

    func collect(_ e: Expr, _ scope: Scope, _ refs: inout [String], _ unknown: inout [String]) {
        switch e {
        case .name(let n):
            if scope.table != nil, TableData.parseAddress(n) != nil { return }
            if let i = nodeIndex(e) { refs.append(board.nodes[i].id) } else { unknown.append(n) }
        case .title(let t):
            if let i = nodeIndex(e) { refs.append(board.nodes[i].id) } else { unknown.append("[\(t)]") }
        case .member(let b, _):
            collect(b, scope, &refs, &unknown)
        case .range(let b, _, _):
            if let b { collect(b, scope, &refs, &unknown) }
        case .unary(_, let x), .percent(let x):
            collect(x, scope, &refs, &unknown)
        case .binary(_, let l, let r):
            collect(l, scope, &refs, &unknown)
            collect(r, scope, &refs, &unknown)
        case .call(_, let args):
            for a in args { collect(a, scope, &refs, &unknown) }
        case .num, .str, .bool:
            break
        }
    }

    /// Formula links as (from, to) pairs: `from` is read by `to`.
    public var formulaLinks: [(from: String, to: String)] {
        var out: [(String, String)] = []
        for n in board.nodes { for r in references[n.id] ?? [] { out.append((r, n.id)) } }
        return out
    }
}
