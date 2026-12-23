import Foundation

public enum LayoutDirection: String, Sendable {
    case right, down

    public static func parse(_ s: String?) -> LayoutDirection? {
        switch s?.lowercased().trimmingCharacters(in: .whitespaces) {
        case "right", "lr", "left-to-right", "horizontal", "across", "x": return .right
        case "down", "td", "tb", "top-down", "top-to-bottom", "vertical", "y": return .down
        default: return nil
        }
    }
}

public struct TidyOptions: Sendable {
    /// Which way links flow: inputs on the left (right) or on top (down).
    public var direction: LayoutDirection = .right
    /// 1 is normal; 0.7 is tight, 1.5 roomy.
    public var spacing: Double = 1
    /// "tag" or "kind": first put ungrouped nodes into groups by their first tag (or kind).
    public var groupBy: String? = nil
    /// Arrange only these nodes (and what is inside them); nil arranges the whole board.
    public var only: Set<String>? = nil
    /// Sections (or nodes), by title or id, in the order to read them. The rest follow in the order they had.
    public var order: [String] = []

    public init() {}
}

public struct TidyReport: Sendable {
    public var moved = 0
    public var groupsCreated: [String] = []
    /// How many nodes have a new place in the reading order.
    public var ranked = 0
    /// Names in `order` that match nothing on the board.
    public var notFound: [String] = []
    public var bounds: Rect?
}

/// Auto-layout. `tidy` re-arranges a board from scratch so it reads well: linked nodes flow in
/// layers (sources of a formula to its left), loose cards fill tidy columns, groups are laid out
/// inside and then placed as one block. `untangle` only pushes overlapping nodes apart.
public enum Layout {
    public static let padLeft = 24.0, padTop = 54.0, padRight = 24.0, padBottom = 24.0
    public static let defaultGroupSize = Size(360, 220)

    public static func rect(of n: Node, _ size: (Node) -> Size) -> Rect {
        if n.kind == .group {
            return Rect(n.x, n.y, n.w ?? defaultGroupSize.w, n.h ?? defaultGroupSize.h)
        }
        let s = size(n)
        return Rect(n.x, n.y, s.w, s.h)
    }

    // MARK: - Tidy

