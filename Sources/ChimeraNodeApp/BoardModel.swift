import AppKit
import Combine
import NodeCore
import NodeRender

/// The board open in the window: edits, undo, recalculation, saving, and changes coming from
/// agents or from the file on disk.
final class BoardModel: ObservableObject {
    enum Change {
        case content
        /// Nodes moved or groups resized: animate from these rects.
        case layout(from: [String: CGRect])
        case focus([String])
    }

    @Published private(set) var board: Board
    @Published var selection: Set<String> = [] { didSet { if selection != oldValue { selectionChanged() } } }
    @Published var selectedEdge: String?
    private(set) var calc: Calculator
    let undo = UndoManager()
    let store: Store
    let renderer: BoardRenderer
    var onChange: ((Change) -> Void)?
    /// Nodes an agent just touched, and when.
    private(set) var pulses: [String: Date] = [:]
    private var saveWork: DispatchWorkItem?
    /// The board as it was last read from or written to its file. The bytes can't tell whether it changed: the encoder
    /// puts fields in a different order each time.
    private var saved: Board
    private var lastSaved: Data?
    private var interactiveStart: Board?

    init(board: Board, store: Store, renderer: BoardRenderer) {
        self.board = board
        self.store = store
        self.renderer = renderer
        calc = Calculator(board: board)
        saved = board
        undo.levelsOfUndo = 200
    }

    var id: String { board.id }
    func node(_ id: String) -> Node? { board.node(id) }
    var sizer: (Node) -> Size { renderer.looks.sizer(calc) }

    private var rectCache: [String: CGRect] = [:]

    /// Where a node is drawn (cached until the board changes).
    func rect(_ n: Node) -> CGRect {
        if let r = rectCache[n.id] { return r }
        let r = Layout.rect(of: n, sizer)
        let cg = CGRect(x: r.x, y: r.y, width: r.w, height: r.h)
        rectCache[n.id] = cg
        return cg
    }

    private func selectionChanged() {
        if !selection.isEmpty { selectedEdge = nil }
    }

    // MARK: Changing the board

    /// Makes a change people can undo.
    @discardableResult
    func change(_ name: String, animate: Bool = false, _ body: (inout Board) -> Void) -> Bool {
        var b = board
        body(&b)
        guard b != board else { return false }
        b.updated = Date()
        b.revision += 1
        commit(b, previous: board, name: name, animate: animate)
        return true
    }

    func commit(_ new: Board, previous: Board, name: String, animate: Bool) {
        undo.registerUndo(withTarget: self) { m in m.restore(previous, name: name) }
        undo.setActionName(name)
        set(new, animateFrom: animate ? previous : nil)
        scheduleSave()
    }

    /// Undo and redo land here.
    private func restore(_ b: Board, name: String) {
        let current = board
        undo.registerUndo(withTarget: self) { m in m.restore(current, name: name) }
        undo.setActionName(name)
        set(b, animateFrom: current)
        selection = selection.filter { b.node($0) != nil }
        scheduleSave()
    }

    private func set(_ b: Board, animateFrom old: Board?) {
        var rects: [String: CGRect] = [:]
        if let old {
            let oldCalc = calc
            for n in old.nodes {
                guard let nn = b.node(n.id) else { continue }
                if nn.x != n.x || nn.y != n.y || nn.w != n.w || nn.h != n.h {
                    let r = Layout.rect(of: n, renderer.looks.sizer(oldCalc))
                    rects[n.id] = CGRect(x: r.x, y: r.y, width: r.w, height: r.h)
                }
            }
        }
        board = b
        calc = Calculator(board: b)
        rectCache.removeAll()
        if let e = selectedEdge, !b.edges.contains(where: { $0.id == e }) { selectedEdge = nil }
        onChange?(rects.isEmpty ? .content : .layout(from: rects))
    }

    /// A change made by an agent (through the engine): undoable, animated, glowing.
    func applyExternal(_ new: Board, previous: Board, actor: String, summary: String) {
        for n in new.nodes {
            if let old = previous.node(n.id) {
                var a = old, b = n
                a.x = 0; a.y = 0; b.x = 0; b.y = 0; a.updated = nil; b.updated = nil; a.result = nil; b.result = nil
                if a != b { pulses[n.id] = Date() }
            } else {
                pulses[n.id] = Date()
            }
        }
        commit(new, previous: board, name: "\(actor): \(summary)", animate: true)
        saveNow()
    }

    /// Changes during a drag: shown live, undoable as one step when the drag ends.
    func beginInteractive() { interactiveStart = board }

