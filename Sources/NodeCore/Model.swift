import Foundation

// MARK: - Geometry

/// A point on a board, in board units (1 unit = 1 point at 100 % zoom). y grows downwards.
public struct Point: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static let zero = Point(0, 0)
}

public struct Size: Equatable, Hashable, Codable, Sendable {
    public var w: Double
    public var h: Double
    public init(_ w: Double, _ h: Double) { self.w = w; self.h = h }
}

public struct Rect: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public init(origin: Point, size: Size) { self.init(origin.x, origin.y, size.w, size.h) }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + w }
    public var maxY: Double { y + h }
    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
    public var center: Point { Point(midX, midY) }
    public var origin: Point { Point(x, y) }

    public func insetBy(_ d: Double) -> Rect { Rect(x + d, y + d, w - 2 * d, h - 2 * d) }
    public func outsetBy(_ d: Double) -> Rect { insetBy(-d) }
    public func offsetBy(_ dx: Double, _ dy: Double) -> Rect { Rect(x + dx, y + dy, w, h) }
    public func intersects(_ o: Rect) -> Bool { minX < o.maxX && o.minX < maxX && minY < o.maxY && o.minY < maxY }
    public func contains(_ p: Point) -> Bool { p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY }
    public func contains(_ r: Rect) -> Bool { r.minX >= minX && r.maxX <= maxX && r.minY >= minY && r.maxY <= maxY }
    public func union(_ o: Rect) -> Rect {
        let x0 = min(minX, o.minX), y0 = min(minY, o.minY)
        return Rect(x0, y0, max(maxX, o.maxX) - x0, max(maxY, o.maxY) - y0)
    }
    public static func bounding(_ rects: [Rect]) -> Rect? {
        guard var r = rects.first else { return nil }
        for o in rects.dropFirst() { r = r.union(o) }
        return r
    }
}

// MARK: - Kinds and colours

/// What a node is. Every node has a title; the kind decides what else it shows.
public enum NodeKind: String, Codable, CaseIterable, Sendable {
    /// Words: an idea, a finding, a question.
    case note
    /// One cell: a number or text typed in, or a formula (input starting with "=").
    case value
    /// A small spreadsheet: named columns, rows of cells (values or formulas).
    case table
    /// Where something came from: a web page, a paper, a file.
    case source
    /// A frame that holds other nodes.
    case group
    /// A picture (a photo, a render, a drawing), copied into the board's folder.
    case image

    /// Reads a kind leniently: agents say "formula", "link", "frame"…
    public static func parse(_ text: String) -> NodeKind? {
        switch text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "note", "text", "idea", "finding", "claim", "card", "question", "insight", "fact", "comment", "sticky":
            return .note
        case "value", "number", "cell", "formula", "calc", "calculation", "metric", "stat", "statistic", "figure", "input", "kpi":
            return .value
        case "table", "grid", "sheet", "spreadsheet", "data", "dataset", "csv":
            return .table
        case "source", "link", "url", "ref", "reference", "citation", "cite", "doc", "document", "web", "page", "paper", "file":
            return .source
        case "group", "frame", "section", "cluster", "box", "container", "topic", "theme":
            return .group
        case "image", "photo", "picture", "img", "pic", "render", "screenshot", "diagram", "drawing", "illustration", "figure_image":
            return .image
        default:
            return nil
        }
    }

    public var label: String {
        switch self {
        case .note: return "Note"
        case .value: return "Value"
        case .table: return "Table"
        case .source: return "Source"
        case .group: return "Group"
        case .image: return "Image"
        }
    }
}

/// The node colours: Chimera's status colours plus a few more. Stored by name.
public enum Palette {
    public static let names = ["green", "ice", "amber", "brick", "violet", "rose", "slate"]

