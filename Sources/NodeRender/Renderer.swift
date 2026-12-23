import AppKit
import ImageIO
import NodeCore

/// What the canvas is doing right now, for drawing.
public struct RenderState {
    public var zoom: CGFloat = 1
    public var selection: Set<String> = []
    public var selectedEdge: String?
    public var hover: String?
    public var hoverEdge: String?
    /// Nodes whose links are drawn brighter (the selection and what it touches).
    public var related: Set<String> = []
    /// node id → 0…1: a green glow on nodes an agent just changed.
    public var pulses: [String: CGFloat] = [:]
    /// Positions that differ from the board (dragging, animating).
    public var positions: [String: CGPoint] = [:]
    /// Group sizes that differ from the board (resizing, animating).
    public var sizes: [String: CGSize] = [:]
    /// A node being edited in place: its text is not drawn.
    public var editing: String?
    public var editingPart: String?
    /// A group under the dragged nodes, that they would join.
    public var dropTarget: String?
    public var showPorts = true
    /// View mode: what stays bright. Everything else is drawn faded. Nil: nothing fades.
    public var focus: Set<String>?
    public var showGrid = true

    public init() {}
}

/// Edge geometry between two rectangles.
public struct EdgeShape {
    public var path: CGPath
    public var start: CGPoint
    public var end: CGPoint
    public var mid: CGPoint
    public var endDirection: CGVector
    public var c1: CGPoint
    public var c2: CGPoint

    public func point(at t: CGFloat) -> CGPoint { BoardRenderer.cubic(start, c1, c2, end, t) }
}

/// Draws boards: the dotted canvas, groups, links and nodes. The app's canvas and PNG export
/// both use it, so a picture of a board looks exactly like the board.
public final class BoardRenderer {
    public let looks = LookCache()
    /// Where a board's picture files are: (board id, asset name) → file.
    public var assetURL: ((String, String) -> URL?)?
    /// Pictures, downsampled for drawing, by file path.
    private var pictures: [String: CGImage] = [:]
    private var missing: Set<String> = []

    public init() {}

