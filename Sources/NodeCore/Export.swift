import Foundation

/// Boards as text: a compact outline for agents, Markdown for people, CSV for tables.
public enum Export {
    static func sortedByPosition(_ nodes: [Node]) -> [Node] {
        nodes.sorted { a, b in
            let ra = (a.y / 30).rounded(), rb = (b.y / 30).rounded()
            return ra == rb ? a.x < b.x : ra < rb
        }
    }

    static func truncate(_ s: String, _ n: Int) -> String {
        let flat = s.replacingOccurrences(of: "\n", with: " ")
        return flat.count > n ? String(flat.prefix(n)) + "…" : flat
    }

    // MARK: Outline (agents)

    public static func outline(_ board: Board, calc: Calculator, detail: Bool = false) -> String {
        var out = "# \(board.title)\n"
        let groupCount = board.nodes.filter { $0.kind == .group }.count
        func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        out += "board \(board.id) · \(count(board.nodes.count - groupCount, "node")) · \(count(groupCount, "group")) · \(count(board.edges.count, "link")) · revision \(board.revision)\n"
        if let s = board.summary, !s.isEmpty { out += s + "\n" }
        if let last = board.activity.last { out += "last change \(ISO.string(last.at)) by \(last.who): \(last.text)\n" }
        if board.nodes.isEmpty { return out + "\n(empty board)\n" }

        // In View mode's order, so an agent reads the board the way people do.
        func emit(_ container: String?, depth: Int) {
            let kids = Reading.members(of: container, in: board)
            let indent = String(repeating: "  ", count: max(0, depth - 1))
            for n in kids where n.kind != .group {
                out += outlineLine(n, board: board, calc: calc, detail: detail, indent: indent)
            }
            for g in kids where g.kind == .group {
                let hashes = String(repeating: "#", count: min(depth + 2, 6))
                out += "\n\(hashes) \(g.title)  [group \(g.id)\(g.color.map { ", \($0)" } ?? "")]\n"
                if let b = g.body, !b.isEmpty { out += truncate(calc.renderText(b, in: g), detail ? 2000 : 240) + "\n" }
                for e in board.edges where e.from == g.id { out += "→ \(e.to)\(e.label.map { " (\($0))" } ?? "")\n" }
                emit(g.id, depth: depth + 1)
            }
        }
        let top = Reading.members(of: nil, in: board)
        let loose = top.filter { $0.kind != .group }
        let groups = top.filter { $0.kind == .group }
        if !groups.isEmpty {
            for g in groups {
                out += "\n## \(g.title)  [group \(g.id)\(g.color.map { ", \($0)" } ?? "")]\n"
                if let b = g.body, !b.isEmpty { out += truncate(calc.renderText(b, in: g), detail ? 2000 : 240) + "\n" }
                for e in board.edges where e.from == g.id { out += "→ \(e.to)\(e.label.map { " (\($0))" } ?? "")\n" }
                emit(g.id, depth: 1)
            }
        }
        if !loose.isEmpty {
            if !groups.isEmpty { out += "\n## Not in a group\n" } else { out += "\n" }
            for n in loose { out += outlineLine(n, board: board, calc: calc, detail: detail, indent: "") }
        }
        let problems = board.nodes.compactMap { n -> String? in
            if let p = calc.problem(n) { return "- \(n.id): \(p.code) \(p.message)" }
            if let u = calc.unknownNames[n.id], !u.isEmpty { return "- \(n.id): unknown names \(u.joined(separator: ", "))" }
            return nil
        }
        if !problems.isEmpty { out += "\n## Problems\n" + problems.joined(separator: "\n") + "\n" }
        return out
    }

