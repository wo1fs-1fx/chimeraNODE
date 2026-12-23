import AppKit
import NodeCore
import NodeRender
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Fields that commit when you press Return or leave them

struct CommitField: View {
    var label: String = ""
    let value: String
    var prompt: String = ""
    var mono = false
    var multiline = false
    var size: CGFloat = 13
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !label.isEmpty { FieldLabel(label) }
            TextField(prompt, text: $draft, axis: multiline ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .font(mono ? .system(size: size - 0.5, design: .monospaced) : .system(size: size))
                .foregroundColor(.cnSilver)
                .lineLimit(multiline ? 1...6 : 1...1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.cnWell))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(focused ? Color.cnGreen.opacity(0.8) : Color.cnEdge))
                .focused($focused)
                .onSubmit { if draft != value { commit(draft) } }
                .onChange(of: focused) { _, f in if !f && draft != value { commit(draft) } }
        }
        .onAppear { draft = value }
        .onChange(of: value) { _, v in if !focused { draft = v } }
    }
}

struct CommitEditor: View {
    var label: String = ""
    let value: String
    var minHeight: CGFloat = 110
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !label.isEmpty { FieldLabel(label) }
            TextEditor(text: $draft)
                .font(.system(size: 12.5))
                .foregroundColor(.cnSilver)
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(minHeight: minHeight, maxHeight: 340)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.cnWell))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(focused ? Color.cnGreen.opacity(0.8) : Color.cnEdge))
                .focused($focused)
                .onChange(of: focused) { _, f in if !f && draft != value { commit(draft) } }
        }
        .onAppear { draft = value }
        .onChange(of: value) { _, v in if !focused { draft = v } }
        .onDisappear { if draft != value { commit(draft) } }
    }
}

struct FieldLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundColor(.cnLead)
    }
}

struct Swatches: View {
    let selected: String?
    let pick: (String?) -> Void
    var body: some View {
        HStack(spacing: 7) {
            Button { pick(nil) } label: {
                Circle().stroke(Color.cnLead, lineWidth: 1.2).frame(width: 18, height: 18)
                    .overlay(Image(systemName: "slash.circle").font(.system(size: 10)).foregroundColor(.cnLead))
                    .overlay(Circle().stroke(selected == nil ? Color.cnSilver : .clear, lineWidth: 2).frame(width: 23, height: 23))
            }.buttonStyle(.plain).help("No color")
            ForEach(Palette.names, id: \.self) { name in
                Button { pick(name) } label: {
                    Circle().fill(Color(nsColor: Theme.color(named: name)!)).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(selected == name ? Color.cnSilver : .clear, lineWidth: 2).frame(width: 23, height: 23))
                }.buttonStyle(.plain).help(name.capitalized)
            }
        }
    }
}

struct Titled<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(title)
            content
        }
    }
}

struct Chip: View {
    let text: String
    var color: Color = .cnPewter
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(color)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 230, alignment: .leading)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.cnWell))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.cnEdge))
        }
        .buttonStyle(.plain)
    }
}

/// A wrapping row of chips.
struct Flow: SwiftUI.Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x > 0 && x + d.width > w { x = 0; y += rowH + spacing; rowH = 0 }
            x += d.width + spacing
            rowH = max(rowH, d.height)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + d.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(d))
            x += d.width + spacing
            rowH = max(rowH, d.height)
        }
    }
}

// MARK: - The inspector