    /// The canonical colour name for what someone typed; nil for "no colour" or unknown words.
    public static func canonical(_ text: String?) -> String? {
        guard let t = text?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        switch t {
        case "green", "mint", "lime", "emerald", "ok", "good", "yes", "confirmed", "done", "positive": return "green"
        case "ice", "blue", "cyan", "teal", "sky", "info", "neutral-blue": return "ice"
        case "amber", "yellow", "orange", "gold", "warn", "warning", "uncertain", "maybe", "todo": return "amber"
        case "brick", "red", "error", "bad", "risk", "no", "negative", "contradicts", "problem": return "brick"
        case "violet", "purple", "lavender", "idea", "indigo": return "violet"
        case "rose", "pink", "magenta", "fuchsia": return "rose"
        case "slate", "gray", "grey", "silver", "neutral", "muted": return "slate"
        default: return nil
        }
    }

    /// True when the text asks to clear the colour.
    public static func isClear(_ text: String?) -> Bool {
        guard let t = text?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return ["", "none", "clear", "default", "no color", "no colour", "off"].contains(t)
    }
}

/// Display formats for value nodes.
public enum ValueFormat: String, CaseIterable, Sendable {
    case auto, number, percent, currency, compact, scientific

    public static func parse(_ text: String?) -> ValueFormat? {
        guard let t = text?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        switch t {
        case "auto", "general", "default": return .auto
        case "number", "num", "decimal", "fixed", "integer", "int": return .number
        case "percent", "percentage", "pct", "%": return .percent
        case "currency", "money", "dollar", "dollars", "usd", "$", "eur", "€": return .currency
        case "compact", "short", "abbreviated", "k", "m", "b": return .compact
        case "scientific", "sci", "exponent", "e": return .scientific
        default: return nil
        }
    }

    public var label: String {
        switch self {
        case .auto: return "Automatic"
        case .number: return "Number"
        case .percent: return "Percent"
        case .currency: return "Currency"
        case .compact: return "Compact (1.2M)"
        case .scientific: return "Scientific"
        }
    }
}

// MARK: - Table data

/// A table node's cells. Row 1 is the first row under the header; column A the first column.
public struct TableData: Codable, Equatable, Sendable {
    public var columns: [String]
    /// Each cell is what was typed: a literal ("42", "$1.2M", "EU") or a formula ("=B1*C1").
    public var rows: [[String]]

    public init(columns: [String] = ["A", "B"], rows: [[String]] = [["", ""]]) {
        self.columns = columns
        self.rows = rows
    }

    public var rowCount: Int { rows.count }
    /// Goes through every row, so ask once, not for each cell.
    public var columnCount: Int { rows.reduce(columns.count) { max($0, $1.count) } }

    public func cell(_ r: Int, _ c: Int) -> String {
        guard r >= 0, r < rows.count, c >= 0, c < rows[r].count else { return "" }
        return rows[r][c]
    }

    public mutating func setCell(_ r: Int, _ c: Int, _ text: String) {
        guard r >= 0, c >= 0 else { return }
        while rows.count <= r { rows.append([]) }
        while rows[r].count <= c { rows[r].append("") }
        while columns.count <= c { columns.append(TableData.columnName(columns.count)) }
        rows[r][c] = text
    }

    /// Pads every row to the column count.
    public mutating func normalize() {
        let n = columnCount
        while columns.count < n { columns.append(TableData.columnName(columns.count)) }
        for i in rows.indices where rows[i].count < n { rows[i] += Array(repeating: "", count: n - rows[i].count) }
    }

    /// A column's heading as people see it: blank if it was left blank, a letter if it never had one.
    public func heading(_ c: Int) -> String { c < columns.count ? columns[c] : TableData.columnName(c) }

    /// The column with this heading: as written (ignoring case), else by its id form ("Unit price" is unit_price).
    public func column(named name: String) -> Int? {
        let l = name.lowercased()
        if let c = columns.firstIndex(where: { $0.lowercased() == l }) { return c }
        guard let s = Slug.usable(name) else { return nil }
        return columns.firstIndex { Slug.usable($0) == s }
    }