    func updateInteractive(_ body: (inout Board) -> Void) {
        var b = board
        body(&b)
        guard b != board else { return }
        board = b
        calc = Calculator(board: b)
        rectCache.removeAll()
        onChange?(.content)
    }

    func endInteractive(_ name: String) {
        guard let start = interactiveStart else { return }
        interactiveStart = nil
        guard start != board else { return }
        var b = board
        b.updated = Date()
        b.revision += 1
        board = start
        commit(b, previous: start, name: name, animate: false)
    }

    func pulseIntensity(_ id: String, now: Date) -> CGFloat {
        guard let t = pulses[id] else { return 0 }
        let age = now.timeIntervalSince(t)
        if age > 2.4 { pulses[id] = nil; return 0 }
        return CGFloat(max(0, 1 - age / 2.4))
    }

    var hasPulses: Bool { !pulses.isEmpty }

    // MARK: Saving

    func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        var b = board
        b.stampResults(calc)
        guard b != saved else { return }
        do {
            try store.withLock { try store.save(b) }
            saved = b
            lastSaved = try? store.withLock { FileManager.default.contents(atPath: store.url(for: b.id).path) }
        } catch {
            NSLog("chimeraNODE: could not save \(b.id): \(error)")
        }
    }

    /// The file changed on disk (an agent wrote it directly, or a sync tool): load it.
    func reloadIfChangedOnDisk() {
        guard saveWork == nil, let data = FileManager.default.contents(atPath: store.url(for: board.id).path), data != lastSaved,
              var b = try? Store.decode(data) else { return }
        b.id = board.id
        saved = b
        lastSaved = data
        guard b != board else { return }
        for n in b.nodes where board.node(n.id) != n { pulses[n.id] = Date() }
        commit(b, previous: board, name: "Change from disk", animate: true)
        saveWork?.cancel()
        saveWork = nil
    }

    // MARK: Edits used by the window

    func updateNode(_ id: String, _ name: String, _ body: (inout Node) -> Void) {
        change(name) { b in
            guard let i = b.index(of: id) else { return }
            body(&b.nodes[i])
            b.nodes[i].updated = Date()
        }
    }

    /// Makes a node another kind. What's inside a section moves up out of it, as with Ungroup.
    func changeKind(_ id: String, to kind: NodeKind) {
        change("Change Kind") { b in
            guard let i = b.index(of: id), b.nodes[i].kind != kind else { return }
            if b.nodes[i].kind == .group { for k in b.nodes.indices where b.nodes[k].group == id { b.nodes[k].group = b.nodes[i].group } }
            b.nodes[i].kind = kind
            if kind == .table && b.nodes[i].table == nil { b.nodes[i].table = TableData() }
            if kind == .group { b.nodes[i].w = b.nodes[i].w ?? 420; b.nodes[i].h = b.nodes[i].h ?? 260 }
            b.nodes[i].updated = Date()
        }
    }

    @discardableResult
    func addNode(_ kind: NodeKind, at p: CGPoint, title: String = "", in group: String? = nil, input: String? = nil, select: Bool = true) -> String {
        var newId = ""
        change("Add \(kind.label)") { b in
            newId = b.uniqueNodeId(from: title.isEmpty ? kind.rawValue : title)
            var n = Node(id: newId, kind: kind, title: title, x: p.x.rounded(), y: p.y.rounded())
            n.by = "you"
            n.created = Date()
            n.group = group
            switch kind {
            case .value: n.input = input ?? ""
            case .table: n.table = TableData(columns: ["Item", "Amount"], rows: [["", ""], ["", ""]])
            case .group: n.w = 420; n.h = 260
            default: break
            }
            b.nodes.append(n)
            if group != nil { Layout.fitGroups(&b, size: renderer.looks.sizer(Calculator(board: b))) }
        }
        if select { selection = [newId] }
        return newId
    }

    /// A picture from a file: copied into the board's assets folder, shown as an image node.
    @discardableResult
    func addImage(from url: URL, at p: CGPoint, group: String? = nil, title: String? = nil) -> String? {
        guard let size = Store.imageSize(url), let name = try? store.importAsset(board.id, from: url) else { return nil }
        var newId = ""
        let caption = title ?? url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
        change("Add Image") { b in
            newId = b.uniqueNodeId(from: caption)
            var n = Node(id: newId, kind: .image, title: caption, x: p.x.rounded(), y: p.y.rounded())
            n.image = name
            n.imageW = size.w
            n.imageH = size.h
            n.by = "you"
            n.created = Date()
            n.group = group
            b.nodes.append(n)
            if group != nil { Layout.fitGroups(&b, size: renderer.looks.sizer(Calculator(board: b))) }
        }
        selection = [newId]
        return newId
    }

    /// Puts a different picture in an image node.
    func replaceImage(_ id: String, with url: URL) {
        guard let size = Store.imageSize(url), let name = try? store.importAsset(board.id, from: url) else { return }
        renderer.forgetPictures()
        updateNode(id, "Replace Image") { n in
            n.kind = .image
            n.image = name
            n.imageW = size.w
            n.imageH = size.h
        }
    }

    func assetURL(_ n: Node) -> URL? { n.image.map { store.assetURL(board.id, $0) } }

    func delete(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        change(ids.count == 1 ? "Delete" : "Delete \(ids.count) Nodes") { b in
            for i in b.nodes.indices {
                if let g = b.nodes[i].group, ids.contains(g), !ids.contains(b.nodes[i].id) { b.nodes[i].group = b.node(g)?.group }
            }
            b.removeNodes(ids)
        }
        selection.subtract(ids)
    }

    func deleteEdge(_ id: String) {
        change("Delete Link") { b in b.edges.removeAll { $0.id == id } }
        if selectedEdge == id { selectedEdge = nil }
    }

    @discardableResult
    func connect(_ from: String, _ to: String, label: String? = nil) -> String? {
        guard from != to else { return nil }
        if let e = board.edges.first(where: { $0.from == from && $0.to == to }) { return e.id }
        var eid: String?
        change("Link") { b in
            var e = Edge(id: b.nextEdgeId(), from: from, to: to, label: label)
            e.by = "you"
            b.edges.append(e)
            eid = e.id
        }
        return eid
    }

    func setEdgeLabel(_ id: String, _ label: String) {
        change("Label Link") { b in
            if let i = b.edges.firstIndex(where: { $0.id == id }) { b.edges[i].label = label.trimmingCharacters(in: .whitespaces).isEmpty ? nil : label }
        }
    }

    /// Moves nodes (groups take what's inside them along) and updates group membership.
    func finishMove(_ positions: [String: CGPoint], dropInto target: String?, moved ids: [String]) {
        change(ids.count == 1 ? "Move" : "Move \(ids.count) Nodes") { b in
            for (id, p) in positions {
                if let i = b.index(of: id) { b.nodes[i].x = p.x.rounded(); b.nodes[i].y = p.y.rounded() }
            }
            let size = renderer.looks.sizer(Calculator(board: b))
            // Membership: dropped on a group joins it; dragged clear of its group leaves it.
            for id in ids {
                guard let i = b.index(of: id) else { continue }
                if let t = target, t != id, !b.ancestors(of: t).contains(id) {
                    b.nodes[i].group = t
                } else if let g = b.nodes[i].group, let gi = b.index(of: g) {
                    let gr = Layout.rect(of: b.nodes[gi], size)
                    let r = Layout.rect(of: b.nodes[i], size)
                    if !gr.contains(r.center) { b.nodes[i].group = b.nodes[gi].group }
                }
            }
            Layout.fitGroups(&b, size: size)
        }
    }

    func groupSelection(title: String = "Group") {
        let ids = selection.filter { board.node($0) != nil }
        guard !ids.isEmpty else { return }
        var gid = ""
        change("Group") { b in
            gid = b.uniqueNodeId(from: title)
            var g = Node(id: gid, kind: .group, title: title)
            g.by = "you"
            g.created = Date()
            let parents = Set(ids.compactMap { b.node($0)?.group })
            if parents.count == 1, ids.allSatisfy({ b.node($0)?.group != nil }) { g.group = parents.first }
            b.nodes.insert(g, at: 0)
            for id in ids { if let i = b.index(of: id), id != gid { b.nodes[i].group = gid } }
            Layout.wrapGroup(&b, gid, size: renderer.looks.sizer(Calculator(board: b)))
        }
        selection = [gid]
    }

    func ungroup(_ id: String) {
        guard let g = board.node(id), g.kind == .group else { return }
        let kids = board.children(of: id).map(\.id)
        change("Ungroup") { b in
            for i in b.nodes.indices where b.nodes[i].group == id { b.nodes[i].group = g.group }
            b.removeNodes([id])
        }
        selection = Set(kids)
    }

    func removeFromGroup(_ ids: Set<String>) {
        change("Remove from Group") { b in
            for id in ids { if let i = b.index(of: id), let g = b.nodes[i].group { b.nodes[i].group = b.node(g)?.group } }
        }
    }

    func tidy(only: Set<String>? = nil, direction: LayoutDirection = .right, groupBy: String? = nil) {
        change(only == nil ? "Tidy Up" : "Tidy Up Selection", animate: true) { b in
            var o = TidyOptions()
            o.only = only
            o.direction = direction
            o.groupBy = groupBy
            let c = Calculator(board: b)
            _ = Layout.tidy(&b, options: o, links: c.formulaLinks, size: renderer.looks.sizer(c))
        }
    }

    func untangle() {
        change("Fix Overlaps", animate: true) { b in
            _ = Layout.untangle(&b, size: renderer.looks.sizer(Calculator(board: b)))
        }
    }

    func duplicate(_ ids: Set<String>) {
        guard let data = Clipboard.encode(board, ids: ids) else { return }
        paste(data, at: nil)
    }

    /// Pastes nodes copied from a board (new ids, links kept between them).
    func paste(_ clip: Clipboard.Payload, at point: CGPoint?) {
        guard !clip.nodes.isEmpty else { return }
        var newIds: [String] = []
        change("Paste") { b in
            var map: [String: String] = [:]
            for n in clip.nodes { map[n.id] = b.uniqueNodeId(from: n.id); b.nodes.append(Node(id: map[n.id]!, kind: .note, title: "")) }
            b.nodes.removeLast(clip.nodes.count)
            let minX = clip.nodes.map(\.x).min() ?? 0, minY = clip.nodes.map(\.y).min() ?? 0
            let dx = point.map { $0.x - minX } ?? 40, dy = point.map { $0.y - minY } ?? 40
            for var n in clip.nodes {
                n.id = map[n.id]!
                n.x += dx
                n.y += dy
                n.group = n.group.flatMap { map[$0] }
                n.by = "you"
                n.created = Date()
                b.nodes.append(n)
                newIds.append(n.id)
            }
            for e in clip.edges {
                guard let f = map[e.from], let t = map[e.to] else { continue }
                var ne = e
                ne.id = b.nextEdgeId()
                ne.from = f
                ne.to = t
                b.edges.append(ne)
            }
            // Formulas between pasted nodes follow the new ids.
            for (old, new) in map where old != new {
                for i in b.nodes.indices where newIds.contains(b.nodes[i].id) {
                    if let inp = b.nodes[i].input { b.nodes[i].input = Formula.renameId(in: inp, from: old, to: new) }
                }
            }
        }
        selection = Set(newIds)
    }

    /// Renames an id and every reference to it. Returns a problem, or nil.
    func renameId(_ old: String, to wanted: String) -> String? {
        let new = Slug.isIdentifier(wanted) ? wanted : Slug.make(wanted)
        if new == old { return nil }
        if board.index(of: new) != nil { return "“\(new)” is already used on this board." }
        change("Rename ID") { b in
            CommandEngine.rename(&b, from: old, to: new)
            if let i = b.index(of: old) { b.nodes[i].id = new }
        }
        if selection.contains(old) { selection = [new] }
        return nil
    }

    func renameBoard(_ title: String, summary: String?) {
        change("Rename Board") { b in
            b.title = title.isEmpty ? b.title : title
            b.summary = summary
        }
    }

    func focus(_ ids: [String]) { onChange?(.focus(ids)) }
}

