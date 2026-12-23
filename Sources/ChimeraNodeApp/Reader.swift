import AppKit
import ImageIO
import NodeCore
import NodeRender
import SwiftUI

// MARK: - Pictures, made small off the main thread and kept

@MainActor
final class Thumbnails {
    static let shared = Thumbnails()
    private let cache = NSCache<NSString, NSImage>()

    func cached(_ url: URL, _ size: Int) -> NSImage? { cache.object(forKey: key(url, size)) }

    func load(_ url: URL, _ size: Int) async -> NSImage? {
        if let hit = cached(url, size) { return hit }
        let made: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary
            return CGImageSourceCreateThumbnailAtIndex(src, 0, options)
        }.value
        guard let cg = made else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(image, forKey: key(url, size))
        return image
    }

    private func key(_ url: URL, _ size: Int) -> NSString { "\(url.path)#\(size)" as NSString }
}

/// A board picture, loaded at a size that suits where it's shown. `fill` crops it to its frame.
struct BoardPicture: View {
    let url: URL?
    var size = 1400
    var aspect: CGFloat = 4 / 3
    var fill = false
    @State private var image: NSImage?

    var body: some View {
        Group {
            if fill {
                Rectangle().fill(Color.cnWell)
                    .overlay { if let image { Image(nsImage: image).resizable().scaledToFill() } }
                    .clipped()
            } else if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Color.cnWell).aspectRatio(aspect, contentMode: .fit)
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            image = Thumbnails.shared.cached(url, size)
            if image == nil { image = await Thumbnails.shared.load(url, size) }
        }
    }
}

func openLink(_ u: String) {
    if let url = URL(string: u), url.scheme != nil { NSWorkspace.shared.open(url) } else { NSWorkspace.shared.open(URL(fileURLWithPath: (u as NSString).expandingTildeInPath)) }
}

// MARK: - The reader: View mode's side panel

/// Reads whatever is selected on the board: a node with its pictures, numbers, links and
/// sources; a section from top to bottom; or, with nothing selected, the board's contents.
struct ReaderView: View {
    @ObservedObject var model: BoardModel
    @State private var history: [String] = []
    @State private var returning = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    content
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                        .padding(.bottom, 30)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.selection) { old, _ in
                remember(old)
                proxy.scrollTo("top", anchor: .top)
            }
        }
        .background(Color.cnGraphite)
    }

    @ViewBuilder var content: some View {
        let board = model.board
        if let eid = model.selectedEdge, let e = board.edges.first(where: { $0.id == eid }) {
            LinkReading(model: model, edge: e, open: open)
        } else if model.selection.count == 1, let id = model.selection.first, let r = Reading.of(id, in: board, calc: model.calc) {
            NodeReading(model: model, reading: r, back: history.isEmpty ? nil : goBack, open: open)
        } else if model.selection.count > 1 {
            ManyReading(model: model, open: open)
        } else {
            BoardReadingView(reading: BoardReading.of(board, calc: model.calc), back: history.isEmpty ? nil : goBack, open: open)
        }
    }

    func open(_ id: String) {
        model.selectedEdge = nil
        model.selection = [id]
        model.focus([id])
    }

    /// Back returns to what was read before.
    private func remember(_ old: Set<String>) {
        if returning { returning = false; return }
        guard old.count == 1, let id = old.first, history.last != id else { return }
        history.append(id)
        if history.count > 40 { history.removeFirst() }
    }

    private func goBack() {
        guard let id = history.popLast() else { return }
        returning = true
        if model.node(id) != nil { open(id) } else { model.selection = [] }
    }
}

// MARK: Pieces

struct ReaderSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.7)
                .foregroundColor(.cnLead)
            content
        }
        .padding(.top, 4)
    }
}

/// Text to read: inline Markdown (bold, links) works and line breaks are kept.
struct Prose: View {
    let text: String
    var size: CGFloat = 13.5
    var color: Color = .cnSilver
    var body: some View {
        Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
            .font(.system(size: size))
            .foregroundColor(color)
            .lineSpacing(3.5)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ReaderRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.cnWell.opacity(configuration.isPressed ? 1 : 0.5)))
    }
}