    /// "A", "B", … "Z", "AA", "AB", …
    public static func columnName(_ index: Int) -> String {
        var n = index + 1
        var s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(UnicodeScalar(UInt8(65 + r))) + s
            n = (n - 1) / 26
        }
        return s
    }

    /// The column index for letters like "A" or "ab" (0-based), or nil.
    public static func columnIndex(_ letters: String) -> Int? {
        guard !letters.isEmpty, letters.count <= 3 else { return nil }
        var n = 0
        for ch in letters.uppercased().unicodeScalars {
            guard ch.value >= 65, ch.value <= 90 else { return nil }
            n = n * 26 + Int(ch.value - 64)
        }
        return n - 1
    }

    /// Splits a cell address like "B12" (or "$B$12") into a 0-based (row, column).
    public static func parseAddress(_ text: String) -> (row: Int, col: Int)? {
        let t = text.replacingOccurrences(of: "$", with: "")
        var letters = ""
        var digits = ""
        for ch in t {
            if ch.isASCII && ch.isLetter && digits.isEmpty { letters.append(ch) }
            else if ch.isASCII && ch.isNumber { digits.append(ch) }
            else { return nil }
        }
        guard let c = columnIndex(letters), let r = Int(digits), r >= 1, r <= 100_000 else { return nil }
        return (r - 1, c)
    }

    /// The cell at an address in this table: "B2", or a column's heading and a row, "Revenue3". Row 0 (-1 here) is the
    /// headings. "Qty3" is in the column called Qty if there is one: as letters it's thousands of columns away.
    public func address(_ text: String) -> (row: Int, col: Int)? {
        let name = String(text.prefix { !$0.isNumber })
        guard !name.isEmpty, let r = Int(text.drop { !$0.isNumber }) else { return nil }
        let lettered = TableData.columnIndex(name.replacingOccurrences(of: "$", with: ""))
        if let c = lettered, c < columnCount { return (r - 1, c) }
        return (column(named: name) ?? lettered).map { (r - 1, $0) }
    }
}

// MARK: - Node

/// Where the last tidy put a node: its place in its level's reading order, and its spot
/// (relative to its group). Tidying again keeps that order for whatever nobody has moved since.
public struct TidyMark: Codable, Equatable, Sendable {
    public var rank: Int
    public var x: Double
    public var y: Double
    public init(rank: Int, x: Double, y: Double) { self.rank = rank; self.x = x; self.y = y }
}

public struct Node: Codable, Equatable, Identifiable, Sendable {
    /// Unique on its board, and the name formulas use: lowercase letters, digits and "_".
    public var id: String
    public var kind: NodeKind
    public var title: String
    /// Note text, a source's summary, or a description. May hold {{formula}} parts.
    public var body: String?
    /// A value node's input: a literal ("42", "$1.2M", "yes") or a formula ("=a + b").
    public var input: String?
    public var url: String?
    /// An image node's picture: a file in the board's assets folder.
    public var image: String?
    /// The picture's size in pixels.
    public var imageW: Double?
    public var imageH: Double?
    public var table: TableData?
    /// Display format for numbers: auto, number, percent, currency, compact, scientific.
    public var format: String?
    public var decimals: Int?
    /// Unit shown after numbers ("kWh", "%"), or the currency symbol for currency.
    public var unit: String?
    public var tags: [String]
    public var color: String?
    /// The id of the group node this node sits in.
    public var group: String?
    public var x: Double
    public var y: Double
    /// Width set by hand (nil: automatic). Groups also keep a height.
    public var w: Double?
    public var h: Double?
    /// Pinned nodes stay where they are when the board is tidied.
    public var pinned: Bool?
    /// Who made it: "you" for a person, or an agent's name.
    public var by: String?
    public var created: Date?
    public var updated: Date?
    /// The computed value as last displayed, saved for readers without the formula engine.
    public var result: String?
    /// Set by tidy (see TidyMark).
    public var tidied: TidyMark?

