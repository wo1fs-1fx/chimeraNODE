import AppKit
import NodeCore
import NodeRender
import QuartzCore

/// The board canvas: an infinite, zoomable sheet of nodes drawn natively.
final class CanvasView: NSView, NSMenuItemValidation {
    weak var model: BoardModel? { didSet { modelChanged(oldValue) } }
    let renderer: BoardRenderer
    /// The board point at the view's top-left corner, and points per board unit.
    private(set) var offset = CGPoint(x: -80, y: -80)
    private(set) var zoom: CGFloat = 1
    var onZoomChange: ((CGFloat) -> Void)?
    /// View mode: nothing on the board can be changed here. A click picks what the side panel
    /// reads, dragging pans, and what isn't linked to the selection fades back.
    var viewing = false {
        didSet {
            guard viewing != oldValue else { return }
            if viewing { endEditing(commit: true); cancelDrag() }
            needsDisplay = true
        }
    }

    private var state = RenderState()
    private enum Drag {
        case none
        case pan(startView: CGPoint, offset0: CGPoint)
        case move(dragged: [String], start: CGPoint, origins: [String: CGPoint], moved: Bool)
        case marquee(start: CGPoint, current: CGPoint, base: Set<String>)
        case connect(from: String, incoming: Bool, current: CGPoint, target: String?)
        case resize(id: String, start: CGPoint, original: CGRect)
        case minimap
    }
    private var drag: Drag = .none
    private var spaceDown = false
    private var hover: String?
    private var hoverEdge: String?
    private var mouseBoard: CGPoint?
    private var layoutAnim: (from: [String: CGRect], start: CFTimeInterval)?
    private var cameraAnim: (fromOffset: CGPoint, fromZoom: CGFloat, toOffset: CGPoint, toZoom: CGFloat, start: CFTimeInterval)?
    private var ticker: Timer?
    private var editor: InlineEditor?
    private var trackingArea: NSTrackingArea?
    private let animDuration: CFTimeInterval = 0.42
    private var viewSaveWork: DispatchWorkItem?
    /// A board without a saved view is fitted once the canvas has its real size.
    private var needsInitialFit = false