/// Back, and the sections it sits in.
struct ReaderTopBar: View {
    let path: [Reading.Item]
    let back: (() -> Void)?
    let open: (String) -> Void
    var body: some View {
        if back != nil || !path.isEmpty {
            HStack(spacing: 6) {
                if let back {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundColor(.cnPewter)
                    .help("Back")
                }
                ForEach(path) { g in
                    Button { open(g.id) } label: {
                        Text(g.title).font(.system(size: 11.5)).foregroundColor(.cnPewter).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    if g.id != path.last?.id {
                        Image(systemName: "chevron.right").font(.system(size: 8)).foregroundColor(.cnLead)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// Other nodes in rows; numbers show their value on the right.
struct ItemRows: View {
    let items: [Reading.Item]
    let open: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(items) { it in
                Button { open(it.id) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: Theme.symbol(for: it.kind, formula: it.isFormula))
                            .font(.system(size: 10.5))
                            .foregroundColor(it.isFormula ? .cnGreen : .cnLead)
                            .frame(width: 14)
                        Text(it.title)
                            .font(.system(size: 12.5))
                            .foregroundColor(.cnSilver)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                        Spacer(minLength: 8)
                        if let d = it.detail {
                            Text(d).font(.archivo(it.kind == .value ? 14 : 11.5, weight: it.kind == .value ? 560 : 500))
                                .foregroundColor(it.kind == .value ? .cnSilver : .cnPewter)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ReaderRowStyle())
            }
        }
    }
}

/// Linked nodes as cards: how they're linked, their title, and the start of their text.
struct LinkedRows: View {
    let items: [Reading.Item]
    let open: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items) { it in
                Button { open(it.id) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            if let l = it.label {
                                Text(it.outgoing ? "\(l) →" : "← \(l)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(.cnGreen)
                            }
                            Image(systemName: Theme.symbol(for: it.kind, formula: it.isFormula))
                                .font(.system(size: 10))
                                .foregroundColor(.cnLead)
                            Spacer(minLength: 0)
                            if let d = it.detail {
                                Text(d).font(.archivo(12.5, weight: 560)).foregroundColor(.cnPewter).lineLimit(1)
                            }
                        }
                        Text(it.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.cnSilver)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let t = it.text {
                            Text(t).font(.system(size: 12)).foregroundColor(.cnPewter).lineLimit(3).multilineTextAlignment(.leading)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ReaderRowStyle())
            }
        }
    }
}

/// Pictures in two columns, captioned; a click reads that picture.
struct PictureGrid: View {
    @ObservedObject var model: BoardModel
    let items: [Reading.Item]
    let open: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10, alignment: .top), GridItem(.flexible(), spacing: 10, alignment: .top)],
                  alignment: .leading, spacing: 12) {
            ForEach(items) { it in
                Button { open(it.id) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        BoardPicture(url: model.node(it.id).flatMap { model.assetURL($0) }, size: 640, fill: true)
                            .frame(height: 104)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.cnEdge))
                        Text(it.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.cnSilver)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(it.title)
            }
        }
    }
}

struct SourceRows: View {
    @ObservedObject var model: BoardModel
    let items: [Reading.Item]
    let open: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(items) { it in
                HStack(alignment: .top, spacing: 8) {
                    Button { open(it.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(it.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.cnSilver)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if let d = it.detail { Text(d).font(.system(size: 11)).foregroundColor(.cnGreen) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let u = model.node(it.id)?.url, !u.isEmpty {
                        Button { openLink(u) } label: { Image(systemName: "arrow.up.right.square") }
                            .buttonStyle(.borderless)
                            .foregroundColor(.cnPewter)
                            .help(u)
                    }
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 9)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.cnWell.opacity(0.5)))
            }
        }
    }
}