    public static func tidy(_ board: inout Board, options: TidyOptions = TidyOptions(), links: [(from: String, to: String)] = [], size: (Node) -> Size) -> TidyReport {
        var report = TidyReport()
        let before = Dictionary(board.nodes.map { ($0.id, Rect($0.x, $0.y, $0.w ?? -1, $0.h ?? -1)) }, uniquingKeysWith: { a, _ in a })
        var onlySet = options.only.map { Set($0.compactMap { board.resolve($0)?.id }) }
        if let by = options.groupBy?.lowercased(), by == "tag" || by == "tags" || by == "kind" || by == "type" {
            report.groupsCreated = autoGroup(&board, byKind: by == "kind" || by == "type", only: onlySet)
            if onlySet != nil { onlySet!.formUnion(report.groupsCreated) }
        }

        // The order asked for, by id. (A section wins over a note with the same title.)
        var wanted: [String: Int] = [:]
        for ref in options.order {
            guard let n = board.group(named: ref) ?? board.resolve(ref) else { report.notFound.append(ref); continue }
            if wanted[n.id] == nil { wanted[n.id] = wanted.count }
        }

        // The nodes taking part: everything, or the chosen nodes and what is inside them.
        var scope = Set<String>()
        if let only = onlySet {
            for ref in only {
                guard let n = board.resolve(ref) else { continue }
                scope.insert(n.id)
                if n.kind == .group { scope.formUnion(board.descendants(of: n.id)) }
            }
        } else {
            scope = Set(board.nodes.map(\.id))
        }
        guard !scope.isEmpty else { return report }

        // Top items: in scope, but their group is not. Pinned top items stay put.
        let topAll = board.nodes.filter { scope.contains($0.id) && !($0.group.map(scope.contains) ?? false) }
        let pinnedTop = topAll.filter { $0.pinned == true }
        let top = topAll.filter { $0.pinned != true }
        var arranged = Set<String>()
        for t in top {
            arranged.insert(t.id)
            if t.kind == .group { arranged.formUnion(board.descendants(of: t.id).filter(scope.contains)) }
        }
        let startBounds = Rect.bounding(top.map { rect(of: $0, size) })

        var allLinks: [(String, String)] = links.map { ($0.from, $0.to) }
        allLinks += board.edges.map { ($0.from, $0.to) }

        var rel: [String: Point] = [:]
        var groupSizes: [String: Size] = [:]
        var ranks: [String: Int] = [:]
        let snapshot = board

        /// The order to read items in: the ones asked for, then the rest as they were.
        func ordered(_ items: [Node]) -> [Int] {
            let usual = levelOrder(items, snapshot)
            let first = usual.filter { wanted[items[$0].id] != nil }.sorted { wanted[items[$0].id]! < wanted[items[$1].id]! }
            return first + usual.filter { wanted[items[$0].id] == nil }
        }

        func arrange(_ items: [Node], flowing: Bool = false, order given: [Int]? = nil) -> Size {
            for g in items where g.kind == .group {
                let kids = snapshot.nodes.filter { $0.group == g.id && arranged.contains($0.id) }
                if kids.isEmpty {
                    groupSizes[g.id] = Size(max(g.w ?? defaultGroupSize.w, 240), max(g.h ?? defaultGroupSize.h, 140))
                } else {
                    // Members that link to things outside the group line up in a column, so their
                    // links leave the group cleanly instead of running under their neighbours.
                    let inside = Set(snapshot.descendants(of: g.id))
                    let sources = Set(snapshot.nodes.filter { $0.kind == .source }.map(\.id))
                    let feeding = Set(allLinks.filter { inside.contains($0.0) != inside.contains($0.1) && !sources.contains($0.1) }
                        .flatMap { [$0.0, $0.1] }.filter(inside.contains))
                    let content = arrange(kids, flowing: kids.count > 1 && Double(feeding.count) >= 0.5 * Double(kids.count))
                    groupSizes[g.id] = Size(max(content.w + padLeft + padRight, 260), content.h + padTop + padBottom)
                }
            }
            let sizes = items.map { $0.kind == .group ? groupSizes[$0.id]! : size($0) }
            var index: [String: Int] = [:]
            for (k, it) in items.enumerated() { index[it.id] = k }
            var edges: [(Int, Int)] = []
            for (a, b) in allLinks {
                guard let la = lift(a, index, snapshot), let lb = lift(b, index, snapshot), la != lb else { continue }
                edges.append((la, lb))
            }
            let order = given ?? ordered(items)
            for (k, i) in order.enumerated() { ranks[items[i].id] = k }
            let positions = arrangeLevel(items, sizes: sizes, edges: edges, options: options, flowing: flowing, order: order)
            var w = 0.0, h = 0.0
            for (k, it) in items.enumerated() {
                rel[it.id] = positions[k]
                w = max(w, positions[k].x + sizes[k].w)
                h = max(h, positions[k].y + sizes[k].h)
            }
            return Size(w, h)
        }

        // Pinned ones stay where they are, but have their turn in the reading order.
        let all = ordered(topAll)
        let content = arrange(top, order: all.compactMap { i in top.firstIndex { $0.id == topAll[i].id } })
        for (k, i) in all.enumerated() { ranks[topAll[i].id] = k }

        // Place the arrangement where the old one was, clear of anything that stays put.
        let ancestorsOfArranged = Set(arranged.flatMap { board.ancestors(of: $0) })
        let obstacles = board.nodes
            .filter { !arranged.contains($0.id) && !ancestorsOfArranged.contains($0.id) && !($0.group.map { arranged.contains($0) } ?? false) }
            .filter { n in pinnedTop.contains(where: { $0.id == n.id }) || options.only != nil || n.pinned == true }
            .map { rect(of: $0, size) }
        var origin = startBounds.map { Point($0.x, $0.y) } ?? .zero
        origin = freeSpot(for: content, near: origin, avoiding: obstacles, margin: 60)

        func place(_ id: String, _ p: Point) {
            guard let i = board.index(of: id) else { return }
            board.nodes[i].x = p.x.rounded()
            board.nodes[i].y = p.y.rounded()
            if board.nodes[i].kind == .group, let s = groupSizes[id] {
                board.nodes[i].w = s.w.rounded()
                board.nodes[i].h = s.h.rounded()
                for kid in snapshot.nodes where kid.group == id && arranged.contains(kid.id) {
                    if let r = rel[kid.id] { place(kid.id, Point(p.x + padLeft + r.x, p.y + padTop + r.y)) }
                }
            }
        }
        for t in top { if let r = rel[t.id] { place(t.id, Point(origin.x + r.x, origin.y + r.y)) } }

        fitGroups(&board, size: size)
        // Remember the order used, so the next tidy keeps it for whatever nobody moves.
        for i in board.nodes.indices {
            guard let r = ranks[board.nodes[i].id] else { continue }
            let p = relativeOrigin(board.nodes[i], board)
            if board.nodes[i].tidied?.rank != r { report.ranked += 1 }
            board.nodes[i].tidied = TidyMark(rank: r, x: p.x.rounded(), y: p.y.rounded())
        }
        for n in board.nodes {
            if let b = before[n.id], b.x != n.x || b.y != n.y || (n.kind == .group && (b.w != (n.w ?? -1) || b.h != (n.h ?? -1))) { report.moved += 1 }
        }
        report.bounds = Rect.bounding(board.nodes.filter { arranged.contains($0.id) }.map { rect(of: $0, size) })
        return report
    }

    /// The index of the item at this level that holds `id` (itself or a group around it).
    static func lift(_ id: String, _ index: [String: Int], _ board: Board) -> Int? {
        if let k = index[id] { return k }
        for a in board.ancestors(of: id) { if let k = index[a] { return k } }
        if let n = board.node(id), let k = index[n.id] { return k }
        return nil
    }