    public init(id: String, kind: NodeKind, title: String, x: Double = 0, y: Double = 0) {
        self.id = id
        self.kind = kind
        self.title = title
        self.tags = []
        self.x = x
        self.y = y
    }

    public var isFormula: Bool {
        guard kind == .value, let i = input?.trimmingCharacters(in: .whitespaces) else { return false }
        return i.hasPrefix("=")
    }

    public var origin: Point {
        get { Point(x, y) }
        set { x = newValue.x; y = newValue.y }
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, body, input, url, table, format, decimals, unit, tags, color, group, x, y, w, h, pinned, by, created, updated, result, tidied
        case image, imageW = "image_w", imageH = "image_h"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? "node"
        let kindText = c.lenientString(.kind) ?? "note"
        kind = NodeKind(rawValue: kindText) ?? NodeKind.parse(kindText) ?? .note
        title = c.lenientString(.title) ?? ""
        body = c.lenientString(.body)
        input = c.lenientString(.input)
        url = c.lenientString(.url)
        image = c.lenientString(.image)
        imageW = c.lenientDouble(.imageW)
        imageH = c.lenientDouble(.imageH)
        table = try? c.decodeIfPresent(TableData.self, forKey: .table)
        format = c.lenientString(.format)
        decimals = c.lenientInt(.decimals)
        unit = c.lenientString(.unit)
        tags = c.lenientStrings(.tags)
        color = c.lenientString(.color)
        group = c.lenientString(.group)
        x = c.lenientDouble(.x) ?? 0
        y = c.lenientDouble(.y) ?? 0
        w = c.lenientDouble(.w)
        h = c.lenientDouble(.h)
        pinned = c.lenientBool(.pinned)
        by = c.lenientString(.by)
        created = c.lenientDate(.created)
        updated = c.lenientDate(.updated)
        result = c.lenientString(.result)
        tidied = try? c.decodeIfPresent(TidyMark.self, forKey: .tidied)
        if !x.isFinite { x = 0 }
        if !y.isFinite { y = 0 }
        if group?.isEmpty == true { group = nil }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(body, forKey: .body)
        try c.encodeIfPresent(input, forKey: .input)
        try c.encodeIfPresent(result, forKey: .result)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encodeIfPresent(image, forKey: .image)
        try c.encodeIfPresent(imageW, forKey: .imageW)
        try c.encodeIfPresent(imageH, forKey: .imageH)
        try c.encodeIfPresent(table, forKey: .table)
        try c.encodeIfPresent(format, forKey: .format)
        try c.encodeIfPresent(decimals, forKey: .decimals)
        try c.encodeIfPresent(unit, forKey: .unit)
        if !tags.isEmpty { try c.encode(tags, forKey: .tags) }
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(group, forKey: .group)
        try c.encode(Board.round(x), forKey: .x)
        try c.encode(Board.round(y), forKey: .y)
        try c.encodeIfPresent(w.map(Board.round), forKey: .w)
        try c.encodeIfPresent(h.map(Board.round), forKey: .h)
        if pinned == true { try c.encode(true, forKey: .pinned) }
        try c.encodeIfPresent(by, forKey: .by)
        try c.encodeIfPresent(created.map(ISO.string), forKey: .created)
        try c.encodeIfPresent(updated.map(ISO.string), forKey: .updated)
        try c.encodeIfPresent(tidied.map { TidyMark(rank: $0.rank, x: Board.round($0.x), y: Board.round($0.y)) }, forKey: .tidied)
    }
}

// MARK: - Edge