struct InspectorRoot: View {
    @ObservedObject var app: AppModel
    var body: some View {
        Group {
            if let m = app.current {
                if app.viewing {
                    ReaderView(model: m).id("reader-" + m.id)
                } else {
                    InspectorView(model: m, app: app)
                }
            } else {
                Text("No board open").foregroundColor(.cnLead).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.cnGraphite)
    }
}

struct InspectorView: View {
    @ObservedObject var model: BoardModel
    @ObservedObject var app: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let eid = model.selectedEdge, let e = model.board.edges.first(where: { $0.id == eid }) {
                    EdgeInspector(model: model, edge: e).id("edge-" + e.id)
                } else if model.selection.count == 1, let id = model.selection.first, let n = model.node(id) {
                    NodeInspector(model: model, node: n).id("node-" + n.id)
                } else if model.selection.count > 1 {
                    MultiInspector(model: model)
                } else {
                    BoardInspector(model: model, app: app).id("board-" + model.id)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Node

struct NodeInspector: View {
    @ObservedObject var model: BoardModel
    let node: Node
    @State private var idProblem: String?

    var calc: Calculator { model.calc }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            CommitField(label: "Title", value: node.title, prompt: node.kind.label, multiline: true, size: 14) { t in
                model.updateNode(node.id, "Rename") { $0.title = t.replacingOccurrences(of: "\n", with: " ") }
            }
            if node.kind == .value { valueSection }
            if node.kind == .source {
                VStack(alignment: .leading, spacing: 4) {
                    FieldLabel("Link")
                    HStack(spacing: 6) {
                        CommitField(value: node.url ?? "", prompt: "https://… or a file path", mono: true, size: 12) { u in
                            model.updateNode(node.id, "Edit Link") { $0.url = u.trimmingCharacters(in: .whitespaces).isEmpty ? nil : u.trimmingCharacters(in: .whitespaces) }
                        }
                        Button {
                            if let u = node.url { if let url = URL(string: u), url.scheme != nil { NSWorkspace.shared.open(url) } else { NSWorkspace.shared.open(URL(fileURLWithPath: (u as NSString).expandingTildeInPath)) } }
                        } label: { Image(systemName: "arrow.up.right.square") }
                        .buttonStyle(.borderless)
                        .disabled(node.url == nil)
                        .help("Open")
                    }
                }
            }
            if node.kind == .table { TableEditor(model: model, node: node) }
            if node.kind == .image { ImagePanel(model: model, node: node) }
            if node.kind != .table {
                CommitEditor(label: node.kind == .note ? "Text" : (node.kind == .group ? "Description" : (node.kind == .image ? "Caption text" : "Notes")), value: node.body ?? "",
                             minHeight: node.kind == .note ? 130 : 70) { b in
                    model.updateNode(node.id, "Edit Text") { $0.body = b.isEmpty ? nil : b }
                }
                if (node.body ?? "").contains("{{") {
                    Text("Shows as: " + calc.renderText(node.body ?? "", in: node))
                        .font(.system(size: 11.5)).foregroundColor(.cnPewter)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            CommitField(label: "Tags", value: node.tags.joined(separator: ", "), prompt: "question, risk, todo", size: 12.5) { t in
                model.updateNode(node.id, "Edit Tags") { n in
                    n.tags = t.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces)) }.filter { !$0.isEmpty }
                }
            }
            Titled(title: "Color") {
                Swatches(selected: node.color) { c in model.updateNode(node.id, "Color") { $0.color = c } }
            }
            placementSection
            linksSection
            formulaNameSection
            footer
        }
    }