    /// Puts ungrouped nodes into groups named after their first tag (or their kind).
    static func autoGroup(_ board: inout Board, byKind: Bool, only: Set<String>?) -> [String] {
        var buckets: [String: [Int]] = [:]
        var order: [String] = []
        for (i, n) in board.nodes.enumerated() where n.group == nil && n.kind != .group {
            if let only, !only.contains(n.id) { continue }
            let key: String
            if byKind {
                key = n.kind.label + "s"
            } else {
                guard let t = n.tags.first?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { continue }
                key = t
            }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(i)
        }
        var created: [String] = []
        for key in order {
            guard let members = buckets[key], members.count >= 2 else { continue }
            let title = byKind ? key : key.prefix(1).uppercased() + key.dropFirst()
            let gid: String
            if let g = board.nodes.first(where: { $0.kind == .group && $0.group == nil && $0.title.lowercased() == title.lowercased() }) {
                gid = g.id
            } else {
                gid = board.uniqueNodeId(from: title)
                var g = Node(id: gid, kind: .group, title: title)
                let r = members.map { board.nodes[$0] }
                g.x = r.map(\.x).min() ?? 0
                g.y = r.map(\.y).min() ?? 0
                g.created = Date()
                g.by = "tidy"
                board.nodes.append(g)
                created.append(gid)
            }
            for i in members { board.nodes[i].group = gid }
        }
        return created
    }

    // MARK: One level