/// A link drawn between two nodes. Formula links are not stored: they come from the formulas.
public struct Edge: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var from: String
    public var to: String
    /// What the link means: "supports", "cites", "leads to"…
    public var label: String?
    public var color: String?
    public var by: String?

    public init(id: String, from: String, to: String, label: String? = nil) {
        self.id = id
        self.from = from
        self.to = to
        self.label = label
    }

    enum CodingKeys: String, CodingKey { case id, from, to, label, color, by }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? "e"
        from = c.lenientString(.from) ?? ""
        to = c.lenientString(.to) ?? ""
        label = c.lenientString(.label)
        color = c.lenientString(.color)
        by = c.lenientString(.by)
        if label?.isEmpty == true { label = nil }
    }
}

// MARK: - Activity

/// One line of a board's activity: who changed what.
public struct Activity: Codable, Equatable, Sendable {
    public var at: Date
    public var who: String
    public var text: String

    public init(at: Date = Date(), who: String, text: String) {
        self.at = at
        self.who = who
        self.text = text
    }

    enum CodingKeys: String, CodingKey { case at, who, text }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = c.lenientDate(.at) ?? Date(timeIntervalSince1970: 0)
        who = c.lenientString(.who) ?? "?"
        text = c.lenientString(.text) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ISO.string(at), forKey: .at)
        try c.encode(who, forKey: .who)
        try c.encode(text, forKey: .text)
    }
}

/// Where the canvas was looking, saved with the board.
public struct Viewport: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var zoom: Double
    public init(x: Double, y: Double, zoom: Double) { self.x = x; self.y = y; self.zoom = zoom }
}

// MARK: - Board

public struct Board: Codable, Equatable, Sendable {
    public static let currentFormat = 1
    /// Activity lines kept per board.
    public static let activityLimit = 400

    public var format: Int
    public var id: String
    public var title: String
    public var summary: String?
    public var created: Date
    public var updated: Date
    /// Goes up by one with every saved change.
    public var revision: Int
    public var nodes: [Node]
    public var edges: [Edge]
    public var activity: [Activity]
    public var view: Viewport?

    public init(id: String, title: String) {
        format = Board.currentFormat
        self.id = id
        self.title = title
        created = Date()
        updated = created
        revision = 0
        nodes = []
        edges = []
        activity = []
    }

