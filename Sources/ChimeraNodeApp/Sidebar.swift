import AppKit
import NodeCore
import NodeRender
import SwiftUI

extension Color {
    static let cnGreen = Color(nsColor: Theme.green)
    static let cnSilver = Color(nsColor: Theme.silver)
    static let cnPewter = Color(nsColor: Theme.pewter)
    static let cnLead = Color(nsColor: Theme.lead)
    static let cnWell = Color(nsColor: Theme.well)
    static let cnPanel = Color(nsColor: Theme.panel)
    static let cnEdge = Color(nsColor: Theme.edge)
    static let cnGraphite = Color(nsColor: Theme.graphite)
    static let cnBrick = Color(nsColor: Theme.brick)
    static let cnAmber = Color(nsColor: Theme.amber)
}

extension Font {
    static func archivo(_ size: CGFloat, weight: CGFloat = 600, width: CGFloat = 100) -> Font {
        Font(Fonts.archivo(size, weight: weight, width: width) as CTFont)
    }
}

func relativeTime(_ d: Date) -> String {
    let s = Date().timeIntervalSince(d)
    if s < 45 { return "just now" }
    if s < 3600 { return "\(Int(s / 60))m ago" }
    if s < 86_400 { return "\(Int(s / 3600))h ago" }
    if s < 7 * 86_400 { return "\(Int(s / 86_400))d ago" }
    let f = DateFormatter()
    f.dateStyle = .medium
    return f.string(from: d)
}

/// "5m ago", kept current while it's on screen.
struct TimeAgo: View {
    let date: Date
    var before = ""
    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { _ in Text(before + relativeTime(date)) }
    }
}

/// The board list.
struct SidebarView: View {
    @ObservedObject var app: AppModel
    @State private var filter = ""
    @State private var renameId: String?
    @State private var renameText = ""
    @State private var trashId: String?

    var filtered: [BoardInfo] {
        let f = filter.lowercased().trimmingCharacters(in: .whitespaces)
        return f.isEmpty ? app.boards : app.boards.filter { $0.title.lowercased().contains(f) || $0.id.contains(f) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 22, height: 22)
                Text("chimeraNODE")
                    .font(.archivo(14, weight: 620, width: 120))
                    .foregroundColor(.cnSilver)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.cnLead)
                TextField("Filter boards", text: $filter)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.cnWell))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.cnEdge))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            List(selection: Binding(get: { app.current?.id }, set: { if let id = $0 { app.open(id) } })) {
                Section {
                    ForEach(filtered, id: \.id) { b in
                        BoardRow(info: b, touched: app.agentTouched[b.id])
                            .tag(b.id)
                            .contextMenu {
                                Button("Rename…") { renameText = b.title; renameId = b.id }
                                Button("Duplicate") { app.duplicateBoard(b.id) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.store.url(for: b.id)]) }
                                Button("Copy Board ID") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(b.id, forType: .string)
                                }
                                Divider()
                                Button("Move to Trash…", role: .destructive) { trashId = b.id }
                            }
                    }
                } header: {
                    Text("Boards").font(.system(size: 11, weight: .semibold)).foregroundColor(.cnLead)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            AgentStatusView(app: app)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

            Button {
                NSApp.sendAction(#selector(AppDelegate.newBoard(_:)), to: nil, from: nil)
            } label: {
                Label("New Board", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .alert("Rename Board", isPresented: Binding(get: { renameId != nil }, set: { if !$0 { renameId = nil } })) {
            TextField("Title", text: $renameText)
            Button("Rename") { if let id = renameId { app.renameBoard(id, to: renameText) }; renameId = nil }
            Button("Cancel", role: .cancel) { renameId = nil }
        }
        .alert("Move this board to the trash?", isPresented: Binding(get: { trashId != nil }, set: { if !$0 { trashId = nil } })) {
            Button("Move to Trash", role: .destructive) { if let id = trashId { app.trash(id) }; trashId = nil }
            Button("Cancel", role: .cancel) { trashId = nil }
        } message: {
            Text("It goes to the Boards/.trash folder, where you can still get it back.")
        }
    }
}

struct BoardRow: View {
    let info: BoardInfo
    /// When an agent last changed it.
    let touched: Date?

    var body: some View {
        // Redrawn as time passes: the times, and the green that shows an agent is at work.
        TimelineView(.periodic(from: .now, by: 20)) { _ in row(agentActive: touched.map { Date().timeIntervalSince($0) < 120 } ?? false) }
    }

    func row(agentActive: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundColor(agentActive ? .cnGreen : .cnLead)
                .font(.system(size: 12))
                .frame(width: 16)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.cnSilver)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    Text("\(info.nodeCount) nodes")
                    Text("·")
                    Text(relativeTime(info.updated))
                    if agentActive, let who = info.lastActor, who != "chimeraNODE" {
                        Text("·")
                        Text(who).foregroundColor(.cnGreen)
                    }
                }
                .font(.system(size: 11))
                .foregroundColor(.cnLead)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}

/// The agent connection, at the bottom of the sidebar.
struct AgentStatusView: View {
    @ObservedObject var app: AppModel
    @State private var tick = Date()
    let timer = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(app.agentPort > 0 ? Color.cnGreen : Color.cnBrick)
                    .frame(width: 7, height: 7)
                    .shadow(color: app.agentPort > 0 ? .cnGreen : .clear, radius: 3)
                Text(app.agentPort > 0 ? "Agent API on" : "Agent API off")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.cnPewter)
                Spacer()
                Menu {
                    Button("Copy Command-Line Setup") { NSApp.sendAction(#selector(AppDelegate.copyCLISetup(_:)), to: nil, from: nil) }
                    Button("Copy MCP Setup") { NSApp.sendAction(#selector(AppDelegate.copyMCPSetup(_:)), to: nil, from: nil) }
                    Button("Install Command-Line Tool…") { NSApp.sendAction(#selector(AppDelegate.installCommandLineTool(_:)), to: nil, from: nil) }
                    Divider()
                    Button("Agent Guide") { NSApp.sendAction(#selector(AppDelegate.showAgentGuide(_:)), to: nil, from: nil) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            if app.agentPort > 0 {
                Text("127.0.0.1:\(String(app.agentPort))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.cnLead)
            } else if let e = app.agentError {
                Text(e).font(.system(size: 10.5)).foregroundColor(.cnBrick)
            }
            if let last = app.lastAgent {
                Text("\(last.who): \(last.what)")
                    .font(.system(size: 11))
                    .foregroundColor(.cnPewter)
                    .lineLimit(2)
                Text("\(last.board) · \(relativeTime(last.at))")
                    .font(.system(size: 10.5))
                    .foregroundColor(.cnLead)
                    .id(tick)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.cnWell.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.cnEdge))
        .onReceive(timer) { tick = $0 }
    }
}