    var header: some View {
        HStack(spacing: 8) {
            Image(systemName: Theme.symbol(for: node.kind, formula: node.isFormula))
                .foregroundColor(node.isFormula ? .cnGreen : .cnPewter)
            Menu {
                ForEach(NodeKind.allCases, id: \.self) { k in
                    Button(k.label) {
                        model.updateNode(node.id, "Change Kind") { n in
                            n.kind = k
                            if k == .table && n.table == nil { n.table = TableData() }
                            if k == .group { n.w = n.w ?? 420; n.h = n.h ?? 260 }
                        }
                    }
                }
            } label: {
                Text(node.isFormula ? "Formula" : node.kind.label)
                    .font(.archivo(16, weight: 620, width: 112))
                    .foregroundColor(.cnSilver)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Spacer()
            if let by = node.by {
                Text(by == "you" ? "by you" : "by \(by)")
                    .font(.system(size: 11))
                    .foregroundColor(by == "you" ? .cnLead : .cnGreen)
            }
        }
    }

    var valueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            CommitField(label: "Value or formula", value: node.input ?? "", prompt: "42   $1.2M   12%   =revenue - costs", mono: true, size: 13.5) { i in
                model.updateNode(node.id, "Edit Value") { $0.input = i }
            }
            let shown = calc.display(node)
            let v = calc.value(of: node.id)
            HStack(alignment: .firstTextBaseline) {
                Text(shown)
                    .font(.archivo(26, weight: 560))
                    .foregroundColor(v.isError ? .cnBrick : .cnSilver)
                    .textSelection(.enabled)
                    .lineLimit(2)
                Spacer()
            }
            if let e = v.error {
                Text(e.message).font(.system(size: 12)).foregroundColor(.cnBrick).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Picker("", selection: Binding(get: { ValueFormat.parse(node.format) ?? .auto }, set: { f in
                    model.updateNode(node.id, "Format") { $0.format = f == .auto ? nil : f.rawValue }
                })) {
                    ForEach(ValueFormat.allCases, id: \.self) { f in Text(f.label).tag(f) }
                }
                .labelsHidden()
                .frame(maxWidth: 150)
                Stepper(value: Binding(get: { node.decimals ?? -1 }, set: { d in
                    model.updateNode(node.id, "Decimals") { $0.decimals = d < 0 ? nil : min(d, 10) }
                }), in: -1...10) {
                    Text(node.decimals.map { "\($0) dp" } ?? "auto dp").font(.system(size: 11.5)).foregroundColor(.cnPewter)
                }
                CommitField(value: node.unit ?? "", prompt: "unit", size: 12) { u in
                    model.updateNode(node.id, "Unit") { $0.unit = u.trimmingCharacters(in: .whitespaces).isEmpty ? nil : u.trimmingCharacters(in: .whitespaces) }
                }
                .frame(width: 64)
            }
            let reads = calc.references[node.id] ?? []
            if !reads.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    FieldLabel("Uses")
                    Flow { ForEach(reads, id: \.self) { r in Chip(text: r, color: .cnGreen) { model.selection = [r]; model.focus([r]) } } }
                }
            }
            if let unknown = calc.unknownNames[node.id], !unknown.isEmpty {
                Text("Unknown: " + unknown.joined(separator: ", ")).font(.system(size: 11.5)).foregroundColor(.cnAmber)
            }
        }
    }

    var placementSection: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                FieldLabel("Group")
                Picker("", selection: Binding(get: { node.group ?? "" }, set: { g in
                    model.change("Move to Group") { b in
                        guard let i = b.index(of: node.id) else { return }
                        b.nodes[i].group = g.isEmpty ? nil : g
                        if !g.isEmpty, let gi = b.index(of: g) {
                            let gr = NodeCore.Layout.rect(of: b.nodes[gi], model.sizer)
                            if !gr.contains(NodeCore.Layout.rect(of: b.nodes[i], model.sizer).center) {
                                b.nodes[i].x = gr.x + NodeCore.Layout.padLeft
                                b.nodes[i].y = gr.maxY
                            }
                            NodeCore.Layout.fitGroups(&b, size: model.sizer)
                        }
                    }
                })) {
                    Text("None").tag("")
                    ForEach(model.board.nodes.filter { $0.kind == .group && $0.id != node.id && !model.board.ancestors(of: $0.id).contains(node.id) }, id: \.id) { g in
                        Text(g.title.isEmpty ? g.id : g.title).tag(g.id)
                    }
                }
                .labelsHidden()
            }
            Toggle("Pinned", isOn: Binding(get: { node.pinned == true }, set: { p in model.updateNode(node.id, p ? "Pin" : "Unpin") { $0.pinned = p ? true : nil } }))
                .toggleStyle(.checkbox)
                .help("Tidy Up leaves pinned nodes where they are.")
                .padding(.top, 14)
        }
    }

    var linksSection: some View {
        let out = model.board.edges.filter { $0.from == node.id }
        let inc = model.board.edges.filter { $0.to == node.id }
        let readBy = model.board.nodes.filter { (calc.references[$0.id] ?? []).contains(node.id) }.map(\.id)
        return Group {
            if !out.isEmpty || !inc.isEmpty || !readBy.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel("Links")
                    ForEach(out, id: \.id) { e in linkRow(e, outgoing: true) }
                    ForEach(inc, id: \.id) { e in linkRow(e, outgoing: false) }
                    if !readBy.isEmpty {
                        Text("Used in the formulas of").font(.system(size: 11.5)).foregroundColor(.cnLead).padding(.top, 2)
                        Flow { ForEach(readBy, id: \.self) { r in Chip(text: r, color: .cnGreen) { model.selection = [r]; model.focus([r]) } } }
                    }
                }
            }
        }
    }

    func linkRow(_ e: NodeCore.Edge, outgoing: Bool) -> some View {
        let other = model.node(outgoing ? e.to : e.from)
        return HStack(spacing: 6) {
            Image(systemName: outgoing ? "arrow.right" : "arrow.left").font(.system(size: 10)).foregroundColor(.cnLead)
            Button { if let o = other { model.selection = [o.id]; model.focus([o.id]) } } label: {
                Text(other?.title.isEmpty == false ? other!.title : (other?.id ?? "?")).lineLimit(1).font(.system(size: 12)).foregroundColor(.cnSilver)
            }.buttonStyle(.plain)
            if let l = e.label { Text(l).font(.system(size: 11)).foregroundColor(.cnPewter) }
            Spacer()
            Button { model.deleteEdge(e.id) } label: { Image(systemName: "xmark").font(.system(size: 9)) }
                .buttonStyle(.borderless).foregroundColor(.cnLead).help("Remove link")
        }
    }

    var formulaNameSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            CommitField(label: "Name in formulas", value: node.id, mono: true, size: 12) { new in
                idProblem = model.renameId(node.id, to: new)
            }
            Text(idProblem ?? "Other formulas use this name, like  =\(node.id) * 2. Renaming updates them.")
                .font(.system(size: 11)).foregroundColor(idProblem == nil ? .cnLead : .cnBrick)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var footer: some View {
        HStack {
            if let c = node.created { TimeAgo(date: c, before: "Made ").font(.system(size: 11)).foregroundColor(.cnLead) }
            Spacer()
            Button(role: .destructive) { model.delete([node.id]) } label: { Label("Delete", systemImage: "trash") }
                .buttonStyle(.borderless)
                .foregroundColor(.cnBrick)
        }
        .padding(.top, 4)
    }
}