/// A table, read only, with formulas worked out.
struct TableReading: View {
    let calc: Calculator
    let node: Node
    var limit = 60
    var body: some View {
        let t = node.table ?? TableData()
        VStack(alignment: .leading, spacing: 5) {
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        ForEach(0..<t.columnCount, id: \.self) { c in
                            Text(t.heading(c))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.cnPewter)
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(0..<min(t.rowCount, limit), id: \.self) { r in
                        GridRow {
                            ForEach(0..<t.columnCount, id: \.self) { c in
                                Text(calc.displayCell(node, r, c))
                                    .font(.system(size: 12))
                                    .foregroundColor(.cnSilver)
                                    .frame(maxWidth: 240, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.cnWell))
            if t.rowCount > limit {
                Text("\(t.rowCount - limit) more rows").font(.system(size: 11)).foregroundColor(.cnLead)
            }
        }
    }
}

// MARK: One node

struct NodeReading: View {
    @ObservedObject var model: BoardModel
    let reading: Reading
    let back: (() -> Void)?
    let open: (String) -> Void

    var node: Node? { model.node(reading.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ReaderTopBar(path: reading.path, back: back, open: open)
            heading
            main
            if let t = reading.text { Prose(text: t, size: reading.kind == .note ? 14 : 13.5) }
            if !reading.inputs.isEmpty { ReaderSection(title: "Worked out from") { ItemRows(items: reading.inputs, open: open) } }
            if !reading.usedBy.isEmpty { ReaderSection(title: "Feeds into") { ItemRows(items: reading.usedBy, open: open) } }
            // A section also has pictures and sources of its own, further down.
            if !reading.pictures.isEmpty { ReaderSection(title: reading.kind == .group ? "Linked pictures" : "Pictures") { PictureGrid(model: model, items: reading.pictures, open: open) } }
            if !reading.related.isEmpty { ReaderSection(title: reading.kind == .source ? "Cited by" : "Linked") { LinkedRows(items: reading.related, open: open) } }
            if !reading.sources.isEmpty { ReaderSection(title: reading.kind == .group ? "Linked sources" : "Sources") { SourceRows(model: model, items: reading.sources, open: open) } }
            if reading.kind == .group { SectionContents(model: model, members: reading.members, open: open) }
            footer
        }
    }

    var kindName: String {
        if reading.formula != nil { return "Formula" }
        return reading.kind == .group ? "Section" : reading.kind.label
    }

    var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: Theme.symbol(for: reading.kind, formula: reading.formula != nil)).font(.system(size: 10.5))
                Text(kindName.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.7)
                if let c = reading.color.flatMap({ Theme.color(named: $0) }) {
                    Circle().fill(Color(nsColor: c)).frame(width: 7, height: 7)
                }
            }
            .foregroundColor(.cnLead)
            Text(reading.title)
                .font(.archivo(reading.kind == .group ? 24 : 21, weight: 640, width: 106))
                .foregroundColor(.cnSilver)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder var main: some View {
        switch reading.kind {
        case .image:
            ImageMain(model: model, node: node)
        case .value:
            ValueMain(reading: reading)
        case .table:
            if let n = node {
                TableReading(calc: model.calc, node: n)
                if let p = reading.problem { Text(p).font(.system(size: 12)).foregroundColor(.cnBrick) }
            }
        case .source:
            if let u = node?.url, !u.isEmpty { SourceLink(url: u) }
        default:
            EmptyView()
        }
    }

    var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !reading.tags.isEmpty {
                Flow {
                    ForEach(reading.tags, id: \.self) { t in
                        Text("#" + t)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.cnAmber)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.cnWell))
                    }
                }
            }
            HStack(spacing: 4) {
                if let by = reading.by { Text(by == "you" ? "Made by you" : "Made by \(by)") }
                if let c = reading.created { TimeAgo(date: c, before: "· ") }
            }
            .font(.system(size: 11))
            .foregroundColor(.cnLead)
        }
        .padding(.top, 4)
    }
}

struct ImageMain: View {
    @ObservedObject var model: BoardModel
    let node: Node?
    var body: some View {
        let url = node.flatMap { model.assetURL($0) }
        let aspect = node.flatMap { n in n.imageW.flatMap { w in n.imageH.map { h in CGFloat(w / max(h, 1)) } } } ?? 4 / 3
        VStack(alignment: .leading, spacing: 6) {
            BoardPicture(url: url, size: 1800, aspect: aspect)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.cnEdge))
                .onTapGesture { if let url { NSWorkspace.shared.open(url) } }
                .help("Click to open the full picture")
            if let w = node?.imageW, let h = node?.imageH {
                Text("\(Int(w)) × \(Int(h)) px · click to open").font(.system(size: 10.5)).foregroundColor(.cnLead)
            }
        }
    }
}

struct ValueMain: View {
    let reading: Reading
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(reading.value ?? "—")
                .font(.archivo(40, weight: 560))
                .foregroundColor(reading.problem == nil ? .cnSilver : .cnBrick)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let f = reading.formula {
                Text(f).font(.system(size: 12.5, design: .monospaced)).foregroundColor(.cnGreen).textSelection(.enabled)
            }
            if let p = reading.problem {
                Text(p).font(.system(size: 12)).foregroundColor(.cnBrick).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SourceLink: View {
    let url: String
    var body: some View {
        Button { openLink(url) } label: {
            HStack(spacing: 9) {
                Image(systemName: "globe").foregroundColor(.cnGreen)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Reading.site(url) ?? "Open").font(.system(size: 13, weight: .semibold)).foregroundColor(.cnSilver)
                    Text(url).font(.system(size: 11, design: .monospaced)).foregroundColor(.cnLead).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right.square").foregroundColor(.cnPewter)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.cnWell))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open the link")
    }
}

// MARK: A section

/// A section read top to bottom: pictures, then notes, numbers, tables, sources and what's
/// grouped inside it.
struct SectionContents: View {
    @ObservedObject var model: BoardModel
    let members: [Reading.Item]
    let open: (String) -> Void
    var body: some View {
        let pictures = members.filter { $0.kind == .image }
        let notes = members.filter { $0.kind == .note }
        let numbers = members.filter { $0.kind == .value }
        let tables = members.filter { $0.kind == .table }
        let sources = members.filter { $0.kind == .source }
        let groups = members.filter { $0.kind == .group }
        VStack(alignment: .leading, spacing: 18) {
            if members.isEmpty { Text("Nothing in this section yet.").font(.system(size: 12.5)).foregroundColor(.cnLead) }
            if !pictures.isEmpty { ReaderSection(title: "Pictures") { PictureGrid(model: model, items: pictures, open: open) } }
            if !notes.isEmpty { ReaderSection(title: notes.count == 1 ? "Note" : "Notes") { NoteBlocks(items: notes, open: open) } }
            if !numbers.isEmpty { ReaderSection(title: "Numbers") { ItemRows(items: numbers, open: open) } }
            if !tables.isEmpty { ReaderSection(title: tables.count == 1 ? "Table" : "Tables") { TableBlocks(model: model, items: tables, open: open) } }
            if !sources.isEmpty { ReaderSection(title: "Sources") { SourceRows(model: model, items: sources, open: open) } }
            if !groups.isEmpty { ReaderSection(title: "Inside") { ItemRows(items: groups, open: open) } }
        }
    }
}

struct NoteBlocks: View {
    let items: [Reading.Item]
    let open: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items) { it in
                Button { open(it.id) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(it.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.cnSilver)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let t = it.text {
                            Text(t)
                                .font(.system(size: 12.5))
                                .foregroundColor(.cnPewter)
                                .lineSpacing(2)
                                .lineLimit(8)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ReaderRowStyle())
            }
        }
    }
}