    /// Positions (relative, from 0,0) for the items of one level: linked components in layers,
    /// loose groups as blocks, loose cards in columns; then all blocks packed into rows.
    static func arrangeLevel(_ items: [Node], sizes: [Size], edges: [(Int, Int)], options: TidyOptions, flowing: Bool = false, order given: [Int]? = nil) -> [Point] {
        let n = items.count
        guard n > 0 else { return [] }
        let gap = 100.0 * options.spacing

        // The order to read them in (see levelOrder).
        let order = given ?? readingOrder(items)

        // Components of the link graph.
        var parent = Array(0..<n)
        func find(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
        for (a, b) in edges where a != b { let ra = find(a), rb = find(b); if ra != rb { parent[ra] = rb } }
        var comps: [Int: [Int]] = [:]
        for i in order { comps[find(i), default: []].append(i) }
        let compList = comps.values.sorted { a, b in a.count != b.count ? a.count > b.count : (order.firstIndex(of: a[0])! < order.firstIndex(of: b[0])!) }

        struct Block { var size: Size; var members: [Int]; var offsets: [Point] }
        var blocks: [Block] = []
        var loose: [Int] = []
        var looseGroups: [Int] = []
        let kindRank: [NodeKind: Int] = [.image: 0, .note: 1, .value: 2, .table: 3, .source: 4, .group: 5]
        func looseOrder(_ a: Int, _ b: Int) -> Bool {
            let ka = kindRank[items[a].kind] ?? 9, kb = kindRank[items[b].kind] ?? 9
            if ka != kb { return ka < kb }
            let ta = items[a].tags.first?.lowercased() ?? "~", tb = items[b].tags.first?.lowercased() ?? "~"
            if ta != tb { return ta < tb }
            return order.firstIndex(of: a)! < order.firstIndex(of: b)!
        }

        // A level that is mostly groups (a board of topics) reads best as panels in the order they
        // were written, like a dashboard; chaining big frames by their links leaves holes.
        let groupIdx = order.filter { items[$0].kind == .group }
        let groupArea = groupIdx.reduce(0.0) { $0 + sizes[$1].w * sizes[$1].h }
        let totalArea = (0..<n).reduce(0.0) { $0 + sizes[$1].w * sizes[$1].h }
        let panels = groupIdx.count >= 3 && groupArea >= 0.6 * totalArea

        for comp in (panels ? [] : compList) {
            if comp.count == 1 {
                if items[comp[0]].kind == .group { looseGroups.append(comp[0]) } else { loose.append(comp[0]) }
                continue
            }
            var local: [Int: Int] = [:]
            for (k, i) in comp.enumerated() { local[i] = k }
            let compEdges = edges.compactMap { e -> (Int, Int)? in
                guard let a = local[e.0], let b = local[e.1] else { return nil }
                return (a, b)
            }
            let compOrder = comp.indices.sorted { order.firstIndex(of: comp[$0])! < order.firstIndex(of: comp[$1])! }
            let pos = layered(comp.count, sizes: comp.map { sizes[$0] }, edges: compEdges, order: compOrder, direction: options.direction, spacing: options.spacing)
            var w = 0.0, h = 0.0
            for (k, i) in comp.enumerated() { w = max(w, pos[k].x + sizes[i].w); h = max(h, pos[k].y + sizes[i].h) }
            blocks.append(Block(size: Size(w, h), members: comp, offsets: pos))
        }
        if panels {
            looseGroups = groupIdx
            loose = order.filter { items[$0].kind != .group }
        }
        for g in looseGroups { blocks.append(Block(size: sizes[g], members: [g], offsets: [.zero])) }
        if !loose.isEmpty {
            let sorted = loose.sorted(by: looseOrder)
            let maxColumns = flowing ? max(1, Int((Double(sorted.count) / 8).rounded(.up))) : nil
            let (offs, sz) = masonry(sorted.map { sizes[$0] }, spacing: options.spacing, maxColumns: maxColumns, across: options.direction == .down && flowing)
            blocks.append(Block(size: sz, members: sorted, offsets: offs))
        }

        // Pack the blocks, in order, into the highest free spot (a skyline), so short blocks
        // don't leave holes beside tall ones.
        let area = blocks.reduce(0.0) { $0 + ($1.size.w + gap) * ($1.size.h + gap) }
        let widest = blocks.map(\.size.w).max() ?? 0
        // Try a few widths; keep the most compact arrangement that's close to a screen's shape.
        let widths = flowing && options.direction == .right ? [widest]
            : Array(Set([1.0, 1.3, 1.6, 2.0, 2.6].map { max(widest, (area * $0).squareRoot()) })).sorted()
        var spots: [Point] = []
        var bestScore = Double.greatestFiniteMagnitude
        for w in widths {
            let candidate = skyline(blocks.map(\.size), width: w, gap: gap)
            var maxX = 0.0, maxY = 0.0
            for (b, p) in zip(blocks, candidate) { maxX = max(maxX, p.x + b.size.w); maxY = max(maxY, p.y + b.size.h) }
            let aspect = maxX / max(maxY, 1)
            let score = maxX * maxY * (1 + 0.25 * abs(log(aspect / 1.6)))
            if score < bestScore { bestScore = score; spots = candidate }
        }
        var out = [Point](repeating: .zero, count: n)
        for (b, p) in zip(blocks, spots) {
            for (k, i) in b.members.enumerated() { out[i] = Point(p.x + b.offsets[k].x, p.y + b.offsets[k].y) }
        }
        return out
    }

    /// Top to bottom (in 40-point rows), then left to right: how people read a board.
    static func readingOrder(_ items: [Node]) -> [Int] {
        (0..<items.count).sorted { a, b in
            let ra = (items[a].y / 40).rounded(), rb = (items[b].y / 40).rounded()
            if ra != rb { return ra < rb }
            return items[a].x != items[b].x ? items[a].x < items[b].x : a < b
        }
    }

    /// The order to lay out one level in. What the last tidy placed, and nobody has moved since,
    /// keeps the order that tidy gave it, so tidying twice changes nothing. What was moved by
    /// hand (or is new) goes where it now sits in reading order.
    static func levelOrder(_ items: [Node], _ board: Board) -> [Int] {
        let reading = readingOrder(items)
        // How far each marked item is from its spot after the last tidy. The most common shift is
        // the whole level moving together (its group was dragged), which isn't a move.
        struct Shift: Hashable { var dx: Int; var dy: Int }
        var shift: [Int: Shift] = [:]
        var counts: [Shift: Int] = [:]
        for (i, n) in items.enumerated() {
            guard let m = n.tidied else { continue }
            var s: Shift
            let p = relativeOrigin(n, board)
            s = Shift(dx: Int((p.x - m.x).rounded()), dy: Int((p.y - m.y).rounded()))
            if n.kind == .group {
                // A group's frame also grows when things are added to it, so it counts as moved
                // only if what's inside moved (dragging a group takes its contents along).
                let base = n.group.flatMap { board.node($0) }.map { Point($0.x, $0.y) } ?? .zero
                var inner: [Shift: Int] = [:]
                for k in board.nodes where k.group == n.id {
                    guard let km = k.tidied else { continue }
                    let d = Shift(dx: Int((k.x - base.x - (m.x + km.x)).rounded()), dy: Int((k.y - base.y - (m.y + km.y)).rounded()))
                    inner[d, default: 0] += 1
                }
                if let top = inner.values.max() {
                    let zero = Shift(dx: 0, dy: 0)
                    s = inner[zero] == top ? zero : inner.filter { $0.value == top }.keys.min { ($0.dx, $0.dy) < ($1.dx, $1.dy) }!
                }
            }
            shift[i] = s
            counts[s, default: 0] += 1
        }
        guard let most = counts.values.max() else { return reading }
        let still = Shift(dx: 0, dy: 0)
        let kept = counts[still] == most ? still
            : counts.filter { $0.value == most }.keys.min { ($0.dx, $0.dy) < ($1.dx, $1.dy) }!
        var readPos: [Int: Int] = [:]
        for (k, i) in reading.enumerated() { readPos[i] = k }
        let stay = reading.filter { shift[$0] == kept }.sorted { a, b in
            let ra = items[a].tidied!.rank, rb = items[b].tidied!.rank
            return ra != rb ? ra < rb : readPos[a]! < readPos[b]!
        }
        var out: [Int] = []
        var k = 0
        for i in reading {
            if shift[i] == kept { out.append(stay[k]); k += 1 } else { out.append(i) }
        }
        return out
    }

    /// A node's spot relative to the group it's in (or on the board, if it's in none).
    static func relativeOrigin(_ n: Node, _ board: Board) -> Point {
        if let g = n.group, let p = board.node(g) { return Point(n.x - p.x, n.y - p.y) }
        return Point(n.x, n.y)
    }

    /// Places blocks one by one at the highest spot where they fit (leftmost on ties) within
    /// `width`. Blocks keep their order along rows, and later ones fill holes under short ones.
    static func skyline(_ sizes: [Size], width: Double, gap: Double) -> [Point] {
        var segs: [(x: Double, w: Double, y: Double)] = [(0, max(width, 1) + gap, 0)]
        var out: [Point] = []
        for s in sizes {
            let bw = s.w + gap
            var best: (x: Double, y: Double)?
            for seg in segs {
                let x = seg.x
                if x > 0 && x + bw > width + gap + 0.5 { continue }
                var y = 0.0
                for o in segs where o.x < x + bw - 0.01 && o.x + o.w > x + 0.01 { y = max(y, o.y) }
                if best == nil || y < best!.y - 0.5 { best = (x, y) }
            }
            let p = best ?? (0, segs.map(\.y).max() ?? 0)
            out.append(Point(p.x, p.y))
            // Raise the skyline over the block.
            let top = p.y + s.h + gap, x0 = p.x, x1 = p.x + bw
            var next: [(x: Double, w: Double, y: Double)] = []
            for o in segs {
                let ox1 = o.x + o.w
                if ox1 <= x0 || o.x >= x1 { next.append(o); continue }
                if o.x < x0 { next.append((o.x, x0 - o.x, o.y)) }
                if ox1 > x1 { next.append((x1, ox1 - x1, o.y)) }
            }
            next.append((x0, x1 - x0, top))
            next.sort { $0.x < $1.x }
            var merged: [(x: Double, w: Double, y: Double)] = []
            for o in next {
                if let last = merged.last, abs(last.y - o.y) < 0.5, abs(last.x + last.w - o.x) < 0.5 {
                    merged[merged.count - 1].w += o.w
                } else { merged.append(o) }
            }
            segs = merged
        }
        return out
    }

    /// Cards in columns, each going to the shortest column: a neat wall of notes.
    static func masonry(_ sizes: [Size], spacing: Double, maxColumns: Int? = nil, across: Bool = false) -> ([Point], Size) {
        let gx = 28.0 * spacing, gy = 24.0 * spacing
        if across {
            // One row, for groups whose links flow downwards.
            var x = 0.0
            var out: [Point] = []
            for s in sizes { out.append(Point(x, 0)); x += s.w + gx }
            return (out, Size(max(0, x - gx), sizes.map(\.h).max() ?? 0))
        }
        let colW = sizes.map(\.w).max() ?? 240
        let area = sizes.reduce(0.0) { $0 + (colW + gx) * ($1.h + gy) }
        let target = (area * 1.6).squareRoot()
        var cols = max(1, min(sizes.count, Int((target / (colW + gx)).rounded())))
        if let m = maxColumns { cols = min(cols, m) }
        var heights = [Double](repeating: 0, count: cols)
        var out: [Point] = []
        for s in sizes {
            let c = heights.indices.min { heights[$0] < heights[$1] }!
            out.append(Point(Double(c) * (colW + gx), heights[c]))
            heights[c] += s.h + gy
        }
        let used = heights.filter { $0 > 0 }.count
        return (out, Size(Double(max(1, used)) * (colW + gx) - gx, (heights.max() ?? gy) - gy))
    }

    // MARK: Layered layout

    /// A layered (Sugiyama-style) layout of one linked component: cycles broken, layers by
    /// longest path, crossings reduced by barycenters, positions by isotonic regression.
    static func layered(_ count: Int, sizes: [Size], edges: [(Int, Int)], order: [Int], direction: LayoutDirection, spacing: Double) -> [Point] {
        let right = direction == .right
        let flow = sizes.map { right ? $0.w : $0.h }
        let crossExt = sizes.map { right ? $0.h : $0.w }
        let layerGap = (right ? 120.0 : 90.0) * spacing
        let nodeGap = (right ? 30.0 : 44.0) * spacing

        var rank = [Int](repeating: 0, count: count)
        for (k, i) in order.enumerated() { rank[i] = k }

        var outs = [[Int]](repeating: [], count: count)
        var seen = Set<Int>()
        for (a, b) in edges where a != b && a >= 0 && b >= 0 && a < count && b < count {
            if seen.insert(a * 1_000_003 + b).inserted { outs[a].append(b) }
        }
        for i in 0..<count { outs[i].sort { rank[$0] < rank[$1] } }

        // 1. Break cycles: reverse the edges that close a loop in a depth-first walk.
        var state = [UInt8](repeating: 0, count: count)
        var dagSet = Set<Int>()
        var dag = [[Int]](repeating: [], count: count)
        func addDag(_ a: Int, _ b: Int) { if dagSet.insert(a * 1_000_003 + b).inserted { dag[a].append(b) } }
        for root in order where state[root] == 0 {
            var stack: [(Int, Int)] = [(root, 0)]
            state[root] = 1
            while let top = stack.last {
                let (v, k) = top
                if k < outs[v].count {
                    stack[stack.count - 1].1 = k + 1
                    let w = outs[v][k]
                    if state[w] == 1 {
                        addDag(w, v)
                    } else {
                        addDag(v, w)
                        if state[w] == 0 { state[w] = 1; stack.append((w, 0)) }
                    }
                } else {
                    state[v] = 2
                    stack.removeLast()
                }
            }
        }
        var preds = [[Int]](repeating: [], count: count)
        for v in 0..<count { for w in dag[v] { preds[w].append(v) } }

        // 2. Layers: longest path from the sources, then sources pulled next to what they feed.
        var indeg = preds.map(\.count)
        var queue = order.filter { indeg[$0] == 0 }
        var qi = 0
        var topo: [Int] = []
        while qi < queue.count {
            let v = queue[qi]; qi += 1
            topo.append(v)
            for w in dag[v] { indeg[w] -= 1; if indeg[w] == 0 { queue.append(w) } }
        }
        if topo.count < count { for v in order where !topo.contains(v) { topo.append(v) } }
        var layer = [Int](repeating: 0, count: count)
        for v in topo { for w in dag[v] { layer[w] = max(layer[w], layer[v] + 1) } }
        for v in topo.reversed() where preds[v].isEmpty && !dag[v].isEmpty {
            if let m = dag[v].map({ layer[$0] }).min() { layer[v] = max(layer[v], m - 1) }
        }
        let usedLayers = Array(Set(layer)).sorted()
        var remap: [Int: Int] = [:]
        for (k, l) in usedLayers.enumerated() { remap[l] = k }
        layer = layer.map { remap[$0]! }
        let L = usedLayers.count

        // 3. Dummy nodes along links that skip layers.
        var vLayer = layer
        var vFlow = flow
        var vCross = crossExt
        var vSucc = [[Int]](repeating: [], count: count)
        var vPred = [[Int]](repeating: [], count: count)
        var vRank = rank.map(Double.init)
        var isDummy = [Bool](repeating: false, count: count)
        for v in 0..<count {
            for w in dag[v] {
                var prev = v
                if layer[w] - layer[v] > 1 {
                    for l in (layer[v] + 1)..<layer[w] {
                        let d = vLayer.count
                        vLayer.append(l); vFlow.append(0); vCross.append(4)
                        vSucc.append([]); vPred.append([]); vRank.append(vRank[v] + 0.5); isDummy.append(true)
                        vSucc[prev].append(d); vPred[d].append(prev)
                        prev = d
                    }
                }
                if layer[w] > layer[v] { vSucc[prev].append(w); vPred[w].append(prev) }
            }
        }
        let N = vLayer.count

        // 4. Order within layers: barycenter sweeps, keeping the order with fewest crossings.
        var layers = [[Int]](repeating: [], count: L)
        for v in 0..<N { layers[vLayer[v]].append(v) }
        for l in 0..<L { layers[l].sort { vRank[$0] < vRank[$1] } }
        var position = [Double](repeating: 0, count: N)
        func refresh(_ l: Int) { for (k, v) in layers[l].enumerated() { position[v] = Double(k) } }
        for l in 0..<L { refresh(l) }
        func crossings() -> Int {
            var total = 0
            for l in 0..<max(0, L - 1) {
                var segs: [(Double, Double)] = []
                for u in layers[l] { for w in vSucc[u] where vLayer[w] == l + 1 { segs.append((position[u], position[w])) } }
                if segs.count < 2 { continue }
                for i in 0..<segs.count { for j in (i + 1)..<segs.count where (segs[i].0 - segs[j].0) * (segs[i].1 - segs[j].1) < 0 { total += 1 } }
            }
            return total
        }
        func reorder(_ l: Int, _ adj: [[Int]]) {
            let bary = Dictionary(uniqueKeysWithValues: layers[l].map { v -> (Int, Double) in
                let nb = adj[v]
                return (v, nb.isEmpty ? position[v] : nb.reduce(0.0) { $0 + position[$1] } / Double(nb.count))
            })
            layers[l].sort { a, b in bary[a]! == bary[b]! ? position[a] < position[b] : bary[a]! < bary[b]! }
            refresh(l)
        }
        var best = layers
        var bestCrossings = crossings()
        if bestCrossings > 0 {
            for iter in 0..<12 {
                if iter % 2 == 0 { for l in stride(from: 1, to: L, by: 1) { reorder(l, vPred) } }
                else { for l in stride(from: L - 2, through: 0, by: -1) { reorder(l, vSucc) } }
                let c = crossings()
                if c < bestCrossings { bestCrossings = c; best = layers }
                if c == 0 { break }
            }
            layers = best
            for l in 0..<L { refresh(l) }
        }

        // 5. Cross-axis positions: each node as close as it can be to its neighbours, in order.
        var cross = [Double](repeating: 0, count: N)
        func gapBetween(_ a: Int, _ b: Int) -> Double { isDummy[a] || isDummy[b] ? 12 : nodeGap }
        var extents = [Double](repeating: 0, count: L)
        for l in 0..<L {
            var c = 0.0
            for (k, v) in layers[l].enumerated() {
                if k > 0 { c += gapBetween(layers[l][k - 1], v) }
                cross[v] = c
                c += vCross[v]
            }
            extents[l] = c
        }
        let tallest = extents.max() ?? 0
        for l in 0..<L { for v in layers[l] { cross[v] += (tallest - extents[l]) / 2 } }
        func mid(_ v: Int) -> Double { cross[v] + vCross[v] / 2 }
        func relax(_ l: Int, _ adjs: [[[Int]]]) {
            let vs = layers[l]
            guard !vs.isEmpty else { return }
            var targets: [Double] = [], weights: [Double] = [], ext: [Double] = [], gaps: [Double] = [0]
            for (k, v) in vs.enumerated() {
                let nb = adjs.flatMap { $0[v] }
                if nb.isEmpty {
                    targets.append(cross[v]); weights.append(0.25)
                } else {
                    let m = nb.reduce(0.0) { $0 + mid($1) } / Double(nb.count)
                    targets.append(m - vCross[v] / 2); weights.append(isDummy[v] ? 2 : 1)
                }
                ext.append(vCross[v])
                if k > 0 { gaps.append(gapBetween(vs[k - 1], v)) }
            }
            let placed = isotonic(targets, ext, gaps, weights)
            for (k, v) in vs.enumerated() { cross[v] = placed[k] }
        }
        for _ in 0..<8 {
            for l in stride(from: 1, to: L, by: 1) { relax(l, [vPred]) }
            for l in stride(from: L - 2, through: 0, by: -1) { relax(l, [vSucc]) }
        }
        for l in 0..<L { relax(l, [vPred, vSucc]) }

        // Flow-axis positions: one column (or row) per layer.
        var start = [Double](repeating: 0, count: L)
        var extent = [Double](repeating: 0, count: L)
        var acc = 0.0
        for l in 0..<L {
            start[l] = acc
            extent[l] = max(layers[l].filter { !isDummy[$0] }.map { vFlow[$0] }.max() ?? 0, 30)
            acc += extent[l] + layerGap
        }

        // Long flows wrap into bands, like lines of text, so nothing gets absurdly wide. Bands are
        // as long as a screen-shaped (16:10) arrangement of everything here would be wide.
        let area = (0..<count).reduce(0.0) { $0 + (sizes[$1].w + nodeGap) * (sizes[$1].h + nodeGap) }
        let maxFlow = right ? max(3200, (area * 1.6).squareRoot() * 1.15) : max(2400, (area / 1.6).squareRoot() * 1.15)
        var band = [Int](repeating: 0, count: L)
        var bandStart: [Double] = [0]
        for l in 0..<L where l > 0 {
            let b = band[l - 1]
            if start[l] + extent[l] - bandStart[b] > maxFlow {
                band[l] = b + 1
                bandStart.append(start[l])
            } else {
                band[l] = b
            }
        }
        let bands = bandStart.count
        var crossOffset = [Double](repeating: 0, count: bands)
        if bands > 1 {
            var lo = [Double](repeating: .greatestFiniteMagnitude, count: bands)
            var hi = [Double](repeating: -.greatestFiniteMagnitude, count: bands)
            for v in 0..<count {
                let b = band[layer[v]]
                lo[b] = min(lo[b], cross[v])
                hi[b] = max(hi[b], cross[v] + vCross[v])
            }
            var at = 0.0
            for b in 0..<bands {
                crossOffset[b] = at - (lo[b] == .greatestFiniteMagnitude ? 0 : lo[b])
                at += (hi[b] > lo[b] ? hi[b] - lo[b] : 0) + layerGap * 1.2
            }
        }
        let minCross = bands > 1 ? 0 : ((0..<count).map { cross[$0] }.min() ?? 0)
        return (0..<count).map { v in
            let l = layer[v]
            let f = start[l] - bandStart[band[l]]
            let c = cross[v] - minCross + crossOffset[band[l]]
            return right ? Point(f, c) : Point(c, f)
        }
    }

    /// Least-squares positions for items in a fixed order that must not overlap: the item k must
    /// start at least ext[k-1] + gaps[k] after item k-1. Pool-adjacent-violators.
    static func isotonic(_ targets: [Double], _ ext: [Double], _ gaps: [Double], _ weights: [Double]) -> [Double] {
        let n = targets.count
        var offset = [Double](repeating: 0, count: n)
        var acc = 0.0
        for k in 0..<n {
            if k > 0 { acc += ext[k - 1] + gaps[k] }
            offset[k] = acc
        }
        var blocks: [(sum: Double, w: Double, count: Int)] = []
        for k in 0..<n {
            let w = max(weights[k], 0.01)
            blocks.append(((targets[k] - offset[k]) * w, w, 1))
            while blocks.count > 1 {
                let b = blocks[blocks.count - 1], a = blocks[blocks.count - 2]
                if a.sum / a.w > b.sum / b.w {
                    blocks.removeLast(2)
                    blocks.append((a.sum + b.sum, a.w + b.w, a.count + b.count))
                } else { break }
            }
        }
        var out: [Double] = []
        for b in blocks { out += Array(repeating: b.sum / b.w, count: b.count) }
        return (0..<n).map { out[$0] + offset[$0] }
    }

    // MARK: - Free space

    /// The nearest place to `p` where a block of `size` overlaps none of `obstacles`.
    public static func freeSpot(for size: Size, near p: Point, avoiding obstacles: [Rect], margin: Double = 24) -> Point {
        guard !obstacles.isEmpty else { return p }
        func clear(_ q: Point) -> Bool {
            let r = Rect(q.x, q.y, size.w, size.h).outsetBy(margin)
            return !obstacles.contains { $0.intersects(r) }
        }
        if clear(p) { return p }
        let step = max(40.0, min(size.w, size.h) / 2)
        for ring in 1...60 {
            let d = Double(ring) * step
            // Prefer right, then below, then the rest of the ring.
            let candidates = [Point(p.x + d, p.y), Point(p.x, p.y + d), Point(p.x + d, p.y + d), Point(p.x - d, p.y), Point(p.x, p.y - d)]
            for c in candidates where clear(c) { return c }
            for k in stride(from: -ring, through: ring, by: 1) {
                let o = Double(k) * step
                for c in [Point(p.x + d, p.y + o), Point(p.x + o, p.y + d)] where clear(c) { return c }
            }
        }
        let all = Rect.bounding(obstacles)!
        return Point(all.maxX + margin * 2, p.y)
    }

    // MARK: - Untangle

    /// Pushes overlapping nodes apart, moving each as little as it can; groups move with what is
    /// inside them and grow to fit. Returns how many nodes moved.
    @discardableResult
    public static func untangle(_ board: inout Board, size: (Node) -> Size, margin: Double = 24) -> Int {
        let before = Dictionary(board.nodes.map { ($0.id, Point($0.x, $0.y)) }, uniquingKeysWith: { a, _ in a })
        let groups = board.nodes.filter { $0.kind == .group }.sorted { board.ancestors(of: $0.id).count > board.ancestors(of: $1.id).count }
        for g in groups {
            separate(&board, ids: board.nodes.filter { $0.group == g.id }.map(\.id), size: size, margin: margin)
            fitGroups(&board, size: size, only: [g.id])
        }
        separate(&board, ids: board.nodes.filter { $0.group == nil }.map(\.id), size: size, margin: margin)
        return board.nodes.filter { n in before[n.id].map { $0.x != n.x || $0.y != n.y } ?? false }.count
    }

    static func separate(_ board: inout Board, ids: [String], size: (Node) -> Size, margin: Double) {
        let nodes = ids.compactMap { board.node($0) }
        guard nodes.count > 1 else { return }
        var rects = nodes.map { rect(of: $0, size) }
        let movable = nodes.map { $0.pinned != true }
        let original = rects
        for iteration in 0..<300 {
            var moved = false
            let order = rects.indices.sorted { rects[$0].minX < rects[$1].minX }
            for a in 0..<order.count {
                let i = order[a]
                for b in (a + 1)..<order.count {
                    let j = order[b]
                    let ri = rects[i].outsetBy(margin / 2), rj = rects[j].outsetBy(margin / 2)
                    if rj.minX >= ri.maxX { break }
                    guard ri.intersects(rj) else { continue }
                    let ox = min(ri.maxX, rj.maxX) - max(ri.minX, rj.minX)
                    let oy = min(ri.maxY, rj.maxY) - max(ri.minY, rj.minY)
                    var dx = 0.0, dy = 0.0
                    // Identical spots: fan out by index so stacks open up.
                    let tie = abs(rects[i].midX - rects[j].midX) < 0.5 && abs(rects[i].midY - rects[j].midY) < 0.5
                    if ox < oy && !(tie && iteration % 2 == 1) {
                        dx = ox * (rects[i].midX < rects[j].midX || (tie && i < j) ? 1 : -1)
                    } else {
                        dy = oy * (rects[i].midY < rects[j].midY || (tie && i < j) ? 1 : -1)
                    }
                    if movable[i] && movable[j] {
                        rects[i] = rects[i].offsetBy(-dx / 2, -dy / 2)
                        rects[j] = rects[j].offsetBy(dx / 2, dy / 2)
                    } else if movable[j] {
                        rects[j] = rects[j].offsetBy(dx, dy)
                    } else if movable[i] {
                        rects[i] = rects[i].offsetBy(-dx, -dy)
                    } else { continue }
                    moved = true
                }
            }
            if !moved { break }
        }
        for (k, n) in nodes.enumerated() {
            let dx = (rects[k].x - original[k].x).rounded(), dy = (rects[k].y - original[k].y).rounded()
            if dx != 0 || dy != 0 { move(&board, n.id, dx: dx, dy: dy) }
        }
    }

    /// Moves a node, and everything inside it if it is a group.
    public static func move(_ board: inout Board, _ id: String, dx: Double, dy: Double) {
        guard let i = board.index(of: id) else { return }
        board.nodes[i].x += dx
        board.nodes[i].y += dy
        if board.nodes[i].kind == .group {
            for d in board.descendants(of: board.nodes[i].id) {
                if let k = board.index(of: d) { board.nodes[k].x += dx; board.nodes[k].y += dy }
            }
        }
    }

    /// Grows groups (innermost first) so they hold everything inside them.
    public static func fitGroups(_ board: inout Board, size: (Node) -> Size, only: Set<String>? = nil) {
        let groups = board.nodes.filter { $0.kind == .group && (only?.contains($0.id) ?? true) }
            .sorted { board.ancestors(of: $0.id).count > board.ancestors(of: $1.id).count }
        for g in groups {
            guard let gi = board.index(of: g.id) else { continue }
            let kids = board.nodes.filter { $0.group == g.id }
            guard let content = Rect.bounding(kids.map { rect(of: $0, size) }) else { continue }
            let need = Rect(content.x - padLeft, content.y - padTop, content.w + padLeft + padRight, content.h + padTop + padBottom)
            let cur = rect(of: board.nodes[gi], size)
            if cur.contains(need) { continue }
            let u = cur.union(need)
            board.nodes[gi].x = u.x
            board.nodes[gi].y = u.y
            board.nodes[gi].w = u.w.rounded()
            board.nodes[gi].h = u.h.rounded()
        }
    }

    /// Shrinks or grows a group to wrap what is inside it.
    public static func wrapGroup(_ board: inout Board, _ id: String, size: (Node) -> Size) {
        guard let gi = board.index(of: id) else { return }
        let kids = board.nodes.filter { $0.group == board.nodes[gi].id }
        guard let content = Rect.bounding(kids.map { rect(of: $0, size) }) else { return }
        board.nodes[gi].x = content.x - padLeft
        board.nodes[gi].y = content.y - padTop
        board.nodes[gi].w = max(240, content.w + padLeft + padRight).rounded()
        board.nodes[gi].h = (content.h + padTop + padBottom).rounded()
    }
}
