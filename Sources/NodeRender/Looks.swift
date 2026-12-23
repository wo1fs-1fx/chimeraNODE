import AppKit
import NodeCore

/// Everything measured for drawing one node: its size and where each piece of text goes
/// (rects are relative to the node's top-left corner).
public struct NodeLook {
    public var size: CGSize
    public var icon: String?
    public var iconRect: CGRect = .zero
    public var title: NSAttributedString
    public var titleRect: CGRect = .zero
    public var body: NSAttributedString?
    public var bodyRect: CGRect = .zero
    public var value: NSAttributedString?
    public var valueRect: CGRect = .zero
    public var formula: NSAttributedString?
    public var formulaRect: CGRect = .zero
    public var problem: NSAttributedString?
    public var problemRect: CGRect = .zero
    public var domain: NSAttributedString?
    public var domainRect: CGRect = .zero
    public var tags: [NSAttributedString] = []
    public var tagsRect: CGRect = .zero
    public var tableRect: CGRect = .zero
    public var columnWidths: [CGFloat] = []
    public var header: [NSAttributedString] = []
    public var cells: [[NSAttributedString]] = []
    public var numeric: [[Bool]] = []
    public var moreRows: NSAttributedString?
    public var moreRect: CGRect = .zero
    public var agentMade = false
    public var isError = false
    /// Image nodes: where the picture goes.
    public var pictureRect: CGRect = .zero
}

/// Measures nodes with AppKit text layout and remembers the results until the node changes.
public final class LookCache {
    public static let pad: CGFloat = 14
    public static let tableRowHeight: CGFloat = 22
    public static let tableHeaderHeight: CGFloat = 24
    public static let maxTableRows = Metrics.maxTableRows

    private var looks: [String: (key: String, look: NodeLook)] = [:]
    /// Same calculator and same node: the look can't have changed.
    private var fast: [String: (calc: Calculator, node: Node, look: NodeLook)] = [:]

    public init() { Fonts.register() }

    public func clear() { looks.removeAll(); fast.removeAll() }

    /// Node sizes for the layout engine.
    public func sizer(_ calc: Calculator) -> (Node) -> Size {
        { [self] n in
            if n.kind == .group { return Size(n.w ?? Layout.defaultGroupSize.w, n.h ?? Layout.defaultGroupSize.h) }
            let s = look(n, calc).size
            return Size(Double(s.width), Double(s.height))
        }
    }

    public func look(_ n: Node, _ calc: Calculator) -> NodeLook {
        if let f = fast[n.id], f.calc === calc, f.node == n { return f.look }
        let l = slowLook(n, calc)
        if fast.count > 8000 { fast.removeAll() }
        fast[n.id] = (calc, n, l)
        return l
    }

    func slowLook(_ n: Node, _ calc: Calculator) -> NodeLook {
        let display = n.kind == .value ? calc.display(n) : ""
        let body = n.body.map { calc.renderText($0, in: n) } ?? ""
        let problem = calc.problem(n).map { "\($0.code) \($0.message)" } ?? ""
        var tableKey = ""
        if n.kind == .table, let t = n.table {
            tableKey = "\(t.columns)|" + (0..<min(t.rowCount, Self.maxTableRows)).map { r in (0..<t.columnCount).map { calc.displayCell(n, r, $0) }.joined(separator: "\u{1f}") }.joined(separator: "\u{1e}") + "|\(t.rowCount)"
        }
        let key = "\(n.kind.rawValue)|\(n.title)|\(body)|\(display)|\(n.input ?? "")|\(n.w ?? -1)|\(n.h ?? -1)|\(n.tags)|\(n.color ?? "")|\(problem)|\(n.url ?? "")|\(n.by ?? "")|\(tableKey)|\(n.image ?? "")|\(n.imageW ?? 0)x\(n.imageH ?? 0)"
        if let hit = looks[n.id], hit.key == key { return hit.look }
        let l = make(n, display: display, body: body, problem: problem, calc: calc)
        if looks.count > 8000 { looks.removeAll() }
        looks[n.id] = (key, l)
        return l
    }

    // MARK: Text helpers