    /// A picture for drawing (at most 1,600 px across), loaded once.
    public func picture(_ board: String, _ name: String) -> CGImage? {
        guard let url = assetURL?(board, name) else { return nil }
        let key = url.path
        if let p = pictures[key] { return p }
        if missing.contains(key) { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 1600, kCGImageSourceShouldCacheImmediately: true]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            missing.insert(key)
            return nil
        }
        if pictures.count > 400 { pictures.removeAll() }
        pictures[key] = img
        return img
    }

    /// Forget a picture (after its file changed).
    public func forgetPictures() { pictures.removeAll(); missing.removeAll() }

    // MARK: Geometry

    public func rect(_ n: Node, _ calc: Calculator, _ state: RenderState) -> CGRect {
        let p = state.positions[n.id] ?? CGPoint(x: n.x, y: n.y)
        if n.kind == .group {
            let s = state.sizes[n.id] ?? CGSize(width: n.w ?? Layout.defaultGroupSize.w, height: n.h ?? Layout.defaultGroupSize.h)
            return CGRect(origin: p, size: s)
        }
        return CGRect(origin: p, size: looks.look(n, calc).size)
    }

    public static func edgeShape(_ a: CGRect, _ b: CGRect) -> EdgeShape {
        var p1: CGPoint, p2: CGPoint, d1: CGVector, d2: CGVector
        if b.minX >= a.maxX - 8 {
            p1 = CGPoint(x: a.maxX, y: a.midY); d1 = CGVector(dx: 1, dy: 0)
            p2 = CGPoint(x: b.minX, y: b.midY); d2 = CGVector(dx: -1, dy: 0)
        } else if b.maxX <= a.minX + 8 {
            p1 = CGPoint(x: a.minX, y: a.midY); d1 = CGVector(dx: -1, dy: 0)
            p2 = CGPoint(x: b.maxX, y: b.midY); d2 = CGVector(dx: 1, dy: 0)
        } else if b.midY >= a.midY {
            p1 = CGPoint(x: a.midX, y: a.maxY); d1 = CGVector(dx: 0, dy: 1)
            p2 = CGPoint(x: b.midX, y: b.minY); d2 = CGVector(dx: 0, dy: -1)
        } else {
            p1 = CGPoint(x: a.midX, y: a.minY); d1 = CGVector(dx: 0, dy: -1)
            p2 = CGPoint(x: b.midX, y: b.maxY); d2 = CGVector(dx: 0, dy: 1)
        }
        let dist = hypot(p2.x - p1.x, p2.y - p1.y)
        let k = max(36, min(170, dist * 0.45))
        let c1 = CGPoint(x: p1.x + d1.dx * k, y: p1.y + d1.dy * k)
        let c2 = CGPoint(x: p2.x + d2.dx * k, y: p2.y + d2.dy * k)
        let path = CGMutablePath()
        path.move(to: p1)
        path.addCurve(to: p2, control1: c1, control2: c2)
        // Point at t = 0.5 on the cubic.
        let mid = BoardRenderer.cubic(p1, c1, c2, p2, 0.5)
        return EdgeShape(path: path, start: p1, end: p2, mid: mid, endDirection: d2, c1: c1, c2: c2)
    }

    /// Distance from a point to an edge's curve (sampled).
    public static func distance(_ p: CGPoint, to s: EdgeShape) -> CGFloat {
        var best = CGFloat.greatestFiniteMagnitude
        var prev = s.start
        s.path.applyWithBlock { el in
            let e = el.pointee
            guard e.type == .addCurveToPoint else { return }
            let p0 = prev
            let c1 = e.points[0], c2 = e.points[1], p2 = e.points[2]
            for i in 1...24 {
                let q = BoardRenderer.cubic(p0, c1, c2, p2, CGFloat(i) / 24)
                best = min(best, segmentDistance(p, prev, q))
                prev = q
            }
        }
        return best
    }

    static func cubic(_ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
        let u: CGFloat = 1 - t
        let a: CGFloat = u * u * u
        let b: CGFloat = 3 * u * u * t
        let c: CGFloat = 3 * u * t * t
        let d: CGFloat = t * t * t
        let x: CGFloat = a * p0.x + b * c1.x + c * c2.x + d * p3.x
        let y: CGFloat = a * p0.y + b * c1.y + c * c2.y + d * p3.y
        return CGPoint(x: x, y: y)
    }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        guard l2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    // MARK: Drawing

    /// Draws the board into the current graphics context, which is in board coordinates
    /// (flipped, y down). `visible` is the part of the board on screen.
    public func draw(_ board: Board, calc: Calculator, visible: CGRect, state: RenderState) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if state.showGrid { drawGrid(ctx, visible: visible, zoom: state.zoom) }
        let margin: CGFloat = 400
        let view = visible.insetBy(dx: -margin, dy: -margin)
        var rects: [String: CGRect] = [:]
        for n in board.nodes { rects[n.id] = rect(n, calc, state) }

        // Groups, outermost first.
        let depth = Dictionary(board.nodes.filter { $0.kind == .group }.map { ($0.id, board.ancestors(of: $0.id).count) }, uniquingKeysWith: { a, _ in a })
        func faded(_ id: String) -> Bool { state.focus.map { !$0.contains(id) } ?? false }
        func fading(_ yes: Bool, _ alpha: CGFloat, _ draw: () -> Void) {
            guard yes else { return draw() }
            ctx.saveGState()
            ctx.setAlpha(alpha)
            draw()
            ctx.restoreGState()
        }
        for g in board.nodes.filter({ $0.kind == .group }).sorted(by: { depth[$0.id]! < depth[$1.id]! }) {
            guard let r = rects[g.id], r.intersects(view) else { continue }
            fading(faded(g.id), 0.32) { drawGroup(g, r, ctx, state, count: board.nodes.filter { $0.group == g.id }.count) }
        }

        // Links: formula links (green) and drawn links. Their labels wait until the nodes are drawn.
        var labels: [(EdgeShape, String, NSColor)] = []
        let lw = max(1.3, 0.75 / state.zoom)
        for (from, to) in calc.formulaLinks {
            guard let a = rects[from], let b = rects[to] else { continue }
            if !a.union(b).intersects(view) { continue }
            let hot = state.related.contains(from) || state.related.contains(to)
            fading(faded(from) || faded(to), 0.25) {
                drawEdge(BoardRenderer.edgeShape(a, b), ctx, color: Theme.green.withAlphaComponent(hot ? 0.95 : (state.related.isEmpty ? 0.5 : 0.22)), width: hot ? lw * 1.5 : lw, dashed: false, label: nil, zoom: state.zoom, startDot: true)
            }
        }
        var kinds: [String: NodeKind] = [:]
        for n in board.nodes { kinds[n.id] = n.kind }
        for e in board.edges {
            guard let a = rects[e.from], let b = rects[e.to] else { continue }
            if !a.union(b).intersects(view) { continue }
            let selected = state.selectedEdge == e.id
            let hot = selected || state.hoverEdge == e.id || state.related.contains(e.from) || state.related.contains(e.to)
            // Citations are many and long: quiet until one of their nodes is selected.
            let quiet = !hot && kinds[e.to] == .source && kinds[e.from] != .source
            let base = Theme.color(named: e.color) ?? Theme.link
            let color = selected ? Theme.green : (hot ? (Theme.color(named: e.color) ?? Theme.pewter)
                : base.withAlphaComponent(quiet ? 0.2 : (state.related.isEmpty ? 0.95 : 0.45)))
            let shape = BoardRenderer.edgeShape(a, b)
            let fade = faded(e.from) || faded(e.to)
            fading(fade, 0.25) {
                drawEdge(shape, ctx, color: color, width: (hot ? 1.6 : (quiet ? 1 : 1.2)) * lw, dashed: false, label: nil, zoom: state.zoom, startDot: false)
            }
            if let l = e.label, !l.isEmpty, !quiet, !fade { labels.append((shape, l, color)) }
        }

        // Nodes (not groups), drawn in order, selected ones last.
        let order = board.nodes.filter { $0.kind != .group }
        for n in order where !state.selection.contains(n.id) {
            guard let r = rects[n.id], r.intersects(view) else { continue }
            fading(faded(n.id), 0.25) { drawNode(n, r, calc, ctx, state, board: board.id) }
        }
        for n in order where state.selection.contains(n.id) {
            guard let r = rects[n.id], r.intersects(view) else { continue }
            drawNode(n, r, calc, ctx, state, board: board.id)
        }

        // Link labels, each slid along its link to a spot clear of nodes and other labels.
        guard state.zoom > 0.32, !labels.isEmpty else { return }
        let cards = board.nodes.filter { $0.kind != .group }.compactMap { rects[$0.id] }.filter { $0.intersects(view) }
        var taken: [CGRect] = []
        for (shape, text, color) in labels {
            let a = LookCache.text(text, Fonts.ui(10.5, .medium), color == Theme.link ? Theme.pewter : color, lineHeight: 14, wrap: false)
            let w = min(180, LookCache.width(a)) + 14
            func box(_ t: CGFloat) -> CGRect { let p = shape.point(at: t); return CGRect(x: p.x - w / 2, y: p.y - 10, width: w, height: 20) }
            var chosen = box(0.5)
            for t: CGFloat in [0.5, 0.42, 0.58, 0.34, 0.66, 0.26, 0.74, 0.18, 0.82] {
                let r = box(t)
                if !cards.contains(where: { $0.insetBy(dx: -2, dy: -2).intersects(r) }) && !taken.contains(where: { $0.intersects(r) }) { chosen = r; break }
            }
            taken.append(chosen)
            drawLabel(a, in: chosen, ctx)
        }
    }

    func drawLabel(_ a: NSAttributedString, in r: CGRect, _ ctx: CGContext) {
        let p = CGPath(roundedRect: r, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.addPath(p)
        ctx.setFillColor(Theme.canvas.cgColor)
        ctx.fillPath()
        ctx.addPath(p)
        ctx.setStrokeColor(Theme.edge.cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
        a.draw(with: r.insetBy(dx: 7, dy: 3), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    public func drawGrid(_ ctx: CGContext, visible: CGRect, zoom: CGFloat) {
        var step: CGFloat = 24
        while step * zoom < 11 { step *= 2 }
        let r = max(0.9, 1.05 / zoom)
        let x0 = (visible.minX / step).rounded(.down) * step, y0 = (visible.minY / step).rounded(.down) * step
        var y = y0
        var row = Int((y0 / step).rounded())
        while y <= visible.maxY + step {
            var x = x0
            var col = Int((x0 / step).rounded())
            while x <= visible.maxX + step {
                let major = row % 4 == 0 && col % 4 == 0
                ctx.setFillColor((major ? Theme.gridMajor : Theme.gridDot).cgColor)
                let rr = major ? r * 1.35 : r
                ctx.fillEllipse(in: CGRect(x: x - rr, y: y - rr, width: rr * 2, height: rr * 2))
                x += step
                col += 1
            }
            y += step
            row += 1
        }
    }

    func drawEdge(_ s: EdgeShape, _ ctx: CGContext, color: NSColor, width: CGFloat, dashed: Bool, label: String?, zoom: CGFloat, startDot: Bool) {
        ctx.saveGState()
        ctx.addPath(s.path)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        if dashed { ctx.setLineDash(phase: 0, lengths: [5 * width, 4 * width]) }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        // Arrowhead pointing into the target.
        let len = max(9, 7 / zoom * 0.9), half = len * 0.45
        let dir = CGVector(dx: -s.endDirection.dx, dy: -s.endDirection.dy)
        let tip = s.end
        let back = CGPoint(x: tip.x - dir.dx * len, y: tip.y - dir.dy * len)
        let perp = CGVector(dx: -dir.dy, dy: dir.dx)
        ctx.move(to: tip)
        ctx.addLine(to: CGPoint(x: back.x + perp.dx * half, y: back.y + perp.dy * half))
        ctx.addLine(to: CGPoint(x: back.x - perp.dx * half, y: back.y - perp.dy * half))
        ctx.closePath()
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        if startDot {
            let d = max(3.2, 2.4 / zoom)
            ctx.fillEllipse(in: CGRect(x: s.start.x - d, y: s.start.y - d, width: d * 2, height: d * 2))
        }
        ctx.restoreGState()
        if let label, !label.isEmpty, zoom > 0.32 {
            let a = LookCache.text(label, Fonts.ui(10.5, .medium), color == Theme.link ? Theme.pewter : color, lineHeight: 14, wrap: false)
            let w = min(180, LookCache.width(a)) + 14
            let r = CGRect(x: s.mid.x - w / 2, y: s.mid.y - 10, width: w, height: 20)
            let p = CGPath(roundedRect: r, cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.addPath(p)
            ctx.setFillColor(Theme.canvas.cgColor)
            ctx.fillPath()
            ctx.addPath(p)
            ctx.setStrokeColor(Theme.edge.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
            a.draw(with: r.insetBy(dx: 7, dy: 3), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    func drawGroup(_ g: Node, _ r: CGRect, _ ctx: CGContext, _ state: RenderState, count: Int) {
        let tint = Theme.color(named: g.color)
        let selected = state.selection.contains(g.id)
        let path = CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor((tint ?? NSColor.white).withAlphaComponent(tint == nil ? 0.022 : 0.055).cgColor)
        ctx.fillPath()
        // Header band
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor((tint ?? NSColor.white).withAlphaComponent(tint == nil ? 0.03 : 0.07).cgColor)
        ctx.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 46))
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        let border: NSColor
        if state.dropTarget == g.id { border = Theme.green }
        else if selected { border = Theme.green }
        else if state.hover == g.id { border = (tint ?? Theme.edgeHover).withAlphaComponent(0.85) }
        else { border = (tint ?? Theme.edge).withAlphaComponent(tint == nil ? 1 : 0.55) }
        ctx.setStrokeColor(border.cgColor)
        ctx.setLineWidth((selected || state.dropTarget == g.id ? 2 : 1.2) * max(1, 0.7 / state.zoom))
        if state.dropTarget == g.id { ctx.setLineDash(phase: 0, lengths: [8, 5]) }
        ctx.strokePath()
        ctx.restoreGState()
        if selected {
            // Resize grip
            let s: CGFloat = 10 / max(state.zoom, 0.5)
            ctx.setFillColor(Theme.green.cgColor)
            ctx.fill(CGRect(x: r.maxX - s - 4, y: r.maxY - s - 4, width: s, height: s))
        }
        guard state.editing != g.id else { return }
        let big = state.zoom < 0.6
        let size = big ? min(46, 15 * 0.6 / state.zoom) : 15
        let title = LookCache.text(g.title.isEmpty ? "Group" : g.title, Fonts.archivo(size, weight: 620, width: 112), tint ?? Theme.silver, lineHeight: size * 1.3, wrap: false)
        let countText = LookCache.text("\(count)", Fonts.ui(big ? size * 0.7 : 11, .semibold), Theme.lead, lineHeight: size * 1.3, align: .right, wrap: false)
        let tr = CGRect(x: r.minX + 18, y: r.minY + (big ? 10 : 15), width: max(10, r.width - 70), height: size * 1.3)
        title.draw(with: tr, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        countText.draw(with: CGRect(x: r.maxX - 52, y: tr.minY, width: 34, height: tr.height), options: [.usesLineFragmentOrigin])
    }

    func drawNode(_ n: Node, _ r: CGRect, _ calc: Calculator, _ ctx: CGContext, _ state: RenderState, board: String = "") {
        let l = looks.look(n, calc)
        let selected = state.selection.contains(n.id)
        let hovered = state.hover == n.id
        let tint = Theme.color(named: n.color)
        let radius: CGFloat = 12
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // Glow: selection, or an agent's recent change.
        let pulse = state.pulses[n.id] ?? 0
        ctx.saveGState()
        if selected {
            ctx.setShadow(offset: .zero, blur: 16, color: Theme.green.withAlphaComponent(0.45).cgColor)
        } else if pulse > 0.01 {
            ctx.setShadow(offset: .zero, blur: 26 * pulse, color: Theme.green.withAlphaComponent(0.85 * pulse).cgColor)
        } else {
            ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 10, color: NSColor.black.withAlphaComponent(0.38).cgColor)
        }
        ctx.addPath(path)
        ctx.setFillColor(Theme.panel.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Body: a soft top-to-bottom sheen, the colour bar, the bevel.
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [Theme.panel2.cgColor, Theme.panel.cgColor] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: r.midX, y: r.minY), end: CGPoint(x: r.midX, y: r.minY + min(r.height, 90)), options: [.drawsAfterEndLocation])
        }
        if let tint {
            ctx.setFillColor(tint.withAlphaComponent(0.07).cgColor)
            ctx.fill(r)
            ctx.setFillColor(tint.cgColor)
            ctx.fill(CGRect(x: r.minX, y: r.minY, width: 3.5, height: r.height))
        }
        if l.isError {
            ctx.setFillColor(Theme.brick.withAlphaComponent(0.06).cgColor)
            ctx.fill(r)
        }
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.06).cgColor)
        ctx.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 1))
        // The picture, filling the top of the card.
        if n.kind == .image {
            let pr = l.pictureRect.offsetBy(dx: r.minX, dy: r.minY)
            if let img = n.image.flatMap({ picture(board, $0) }) {
                ctx.saveGState()
                ctx.clip(to: pr)
                // Aspect fill, drawn upright in this flipped context.
                let iw = CGFloat(img.width), ih = CGFloat(img.height)
                let s = max(pr.width / iw, pr.height / ih)
                let dw = iw * s, dh = ih * s
                let dr = CGRect(x: pr.midX - dw / 2, y: pr.midY - dh / 2, width: dw, height: dh)
                ctx.translateBy(x: 0, y: dr.maxY + dr.minY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.interpolationQuality = .high
                ctx.draw(img, in: dr)
                ctx.restoreGState()
            } else {
                ctx.setFillColor(Theme.well.cgColor)
                ctx.fill(pr)
                drawSymbol("photo", CGRect(x: pr.midX - 14, y: pr.midY - 12, width: 28, height: 24), color: Theme.lead)
            }
            ctx.setFillColor(Theme.edge.cgColor)
            ctx.fill(CGRect(x: pr.minX, y: pr.maxY - 0.5, width: pr.width, height: 1))
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        let border = selected ? Theme.green : (hovered ? Theme.edgeHover : (l.isError ? Theme.brick.withAlphaComponent(0.6) : Theme.edge))
        ctx.setStrokeColor(border.cgColor)
        ctx.setLineWidth((selected ? 1.8 : 1) * max(1, 0.6 / state.zoom))
        ctx.strokePath()
        ctx.restoreGState()

        // Text: skipped when too small to read (a quiet stand-in instead).
        let o = r.origin
        func at(_ rr: CGRect) -> CGRect { rr.offsetBy(dx: o.x, dy: o.y) }
        let editing = state.editing == n.id
        if state.zoom < 0.28 {
            ctx.setFillColor(Theme.lead.withAlphaComponent(0.5).cgColor)
            let tr = at(l.titleRect)
            ctx.fill(CGRect(x: tr.minX, y: tr.minY + 3, width: min(tr.width, 140), height: 9))
            if l.body != nil { ctx.fill(CGRect(x: tr.minX, y: at(l.bodyRect).minY + 3, width: tr.width * 0.8, height: 6)) }
            if let v = l.value { _ = v; ctx.fill(CGRect(x: tr.minX - 20, y: at(l.valueRect).minY + 6, width: 90, height: 16)) }
            return
        }
        let opts: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        if let icon = l.icon { drawSymbol(icon, at(l.iconRect), color: n.isFormula ? Theme.green : (tint ?? Theme.lead)) }
        if !(editing && state.editingPart == "title") { l.title.draw(with: at(l.titleRect), options: opts) }
        if let d = l.domain { d.draw(with: at(l.domainRect), options: opts) }
        if let b = l.body, !(editing && state.editingPart == "body") { b.draw(with: at(l.bodyRect), options: opts) }
        if let v = l.value, !(editing && state.editingPart == "input") { v.draw(with: at(l.valueRect), options: opts) }
        if let f = l.formula, !(editing && state.editingPart == "input") { f.draw(with: at(l.formulaRect), options: opts) }
        if let p = l.problem { p.draw(with: at(l.problemRect), options: opts) }
        if !l.tags.isEmpty {
            var x = at(l.tagsRect).minX
            let y = at(l.tagsRect).minY
            for t in l.tags {
                let w = min(LookCache.width(t), 150) + 12
                if x + w > r.maxX - 10 { break }
                let pill = CGRect(x: x, y: y, width: w, height: 18)
                ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 6, cornerHeight: 6, transform: nil))
                ctx.setFillColor(Theme.well.cgColor)
                ctx.fillPath()
                t.draw(with: pill.insetBy(dx: 6, dy: 2), options: opts)
                x += w + 6
            }
        }
        if n.kind == .table { drawTable(l, at(l.tableRect), ctx) }
        if let m = l.moreRows { m.draw(with: at(l.moreRect), options: opts) }
        if l.agentMade { drawSymbol("sparkles", CGRect(x: r.maxX - 23, y: r.minY + 11, width: 12, height: 12), color: Theme.lead) }
        if n.pinned == true { drawSymbol("pin.fill", CGRect(x: r.maxX - (l.agentMade ? 38 : 22), y: r.minY + 12, width: 10, height: 11), color: Theme.lead) }

        // Ports, to drag a link from.
        if state.showPorts && (hovered || selected) && state.zoom > 0.3 {
            for p in [CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.minX, y: r.midY)] {
                let pr = CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11)
                ctx.setFillColor(Theme.canvas.cgColor)
                ctx.fillEllipse(in: pr)
                ctx.setStrokeColor(Theme.green.cgColor)
                ctx.setLineWidth(1.6)
                ctx.strokeEllipse(in: pr)
            }
        }
        if selected {
            // Width grip on the right edge.
            ctx.setFillColor(Theme.green.withAlphaComponent(0.8).cgColor)
            ctx.fill(CGRect(x: r.maxX - 3, y: r.maxY - 18, width: 2, height: 10))
        }
    }

    func drawTable(_ l: NodeLook, _ tr: CGRect, _ ctx: CGContext) {
        let path = CGPath(roundedRect: tr, cornerWidth: 7, cornerHeight: 7, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(Theme.well.withAlphaComponent(0.65).cgColor)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(Theme.panel2.cgColor)
        ctx.fill(CGRect(x: tr.minX, y: tr.minY, width: tr.width, height: LookCache.tableHeaderHeight))
        ctx.setStrokeColor(Theme.edgeSoft.cgColor)
        ctx.setLineWidth(1)
        var x = tr.minX
        for (c, w) in l.columnWidths.enumerated() {
            if c > 0 {
                ctx.move(to: CGPoint(x: x, y: tr.minY))
                ctx.addLine(to: CGPoint(x: x, y: tr.maxY))
            }
            x += w
        }
        for r in 0...l.cells.count {
            let y = tr.minY + LookCache.tableHeaderHeight + CGFloat(r) * LookCache.tableRowHeight
            if r < l.cells.count {
                ctx.move(to: CGPoint(x: tr.minX, y: y))
                ctx.addLine(to: CGPoint(x: tr.maxX, y: y))
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setStrokeColor(Theme.edge.cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
        let opts: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        x = tr.minX
        for (c, w) in l.columnWidths.enumerated() {
            if c < l.header.count {
                l.header[c].draw(with: CGRect(x: x + 8, y: tr.minY + 5, width: w - 14, height: 15), options: opts)
            }
            for (r, row) in l.cells.enumerated() where c < row.count {
                let y = tr.minY + LookCache.tableHeaderHeight + CGFloat(r) * LookCache.tableRowHeight + 4
                row[c].draw(with: CGRect(x: x + 8, y: y, width: w - 16, height: 15), options: opts)
            }
            x += w
        }
    }

    private var symbolCache: [String: NSImage] = [:]

    func drawSymbol(_ name: String, _ r: CGRect, color: NSColor) {
        let key = "\(name)|\(color.description)"
        var img = symbolCache[key]
        if img == nil {
            let cfg = NSImage.SymbolConfiguration(pointSize: r.height, weight: .semibold).applying(.init(paletteColors: [color]))
            img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            if let i = img { symbolCache[key] = i }
        }
        guard let image = img else { return }
        let s = image.size
        let scale = min(r.width / max(s.width, 1), r.height / max(s.height, 1))
        let w = s.width * scale, h = s.height * scale
        image.draw(in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Pictures

    /// The whole board as a PNG.
    public func png(_ board: Board, scale: CGFloat = 1, padding: CGFloat = 60, maxSide: CGFloat = 12_000) -> Data? {
        let calc = Calculator(board: board)
        let state = RenderState()
        let rects = board.nodes.map { rect($0, calc, state) }
        var bounds = rects.reduce(CGRect.null) { $0.union($1) }
        if bounds.isNull { bounds = CGRect(x: 0, y: 0, width: 400, height: 300) }
        bounds = bounds.insetBy(dx: -padding, dy: -padding)
        var s = scale
        if bounds.width * s > maxSide || bounds.height * s > maxSide { s = min(maxSide / bounds.width, maxSide / bounds.height) }
        let pw = Int((bounds.width * s).rounded(.up)), ph = Int((bounds.height * s).rounded(.up))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let base = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let cg = base.cgContext
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let flipped = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.current = flipped
        cg.translateBy(x: 0, y: CGFloat(ph))
        cg.scaleBy(x: 1, y: -1)
        cg.setFillColor(Theme.canvas.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
        cg.scaleBy(x: s, y: s)
        cg.translateBy(x: -bounds.minX, y: -bounds.minY)
        var st = state
        st.zoom = s
        st.showPorts = false
        draw(board, calc: calc, visible: bounds, state: st)
        cg.flush()
        return rep.representation(using: .png, properties: [:])
    }
}
