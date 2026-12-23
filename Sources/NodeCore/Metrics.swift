import Foundation

/// Node sizes when no real text measurement is at hand (NodeRender measures with AppKit and is
/// used by the app and the command line; this estimate keeps NodeCore usable on its own).
public enum Metrics {
    public static let noteWidth = 264.0
    public static let valueWidth = 224.0
    public static let sourceWidth = 284.0
    public static let imageWidth = 320.0
    public static let maxBodyLines = 14
    public static let maxTableRows = 12

    public static func defaultWidth(_ kind: NodeKind) -> Double {
        switch kind {
        case .note: return noteWidth
        case .value: return valueWidth
        case .source: return sourceWidth
        case .table: return 320
        case .group: return Layout.defaultGroupSize.w
        case .image: return imageWidth
        }
    }

    static func lines(_ text: String, charsPerLine: Double) -> Int {
        guard !text.isEmpty else { return 0 }
        var total = 0
        for para in text.split(separator: "\n", omittingEmptySubsequences: false) {
            total += max(1, Int((Double(para.count) / max(8, charsPerLine)).rounded(.up)))
        }
        return total
    }

    /// Column widths for a table node, in points.
    public static func tableColumnWidths(_ t: TableData, display: (Int, Int) -> String) -> [Double] {
        (0..<t.columnCount).map { c in
            var longest = Double(c < t.columns.count ? t.columns[c].count : 1)
            for r in 0..<min(t.rowCount, maxTableRows) { longest = max(longest, Double(display(r, c).count)) }
            return min(200, max(56, longest * 7.2 + 18))
        }
    }

    /// Height over width of an image node's picture (4:3 when unknown), kept within reason.
    public static func imageAspect(_ n: Node) -> Double {
        guard let w = n.imageW, let h = n.imageH, w > 0, h > 0 else { return 0.75 }
        return min(2.2, max(0.2, h / w))
    }

    public static func estimate(_ n: Node, calc: Calculator?) -> Size {
        let w = n.w ?? defaultWidth(n.kind)
        let titleLines = Double(min(3, lines(n.title.isEmpty ? " " : n.title, charsPerLine: (w - 48) / 7.6)))
        switch n.kind {
        case .group:
            return Size(n.w ?? Layout.defaultGroupSize.w, n.h ?? Layout.defaultGroupSize.h)
        case .image:
            let aspect = imageAspect(n)
            let body = n.body ?? ""
            let bodyLines = Double(min(6, lines(body, charsPerLine: (w - 28) / 6.5)))
            var h = (w * aspect).rounded() + 12 + titleLines * 18
            if bodyLines > 0 { h += 6 + bodyLines * 17 }
            if !n.tags.isEmpty { h += 26 }
            return Size(w, h + 14)
        case .note:
            let body = n.body.map { calc?.renderText($0, in: n) ?? $0 } ?? ""
            let bodyLines = Double(min(maxBodyLines, lines(body, charsPerLine: (w - 28) / 6.5)))
            var h = 16 + titleLines * 19
            if bodyLines > 0 { h += 8 + bodyLines * 17 }
            if !n.tags.isEmpty { h += 26 }
            return Size(w, max(64, h + 16))
        case .value:
            var h = 14 + titleLines * 17 + 40
            if n.isFormula { h += 20 }
            if !n.tags.isEmpty { h += 24 }
            return Size(w, h + 14)
        case .source:
            let body = n.body.map { calc?.renderText($0, in: n) ?? $0 } ?? ""
            let bodyLines = Double(min(8, lines(body, charsPerLine: (w - 28) / 6.5)))
            var h = 16 + titleLines * 19 + 20
            if bodyLines > 0 { h += 8 + bodyLines * 17 }
            if !n.tags.isEmpty { h += 26 }
            return Size(w, h + 16)
        case .table:
            let t = n.table ?? TableData()
            let widths = tableColumnWidths(t) { r, c in calc?.displayCell(n, r, c) ?? t.cell(r, c) }
            let tw = n.w ?? min(760, max(240, widths.reduce(0, +) + 24))
            let rows = Double(min(maxTableRows, t.rowCount))
            var h = 16 + titleLines * 19 + 10 + (rows + 1) * 24
            if t.rowCount > maxTableRows { h += 22 }
            return Size(tw, h + 14)
        }
    }
}