    static func style(_ lineHeight: CGFloat, align: NSTextAlignment = .left, wrap: Bool = true) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = lineHeight
        p.maximumLineHeight = lineHeight
        p.alignment = align
        p.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        return p
    }

    static func text(_ s: String, _ font: NSFont, _ color: NSColor, lineHeight: CGFloat, align: NSTextAlignment = .left, wrap: Bool = true) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style(lineHeight, align: align, wrap: wrap)])
    }

    /// Height of text in `width`, at most `maxLines` lines.
    static func height(_ a: NSAttributedString, width: CGFloat, lineHeight: CGFloat, maxLines: Int) -> CGFloat {
        guard a.length > 0 else { return 0 }
        let r = a.boundingRect(with: CGSize(width: max(10, width), height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let lines = max(1, Int((r.height / lineHeight).rounded(.up)))
        return CGFloat(min(lines, maxLines)) * lineHeight
    }

    static func width(_ a: NSAttributedString) -> CGFloat {
        ceil(a.boundingRect(with: CGSize(width: 100_000, height: 100), options: [.usesLineFragmentOrigin]).width)
    }

    static func domain(of url: String) -> String {
        if let u = URL(string: url), let h = u.host { return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h }
        if url.hasPrefix("/") || url.hasPrefix("~") { return (url as NSString).lastPathComponent }
        return url
    }

    // MARK: Building looks

    func make(_ n: Node, display: String, body: String, problem: String, calc: Calculator) -> NodeLook {
        let pad = Self.pad
        let agent = n.by != nil && n.by != "you" && n.by != "tidy"
        switch n.kind {
        case .group:
            let size = CGSize(width: n.w ?? Layout.defaultGroupSize.w, height: n.h ?? Layout.defaultGroupSize.h)
            var l = NodeLook(size: size, title: Self.text(n.title, Fonts.archivo(15, weight: 620, width: 112), Theme.silver, lineHeight: 20, wrap: false))
            l.titleRect = CGRect(x: 18, y: 16, width: size.width - 36, height: 20)
            l.agentMade = agent
            return l

        case .note:
            let w = CGFloat(n.w ?? Metrics.noteWidth)
            let inner = w - pad * 2
            var l = NodeLook(size: .zero, title: Self.text(n.title.isEmpty ? "Untitled" : n.title, Fonts.archivo(14.5, weight: 600, width: 100), n.title.isEmpty ? Theme.lead : Theme.silver, lineHeight: 19))
            var y: CGFloat = 13
            let th = Self.height(l.title, width: inner - (agent ? 14 : 0), lineHeight: 19, maxLines: 3)
            l.titleRect = CGRect(x: pad, y: y, width: inner - (agent ? 14 : 0), height: th)
            y += th
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let b = Self.text(body, Fonts.ui(12.5), Theme.pewter, lineHeight: 17)
                let bh = Self.height(b, width: inner, lineHeight: 17, maxLines: Metrics.maxBodyLines)
                y += 7
                l.body = b
                l.bodyRect = CGRect(x: pad, y: y, width: inner, height: bh)
                y += bh
            }
            y = addTags(&l, n.tags, y: y, inner: inner)
            l.size = CGSize(width: w, height: max(56, y + 14))
            l.agentMade = agent
            return l

        case .value:
            let isFormula = n.isFormula
            let errorText = problem.isEmpty ? nil : problem
            let valueFont = Fonts.archivo(24, weight: 560, width: 100)
            let valueColor = errorText != nil ? Theme.brick : Theme.silver
            let valueAttr = Self.text(display, valueFont, valueColor, lineHeight: 30, wrap: false)
            let natural = Self.width(valueAttr) + pad * 2 + 4
            let w = CGFloat(n.w ?? max(Metrics.valueWidth, min(380, Double(natural))))
            let inner = w - pad * 2
            var l = NodeLook(size: .zero, title: Self.text(n.title.isEmpty ? "Value" : n.title, Fonts.ui(12, .medium), Theme.pewter, lineHeight: 16))
            l.icon = Theme.symbol(for: .value, formula: isFormula)
            var y: CGFloat = 12
            l.iconRect = CGRect(x: pad, y: y + 1, width: 14, height: 14)
            let titleX = pad + 20
            let th = Self.height(l.title, width: inner - 20 - (agent ? 14 : 0), lineHeight: 16, maxLines: 2)
            l.titleRect = CGRect(x: titleX, y: y, width: inner - 20 - (agent ? 14 : 0), height: th)
            y += th + 5
            l.value = valueAttr
            l.valueRect = CGRect(x: pad, y: y, width: inner, height: 30)
            y += 30
            if isFormula, let input = n.input {
                let f = Self.text(input.trimmingCharacters(in: .whitespacesAndNewlines), Fonts.mono(11), Theme.lead, lineHeight: 15)
                let fh = Self.height(f, width: inner, lineHeight: 15, maxLines: 2)
                y += 3
                l.formula = f
                l.formulaRect = CGRect(x: pad, y: y, width: inner, height: fh)
                y += fh
            }
            if let e = errorText {
                let p = Self.text(e, Fonts.ui(11), Theme.brick, lineHeight: 15)
                let ph = Self.height(p, width: inner, lineHeight: 15, maxLines: 3)
                y += 4
                l.problem = p
                l.problemRect = CGRect(x: pad, y: y, width: inner, height: ph)
                y += ph
                l.isError = true
            }
            y = addTags(&l, n.tags, y: y, inner: inner)
            l.size = CGSize(width: w, height: y + 13)
            l.agentMade = agent
            return l

        case .source:
            let w = CGFloat(n.w ?? Metrics.sourceWidth)
            let inner = w - pad * 2
            var l = NodeLook(size: .zero, title: Self.text(n.title.isEmpty ? "Source" : n.title, Fonts.archivo(14.5, weight: 600, width: 100), Theme.silver, lineHeight: 19))
            var y: CGFloat = 12
            l.icon = "link"
            l.iconRect = CGRect(x: pad, y: y + 1, width: 12, height: 12)
            let dom = n.url.map(Self.domain) ?? "no link yet"
            l.domain = Self.text(dom, Fonts.ui(11, .semibold), n.url == nil ? Theme.lead : Theme.green, lineHeight: 15, wrap: false)
            l.domainRect = CGRect(x: pad + 17, y: y, width: inner - 17 - (agent ? 14 : 0), height: 15)
            y += 15 + 5
            let th = Self.height(l.title, width: inner, lineHeight: 19, maxLines: 3)
            l.titleRect = CGRect(x: pad, y: y, width: inner, height: th)
            y += th
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let b = Self.text(body, Fonts.ui(12.5), Theme.pewter, lineHeight: 17)
                let bh = Self.height(b, width: inner, lineHeight: 17, maxLines: 8)
                y += 6
                l.body = b
                l.bodyRect = CGRect(x: pad, y: y, width: inner, height: bh)
                y += bh
            }
            y = addTags(&l, n.tags, y: y, inner: inner)
            l.size = CGSize(width: w, height: y + 14)
            l.agentMade = agent
            return l

        case .image:
            let w = CGFloat(n.w ?? Metrics.imageWidth)
            let inner = w - pad * 2
            let aspect = CGFloat(Metrics.imageAspect(n))
            var l = NodeLook(size: .zero, title: Self.text(n.title.isEmpty ? "Image" : n.title, Fonts.archivo(13.5, weight: 600, width: 100), Theme.silver, lineHeight: 18))
            l.pictureRect = CGRect(x: 0, y: 0, width: w, height: (w * aspect).rounded())
            var y = l.pictureRect.maxY + 11
            let th = Self.height(l.title, width: inner - (agent ? 14 : 0), lineHeight: 18, maxLines: 3)
            l.titleRect = CGRect(x: pad, y: y, width: inner - (agent ? 14 : 0), height: th)
            y += th
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let b = Self.text(body, Fonts.ui(12), Theme.pewter, lineHeight: 16)
                let bh = Self.height(b, width: inner, lineHeight: 16, maxLines: 6)
                y += 5
                l.body = b
                l.bodyRect = CGRect(x: pad, y: y, width: inner, height: bh)
                y += bh
            }
            y = addTags(&l, n.tags, y: y, inner: inner)
            l.size = CGSize(width: w, height: y + 13)
            l.agentMade = agent
            return l

        case .table:
            let t = n.table ?? TableData()
            let headFont = Fonts.ui(11, .semibold), cellFont = Fonts.digits(11.5)
            let shown = min(t.rowCount, Self.maxTableRows)
            var header: [NSAttributedString] = []
            var cells: [[NSAttributedString]] = Array(repeating: [], count: shown)
            var numeric: [[Bool]] = Array(repeating: [], count: shown)
            var widths: [CGFloat] = []
            for c in 0..<t.columnCount {
                let h = Self.text(t.heading(c), headFont, Theme.pewter, lineHeight: 15, wrap: false)
                header.append(h)
                var wmax = Self.width(h)
                for r in 0..<shown {
                    let s = calc.displayCell(n, r, c)
                    let isNum: Bool
                    if case .number = calc.cell(of: n.id, r, c) { isNum = true } else { isNum = false }
                    let err = calc.cell(of: n.id, r, c).isError
                    let a = Self.text(s, cellFont, err ? Theme.brick : Theme.silver, lineHeight: 15, align: isNum ? .right : .left, wrap: false)
                    cells[r].append(a)
                    numeric[r].append(isNum)
                    wmax = max(wmax, Self.width(a))
                }
                widths.append(min(220, max(54, wmax + 18)))
            }
            let natural = widths.reduce(0, +)
            let w = CGFloat(n.w ?? min(820, max(240, Double(natural + pad * 2))))
            let inner = w - pad * 2
            if natural > 0 {
                let scale = inner / natural
                if scale < 1 || n.w != nil { widths = widths.map { $0 * scale } }
                else { widths[widths.count - 1] += inner - natural }
            }
            var l = NodeLook(size: .zero, title: Self.text(n.title.isEmpty ? "Table" : n.title, Fonts.archivo(14, weight: 600, width: 100), Theme.silver, lineHeight: 19))
            var y: CGFloat = 12
            l.icon = "tablecells"
            l.iconRect = CGRect(x: pad, y: y + 2, width: 14, height: 14)
            let th = Self.height(l.title, width: inner - 20 - (agent ? 14 : 0), lineHeight: 19, maxLines: 2)
            l.titleRect = CGRect(x: pad + 20, y: y, width: inner - 20 - (agent ? 14 : 0), height: th)
            y += th + 9
            l.columnWidths = widths
            l.header = header
            l.cells = cells
            l.numeric = numeric
            let tableH = Self.tableHeaderHeight + CGFloat(shown) * Self.tableRowHeight
            l.tableRect = CGRect(x: pad, y: y, width: inner, height: tableH)
            y += tableH
            if t.rowCount > shown {
                l.moreRows = Self.text("+ \(t.rowCount - shown) more row\(t.rowCount - shown == 1 ? "" : "s")", Fonts.ui(11), Theme.lead, lineHeight: 15)
                y += 5
                l.moreRect = CGRect(x: pad, y: y, width: inner, height: 15)
                y += 15
            }
            if !problem.isEmpty {
                let p = Self.text(problem, Fonts.ui(11), Theme.brick, lineHeight: 15)
                let ph = Self.height(p, width: inner, lineHeight: 15, maxLines: 2)
                y += 5
                l.problem = p
                l.problemRect = CGRect(x: pad, y: y, width: inner, height: ph)
                y += ph
            }
            y = addTags(&l, n.tags, y: y, inner: inner)
            l.size = CGSize(width: w, height: y + 12)
            l.agentMade = agent
            return l
        }
    }

    func addTags(_ l: inout NodeLook, _ tags: [String], y: CGFloat, inner: CGFloat) -> CGFloat {
        guard !tags.isEmpty else { return y }
        l.tags = tags.prefix(6).map { Self.text("#" + $0, Fonts.ui(10.5, .medium), Theme.pewter, lineHeight: 14, wrap: false) }
        l.tagsRect = CGRect(x: Self.pad, y: y + 9, width: inner, height: 18)
        return y + 9 + 18
    }
}