struct TableBlocks: View {
    @ObservedObject var model: BoardModel
    let items: [Reading.Item]
    let open: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(items) { it in
                VStack(alignment: .leading, spacing: 6) {
                    Button { open(it.id) } label: {
                        Text(it.title).font(.system(size: 13, weight: .semibold)).foregroundColor(.cnSilver).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    if let n = model.node(it.id) { TableReading(calc: model.calc, node: n, limit: 12) }
                }
            }
        }
    }
}

// MARK: The board, several nodes, a link

struct BoardReadingView: View {
    let reading: BoardReading
    let back: (() -> Void)?
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ReaderTopBar(path: [], back: back, open: open)
            VStack(alignment: .leading, spacing: 6) {
                Text("BOARD").font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundColor(.cnLead)
                Text(reading.title)
                    .font(.archivo(25, weight: 640, width: 106))
                    .foregroundColor(.cnSilver)
                    .fixedSize(horizontal: false, vertical: true)
                Text(stats).font(.system(size: 11.5)).foregroundColor(.cnPewter)
            }
            if let s = reading.summary { Prose(text: s, size: 14) }
            if !reading.sections.isEmpty { ReaderSection(title: "Sections") { ItemRows(items: reading.sections, open: open) } }
            if !reading.questions.isEmpty { ReaderSection(title: "Open questions") { ItemRows(items: reading.questions, open: open) } }
            if !reading.problems.isEmpty { ReaderSection(title: "Formulas that don't work out") { ItemRows(items: reading.problems, open: open) } }
            if !reading.loose.isEmpty {
                ReaderSection(title: reading.sections.isEmpty ? "On the board" : "Not in a section") { ItemRows(items: reading.loose, open: open) }
            }
            Text("Click anything on the board to read it here. ← → step through a section, ↑ goes up to it, Esc comes back here. ⌘E switches to editing.")
                .font(.system(size: 11.5))
                .foregroundColor(.cnLead)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var stats: String {
        func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        var parts = [count(reading.nodes, "node")]
        if !reading.sections.isEmpty { parts.append(count(reading.sections.count, "section")) }
        if reading.pictures > 0 { parts.append(count(reading.pictures, "picture")) }
        if reading.sources > 0 { parts.append(count(reading.sources, "source")) }
        return parts.joined(separator: " · ")
    }
}

struct ManyReading: View {
    @ObservedObject var model: BoardModel
    let open: (String) -> Void
    var body: some View {
        let items = Reading.items(model.selection, in: model.board, calc: model.calc)
        VStack(alignment: .leading, spacing: 14) {
            Text("\(items.count) SELECTED").font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundColor(.cnLead)
            LinkedRows(items: items, open: open)
        }
    }
}

struct LinkReading: View {
    @ObservedObject var model: BoardModel
    let edge: NodeCore.Edge
    let open: (String) -> Void
    var body: some View {
        let from = Reading.items([edge.from], in: model.board, calc: model.calc)
        let to = Reading.items([edge.to], in: model.board, calc: model.calc)
        VStack(alignment: .leading, spacing: 10) {
            Text("LINK").font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundColor(.cnLead)
            LinkedRows(items: from, open: open)
            HStack(spacing: 6) {
                Image(systemName: "arrow.down")
                Text(edge.label?.isEmpty == false ? edge.label! : "links to")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.cnGreen)
            .padding(.leading, 9)
            LinkedRows(items: to, open: open)
        }
    }
}