// MARK: Image

struct ImagePanel: View {
    @ObservedObject var model: BoardModel
    let node: Node
    @State private var picture: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel("Picture")
            if let p = picture {
                Image(nsImage: p)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cnEdge))
                    .onTapGesture(count: 2) { open() }
                    .help("Double-click to open it")
            } else {
                Text(node.image == nil ? "No picture yet." : "The picture file is missing: \(node.image!)")
                    .font(.system(size: 12)).foregroundColor(.cnAmber)
            }
            HStack(spacing: 8) {
                if let w = node.imageW, let h = node.imageH {
                    Text("\(Int(w)) × \(Int(h)) px").font(.system(size: 11, design: .monospaced)).foregroundColor(.cnLead)
                }
                Spacer()
                Button("Open") { open() }.disabled(picture == nil)
                Button("Show in Finder") { if let u = model.assetURL(node) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }.disabled(picture == nil)
                Button("Replace…") {
                    let p = NSOpenPanel()
                    p.allowedContentTypes = [.image]
                    if p.runModal() == .OK, let u = p.url { model.replaceImage(node.id, with: u) }
                }
            }
            .controlSize(.small)
        }
        .onAppear(perform: load)
        .onChange(of: node.image) { _, _ in load() }
    }

    func load() {
        guard let u = model.assetURL(node), let src = CGImageSourceCreateWithURL(u as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary) else { picture = nil; return }
        picture = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
    }

    func open() { if let u = model.assetURL(node) { NSWorkspace.shared.open(u) } }
}

// MARK: Table

struct TableEditor: View {
    @ObservedObject var model: BoardModel
    let node: Node
    static let maxRows = 150