    enum CodingKeys: String, CodingKey { case format, id, title, summary, created, updated, revision, nodes, edges, activity, view }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = c.lenientInt(.format) ?? 1
        id = c.lenientString(.id) ?? "board"
        title = c.lenientString(.title) ?? id
        summary = c.lenientString(.summary)
        created = c.lenientDate(.created) ?? Date()
        updated = c.lenientDate(.updated) ?? created
        revision = c.lenientInt(.revision) ?? 0
        nodes = (try? c.decodeIfPresent([Node].self, forKey: .nodes)) ?? []
        edges = (try? c.decodeIfPresent([Edge].self, forKey: .edges)) ?? []
        activity = (try? c.decodeIfPresent([Activity].self, forKey: .activity)) ?? []
        view = try? c.decodeIfPresent(Viewport.self, forKey: .view)
        repairIds()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encode(ISO.string(created), forKey: .created)
        try c.encode(ISO.string(updated), forKey: .updated)
        try c.encode(revision, forKey: .revision)
        try c.encodeIfPresent(view, forKey: .view)
        try c.encode(nodes, forKey: .nodes)
        try c.encode(edges, forKey: .edges)
        try c.encode(activity, forKey: .activity)
    }

    static func round(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    /// Makes ids unique and valid after loading a file someone edited by hand.
    public mutating func repairIds() {
        var seen = Set<String>()
        var renamed: [String: String] = [:]
        for i in nodes.indices {
            var id = Slug.isIdentifier(nodes[i].id) ? nodes[i].id : Slug.make(nodes[i].id.isEmpty ? nodes[i].title : nodes[i].id)
            if seen.contains(id.lowercased()) {
                let base = id
                var k = 2
                while seen.contains("\(base)_\(k)".lowercased()) { k += 1 }
                id = "\(base)_\(k)"
            }
            if id != nodes[i].id { renamed[nodes[i].id] = id }
            nodes[i].id = id
            seen.insert(id.lowercased())
        }
        if !renamed.isEmpty {
            for i in nodes.indices {
                if let g = nodes[i].group, let n = renamed[g] { nodes[i].group = n }
            }
            for i in edges.indices {
                if let n = renamed[edges[i].from] { edges[i].from = n }
                if let n = renamed[edges[i].to] { edges[i].to = n }
            }
        }
        // Edge ids unique too.
        var edgeIds = Set<String>()
        var next = (edges.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
        for i in edges.indices {
            if edges[i].id.isEmpty || edgeIds.contains(edges[i].id) {
                edges[i].id = "e\(next)"
                next += 1
            }
            edgeIds.insert(edges[i].id)
        }
        // Group references that point nowhere, or at something that is not a group, are dropped.
        let groupIds = Set(nodes.filter { $0.kind == .group }.map(\.id))
        for i in nodes.indices {
            if let g = nodes[i].group, !groupIds.contains(g) || g == nodes[i].id { nodes[i].group = nil }
        }
        breakGroupCycles()
    }

    /// A group that (through its parents) contains itself is taken out of its parent.
    mutating func breakGroupCycles() {
        for i in nodes.indices where nodes[i].kind == .group {
            var seen: Set<String> = [nodes[i].id]
            var cur = nodes[i].group
            while let g = cur {
                if seen.contains(g) { nodes[i].group = nil; break }
                seen.insert(g)
                cur = nodes.first(where: { $0.id == g })?.group
            }
        }
    }

    // MARK: Lookups

    public func index(of id: String) -> Int? {
        if let i = nodes.firstIndex(where: { $0.id == id }) { return i }
        let l = id.lowercased()
        return nodes.firstIndex(where: { $0.id.lowercased() == l })
    }

    public func node(_ id: String) -> Node? { index(of: id).map { nodes[$0] } }

    /// Finds a node by id, then by title, then by the id its title would get.
    public func resolve(_ ref: String) -> Node? {
        let t = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let n = node(t) { return n }
        let l = t.lowercased()
        if let n = nodes.first(where: { $0.title.lowercased() == l }) { return n }
        let s = Slug.make(t)
        if let n = node(s) { return n }
        let stripped = l.hasPrefix("[") && l.hasSuffix("]") ? String(l.dropFirst().dropLast()) : nil
        if let st = stripped, let n = nodes.first(where: { $0.title.lowercased() == st }) { return n }
        return nil
    }

    /// The group with this id or title. Groups first: a note or a table may share its group's title.
    public func group(named ref: String) -> Node? {
        let l = ref.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return nodes.first { $0.kind == .group && ($0.id.lowercased() == l || $0.title.lowercased() == l) }
            ?? resolve(ref).flatMap { $0.kind == .group ? $0 : nil }
    }

    /// Ids close to `ref`, for "did you mean" hints.
    /// With `slips`, only likely typing slips: same first letter, same digits, at most two letters off. A link may be ahead
    /// of its node, and for "tf1_concept" a hint to "mr1_concept" would mislead.
    public func suggestions(for ref: String, limit: Int = 3, slips: Bool = false) -> [String] {
        let l = ref.lowercased(), digits = l.filter(\.isNumber)
        let scored = nodes.map { n -> (String, Int) in
            let names = [n.id.lowercased(), n.title.lowercased()].filter { !slips || ($0.first == l.first && $0.filter(\.isNumber) == digits) }
            return (n.id, names.map { Slug.distance(l, $0) }.min() ?? .max)
        }
        let maxD = slips ? 2 : max(2, l.count / 3)
        return scored.filter { $0.1 <= maxD }.sorted { $0.1 < $1.1 }.prefix(limit).map(\.0)
    }

    public func children(of groupId: String) -> [Node] { nodes.filter { $0.group == groupId } }

    /// Every node inside a group, at any depth.
    public func descendants(of groupId: String) -> [String] {
        var out: [String] = []
        var queue = [groupId]
        var seen: Set<String> = [groupId]
        while let g = queue.popLast() {
            for n in nodes where n.group == g && !seen.contains(n.id) {
                seen.insert(n.id)
                out.append(n.id)
                if n.kind == .group { queue.append(n.id) }
            }
        }
        return out
    }

    /// The chain of groups a node sits in, innermost first.
    public func ancestors(of id: String) -> [String] {
        var out: [String] = []
        var cur = node(id)?.group
        var seen = Set<String>()
        while let g = cur, !seen.contains(g) {
            seen.insert(g)
            out.append(g)
            cur = node(g)?.group
        }
        return out
    }

    /// A free id made from a title: "Total revenue" → "total_revenue", then "total_revenue_2".
    public func uniqueNodeId(from text: String) -> String {
        let base = Slug.make(text)
        if index(of: base) == nil { return base }
        var k = 2
        while index(of: "\(base)_\(k)") != nil { k += 1 }
        return "\(base)_\(k)"
    }

    public func nextEdgeId() -> String {
        let n = (edges.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
        return "e\(n)"
    }

    public mutating func log(_ who: String, _ text: String) {
        activity.append(Activity(who: who, text: text))
        if activity.count > Board.activityLimit { activity.removeFirst(activity.count - Board.activityLimit) }
    }

    /// Removes nodes and everything that pointed at them (links, group membership).
    public mutating func removeNodes(_ ids: Set<String>) {
        nodes.removeAll { ids.contains($0.id) }
        edges.removeAll { ids.contains($0.from) || ids.contains($0.to) }
        for i in nodes.indices { if let g = nodes[i].group, ids.contains(g) { nodes[i].group = nil } }
    }

    /// Makes a node another kind. What's inside a section moves up out of it, as with Ungroup.
    public mutating func changeKind(_ id: String, to kind: NodeKind) {
        guard let i = index(of: id), nodes[i].kind != kind else { return }
        if nodes[i].kind == .group { for k in nodes.indices where nodes[k].group == id { nodes[k].group = nodes[i].group } }
        nodes[i].kind = kind
        if kind == .table && nodes[i].table == nil { nodes[i].table = TableData() }
        if kind == .group { nodes[i].w = nodes[i].w ?? 420; nodes[i].h = nodes[i].h ?? 260 }
        nodes[i].updated = Date()
    }
}

// MARK: - Board list entries

public struct BoardInfo: Equatable, Sendable {
    public var id: String
    public var title: String
    public var summary: String?
    /// Nodes that aren't groups.
    public var nodeCount: Int
    public var groupCount: Int
    public var edgeCount: Int
    public var updated: Date
    public var lastActor: String?
    public var revision: Int

    public init(board: Board) {
        id = board.id
        title = board.title
        summary = board.summary
        nodeCount = board.nodes.filter { $0.kind != .group }.count
        groupCount = board.nodes.count - nodeCount
        edgeCount = board.edges.count
        updated = board.updated
        lastActor = board.activity.last?.who
        revision = board.revision
    }
}

// MARK: - Ids

public enum Slug {
    static let reserved: Set<String> = ["true", "false", "and", "or", "not", "null", "nil", "this", "self"]

    /// An identifier for formulas: "Cell cost (2024)" → "cell_cost_2024".
    public static func make(_ text: String, maxLength: Int = 40) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US")).lowercased()
        var out = ""
        var pendingUnderscore = false
        for s in folded.unicodeScalars {
            let isAlnum = (s.value >= 97 && s.value <= 122) || (s.value >= 48 && s.value <= 57)
            if isAlnum {
                if pendingUnderscore && !out.isEmpty { out.append("_") }
                pendingUnderscore = false
                out.unicodeScalars.append(s)
            } else if s == "%" {
                if !out.isEmpty { out.append("_") }
                out.append("pct")
                pendingUnderscore = true
            } else {
                pendingUnderscore = true
            }
        }
        if out.isEmpty { out = "node" }
        if let f = out.unicodeScalars.first, f.value >= 48 && f.value <= 57 { out = "n_" + out }
        if out.count > maxLength {
            var cut = String(out.prefix(maxLength))
            if let u = cut.lastIndex(of: "_"), cut.distance(from: cut.startIndex, to: u) > maxLength / 2 { cut = String(cut[..<u]) }
            out = cut
        }
        while out.hasSuffix("_") { out.removeLast() }
        if reserved.contains(out) { out += "_n" }
        return out
    }

    /// The id form of a name, or nil if nothing in it can go in an id ("", "$"), where `make` gives "node".
    static func usable(_ text: String) -> String? {
        let s = make(text)
        return s == "node" && !text.lowercased().contains("node") ? nil : s
    }

    public static func isIdentifier(_ text: String) -> Bool {
        guard let f = text.unicodeScalars.first else { return false }
        func letter(_ s: Unicode.Scalar) -> Bool { (s.value >= 97 && s.value <= 122) || (s.value >= 65 && s.value <= 90) || s == "_" }
        guard letter(f) else { return false }
        if reserved.contains(text.lowercased()) { return false }
        return text.unicodeScalars.allSatisfy { letter($0) || ($0.value >= 48 && $0.value <= 57) }
    }

    /// Levenshtein distance, for suggestions.
    public static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}

// MARK: - Dates

public enum ISO {
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let lock = NSLock()

    public static func string(_ d: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return plain.string(from: d)
    }

    public static func parse(_ s: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return plain.date(from: s) ?? fractional.date(from: s)
    }
}

// MARK: - Lenient decoding (files edited by hand or by agents)

extension KeyedDecodingContainer {
    func lenientString(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let d = try? decodeIfPresent(Double.self, forKey: key) {
            return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
        }
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b ? "TRUE" : "FALSE" }
        return nil
    }

    func lenientDouble(_ key: Key) -> Double? {
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return d.isFinite ? d : nil }
        if let s = try? decodeIfPresent(String.self, forKey: key), let d = Double(s.trimmingCharacters(in: .whitespaces)) { return d.isFinite ? d : nil }
        return nil
    }

    func lenientInt(_ key: Key) -> Int? {
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i }
        if let d = lenientDouble(key), abs(d) < 1e12 { return Int(d) }
        return nil
    }

    func lenientBool(_ key: Key) -> Bool? {
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            switch s.lowercased() {
            case "true", "yes", "1", "on": return true
            case "false", "no", "0", "off": return false
            default: return nil
            }
        }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i != 0 }
        return nil
    }

    func lenientStrings(_ key: Key) -> [String] {
        if let a = try? decodeIfPresent([String].self, forKey: key) { return a.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            return s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return []
    }

    func lenientDate(_ key: Key) -> Date? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return ISO.parse(s) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Date(timeIntervalSince1970: d > 1e11 ? d / 1000 : d) }
        return nil
    }
}

extension TableData {
    enum CodingKeys: String, CodingKey { case columns, rows }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        columns = ((try? c.decodeIfPresent(JSON.self, forKey: .columns)) ?? nil)?.cells ?? []
        if let r = try? c.decodeIfPresent([[String]].self, forKey: .rows) {
            rows = r
        } else if let r = try? c.decodeIfPresent([[JSON]].self, forKey: .rows) {
            rows = r.map { $0.map { $0.text ?? "" } }
        } else {
            rows = []
        }
        if columns.isEmpty { columns = (0..<max(1, rows.map(\.count).max() ?? 1)).map(TableData.columnName) }
    }
}