    public static func outlineLine(_ n: Node, board: Board, calc: Calculator, detail: Bool, indent: String) -> String {
        var line = indent + "- \(n.kind.rawValue) \(n.id): \(n.title)"
        switch n.kind {
        case .value:
            line += " = \(calc.display(n))"
            if n.isFormula, let i = n.input { line += "   (\(i.trimmingCharacters(in: .whitespaces)))" }
        case .source:
            if let u = n.url, !u.isEmpty { line += " <\(u)>" }
        case .table:
            let t = n.table ?? TableData()
            line += "  [table \(t.columnCount)×\(t.rowCount): \(t.columns.map { $0.isEmpty ? "\"\"" : $0 }.joined(separator: " | "))]"
        case .image:
            line += "  [image \(n.image ?? "missing")\(n.imageW.map { w in n.imageH.map { " \(Int(w))×\(Int($0))" } ?? "" } ?? "")]"
        default:
            break
        }
        if !n.tags.isEmpty { line += "  " + n.tags.map { "#\($0)" }.joined(separator: " ") }
        if let c = n.color { line += "  (\(c))" }
        if n.pinned == true { line += "  (pinned)" }
        let pad = indent + "    "
        if let b = n.body, !b.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let text = calc.renderText(b, in: n)
            line += "\n" + pad + (detail ? text.replacingOccurrences(of: "\n", with: "\n" + pad) : truncate(text, 240))
        }
        if n.kind == .table, let t = n.table, detail || t.rowCount <= 6 {
            for r in 0..<min(t.rowCount, detail ? 200 : 6) {
                line += "\n" + pad + "\(r + 1): " + (0..<t.columnCount).map { calc.displayCell(n, r, $0) }.joined(separator: " | ")
            }
            if t.rowCount > (detail ? 200 : 6) { line += "\n" + pad + "… \(t.rowCount - (detail ? 200 : 6)) more rows" }
        }
        for e in board.edges where e.from == n.id {
            line += "\n" + pad + "→ \(e.to)" + (e.label.map { " (\($0))" } ?? "")
        }
        return line + "\n"
    }

    // MARK: JSON (agents)

    /// A board as JSON to work from: every node and link, sections in reading order, without what only the canvas
    /// needs (positions, sizes, dates, authors), which is half of the file.
    public static func json(_ board: Board) -> JSON {
        let canvasOnly: Set<String> = ["x", "y", "w", "h", "tidied", "created", "updated", "by", "image_w", "image_h"]
        var nodes: [Node] = [], seen = Set<String>()
        func add(_ group: String?) {
            for n in Reading.members(of: group, in: board) where seen.insert(n.id).inserted {
                nodes.append(n)
                if n.kind == .group { add(n.id) }
            }
        }
        add(nil)
        nodes += board.nodes.filter { !seen.contains($0.id) }
        var o: [String: JSON] = ["id": .string(board.id), "title": .string(board.title), "revision": .num(board.revision)]
        if let s = board.summary, !s.isEmpty { o["summary"] = .string(s) }
        o["nodes"] = .array(nodes.map { .object((JSON.from($0).object ?? [:]).filter { !canvasOnly.contains($0.key) }) })
        o["edges"] = .array(board.edges.map { e in
            var link: [String: JSON] = ["from": .string(e.from), "to": .string(e.to)]
            if let l = e.label { link["label"] = .string(l) }
            return .object(link)
        })
        return .object(o)
    }

    // MARK: Markdown (people)

    public static func markdown(_ board: Board, calc: Calculator, assetURL: ((String) -> URL?)? = nil) -> String {
        var out = "# \(board.title)\n\n"
        if let s = board.summary, !s.isEmpty { out += "> \(s.replacingOccurrences(of: "\n", with: "\n> "))\n\n" }
        func titleOf(_ id: String) -> String { board.node(id)?.title ?? id }
        func block(_ n: Node, _ level: Int) {
            let h = String(repeating: "#", count: min(level, 6))
            switch n.kind {
            case .group:
                out += "\(h) \(n.title)\n\n"
                if let b = n.body, !b.isEmpty { out += calc.renderText(b, in: n) + "\n\n" }
                for k in Reading.members(of: n.id, in: board) { block(k, level + 1) }
                return
            case .source:
                if let u = n.url, !u.isEmpty { out += "\(h) [\(n.title)](\(u))\n\n" } else { out += "\(h) \(n.title)\n\n" }
            case .value:
                out += "\(h) \(n.title): **\(calc.display(n))**\n\n"
                if n.isFormula, let i = n.input { out += "`\(i.trimmingCharacters(in: .whitespaces))`\n\n" }
            case .image:
                out += "\(h) \(n.title)\n\n"
                if let name = n.image {
                    let link = assetURL?(name)?.absoluteString ?? "\(board.id).assets/\(name)"
                    out += "![\(n.title.replacingOccurrences(of: "]", with: ""))](\(link))\n\n"
                }
            default:
                out += "\(h) \(n.title)\n\n"
            }
            if let b = n.body, !b.isEmpty { out += calc.renderText(b, in: n) + "\n\n" }
            if n.kind == .table, let t = n.table {
                out += "| " + (0..<t.columnCount).map(t.heading).joined(separator: " | ") + " |\n"
                out += "|" + String(repeating: " --- |", count: t.columnCount) + "\n"
                for r in 0..<t.rowCount {
                    out += "| " + (0..<t.columnCount).map { calc.displayCell(n, r, $0).replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |\n"
                }
                out += "\n"
            }
            if !n.tags.isEmpty { out += n.tags.map { "`#\($0)`" }.joined(separator: " ") + "\n\n" }
            let links = board.edges.filter { $0.from == n.id }
            if !links.isEmpty {
                out += links.map { "- → \(titleOf($0.to))" + ($0.label.map { " *(\($0))*" } ?? "") }.joined(separator: "\n") + "\n\n"
            }
        }
        let top = Reading.members(of: nil, in: board)
        for n in top where n.kind == .group { block(n, 2) }
        let loose = top.filter { $0.kind != .group }
        if !loose.isEmpty {
            if board.nodes.contains(where: { $0.kind == .group }) { out += "## Other\n\n" }
            for n in loose { block(n, 3) }
        }
        return out
    }

    // MARK: CSV

    public static func csv(_ n: Node, calc: Calculator, separator: String = ",") -> String {
        guard let t = n.table else { return "" }
        func esc(_ s: String) -> String {
            if s.contains(separator) || s.contains("\"") || s.contains("\n") { return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            return s
        }
        var lines = [(0..<t.columnCount).map { esc(t.heading($0)) }.joined(separator: separator)]
        for r in 0..<t.rowCount {
            lines.append((0..<t.columnCount).map { esc(calc.displayCell(n, r, $0)) }.joined(separator: separator))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Rows copied from Excel or another app (tabs or commas between the cells) as a table, or nil if the text isn't one.
    public static func pastedTable(_ copied: String) -> TableData? {
        let words = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = words.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard words.contains("\t") || (lines.count > 1 && lines.allSatisfy { $0.contains(",") } && Set(lines.map { parseCSV($0).first?.count ?? 0 }).count == 1) else { return nil }
        // Only the line breaks around it go: a tab at the start is a blank first cell, as over a column of labels.
        let rows = parseCSV(copied.trimmingCharacters(in: .newlines))
        guard let header = rows.first, header.count > 1 || rows.count > 1 else { return nil }
        let named = header.allSatisfy { Literal.number($0) == nil }
        var t = TableData(columns: named ? header : header.indices.map(TableData.columnName), rows: named ? Array(rows.dropFirst()) : rows)
        t.normalize()
        return t
    }

    /// Reads CSV or TSV (the separator is guessed from the first line). Quotes are understood.
    public static func parseCSV(_ text: String) -> [[String]] {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r\n" && $0 != "\r" }
        let tabs = firstLine.filter { $0 == "\t" }.count
        let semis = firstLine.filter { $0 == ";" }.count
        let commas = firstLine.filter { $0 == "," }.count
        let delim: Character = tabs > 0 ? "\t" : (semis > commas ? ";" : ",")
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var fieldStarted = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 2; continue }
                    quoted = false
                    i += 1
                    continue
                }
                field.append(c)
                i += 1
                continue
            }
            if c == "\"" && !fieldStarted { quoted = true; fieldStarted = true; i += 1; continue }
            if c == delim { row.append(field); field = ""; fieldStarted = false; i += 1; continue }
            if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                fieldStarted = false
                i += 1
                continue
            }
            field.append(c)
            fieldStarted = true
            i += 1
        }
        if fieldStarted || !row.isEmpty || !field.isEmpty { row.append(field); rows.append(row) }
        while let last = rows.last, last.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.removeLast() }
        let width = rows.map(\.count).max() ?? 0
        return rows.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } + Array(repeating: "", count: width - $0.count) }
    }
}