/// Copying nodes between boards (and to other apps as text).
enum Clipboard {
    static let type = NSPasteboard.PasteboardType("engineering.chimera.node.nodes")

    struct Payload: Codable {
        var nodes: [Node]
        var edges: [Edge]
    }

    static func encode(_ board: Board, ids: Set<String>) -> Payload? {
        var all = Set<String>()
        for id in ids {
            guard let n = board.node(id) else { continue }
            all.insert(n.id)
            if n.kind == .group { all.formUnion(board.descendants(of: n.id)) }
        }
        guard !all.isEmpty else { return nil }
        let nodes = board.nodes.filter { all.contains($0.id) }.map { n -> Node in
            var c = n
            if let g = c.group, !all.contains(g) { c.group = nil }
            return c
        }
        return Payload(nodes: nodes, edges: board.edges.filter { all.contains($0.from) && all.contains($0.to) })
    }

    static func write(_ p: Payload, calc: Calculator, to pb: NSPasteboard) {
        pb.clearContents()
        if let d = try? JSONEncoder().encode(p) { pb.setData(d, forType: type) }
        var b = Board(id: "clip", title: "Clip")
        b.nodes = p.nodes
        b.edges = p.edges
        let text = Export.outline(b, calc: Calculator(board: b), detail: true)
            .components(separatedBy: "\n").dropFirst(2).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        pb.setString(text, forType: .string)
    }

    static func read(_ pb: NSPasteboard) -> Payload? {
        guard let d = pb.data(forType: type) else { return nil }
        return try? JSONDecoder().decode(Payload.self, from: d)
    }
}