    var body: some View {
        let t = node.table ?? TableData()
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel("Cells  (row 1 is under the header · =B1*C1 works)")
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 3, verticalSpacing: 3) {
                    GridRow {
                        Text("").frame(width: 22)
                        ForEach(0..<t.columnCount, id: \.self) { c in
                            VStack(spacing: 2) {
                                Text(TableData.columnName(c)).font(.system(size: 9.5, weight: .semibold)).foregroundColor(.cnLead)
                                CommitField(value: c < t.columns.count ? t.columns[c] : "", prompt: "Header", size: 11.5) { h in
                                    model.updateNode(node.id, "Rename Column") { n in
                                        guard var tt = n.table else { return }
                                        tt.normalize()
                                        if c < tt.columns.count { tt.columns[c] = h }
                                        n.table = tt
                                    }
                                }
                                .frame(width: 96)
                            }
                        }
                    }
                    ForEach(0..<min(t.rowCount, Self.maxRows), id: \.self) { r in
                        GridRow {
                            Text("\(r + 1)").font(.system(size: 10, design: .monospaced)).foregroundColor(.cnLead).frame(width: 22)
                            ForEach(0..<t.columnCount, id: \.self) { c in
                                let raw = t.cell(r, c)
                                CommitField(value: raw, mono: raw.hasPrefix("="), size: 11.5) { v in
                                    model.updateNode(node.id, "Edit Cell") { n in n.table?.setCell(r, c, v) }
                                }
                                .frame(width: 96)
                                .help(raw.hasPrefix("=") ? "= \(model.calc.displayCell(node, r, c))" : raw)
                            }
                        }
                    }
                }
                .padding(.bottom, 4)
            }
            if t.rowCount > Self.maxRows {
                Text("Showing \(Self.maxRows) of \(t.rowCount) rows. Export as CSV to see them all.").font(.system(size: 11)).foregroundColor(.cnLead)
            }
            HStack(spacing: 6) {
                Button { model.updateNode(node.id, "Add Row") { n in
                    let count = n.table?.columnCount ?? 1
                    n.table?.rows.append(Array(repeating: "", count: count))
                } } label: { Label("Row", systemImage: "plus") }
                Button { model.updateNode(node.id, "Add Column") { n in
                    guard var tt = n.table else { return }
                    tt.normalize()
                    tt.columns.append(TableData.columnName(tt.columns.count))
                    tt.normalize()
                    n.table = tt
                } } label: { Label("Column", systemImage: "plus") }
                Menu {
                    Button("Remove Last Row") { model.updateNode(node.id, "Remove Row") { n in if (n.table?.rows.count ?? 0) > 1 { n.table?.rows.removeLast() } } }
                    Button("Remove Last Column") { model.updateNode(node.id, "Remove Column") { n in
                        guard var tt = n.table, tt.columnCount > 1 else { return }
                        tt.normalize()
                        tt.columns.removeLast()
                        for i in tt.rows.indices where !tt.rows[i].isEmpty { tt.rows[i].removeLast() }
                        n.table = tt
                    } }
                    Divider()
                    Button("Copy as Tab-Separated Text") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Export.csv(node, calc: model.calc, separator: "\t"), forType: .string)
                    }
                    Button("Export CSV…") { exportCSV() }
                    Button("Replace from CSV…") { importCSV() }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .controlSize(.small)
        }
    }

    func exportCSV() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.commaSeparatedText]
        p.nameFieldStringValue = (node.title.isEmpty ? node.id : node.title) + ".csv"
        if p.runModal() == .OK, let url = p.url { try? Data(Export.csv(node, calc: model.calc).utf8).write(to: url) }
    }

    func importCSV() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        guard p.runModal() == .OK, let url = p.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let rows = Export.parseCSV(text)
        guard let header = rows.first else { return }
        model.updateNode(node.id, "Import CSV") { n in
            var t = TableData(columns: header, rows: Array(rows.dropFirst()))
            t.normalize()
            n.table = t
        }
    }
}

// MARK: Several nodes

struct MultiInspector: View {
    @ObservedObject var model: BoardModel
    @State private var tag = ""

    var body: some View {
        let ids = model.selection
        VStack(alignment: .leading, spacing: 16) {
            Text("\(ids.count) selected").font(.archivo(16, weight: 620, width: 112)).foregroundColor(.cnSilver)
            let kinds = Dictionary(grouping: ids.compactMap { model.node($0)?.kind }, by: { $0 }).map { "\($0.value.count) \($0.key.rawValue)\($0.value.count == 1 ? "" : "s")" }.sorted()
            Text(kinds.joined(separator: " · ")).font(.system(size: 12)).foregroundColor(.cnPewter)
            HStack(spacing: 8) {
                Button { model.groupSelection() } label: { Label("Group", systemImage: "square.dashed") }
                Button { model.tidy(only: ids) } label: { Label("Tidy Up", systemImage: "wand.and.stars") }
            }
            Titled(title: "Color") {
                Swatches(selected: nil) { c in model.change("Color") { b in for id in ids { if let i = b.index(of: id) { b.nodes[i].color = c } } } }
            }
            CommitField(label: "Add tag", value: tag, prompt: "question") { t in
                let clean = t.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
                guard !clean.isEmpty else { return }
                model.change("Tag") { b in for id in ids { if let i = b.index(of: id), !b.nodes[i].tags.contains(clean) { b.nodes[i].tags.append(clean) } } }
                tag = ""
            }
            Button(role: .destructive) { model.delete(ids) } label: { Label("Delete \(ids.count)", systemImage: "trash") }
                .buttonStyle(.borderless)
                .foregroundColor(.cnBrick)
        }
    }
}

// MARK: Link

