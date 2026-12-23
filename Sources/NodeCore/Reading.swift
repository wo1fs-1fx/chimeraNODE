import Foundation

/// A node (a note, a picture, a number, a group…) put together for reading: what View mode's side
/// panel shows when you click something on the board. Formulas and {{…}} text are worked out, what
/// it links to is sorted into pictures, numbers, sources and the rest, and a group's contents come
/// in the order a reader takes them in.
public struct Reading: Equatable {
    /// Another node, as a reading lists it.
    public struct Item: Equatable, Identifiable {
        public let id: String
        public let kind: NodeKind
        public let title: String
        /// A value's result as shown, a source's site, a group's or table's size.
        public let detail: String?
        /// Its text with {{…}} worked out (a note's text, a caption, a source's summary).
        public let text: String?
        /// The label of the link it was reached by ("shown in", "cites"), if any.
        public let label: String?
        /// Whether that link runs from the node being read to this one.
        public let outgoing: Bool
        public let isFormula: Bool
    }

    public let id: String
    public let kind: NodeKind
    public let title: String
    /// The groups it sits in, outermost first.
    public let path: [Item]
    /// Its text with {{…}} worked out.
    public let text: String?
    /// For values: the value as shown, the formula (if any) and a formula problem.
    public let value: String?
    public let formula: String?
    public let problem: String?
    /// What its formula reads, and the formulas that read it.
    public let inputs: [Item]
    public let usedBy: [Item]
    /// What it's linked to: pictures, sources, and everything else.
    public let pictures: [Item]
    public let sources: [Item]
    public let related: [Item]
    /// For groups: what's inside (see `members(of:in:)`).
    public let members: [Item]
    public let tags: [String]
    public let color: String?
    public let by: String?
    public let created: Date?

    /// Reads one node of a board, or nil if there's no such node.
    public static func of(_ id: String, in board: Board, calc: Calculator) -> Reading? {
        guard let n = board.node(id) else { return nil }
        let path = board.ancestors(of: n.id).reversed().compactMap { board.node($0) }.map { item($0, board, calc) }

        // Formula links, both ways.
        let inputs = (calc.references[n.id] ?? []).compactMap { board.node($0) }.filter { $0.id != n.id }
            .map { item($0, board, calc, label: "uses") }
        let usedBy = board.nodes.filter { $0.id != n.id && (calc.references[$0.id] ?? []).contains(n.id) }
            .map { item($0, board, calc, label: "used by", outgoing: false) }

        // Drawn links, both ways: each other node once, by its first link.
        var seen: Set<String> = [n.id]
        seen.formUnion(inputs.map(\.id))
        seen.formUnion(usedBy.map(\.id))
        if n.kind == .group { seen.formUnion(board.children(of: n.id).map(\.id)) }  // already listed as its contents
        var linked: [Item] = []
        for e in board.edges where e.from == n.id || e.to == n.id {
            let out = e.from == n.id
            let other = out ? e.to : e.from
            guard !seen.contains(other), let o = board.node(other) else { continue }
            seen.insert(other)
            linked.append(item(o, board, calc, label: e.label, outgoing: out))
        }

        var value: String?, formula: String?, problem: String?
        if n.kind == .value {
            value = calc.display(n)
            if n.isFormula { formula = n.input?.trimmingCharacters(in: .whitespaces) }
            problem = calc.problem(n)?.message
        } else if n.kind == .table {
            problem = calc.problem(n)?.message
        }

        return Reading(
            id: n.id, kind: n.kind, title: n.title.isEmpty ? n.id : n.title, path: path, text: text(n, calc),
            value: value, formula: formula, problem: problem, inputs: inputs, usedBy: usedBy,
            pictures: linked.filter { $0.kind == .image },
            sources: linked.filter { $0.kind == .source },
            related: linked.filter { $0.kind != .image && $0.kind != .source },
            members: n.kind == .group ? members(of: n.id, in: board).map { item($0, board, calc) } : [],
            tags: n.tags, color: n.color, by: n.by, created: n.created)
    }