    init(renderer: BoardRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        registerForDraggedTypes([.fileURL, .URL, .string, Clipboard.type])
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Model

    private func modelChanged(_ old: BoardModel?) {
        endEditing(commit: true)
        old?.onChange = nil
        layoutAnim = nil
        state = RenderState()
        guard let m = model else { needsDisplay = true; return }
        m.onChange = { [weak self] change in self?.boardChanged(change) }
        if let v = UserDefaults.standard.array(forKey: "view.\(m.id)") as? [Double], v.count == 3 {
            offset = CGPoint(x: v[0], y: v[1])
            zoom = CGFloat(v[2])
        } else {
            needsInitialFit = true
            needsLayout = true
        }
        onZoomChange?(zoom)
        needsDisplay = true
    }

    private func boardChanged(_ change: BoardModel.Change) {
        switch change {
        case .content:
            break
        case .layout(let from):
            // Animate from where things were, including anything mid-animation.
            var start = from
            if let a = layoutAnim, let m = model {
                let t = progress(a.start)
                for (id, r) in a.from { if let n = m.node(id) { start[id] = lerp(r, m.rect(n), t) } }
            }
            layoutAnim = (start, CACurrentMediaTime())
            startTicking()
        case .focus(let ids):
            focus(on: ids)
        }
        if let ed = editor, model?.node(ed.nodeId) == nil, ed.part != "edge" { endEditing(commit: false) }
        if model?.hasPulses == true { startTicking() }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        if needsInitialFit, bounds.width > 300, bounds.height > 200, window != nil {
            needsInitialFit = false
            zoomToFit(animated: false)
        }
    }

    // MARK: Coordinates

    func toBoard(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / zoom + offset.x, y: p.y / zoom + offset.y) }
    func toView(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offset.x) * zoom, y: (p.y - offset.y) * zoom) }
    func toView(_ r: CGRect) -> CGRect {
        let o = toView(r.origin)
        return CGRect(x: o.x, y: o.y, width: r.width * zoom, height: r.height * zoom)
    }
    var visibleBoardRect: CGRect { CGRect(x: offset.x, y: offset.y, width: bounds.width / zoom, height: bounds.height / zoom) }
    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func setCamera(offset o: CGPoint, zoom z: CGFloat) {
        offset = o
        let changed = zoom != z
        zoom = z
        if changed { onZoomChange?(zoom) }
        layoutEditor()
        needsDisplay = true
        saveViewSoon()
    }

    private func saveViewSoon() {
        viewSaveWork?.cancel()
        guard let id = model?.id else { return }
        let o = offset, z = zoom
        let w = DispatchWorkItem { UserDefaults.standard.set([Double(o.x), Double(o.y), Double(z)], forKey: "view.\(id)") }
        viewSaveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    func zoom(by factor: CGFloat, around viewPoint: CGPoint? = nil) {
        let anchor = viewPoint ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let before = toBoard(anchor)
        let z = max(0.08, min(4, zoom * factor))
        let o = CGPoint(x: before.x - anchor.x / z, y: before.y - anchor.y / z)
        setCamera(offset: o, zoom: z)
    }

    func animateCamera(to o: CGPoint, zoom z: CGFloat) {
        cameraAnim = (offset, zoom, o, z, CACurrentMediaTime())
        startTicking()
    }

    func zoomToFit(animated: Bool = true, rect: CGRect? = nil) {
        guard let m = model else { return }
        let r = rect ?? m.board.nodes.map { m.rect($0) }.reduce(CGRect.null) { $0.union($1) }
        guard !r.isNull, bounds.width > 10 else {
            setCamera(offset: CGPoint(x: -bounds.width / 2, y: -bounds.height / 3), zoom: 1)
            return
        }
        let pad: CGFloat = 70
        let z = max(0.08, min(1.25, min((bounds.width - pad * 2) / max(r.width, 1), (bounds.height - pad * 2) / max(r.height, 1))))
        let o = CGPoint(x: r.midX - bounds.width / 2 / z, y: r.midY - bounds.height / 2 / z)
        if animated { animateCamera(to: o, zoom: z) } else { setCamera(offset: o, zoom: z) }
    }

    func focus(on ids: [String]) {
        guard let m = model else { return }
        let rects = ids.compactMap { m.node($0) }.map { m.rect($0) }
        guard !rects.isEmpty else { return }
        m.selection = Set(ids.filter { m.node($0) != nil })
        let r = rects.reduce(CGRect.null) { $0.union($1) }
        let fits = visibleBoardRect.insetBy(dx: 40 / zoom, dy: 40 / zoom).contains(r)
        if !fits { zoomToFit(rect: r.insetBy(dx: -60, dy: -60)) } else { needsDisplay = true }
    }

    // MARK: Animation

    private func progress(_ start: CFTimeInterval) -> CGFloat {
        let t = min(1, max(0, (CACurrentMediaTime() - start) / animDuration))
        return CGFloat(1 - pow(1 - t, 3))
    }

    private func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
    }

    private func startTicking() {
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        var active = false
        if let a = layoutAnim {
            if CACurrentMediaTime() - a.start >= animDuration { layoutAnim = nil } else { active = true }
        }
        if let c = cameraAnim {
            let t = progress(c.start)
            let o = CGPoint(x: c.fromOffset.x + (c.toOffset.x - c.fromOffset.x) * t, y: c.fromOffset.y + (c.toOffset.y - c.fromOffset.y) * t)
            let z = c.fromZoom + (c.toZoom - c.fromZoom) * t
            setCamera(offset: o, zoom: z)
            if t >= 1 { cameraAnim = nil } else { active = true }
        }
        if model?.hasPulses == true { active = true }
        needsDisplay = true
        if !active {
            ticker?.invalidate()
            ticker = nil
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        Theme.canvas.setFill()
        dirtyRect.fill()
        guard let m = model, let ctx = NSGraphicsContext.current?.cgContext else { return }

        var s = state
        s.zoom = zoom
        s.selection = m.selection
        s.selectedEdge = m.selectedEdge
        s.hover = hover
        s.hoverEdge = hoverEdge
        s.positions = [:]
        s.sizes = [:]
        // Links of the selection are drawn brighter.
        var related = Set<String>()
        if !m.selection.isEmpty {
            related = m.selection
        }
        s.related = related
        s.showPorts = !viewing
        if viewing && (!m.selection.isEmpty || m.selectedEdge != nil) { s.focus = focusSet(m) }
        let now = Date()
        s.pulses = [:]
        if m.hasPulses { for n in m.board.nodes { let p = m.pulseIntensity(n.id, now: now); if p > 0 { s.pulses[n.id] = p } } }
        if let a = layoutAnim {
            let t = progress(a.start)
            for (id, from) in a.from {
                guard let n = m.node(id) else { continue }
                let r = lerp(from, m.rect(n), t)
                s.positions[id] = r.origin
                if n.kind == .group { s.sizes[id] = r.size }
            }
        }
        switch drag {
        case .move(_, let start, let origins, true):
            if let p = mouseBoard {
                let dx = p.x - start.x, dy = p.y - start.y
                for (id, o) in origins { s.positions[id] = CGPoint(x: o.x + dx, y: o.y + dy) }
            }
        case .connect(_, _, _, let target):
            s.hover = target
        default:
            break
        }
        if let ed = editor {
            s.editing = ed.nodeId
            s.editingPart = ed.part
        }

        ctx.saveGState()
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -offset.x, y: -offset.y)
        let visible = CGRect(x: dirtyRect.minX / zoom + offset.x, y: dirtyRect.minY / zoom + offset.y, width: dirtyRect.width / zoom, height: dirtyRect.height / zoom)
        renderer.draw(m.board, calc: m.calc, visible: visible, state: s)

        // A link being dragged out.
        if case .connect(let from, let incoming, let current, let target) = drag, let n = m.node(from) {
            let r = s.positions[from].map { CGRect(origin: $0, size: m.rect(n).size) } ?? m.rect(n)
            let start = incoming ? CGPoint(x: r.minX, y: r.midY) : CGPoint(x: r.maxX, y: r.midY)
            var end = current
            if let t = target, let tn = m.node(t) { let tr = m.rect(tn); end = incoming ? CGPoint(x: tr.maxX, y: tr.midY) : CGPoint(x: tr.minX, y: tr.midY) }
            let path = CGMutablePath()
            path.move(to: start)
            let k = max(40, abs(end.x - start.x) * 0.45) * (incoming ? -1 : 1)
            path.addCurve(to: end, control1: CGPoint(x: start.x + k, y: start.y), control2: CGPoint(x: end.x - k, y: end.y))
            ctx.addPath(path)
            ctx.setStrokeColor(Theme.green.cgColor)
            ctx.setLineWidth(max(1.5, 1.2 / zoom))
            ctx.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(Theme.green.cgColor)
            ctx.fillEllipse(in: CGRect(x: end.x - 4 / zoom, y: end.y - 4 / zoom, width: 8 / zoom, height: 8 / zoom))
        }
        ctx.restoreGState()

        // Marquee
        if case .marquee(let a, let b, _) = drag {
            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            let vr = toView(r)
            Theme.green.withAlphaComponent(0.08).setFill()
            vr.fill()
            Theme.green.withAlphaComponent(0.7).setStroke()
            let p = NSBezierPath(rect: vr.insetBy(dx: 0.5, dy: 0.5))
            p.lineWidth = 1
            p.stroke()
        }

        if m.board.nodes.isEmpty { drawEmptyHint() }
        drawMinimap(m)
    }

    private func drawEmptyHint() {
        let lines = [
            ("This board is empty", Fonts.archivo(20, weight: 600, width: 112), Theme.silver),
            ("Double-click anywhere to add a note  ·  paste rows from Excel to make a table", Fonts.ui(13), Theme.pewter),
            ("or let an agent fill it:  chimeranode note \"An idea\" -b \(model?.id ?? "board")", Fonts.mono(12), Theme.lead),
        ]
        var y = bounds.midY - 40
        for (text, font, color) in lines {
            let a = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            let w = a.size().width
            a.draw(at: CGPoint(x: bounds.midX - w / 2, y: y))
            y += a.size().height + 10
        }
    }

    private var minimapRect: CGRect {
        CGRect(x: bounds.maxX - 196, y: bounds.maxY - 136, width: 180, height: 120)
    }

    private func minimapGeometry(_ m: BoardModel) -> (content: CGRect, scale: CGFloat, origin: CGPoint)? {
        let content = m.board.nodes.map { m.rect($0) }.reduce(CGRect.null) { $0.union($1) }
        guard !content.isNull else { return nil }
        let all = content.union(visibleBoardRect).insetBy(dx: -40, dy: -40)
        let mr = minimapRect.insetBy(dx: 8, dy: 8)
        let scale = min(mr.width / all.width, mr.height / all.height)
        let origin = CGPoint(x: mr.midX - all.width * scale / 2 - all.minX * scale, y: mr.midY - all.height * scale / 2 - all.minY * scale)
        return (all, scale, origin)
    }

    private var showsMinimap: Bool {
        guard let m = model, m.board.nodes.count > 3, UserDefaults.standard.object(forKey: "showMinimap") as? Bool ?? true else { return false }
        let content = m.board.nodes.map { m.rect($0) }.reduce(CGRect.null) { $0.union($1) }
        return !visibleBoardRect.contains(content)
    }

    private func drawMinimap(_ m: BoardModel) {
        guard showsMinimap, let g = minimapGeometry(m) else { return }
        let mr = minimapRect
        let bg = NSBezierPath(roundedRect: mr, xRadius: 10, yRadius: 10)
        Theme.panel.withAlphaComponent(0.92).setFill()
        bg.fill()
        Theme.edge.setStroke()
        bg.lineWidth = 1
        bg.stroke()
        NSGraphicsContext.saveGraphicsState()
        bg.addClip()
        func map(_ r: CGRect) -> CGRect { CGRect(x: g.origin.x + r.minX * g.scale, y: g.origin.y + r.minY * g.scale, width: max(1.5, r.width * g.scale), height: max(1.5, r.height * g.scale)) }
        for n in m.board.nodes {
            let r = map(m.rect(n))
            if n.kind == .group {
                (Theme.color(named: n.color) ?? Theme.edgeHover).withAlphaComponent(0.6).setStroke()
                NSBezierPath(rect: r).stroke()
            } else {
                (m.selection.contains(n.id) ? Theme.green : (Theme.color(named: n.color) ?? Theme.pewter).withAlphaComponent(0.55)).setFill()
                r.fill()
            }
        }
        let vr = map(visibleBoardRect)
        Theme.green.withAlphaComponent(0.85).setStroke()
        let vp = NSBezierPath(roundedRect: vr, xRadius: 2, yRadius: 2)
        vp.lineWidth = 1.2
        vp.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func minimapJump(_ viewPoint: CGPoint) {
        guard let m = model, let g = minimapGeometry(m) else { return }
        let bp = CGPoint(x: (viewPoint.x - g.origin.x) / g.scale, y: (viewPoint.y - g.origin.y) / g.scale)
        setCamera(offset: CGPoint(x: bp.x - bounds.width / 2 / zoom, y: bp.y - bounds.height / 2 / zoom), zoom: zoom)
    }

    // MARK: Hit testing

    enum Hit: Equatable {
        case none
        case node(String)
        case groupHeader(String)
        case groupBody(String)
        case port(String, incoming: Bool)
        case resize(String)
        case edge(String)
    }

    func hit(_ p: CGPoint) -> Hit {
        guard let m = model else { return .none }
        let tol = 7 / zoom
        let order = m.board.nodes.filter { $0.kind != .group }
        let selectedFirst: [Node] = Array(order.filter { m.selection.contains($0.id) }.reversed()) + Array(order.filter { !m.selection.contains($0.id) }.reversed())
        // Ports and grips of the hovered / selected node.
        for n in selectedFirst where m.selection.contains(n.id) || hover == n.id {
            let r = m.rect(n)
            if hypot(p.x - r.maxX, p.y - r.midY) <= max(8, tol + 2) { return .port(n.id, incoming: false) }
            if hypot(p.x - r.minX, p.y - r.midY) <= max(8, tol + 2) { return .port(n.id, incoming: true) }
            if m.selection.contains(n.id), abs(p.x - r.maxX) <= tol, p.y > r.maxY - 24, p.y <= r.maxY + 2 { return .resize(n.id) }
        }
        for g in m.board.nodes where g.kind == .group && m.selection.contains(g.id) {
            let r = m.rect(g)
            if p.x >= r.maxX - 22 / max(zoom, 0.5) && p.x <= r.maxX + 3 && p.y >= r.maxY - 22 / max(zoom, 0.5) && p.y <= r.maxY + 3 { return .resize(g.id) }
        }
        for n in selectedFirst where m.rect(n).contains(p) { return .node(n.id) }
        // Links
        var best: (String, CGFloat)?
        let rects = Dictionary(uniqueKeysWithValues: m.board.nodes.map { ($0.id, m.rect($0)) })
        for e in m.board.edges {
            guard let a = rects[e.from], let b = rects[e.to] else { continue }
            let shape = BoardRenderer.edgeShape(a, b)
            let bb = shape.path.boundingBoxOfPath.insetBy(dx: -tol, dy: -tol)
            guard bb.contains(p) else { continue }
            let d = BoardRenderer.distance(p, to: shape)
            if d <= tol, d < (best?.1 ?? .greatestFiniteMagnitude) { best = (e.id, d) }
        }
        if let b = best { return .edge(b.0) }
        // Groups, innermost first.
        let groups = m.board.nodes.filter { $0.kind == .group }.sorted { m.board.ancestors(of: $0.id).count > m.board.ancestors(of: $1.id).count }
        for g in groups {
            let r = m.rect(g)
            guard r.contains(p) else { continue }
            let headerH = max(46, zoom < 0.6 ? 46 * 0.6 / zoom : 46)
            return p.y <= r.minY + headerH ? .groupHeader(g.id) : .groupBody(g.id)
        }
        return .none
    }

    private func groupUnder(_ p: CGPoint, excluding: Set<String>) -> String? {
        guard let m = model else { return nil }
        let groups = m.board.nodes.filter { $0.kind == .group && !excluding.contains($0.id) }
            .sorted { m.board.ancestors(of: $0.id).count > m.board.ancestors(of: $1.id).count }
        return groups.first { m.rect($0).contains(p) }?.id
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with e: NSEvent) {
        let p = toBoard(point(e))
        mouseBoard = p
        let h = hit(p)
        var newHover: String?
        var newEdge: String?
        switch h {
        case .node(let id), .port(let id, _), .resize(let id): newHover = id
        case .groupHeader(let id): newHover = id
        case .edge(let id): newEdge = id
        default: break
        }
        if newHover != hover || newEdge != hoverEdge {
            hover = newHover
            hoverEdge = newEdge
            needsDisplay = true
        }
        updateCursor(h)
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        hoverEdge = nil
        needsDisplay = true
    }

    private func updateCursor(_ h: Hit) {
        if spaceDown { NSCursor.openHand.set(); return }
        if viewing {
            switch h {
            case .node, .groupHeader, .edge, .port, .resize: NSCursor.pointingHand.set()
            default: NSCursor.arrow.set()
            }
            return
        }
        switch h {
        case .port: NSCursor.crosshair.set()
        case .resize(let id): (model?.node(id)?.kind == .group ? NSCursor.crosshair : NSCursor.resizeLeftRight).set()
        case .edge: NSCursor.pointingHand.set()
        default: NSCursor.arrow.set()
        }
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard let m = model else { return }
        let vp = point(e)
        let p = toBoard(vp)
        mouseBoard = p
        if showsMinimap && minimapRect.contains(vp) {
            drag = .minimap
            minimapJump(vp)
            return
        }
        if spaceDown || e.modifierFlags.contains(.option) && hit(p) == .none {
            drag = .pan(startView: vp, offset0: offset)
            NSCursor.closedHand.set()
            return
        }
        if viewing { viewerMouseDown(e, at: p, view: vp); return }
        let h = hit(p)
        let additive = e.modifierFlags.contains(.shift) || e.modifierFlags.contains(.command)

        if e.clickCount == 2 {
            switch h {
            case .node(let id): beginEditing(id, at: p)
            case .groupHeader(let id): beginEditing(id, part: "title")
            case .edge(let id): beginEditingEdge(id)
            case .groupBody(let gid): addNodeHere(.note, at: p, group: gid)
            case .none: addNodeHere(.note, at: p, group: nil)
            default: break
            }
            return
        }

        switch h {
        case .port(let id, let incoming):
            drag = .connect(from: id, incoming: incoming, current: p, target: nil)
        case .resize(let id):
            guard let n = m.node(id) else { return }
            m.beginInteractive()
            drag = .resize(id: id, start: p, original: m.rect(n))
        case .node(let id), .groupHeader(let id):
            m.selectedEdge = nil
            if additive {
                if m.selection.contains(id) { m.selection.remove(id); drag = .none; needsDisplay = true; return }
                m.selection.insert(id)
            } else if !m.selection.contains(id) {
                m.selection = [id]
            }
            beginMove(m, from: p)
        case .edge(let id):
            m.selection = []
            m.selectedEdge = id
            drag = .none
        case .groupBody, .none:
            if !additive {
                m.selection = []
                m.selectedEdge = nil
            }
            drag = .marquee(start: p, current: p, base: m.selection)
        }
        needsDisplay = true
    }

    private func beginMove(_ m: BoardModel, from p: CGPoint) {
        // Selected nodes inside a selected group move with the group.
        let sel = m.selection.filter { id in !m.board.ancestors(of: id).contains(where: m.selection.contains) }
        var origins: [String: CGPoint] = [:]
        for id in sel {
            guard let n = m.node(id) else { continue }
            origins[id] = CGPoint(x: n.x, y: n.y)
            if n.kind == .group {
                for d in m.board.descendants(of: id) { if let dn = m.node(d) { origins[d] = CGPoint(x: dn.x, y: dn.y) } }
            }
        }
        drag = .move(dragged: Array(sel), start: p, origins: origins, moved: false)
    }

    override func mouseDragged(with e: NSEvent) {
        guard let m = model else { return }
        let vp = point(e)
        let p = toBoard(vp)
        mouseBoard = p
        switch drag {
        case .none:
            return
        case .minimap:
            minimapJump(vp)
        case .pan(let start, let o0):
            setCamera(offset: CGPoint(x: o0.x - (vp.x - start.x) / zoom, y: o0.y - (vp.y - start.y) / zoom), zoom: zoom)
        case .move(let dragged, let start, let origins, let moved):
            let far = hypot(p.x - start.x, p.y - start.y) * zoom > 3
            if moved || far {
                drag = .move(dragged: dragged, start: start, origins: origins, moved: true)
                let moving = Set(origins.keys)
                state.dropTarget = dragged.allSatisfy({ m.node($0)?.kind != nil }) ? groupUnder(p, excluding: moving) : nil
                if let t = state.dropTarget, dragged.allSatisfy({ m.node($0)?.group == t }) { state.dropTarget = nil }
                autoscroll(vp)
            }
        case .marquee(let a, _, let base):
            drag = .marquee(start: a, current: p, base: base)
            let r = CGRect(x: min(a.x, p.x), y: min(a.y, p.y), width: abs(a.x - p.x), height: abs(a.y - p.y))
            var sel = base
            for n in m.board.nodes {
                let nr = m.rect(n)
                if n.kind == .group ? r.contains(nr) : r.intersects(nr) { sel.insert(n.id) }
            }
            if sel != m.selection { m.selection = sel }
            autoscroll(vp)
        case .connect(let from, let incoming, _, _):
            var target: String?
            if case .node(let id) = hit(p), id != from { target = id }
            if target == nil, case .groupHeader(let id) = hit(p), id != from { target = id }
            drag = .connect(from: from, incoming: incoming, current: p, target: target)
        case .resize(let id, let start, let original):
            let dx = p.x - start.x, dy = p.y - start.y
            m.updateInteractive { b in
                guard let i = b.index(of: id) else { return }
                if b.nodes[i].kind == .group {
                    b.nodes[i].w = max(220, (original.width + dx).rounded())
                    b.nodes[i].h = max(120, (original.height + dy).rounded())
                } else {
                    b.nodes[i].w = max(150, min(1200, (original.width + dx).rounded()))
                }
            }
        }
        needsDisplay = true
    }

    private func autoscroll(_ vp: CGPoint) {
        let edge: CGFloat = 24
        var dx: CGFloat = 0, dy: CGFloat = 0
        if vp.x < edge { dx = -8 } else if vp.x > bounds.width - edge { dx = 8 }
        if vp.y < edge { dy = -8 } else if vp.y > bounds.height - edge { dy = 8 }
        if dx != 0 || dy != 0 { setCamera(offset: CGPoint(x: offset.x + dx / zoom, y: offset.y + dy / zoom), zoom: zoom) }
    }

    override func mouseUp(with e: NSEvent) {
        guard let m = model else { drag = .none; return }
        let p = toBoard(point(e))
        switch drag {
        case .move(let dragged, let start, let origins, let moved):
            if moved {
                let dx = p.x - start.x, dy = p.y - start.y
                var positions: [String: CGPoint] = [:]
                for (id, o) in origins { positions[id] = CGPoint(x: o.x + dx, y: o.y + dy) }
                let target = state.dropTarget
                state.dropTarget = nil
                drag = .none
                m.finishMove(positions, dropInto: target, moved: dragged)
            } else if !(e.modifierFlags.contains(.shift) || e.modifierFlags.contains(.command)), case .node(let id) = hit(p) {
                m.selection = [id]
            }
        case .connect(let from, let incoming, _, let target):
            drag = .none
            if let t = target {
                if incoming { m.connect(t, from) } else { m.connect(from, t) }
            } else if hypot(p.x - (m.node(from).map { m.rect($0).maxX } ?? p.x), 0) > 30 {
                // Dropped on empty space: a new note there, linked.
                let gid = groupUnder(p, excluding: [])
                let newId = m.addNode(.note, at: CGPoint(x: p.x - (incoming ? 264 : 0), y: p.y - 24), in: gid)
                if incoming { m.connect(newId, from) } else { m.connect(from, newId) }
                DispatchQueue.main.async { [weak self] in self?.beginEditing(newId, part: "title") }
            }
        case .resize(let id, _, _):
            m.endInteractive(m.node(id)?.kind == .group ? "Resize Group" : "Resize")
        default:
            break
        }
        drag = .none
        state.dropTarget = nil
        needsDisplay = true
    }

    override func rightMouseDown(with e: NSEvent) {
        guard let m = model else { return }
        let p = toBoard(point(e))
        mouseBoard = p
        switch hit(p) {
        case .node(let id), .groupHeader(let id), .port(let id, _), .resize(let id):
            if !m.selection.contains(id) { m.selection = [id] }
        case .edge(let id):
            m.selection = []
            m.selectedEdge = id
        default:
            break
        }
        needsDisplay = true
        super.rightMouseDown(with: e)
    }

    override func otherMouseDown(with e: NSEvent) {
        drag = .pan(startView: point(e), offset0: offset)
        NSCursor.closedHand.set()
    }

    override func otherMouseDragged(with e: NSEvent) { mouseDragged(with: e) }
    override func otherMouseUp(with e: NSEvent) { drag = .none; NSCursor.arrow.set() }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.control) {
            let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 8
            zoom(by: exp(dy * 0.008), around: point(e))
            return
        }
        var dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        if !e.hasPreciseScrollingDeltas { dx *= 12; dy *= 12 }
        if e.modifierFlags.contains(.shift) && dx == 0 { dx = dy; dy = 0 }
        setCamera(offset: CGPoint(x: offset.x - dx / zoom, y: offset.y - dy / zoom), zoom: zoom)
    }

    override func magnify(with e: NSEvent) {
        zoom(by: 1 + e.magnification, around: point(e))
    }

    override func smartMagnify(with e: NSEvent) {
        if abs(zoom - 1) < 0.05 { zoomToFit() } else {
            let anchor = toBoard(point(e))
            animateCamera(to: CGPoint(x: anchor.x - point(e).x, y: anchor.y - point(e).y), zoom: 1)
        }
    }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        guard let m = model else { return super.keyDown(with: e) }
        if viewing { viewerKeyDown(e, m); return }
        let mods = e.modifierFlags.intersection([.command, .option, .control])
        switch e.keyCode {
        case 49: // space
            if !spaceDown { spaceDown = true; NSCursor.openHand.set() }
            return
        case 51, 117: // delete
            if mods.isEmpty { deleteSelection(); return }
        case 53: // escape
            if case .none = drag {} else { cancelDrag(); return }
            m.selection = []
            m.selectedEdge = nil
            needsDisplay = true
            return
        case 36, 76: // return
            if let id = m.selection.first, m.selection.count == 1 { beginEditing(id, part: "title"); return }
        case 48: // tab: a linked note to the right
            if let id = m.selection.first, m.selection.count == 1, let n = m.node(id), n.kind != .group {
                let r = m.rect(n)
                let siblings = m.board.edges.filter { $0.from == id }.compactMap { m.node($0.to) }
                let y = (siblings.map { m.rect($0).maxY }.max().map { $0 + 24 }) ?? r.minY
                let newId = m.addNode(.note, at: CGPoint(x: r.maxX + 90, y: y), in: n.group)
                m.connect(id, newId)
                beginEditing(newId, part: "title")
                return
            }
        case 123, 124, 125, 126: // arrows
            if !m.selection.isEmpty && mods.isEmpty {
                let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
                let d: CGPoint = e.keyCode == 123 ? CGPoint(x: -step, y: 0) : e.keyCode == 124 ? CGPoint(x: step, y: 0) : e.keyCode == 125 ? CGPoint(x: 0, y: step) : CGPoint(x: 0, y: -step)
                m.change("Nudge") { b in for id in m.selection { Layout.move(&b, id, dx: d.x, dy: d.y) } }
                return
            }
        default:
            break
        }
        if mods.isEmpty, let ch = e.charactersIgnoringModifiers?.lowercased() {
            let at = mouseBoard.flatMap { visibleBoardRect.contains($0) ? $0 : nil } ?? CGPoint(x: visibleBoardRect.midX - 120, y: visibleBoardRect.midY - 40)
            switch ch {
            case "n": addNodeHere(.note, at: at, group: groupUnder(at, excluding: [])); return
            case "v": addNodeHere(.value, at: at, group: groupUnder(at, excluding: [])); return
            case "t": addNodeHere(.table, at: at, group: groupUnder(at, excluding: [])); return
            case "s": addNodeHere(.source, at: at, group: groupUnder(at, excluding: [])); return
            case "g": addNodeHere(.group, at: at, group: nil); return
            case "f": zoomToFit(); return
            default: break
            }
        }
        super.keyDown(with: e)
    }

    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 { spaceDown = false; NSCursor.arrow.set(); return }
        super.keyUp(with: e)
    }

    private func cancelDrag() {
        if case .resize = drag { model?.endInteractive("Resize") }
        drag = .none
        state.dropTarget = nil
        needsDisplay = true
    }

    // MARK: View mode

    /// A click picks what the side panel reads (a node, a section, a link, or with nothing, the
    /// board); dragging from anywhere pans. A double-click opens a picture or link, or zooms to a
    /// section.
    private func viewerMouseDown(_ e: NSEvent, at p: CGPoint, view vp: CGPoint) {
        guard let m = model else { return }
        let h = hit(p)
        if e.clickCount == 2 {
            switch h {
            case .node(let id), .port(let id, _), .resize(let id):
                guard let n = m.node(id) else { break }
                if n.kind == .image, let u = m.assetURL(n) { NSWorkspace.shared.open(u) } else if n.url != nil { openSourceLink(nil) }
            case .groupHeader(let id), .groupBody(let id):
                if let g = m.node(id) { zoomToFit(rect: m.rect(g).insetBy(dx: -40, dy: -40)) }
            default:
                break
            }
            return
        }
        switch h {
        case .node(let id), .groupHeader(let id), .groupBody(let id), .port(let id, _), .resize(let id):
            m.selectedEdge = nil
            if m.selection != [id] { m.selection = [id] }
        case .edge(let id):
            m.selection = []
            m.selectedEdge = id
        case .none:
            m.selection = []
            m.selectedEdge = nil
        }
        drag = .pan(startView: vp, offset0: offset)
        needsDisplay = true
    }

    /// ← → step through what's in the same section, ↑ goes up to the section, ↓ into it,
    /// Return opens a picture or a link, Esc goes back to the whole board.
    private func viewerKeyDown(_ e: NSEvent, _ m: BoardModel) {
        let mods = e.modifierFlags.intersection([.command, .option, .control])
        guard mods.isEmpty else { return super.keyDown(with: e) }
        switch e.keyCode {
        case 49: // space: pan
            if !spaceDown { spaceDown = true; NSCursor.openHand.set() }
        case 53: // escape
            m.selection = []
            m.selectedEdge = nil
        case 123, 124: // left, right
            step(m, by: e.keyCode == 123 ? -1 : 1)
        case 126: // up
            if m.selection.count == 1, let id = m.selection.first, let g = m.node(id)?.group { show(g) } else { m.selection = []; m.selectedEdge = nil }
        case 125: // down
            let container = m.selection.count == 1 ? m.selection.first.flatMap { m.node($0)?.kind == .group ? $0 : nil } : nil
            if m.selection.isEmpty || container != nil, let first = Reading.members(of: container, in: m.board).first { show(first.id) }
        case 36, 76: // return
            if m.selection.count == 1, let n = m.node(m.selection.first!) {
                if n.kind == .image, let u = m.assetURL(n) { NSWorkspace.shared.open(u) } else if n.url != nil { openSourceLink(nil) }
            }
        default:
            if e.charactersIgnoringModifiers?.lowercased() == "f" { zoomToFit() } else { super.keyDown(with: e) }
        }
        needsDisplay = true
    }

    private func show(_ id: String) {
        model?.selectedEdge = nil
        focus(on: [id])
    }

    private func step(_ m: BoardModel, by d: Int) {
        guard m.selection.count == 1, let id = m.selection.first else {
            if let first = Reading.members(of: nil, in: m.board).first { show(first.id) }
            return
        }
        let siblings = Reading.members(of: m.node(id)?.group, in: m.board).map(\.id)
        if let i = siblings.firstIndex(of: id), siblings.indices.contains(i + d) { show(siblings[i + d]) }
    }

    /// What stays bright in View mode: the selection, what it links to, what its formulas read
    /// and feed, a section's contents, the groups all of that sits in, and whatever is under
    /// the mouse.
    private func focusSet(_ m: BoardModel) -> Set<String> {
        var core = m.selection
        if let eid = m.selectedEdge, let e = m.board.edges.first(where: { $0.id == eid }) { core.insert(e.from); core.insert(e.to) }
        for id in core where m.node(id)?.kind == .group { core.formUnion(m.board.descendants(of: id)) }
        var f = core
        for e in m.board.edges where core.contains(e.from) || core.contains(e.to) { f.insert(e.from); f.insert(e.to) }
        for (a, b) in m.calc.formulaLinks where core.contains(a) || core.contains(b) { f.insert(a); f.insert(b) }
        if let h = hover { f.insert(h) }
        for id in f { f.formUnion(m.board.ancestors(of: id)) }
        return f
    }

    private func viewerMenu(_ m: BoardModel) -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            return i
        }
        if m.selection.count == 1, let n = m.node(m.selection.first!) {
            if n.kind == .image { menu.addItem(item("Open Picture", #selector(openPicture(_:)))) }
            if n.url != nil { menu.addItem(item("Open Link", #selector(openSourceLink(_:)))) }
            if n.kind == .group { menu.addItem(item("Zoom to Section", #selector(zoomToSelection(_:)))) }
        }
        if !m.selection.isEmpty { menu.addItem(item("Copy", #selector(copy(_:)))) }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(item("Zoom to Fit", #selector(zoomToFitAction(_:))))
        let edit = NSMenuItem(title: "Switch to Edit Mode", action: #selector(AppDelegate.switchToEditMode(_:)), keyEquivalent: "")
        edit.target = NSApp.delegate
        menu.addItem(edit)
        return menu
    }

    @objc func openPicture(_ sender: Any?) {
        guard let m = model, m.selection.count == 1, let n = m.node(m.selection.first!), let u = m.assetURL(n) else { return }
        NSWorkspace.shared.open(u)
    }

    @objc func zoomToSelection(_ sender: Any?) {
        guard let m = model else { return }
        let r = m.selection.compactMap { m.node($0) }.map { m.rect($0) }.reduce(CGRect.null) { $0.union($1) }
        if !r.isNull { zoomToFit(rect: r.insetBy(dx: -40, dy: -40)) }
    }

    // MARK: Adding

    func addNodeHere(_ kind: NodeKind, at p: CGPoint, group: String?) {
        guard !viewing, let m = model else { return }
        let origin = kind == .group ? CGPoint(x: p.x - 40, y: p.y - 30) : CGPoint(x: p.x - 30, y: p.y - 20)
        let id = m.addNode(kind, at: origin, title: kind == .group ? "Group" : "", in: kind == .group ? nil : group)
        switch kind {
        case .value: beginEditing(id, part: "title")
        case .table, .group: beginEditing(id, part: "title")
        default: beginEditing(id, part: "title")
        }
    }

    func addNode(_ kind: NodeKind) {
        let at = CGPoint(x: visibleBoardRect.midX - 120, y: visibleBoardRect.midY - 60)
        let free = model.map { m in
            Layout.freeSpot(for: Size(280, 140), near: Point(at.x, at.y), avoiding: m.board.nodes.filter { $0.group == nil }.map { Layout.rect(of: $0, m.sizer) }, margin: 20)
        } ?? Point(at.x, at.y)
        addNodeHere(kind, at: CGPoint(x: free.x + 30, y: free.y + 20), group: nil)
    }

    // MARK: Editing in place

    func beginEditing(_ id: String, at p: CGPoint) {
        guard !viewing, let m = model, let n = m.node(id) else { return }
        let r = m.rect(n)
        let look = renderer.looks.look(n, m.calc)
        let local = CGPoint(x: p.x - r.minX, y: p.y - r.minY)
        switch n.kind {
        case .value:
            beginEditing(id, part: local.y >= look.valueRect.minY - 4 ? "input" : "title")
        case .note, .source:
            beginEditing(id, part: local.y > look.titleRect.maxY + 2 ? "body" : "title")
        case .table:
            if local.y > look.tableRect.minY { window?.windowController.flatMap { $0 as? MainWindowController }?.showInspector() }
            else { beginEditing(id, part: "title") }
        case .group:
            beginEditing(id, part: "title")
        case .image:
            if local.y < look.pictureRect.maxY, let url = m.assetURL(n) { NSWorkspace.shared.open(url) }
            else { beginEditing(id, part: local.y > look.titleRect.maxY + 2 ? "body" : "title") }
        }
    }

    func beginEditing(_ id: String, part: String) {
        guard !viewing, let m = model, let n = m.node(id) else { return }
        endEditing(commit: true)
        m.selection = [id]
        let look = renderer.looks.look(n, m.calc)
        let r = m.rect(n)
        var local: CGRect
        var text: String
        var font: NSFont
        var multiline = false
        switch part {
        case "body":
            local = look.body != nil ? look.bodyRect : CGRect(x: LookCache.pad, y: look.titleRect.maxY + 7, width: r.width - LookCache.pad * 2, height: 17)
            text = n.body ?? ""
            font = Fonts.ui(12.5)
            multiline = true
        case "input":
            local = look.valueRect.union(look.formula != nil ? look.formulaRect : look.valueRect)
            text = n.input ?? ""
            font = n.isFormula || (n.input ?? "").isEmpty ? Fonts.mono(13) : Fonts.archivo(22, weight: 560)
        default:
            if n.kind == .group {
                local = CGRect(x: 18, y: 13, width: max(160, r.width - 70), height: 24)
                font = Fonts.archivo(15, weight: 620, width: 112)
            } else {
                local = look.titleRect
                font = n.kind == .value ? Fonts.ui(12, .medium) : Fonts.archivo(n.kind == .image ? 13.5 : 14.5, weight: 600)
                multiline = n.kind != .value
            }
            text = n.title
        }
        let ed = InlineEditor(nodeId: id, part: part, multiline: multiline)
        ed.boardRect = local.offsetBy(dx: r.minX, dy: r.minY)
        ed.baseFont = font
        ed.string = text
        ed.onEnd = { [weak self] commit, advance in self?.finishEditing(ed, commit: commit, advance: advance) }
        if part == "input" && text.isEmpty, n.kind == .value { ed.string = "" }
        addSubview(ed)
        editor = ed
        layoutEditor()
        window?.makeFirstResponder(ed)
        ed.selectAll(nil)
        needsDisplay = true
    }

    func beginEditingEdge(_ id: String) {
        guard !viewing, let m = model, let e = m.board.edges.first(where: { $0.id == id }), let a = m.node(e.from), let b = m.node(e.to) else { return }
        endEditing(commit: true)
        m.selectedEdge = id
        let s = BoardRenderer.edgeShape(m.rect(a), m.rect(b))
        let ed = InlineEditor(nodeId: id, part: "edge", multiline: false)
        ed.boardRect = CGRect(x: s.mid.x - 70, y: s.mid.y - 11, width: 140, height: 22)
        ed.baseFont = Fonts.ui(11, .medium)
        ed.alignment = .center
        ed.string = e.label ?? ""
        ed.onEnd = { [weak self] commit, _ in self?.finishEditing(ed, commit: commit, advance: false) }
        addSubview(ed)
        editor = ed
        layoutEditor()
        window?.makeFirstResponder(ed)
        ed.selectAll(nil)
    }

    private func layoutEditor() {
        guard let ed = editor else { return }
        let vr = toView(ed.boardRect)
        ed.font = NSFont(descriptor: ed.baseFont.fontDescriptor, size: max(9, ed.baseFont.pointSize * zoom)) ?? ed.baseFont
        ed.textContainerInset = NSSize(width: 0, height: 0)
        let w = max(120, vr.width)
        ed.frame = CGRect(x: vr.minX - 3, y: vr.minY - 2, width: w + 6, height: max(vr.height + 4, (ed.font?.pointSize ?? 12) * 1.5))
        ed.fitHeight()
    }

    private func finishEditing(_ ed: InlineEditor, commit: Bool, advance: Bool) {
        guard editor === ed else { return }
        editor = nil
        let text = ed.string
        ed.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
        guard commit, let m = model else { return }
        if ed.part == "edge" {
            m.setEdgeLabel(ed.nodeId, text)
            return
        }
        guard let n = m.node(ed.nodeId) else { return }
        switch ed.part {
        case "body":
            if text != (n.body ?? "") { m.updateNode(n.id, "Edit Text") { $0.body = text.isEmpty ? nil : text } }
        case "input":
            if text != (n.input ?? "") { m.updateNode(n.id, "Edit Value") { $0.input = text } }
        default:
            let t = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            if t != n.title { m.updateNode(n.id, "Rename") { $0.title = t } }
        }
        if advance, let n2 = m.node(ed.nodeId), ed.part == "title" {
            switch n2.kind {
            case .value: beginEditing(n2.id, part: "input")
            case .note, .source: beginEditing(n2.id, part: "body")
            default: break
            }
        }
    }

    func endEditing(commit: Bool) {
        guard let ed = editor else { return }
        ed.end(commit: commit)
    }

    // MARK: Menu actions (first responder)

    @objc func delete(_ sender: Any?) { deleteSelection() }

    func deleteSelection() {
        guard let m = model else { return }
        if let e = m.selectedEdge { m.deleteEdge(e); return }
        m.delete(m.selection)
    }

    override func selectAll(_ sender: Any?) {
        guard let m = model else { return }
        m.selection = Set(m.board.nodes.map(\.id))
        needsDisplay = true
    }

    @objc func copy(_ sender: Any?) {
        guard let m = model, let p = Clipboard.encode(m.board, ids: m.selection) else { return }
        Clipboard.write(p, calc: m.calc, to: .general)
    }

    @objc func cut(_ sender: Any?) {
        copy(sender)
        deleteSelection()
    }

    @objc func paste(_ sender: Any?) {
        guard let m = model else { return }
        let at = mouseBoard.flatMap { visibleBoardRect.contains($0) ? $0 : nil } ?? CGPoint(x: visibleBoardRect.midX - 130, y: visibleBoardRect.midY - 60)
        if let clip = Clipboard.read(.general) { m.paste(clip, at: at); return }
        if let s = NSPasteboard.general.string(forType: .string) { pasteText(s, at: at); return }
        if let img = NSImage(pasteboard: .general), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pasted-\(Int(Date().timeIntervalSince1970)).png")
            try? png.write(to: tmp)
            m.addImage(from: tmp, at: at, group: groupUnder(at, excluding: []), title: "Pasted picture")
        }
    }

    /// Text from other apps: rows from Excel become a table, a link a source, a number a value,
    /// anything else a note.
    func pasteText(_ s: String, at p: CGPoint) {
        guard let m = model else { return }
        let text = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if let table = Export.pastedTable(s) {
            m.change("Paste Table") { b in
                let id = b.uniqueNodeId(from: "table")
                var n = Node(id: id, kind: .table, title: "Pasted table", x: p.x, y: p.y)
                n.by = "you"
                n.created = Date()
                n.table = table
                b.nodes.append(n)
            }
            if let id = m.board.nodes.last?.id { m.selection = [id] }
            return
        }
        if lines.count == 1, let u = URL(string: text), let scheme = u.scheme, ["http", "https", "file"].contains(scheme) {
            let id = m.addNode(.source, at: p, title: u.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? text)
            m.updateNode(id, "Paste Link") { $0.url = text }
            return
        }
        if lines.count == 1, text.count < 40, text.hasPrefix("=") || Literal.number(text) != nil {
            m.addNode(.value, at: p, title: text.hasPrefix("=") ? "Formula" : "Value", input: text)
            return
        }
        let first = lines.first ?? text
        let title = first.count <= 90 ? first : String(first.prefix(80)) + "…"
        let body = first.count <= 90 ? lines.dropFirst().joined(separator: "\n") : text
        let id = m.addNode(.note, at: p, title: title)
        if !body.isEmpty { m.updateNode(id, "Paste") { $0.body = body } }
    }

    @objc func duplicate(_ sender: Any?) { model.map { $0.duplicate($0.selection) } }
    @objc func groupSelection(_ sender: Any?) {
        model?.groupSelection()
        if let id = model?.selection.first { beginEditing(id, part: "title") }
    }
    @objc func ungroupSelection(_ sender: Any?) {
        guard let m = model else { return }
        for id in m.selection where m.node(id)?.kind == .group { m.ungroup(id) }
    }
    @objc func removeFromGroup(_ sender: Any?) { model.map { $0.removeFromGroup($0.selection) } }
    @objc func tidyUp(_ sender: Any?) { model?.tidy() }
    @objc func tidyUpDown(_ sender: Any?) { model?.tidy(direction: .down) }
    @objc func tidyByTag(_ sender: Any?) { model?.tidy(groupBy: "tag") }
    @objc func tidySelection(_ sender: Any?) { model.map { $0.tidy(only: $0.selection) } }
    @objc func fixOverlaps(_ sender: Any?) { model?.untangle() }
    @objc func zoomIn(_ sender: Any?) { zoom(by: 1.25) }
    @objc func zoomOut(_ sender: Any?) { zoom(by: 0.8) }
    @objc func zoomToFitAction(_ sender: Any?) { zoomToFit() }
    @objc func actualSize(_ sender: Any?) {
        let c = toBoard(CGPoint(x: bounds.midX, y: bounds.midY))
        animateCamera(to: CGPoint(x: c.x - bounds.width / 2, y: c.y - bounds.height / 2), zoom: 1)
    }
    @objc func addNote(_ sender: Any?) { addNode(.note) }
    @objc func addValue(_ sender: Any?) { addNode(.value) }
    @objc func addTable(_ sender: Any?) { addNode(.table) }
    @objc func addSource(_ sender: Any?) { addNode(.source) }
    @objc func addGroup(_ sender: Any?) {
        if let m = model, m.selection.count > 1 { groupSelection(sender) } else { addNode(.group) }
    }
    @objc func togglePin(_ sender: Any?) {
        guard let m = model else { return }
        let pin = !m.selection.allSatisfy { m.node($0)?.pinned == true }
        m.change(pin ? "Pin" : "Unpin") { b in for id in m.selection { if let i = b.index(of: id) { b.nodes[i].pinned = pin ? true : nil } } }
    }
    @objc func setColor(_ sender: NSMenuItem) {
        guard let m = model else { return }
        let c = sender.representedObject as? String
        m.change("Color") { b in for id in m.selection { if let i = b.index(of: id) { b.nodes[i].color = c } } }
    }
    @objc func editTitle(_ sender: Any?) { if let id = model?.selection.first { beginEditing(id, part: "title") } }
    @objc func editText(_ sender: Any?) {
        guard let m = model, let id = m.selection.first, let n = m.node(id) else { return }
        beginEditing(id, part: n.kind == .value ? "input" : "body")
    }
    @objc func editEdgeLabel(_ sender: Any?) { if let e = model?.selectedEdge { beginEditingEdge(e) } }
    @objc func openSourceLink(_ sender: Any?) {
        guard let m = model, let id = m.selection.first, let u = m.node(id)?.url else { return }
        if let url = URL(string: u), url.scheme != nil { NSWorkspace.shared.open(url) } else { NSWorkspace.shared.open(URL(fileURLWithPath: (u as NSString).expandingTildeInPath)) }
    }
    @objc func copyReference(_ sender: Any?) {
        guard let m = model else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(m.selection.sorted().joined(separator: ", "), forType: .string)
    }

    private var contextPoint: CGPoint?
    @objc func addHere(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = NodeKind(rawValue: raw), let p = contextPoint else { return }
        addNodeHere(kind, at: p, group: kind == .group ? nil : groupUnder(p, excluding: []))
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let m = model else { return false }
        if viewing {
            // Reading only: nothing that would change the board.
            switch item.action {
            case #selector(copy(_:)), #selector(copyReference(_:)), #selector(zoomToSelection(_:)):
                return !m.selection.isEmpty
            case #selector(openSourceLink(_:)):
                return m.selection.count == 1 && m.node(m.selection.first!)?.url != nil
            case #selector(openPicture(_:)):
                return m.selection.count == 1 && m.node(m.selection.first!)?.kind == .image
            case #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(actualSize(_:)), #selector(zoomToFitAction(_:)), #selector(selectAll(_:)):
                return true
            default:
                return false
            }
        }
        switch item.action {
        case #selector(delete(_:)), #selector(cut(_:)):
            return !m.selection.isEmpty || m.selectedEdge != nil
        case #selector(copy(_:)), #selector(duplicate(_:)), #selector(tidySelection(_:)), #selector(togglePin(_:)), #selector(setColor(_:)), #selector(copyReference(_:)):
            return !m.selection.isEmpty
        case #selector(groupSelection(_:)):
            return !m.selection.isEmpty
        case #selector(ungroupSelection(_:)):
            return m.selection.contains { m.node($0)?.kind == .group }
        case #selector(removeFromGroup(_:)):
            return m.selection.contains { m.node($0)?.group != nil }
        case #selector(paste(_:)):
            return NSPasteboard.general.data(forType: Clipboard.type) != nil || NSPasteboard.general.string(forType: .string) != nil
                || NSImage.canInit(with: .general)
        case #selector(editTitle(_:)), #selector(editText(_:)):
            return m.selection.count == 1
        case #selector(editEdgeLabel(_:)):
            return m.selectedEdge != nil
        case #selector(openSourceLink(_:)):
            return m.selection.count == 1 && m.node(m.selection.first!)?.url != nil
        case #selector(tidyUp(_:)), #selector(fixOverlaps(_:)), #selector(tidyUpDown(_:)), #selector(tidyByTag(_:)):
            return !m.board.nodes.isEmpty
        default:
            return true
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let m = model else { return nil }
        let p = toBoard(point(event))
        contextPoint = p
        if viewing { return viewerMenu(m) }
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = self
            return i
        }
        if let e = m.selectedEdge, case .edge(let hid) = hit(p), hid == e {
            menu.addItem(item("Edit Label", #selector(editEdgeLabel(_:))))
            menu.addItem(item("Delete Link", #selector(delete(_:))))
            return menu
        }
        if !m.selection.isEmpty, m.selection.contains(where: { m.node($0).map { m.rect($0).contains(p) } ?? false }) {
            let one = m.selection.count == 1 ? m.node(m.selection.first!) : nil
            if let n = one {
                menu.addItem(item("Edit Title", #selector(editTitle(_:))))
                if n.kind == .value { menu.addItem(item("Edit Value", #selector(editText(_:)))) }
                if n.kind == .note || n.kind == .source { menu.addItem(item("Edit Text", #selector(editText(_:)))) }
                if n.url != nil { menu.addItem(item("Open Link", #selector(openSourceLink(_:)))) }
                menu.addItem(.separator())
            }
            let colors = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (name, title) in [(nil, "None"), ("green", "Green"), ("ice", "Ice"), ("amber", "Amber"), ("brick", "Brick"), ("violet", "Violet"), ("rose", "Rose"), ("slate", "Slate")] as [(String?, String)] {
                let i = NSMenuItem(title: title, action: #selector(setColor(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = name
                if let c = Theme.color(named: name) {
                    let img = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in c.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true }
                    i.image = img
                }
                sub.addItem(i)
            }
            colors.submenu = sub
            menu.addItem(colors)
            menu.addItem(item(m.selection.allSatisfy { m.node($0)?.pinned == true } ? "Unpin" : "Pin in Place", #selector(togglePin(_:))))
            menu.addItem(.separator())
            menu.addItem(item("Group", #selector(groupSelection(_:)), "g"))
            if m.selection.contains(where: { m.node($0)?.kind == .group }) { menu.addItem(item("Ungroup", #selector(ungroupSelection(_:)), "g", [.command, .shift])) }
            if m.selection.contains(where: { m.node($0)?.group != nil }) { menu.addItem(item("Remove from Group", #selector(removeFromGroup(_:)))) }
            menu.addItem(item("Tidy Up Selection", #selector(tidySelection(_:))))
            menu.addItem(.separator())
            menu.addItem(item("Copy Formula Name", #selector(copyReference(_:))))
            menu.addItem(item("Duplicate", #selector(duplicate(_:)), "d"))
            menu.addItem(item("Delete", #selector(delete(_:))))
            return menu
        }
        for (kind, title) in [(NodeKind.note, "New Note Here"), (.value, "New Value Here"), (.table, "New Table Here"), (.source, "New Source Here"), (.group, "New Group Here")] {
            let i = NSMenuItem(title: title, action: #selector(addHere(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = kind.rawValue
            i.image = NSImage(systemSymbolName: Theme.symbol(for: kind), accessibilityDescription: nil)
            menu.addItem(i)
        }
        menu.addItem(.separator())
        menu.addItem(item("Paste", #selector(paste(_:)), "v"))
        menu.addItem(.separator())
        menu.addItem(item("Tidy Up Board", #selector(tidyUp(_:)), "t", [.command, .shift]))
        menu.addItem(item("Fix Overlaps", #selector(fixOverlaps(_:))))
        menu.addItem(item("Zoom to Fit", #selector(zoomToFitAction(_:)), "0"))
        return menu
    }

    // MARK: Drag and drop (files, links, text)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { viewing ? [] : .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !viewing, let m = model else { return false }
        let pb = sender.draggingPasteboard
        var p = toBoard(convert(sender.draggingLocation, from: nil))
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            for u in urls {
                if u.isFileURL {
                    let ext = u.pathExtension.lowercased()
                    if CommandEngine.imageExtensions.contains(ext), m.addImage(from: u, at: p, group: groupUnder(p, excluding: [])) != nil {
                        p.y += 60
                    } else if ["csv", "tsv"].contains(ext), let text = try? String(contentsOf: u, encoding: .utf8) {
                        pasteText(text, at: p)
                        if let id = m.selection.first { m.updateNode(id, "Rename") { $0.title = u.deletingPathExtension().lastPathComponent } }
                    } else if ["txt", "md", "markdown"].contains(ext), let text = try? String(contentsOf: u, encoding: .utf8) {
                        let id = m.addNode(.note, at: p, title: u.deletingPathExtension().lastPathComponent)
                        m.updateNode(id, "Drop") { $0.body = String(text.prefix(4000)) }
                    } else {
                        let id = m.addNode(.source, at: p, title: u.lastPathComponent)
                        m.updateNode(id, "Drop") { $0.url = u.path }
                    }
                } else {
                    let id = m.addNode(.source, at: p, title: u.host ?? u.absoluteString)
                    m.updateNode(id, "Drop Link") { $0.url = u.absoluteString }
                }
                p.y += 140
            }
            return true
        }
        if let s = pb.string(forType: .string) { pasteText(s, at: p); return true }
        return false
    }
}

/// Text editing on the canvas.
final class InlineEditor: NSTextView {
    let nodeId: String
    let part: String
    let multiline: Bool
    var boardRect: CGRect = .zero
    var baseFont: NSFont = .systemFont(ofSize: 13)
    var onEnd: ((_ commit: Bool, _ advance: Bool) -> Void)?
    private var ended = false

    init(nodeId: String, part: String, multiline: Bool) {
        self.nodeId = nodeId
        self.part = part
        self.multiline = multiline
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 200, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        super.init(frame: CGRect(x: 0, y: 0, width: 200, height: 24), textContainer: container)
        isRichText = false
        allowsUndo = true
        drawsBackground = true
        backgroundColor = Theme.panel2
        textColor = Theme.silver
        insertionPointColor = Theme.green
        selectedTextAttributes = [.backgroundColor: Theme.green.withAlphaComponent(0.35)]
        isVerticallyResizable = true
        isHorizontallyResizable = false
        isAutomaticQuoteSubstitutionEnabled = part != "input"
        isAutomaticDashSubstitutionEnabled = part != "input"
        isAutomaticSpellingCorrectionEnabled = false
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.borderWidth = 1
        layer?.borderColor = Theme.green.withAlphaComponent(0.6).cgColor
        textContainer?.lineFragmentPadding = 2
    }

    required init?(coder: NSCoder) { nil }
    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        nodeId = ""
        part = ""
        multiline = false
        super.init(frame: frameRect, textContainer: container)
    }

    func fitHeight() {
        guard let lm = layoutManager, let tc = textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).height + 6
        if used > frame.height { setFrameSize(NSSize(width: frame.width, height: used)) }
    }

    override func didChangeText() {
        super.didChangeText()
        if part != "body" && string.contains("\n") {
            string = string.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            end(commit: true)
            return
        }
        fitHeight()
    }

    /// Typing has its own undo history, apart from the board's.
    private let typingUndo = UndoManager()
    override var undoManager: UndoManager? { typingUndo }

    func end(commit: Bool, advance: Bool = false) {
        guard !ended else { return }
        ended = true
        onEnd?(commit, advance)
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(insertNewline(_:)):
            if multiline && part == "body" && !NSEvent.modifierFlags.contains(.command) { super.doCommand(by: selector) } else { end(commit: true) }
        case #selector(insertNewlineIgnoringFieldEditor(_:)):
            if multiline { super.doCommand(by: #selector(insertNewline(_:))) } else { end(commit: true) }
        case #selector(cancelOperation(_:)):
            end(commit: false)
        case #selector(insertTab(_:)):
            end(commit: true, advance: true)
        default:
            super.doCommand(by: selector)
        }
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok && !ended { DispatchQueue.main.async { [weak self] in self?.end(commit: true) } }
        return ok
    }
}

extension CanvasView: NSToolbarItemValidation {
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard viewing else { return true }
        return item.action != #selector(addNote(_:)) && item.action != #selector(tidyUp(_:))
    }
}