struct EdgeInspector: View {
    @ObservedObject var model: BoardModel
    let edge: NodeCore.Edge

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Link").font(.archivo(16, weight: 620, width: 112)).foregroundColor(.cnSilver)
            HStack(spacing: 6) {
                end(edge.from)
                Image(systemName: "arrow.right").foregroundColor(.cnLead)
                end(edge.to)
            }
            CommitField(label: "Label", value: edge.label ?? "", prompt: "supports, cites, contradicts…") { l in model.setEdgeLabel(edge.id, l) }
            Flow {
                ForEach(["supports", "contradicts", "cites", "causes", "leads to", "part of", "example of", "answers"], id: \.self) { l in
                    Chip(text: l) { model.setEdgeLabel(edge.id, l) }
                }
            }
            Titled(title: "Color") {
                Swatches(selected: edge.color) { c in
                    model.change("Link Color") { b in if let i = b.edges.firstIndex(where: { $0.id == edge.id }) { b.edges[i].color = c } }
                }
            }
            HStack {
                Button { model.change("Reverse Link") { b in
                    if let i = b.edges.firstIndex(where: { $0.id == edge.id }) { let f = b.edges[i].from; b.edges[i].from = b.edges[i].to; b.edges[i].to = f }
                } } label: { Label("Reverse", systemImage: "arrow.left.arrow.right") }
                Spacer()
                Button(role: .destructive) { model.deleteEdge(edge.id) } label: { Label("Delete", systemImage: "trash") }
                    .buttonStyle(.borderless).foregroundColor(.cnBrick)
            }
        }
    }

    func end(_ id: String) -> some View {
        Button { model.selection = [id]; model.focus([id]) } label: {
            Text(model.node(id).map { $0.title.isEmpty ? $0.id : $0.title } ?? id)
                .lineLimit(2).font(.system(size: 12.5, weight: .medium)).foregroundColor(.cnSilver)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.cnWell))
        }.buttonStyle(.plain)
    }
}

// MARK: Board

struct Problem {
    let node: Node
    let error: FormulaError
}

struct BoardInspector: View {
    @ObservedObject var model: BoardModel
    @ObservedObject var app: AppModel

    var body: some View {
        let b = model.board
        let problems = b.nodes.compactMap { n in model.calc.problem(n).map { Problem(node: n, error: $0) } }
        VStack(alignment: .leading, spacing: 16) {
            Text("Board").font(.archivo(16, weight: 620, width: 112)).foregroundColor(.cnSilver)
            CommitField(label: "Title", value: b.title, size: 14) { t in model.renameBoard(t, summary: b.summary); app.reloadList() }
            CommitEditor(label: "Summary", value: b.summary ?? "", minHeight: 60) { s in model.renameBoard(b.title, summary: s.isEmpty ? nil : s) }
            HStack(spacing: 14) {
                stat("\(b.nodes.filter { $0.kind != .group }.count)", "nodes")
                stat("\(b.edges.count)", "links")
                stat("\(b.nodes.filter(\.isFormula).count)", "formulas")
                stat("\(b.nodes.filter { $0.kind == .group }.count)", "groups")
            }
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel("Formula problems")
                    ForEach(problems, id: \.node.id) { p in
                        Button { model.selection = [p.node.id]; model.focus([p.node.id]) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(p.node.title.isEmpty ? p.node.id : p.node.title)  \(p.error.code)").font(.system(size: 12, weight: .medium)).foregroundColor(.cnBrick)
                                Text(p.error.message).font(.system(size: 11)).foregroundColor(.cnPewter).lineLimit(2)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("Activity")
                if b.activity.isEmpty { Text("Nothing yet.").font(.system(size: 12)).foregroundColor(.cnLead) }
                ForEach(Array(b.activity.suffix(40).reversed().enumerated()), id: \.offset) { pair in
                    let a = pair.element
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(a.who).font(.system(size: 11.5, weight: .semibold)).foregroundColor(a.who == "you" ? .cnPewter : .cnGreen)
                            TimeAgo(date: a.at).font(.system(size: 10.5)).foregroundColor(.cnLead)
                        }
                        Text(a.text).font(.system(size: 12)).foregroundColor(.cnSilver).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("Board id: \(b.id)").font(.system(size: 11, design: .monospaced)).foregroundColor(.cnLead).textSelection(.enabled)
        }
    }

    func stat(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(n).font(.archivo(20, weight: 560)).foregroundColor(.cnSilver)
            Text(label).font(.system(size: 10.5)).foregroundColor(.cnLead)
        }
    }
}