    /// What's inside a group (or, with nil, what's on the board outside any group), the way a
    /// reader takes it in: pictures, then notes, numbers, tables, sources and groups, each in
    /// reading order (the order tidy keeps, else top to bottom). At the top level, groups first.
    public static func members(of groupId: String?, in board: Board) -> [Node] {
        let kids = board.nodes.filter { $0.group == groupId }
        guard !kids.isEmpty else { return [] }
        var position: [Int: Int] = [:]
        for (k, i) in Layout.levelOrder(kids, board).enumerated() { position[i] = k }
        let rank: [NodeKind: Int] = groupId == nil
            ? [.group: 0, .image: 1, .note: 2, .value: 3, .table: 4, .source: 5]
            : [.image: 0, .note: 1, .value: 2, .table: 3, .source: 4, .group: 5]
        return kids.indices.sorted { a, b in
            let ka = rank[kids[a].kind] ?? 9, kb = rank[kids[b].kind] ?? 9
            return ka != kb ? ka < kb : (position[a] ?? a) < (position[b] ?? b)
        }.map { kids[$0] }
    }

    /// Nodes as a reading lists them, top to bottom.
    public static func items(_ ids: Set<String>, in board: Board, calc: Calculator) -> [Item] {
        Export.sortedByPosition(board.nodes.filter { ids.contains($0.id) }).map { item($0, board, calc) }
    }

    /// "https://www.seia.org/research" → "seia.org". Nil for file paths.
    public static func site(_ url: String) -> String? {
        guard let host = URL(string: url.trimmingCharacters(in: .whitespaces))?.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    static func text(_ n: Node, _ calc: Calculator) -> String? {
        guard let b = n.body else { return nil }
        let t = calc.renderText(b, in: n).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func item(_ n: Node, _ board: Board, _ calc: Calculator, label: String? = nil, outgoing: Bool = true) -> Item {
        var detail: String?
        switch n.kind {
        case .value:
            let d = calc.display(n)
            detail = d.isEmpty ? nil : d
        case .source:
            detail = n.url.flatMap(site)
        case .group:
            let c = board.nodes.filter { $0.group == n.id }.count
            detail = "\(c) item\(c == 1 ? "" : "s")"
        case .table:
            let r = n.table?.rowCount ?? 0
            detail = "\(r) row\(r == 1 ? "" : "s")"
        default:
            break
        }
        let label = label?.trimmingCharacters(in: .whitespaces)
        return Item(id: n.id, kind: n.kind, title: n.title.isEmpty ? n.id : n.title, detail: detail, text: text(n, calc),
                    label: label?.isEmpty == true ? nil : label, outgoing: outgoing, isFormula: n.isFormula)
    }
}

/// A whole board put together for reading: its sections in order, and what needs attention.
public struct BoardReading: Equatable {
    public let title: String
    public let summary: String?
    /// The groups at the top of the board, in reading order.
    public let sections: [Reading.Item]
    /// Nodes outside any group.
    public let loose: [Reading.Item]
    /// Nodes tagged #question, and formulas that don't work out.
    public let questions: [Reading.Item]
    public let problems: [Reading.Item]
    public let nodes: Int
    public let pictures: Int
    public let sources: Int
    public let links: Int

    public static func of(_ board: Board, calc: Calculator) -> BoardReading {
        let top = Reading.members(of: nil, in: board)
        func item(_ n: Node) -> Reading.Item { Reading.item(n, board, calc) }
        let things = board.nodes.filter { $0.kind != .group }
        return BoardReading(
            title: board.title,
            summary: board.summary.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            sections: top.filter { $0.kind == .group }.map(item),
            loose: top.filter { $0.kind != .group }.map(item),
            questions: things.filter { $0.tags.contains { $0.lowercased() == "question" } }.map(item),
            problems: things.filter { calc.problem($0) != nil }.map(item),
            nodes: things.count,
            pictures: things.filter { $0.kind == .image }.count,
            sources: things.filter { $0.kind == .source }.count,
            links: board.edges.count)
    }
}
