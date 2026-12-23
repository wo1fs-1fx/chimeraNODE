import AppKit
import Combine
import NodeCore
import NodeRender

/// The library of boards, the open board, and the agent side: commands from the agent server run
/// here, against the live board when it is open (so people see them, and can undo them).
final class AppModel: ObservableObject, BoardHost {
    let store: Store
    let renderer = BoardRenderer()
    @Published private(set) var boards: [BoardInfo] = []
    @Published private(set) var current: BoardModel?
    @Published var agentPort: Int = 0
    @Published var agentError: String?
    /// The last agent command, for the status line.
    @Published var lastAgent: (who: String, what: String, board: String, at: Date)?
    /// Boards an agent changed recently.
    @Published var agentTouched: [String: Date] = [:]
    /// View mode: the board can't be changed here, and the side panel reads whatever you click.
    @Published var viewing = UserDefaults.standard.bool(forKey: "viewerMode") {
        didSet { if viewing != oldValue { UserDefaults.standard.set(viewing, forKey: "viewerMode") } }
    }
    lazy var engine = CommandEngine(host: self)
    /// The window asks to show a board / nodes.
    var onShow: ((String, [String]) -> Void)?
    private var watcher: DispatchSourceFileSystemObject?
    private var watchedFD: Int32 = -1
    private var reloadWork: DispatchWorkItem?
    private var subscriptions = Set<AnyCancellable>()

    init(store: Store = Store()) {
        self.store = store
        try? store.ensure()
        renderer.assetURL = { [store] board, name in store.assetURL(board, name) }
        reloadList()
        watchFolder()
    }

    var hostName: String { "app" }

    // MARK: Library

    func reloadList() {
        var infos = store.infos()
        if let c = current {
            if let i = infos.firstIndex(where: { $0.id == c.id }) { infos[i] = BoardInfo(board: c.board) }
        }
        boards = infos.sorted { $0.updated > $1.updated }
    }

    func open(_ id: String) {
        if current?.id == id { return }
        current?.saveNow()
        guard let b = try? store.load(id) else { return }
        let m = BoardModel(board: b, store: store, renderer: renderer)
        m.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshCurrentInfo() }
        }.store(in: &subscriptions)
        current = m
        UserDefaults.standard.set(id, forKey: "lastBoard")
    }

    private func refreshCurrentInfo() {
        guard let c = current, let i = boards.firstIndex(where: { $0.id == c.id }) else { return }
        let info = BoardInfo(board: c.board)
        if boards[i] != info { boards[i] = info }
    }

    func openInitialBoard() {
        if boards.isEmpty {
            if let id = try? makeWelcomeBoard() { reloadList(); open(id); return }
        }
        let last = UserDefaults.standard.string(forKey: "lastBoard")
        if let l = last, boards.contains(where: { $0.id == l }) { open(l) } else if let f = boards.first { open(f.id) }
    }

    @discardableResult
    func createBoard(title: String) -> String? {
        let r = engine.run(["op": "create_board", "title": .string(title), "new": true], actor: "you")
        reloadList()
        if let id = r.board { open(id) }
        return r.board
    }

    func renameBoard(_ id: String, to title: String) {
        if current?.id == id { current?.renameBoard(title, summary: current?.board.summary); current?.saveNow() }
        else { _ = engine.run(["op": "rename_board", "board": .string(id), "title": .string(title)], actor: "you") }
        reloadList()
    }

    func duplicateBoard(_ id: String) {
        guard var b = (current?.id == id ? current?.board : try? store.load(id)) else { return }
        let title = b.title + " copy"
        var newId = Slug.make(title, maxLength: 48)
        var k = 2
        while store.exists(newId) { newId = Slug.make(title, maxLength: 44) + "_\(k)"; k += 1 }
        b.id = newId
        b.title = title
        b.created = Date()
        b.updated = Date()
        b.log("you", "duplicated the board")
        if FileManager.default.fileExists(atPath: store.assetsDir(id).path) {
            try? FileManager.default.copyItem(at: store.assetsDir(id), to: store.assetsDir(newId))
        }
        try? store.save(b)
        reloadList()
        open(newId)
    }

    func trash(_ id: String) {
        if current?.id == id { current = nil }
        try? store.trash(id)
        reloadList()
        if current == nil, let f = boards.first { open(f.id) }
    }

    // MARK: Watching the folder (agents that write files, sync tools)

    private func watchFolder() {
        let fd = Darwin.open(store.boardsDir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        watchedFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        src.setEventHandler { [weak self] in self?.folderChanged() }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    private func folderChanged() {
        reloadWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.current?.reloadIfChangedOnDisk()
            self.reloadList()
            if let c = self.current, !self.store.exists(c.id) {
                // The open board's file went away (deleted outside the app).
                self.current = nil
                if let f = self.boards.first { self.open(f.id) }
            }
        }
        reloadWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    // MARK: BoardHost (the command engine works through these)

    func boardInfos() -> [BoardInfo] {
        var infos = store.infos()
        if let c = current, let i = infos.firstIndex(where: { $0.id == c.id }) { infos[i] = BoardInfo(board: c.board) }
        return infos
    }

    func loadBoard(_ id: String) throws -> Board {
        if let c = current, c.id == id { return c.board }
        return try store.load(id)
    }

    func saveBoard(_ board: Board, previous: Board?, actor: String, summary: String) throws {
        if let c = current, c.id == board.id {
            if actor == "you" {
                c.commit(board, previous: c.board, name: summary, animate: true)
                c.saveNow()
            } else {
                c.applyExternal(board, previous: previous ?? c.board, actor: actor, summary: summary)
            }
        } else {
            try store.withLock { try store.save(board) }
        }
        if actor != "you" && actor != "chimeraNODE" {
            agentTouched[board.id] = Date()
            lastAgent = (actor, summary, board.title, Date())
        }
        reloadList()
    }

    func createBoard(_ board: Board) throws {
        guard !store.exists(board.id) else { throw CommandError("A board with id \(board.id) already exists.") }
        try store.withLock { try store.save(board) }
        reloadList()
    }

    func trashBoard(_ id: String) throws {
        if current?.id == id { current = nil }
        try store.trash(id)
        reloadList()
        if current == nil, let f = boards.first { open(f.id) }
    }

    var activeBoardId: String? { current?.id }

    func importAsset(_ boardId: String, from url: URL) throws -> String { try store.importAsset(boardId, from: url) }
    func assetURL(_ boardId: String, _ name: String) -> URL? { store.assetURL(boardId, name) }

    func sizer(for board: Board, calculator: Calculator) -> (Node) -> Size {
        renderer.looks.sizer(calculator)
    }

    func show(board: String, nodes: [String]) -> Bool {
        open(board)
        onShow?(board, nodes)
        return true
    }

    func renderPNG(_ board: Board, to url: URL, scale: Double, maxSide: Double) throws -> Bool {
        guard let data = renderer.png(board, scale: CGFloat(scale), maxSide: CGFloat(maxSide)) else { throw CommandError("could not draw the board") }
        try data.write(to: url, options: .atomic)
        return true
    }

    /// Runs a command from an agent (the agent server calls this on the main thread).
    func runAgentCommand(_ json: JSON, actor: String) -> CommandResult {
        engine.run(json, actor: actor)
    }

    // MARK: First run

    /// A small board that shows what chimeraNODE does, made the first time the app opens.
    func makeWelcomeBoard() throws -> String {
        let r = engine.run(["op": "create_board", "title": "Welcome to chimeraNODE",
                            "summary": "Nodes instead of rows: values, formulas, tables, sources and notes, joined by links you can see."], actor: "chimeraNODE")
        guard let id = r.board else { throw CommandError(r.message) }
        _ = engine.run(["op": "batch", "board": .string(id), "ops": [
            ["op": "add", "nodes": [
                ["kind": "note", "id": "start", "title": "Start here", "color": "green",
                 "body": "Double-click empty space to add a note. Drag from the dot on a node's right edge to link it. Double-click text to edit it. Select a node to see everything about it on the right."],
                ["kind": "value", "id": "price", "title": "Price per seat", "input": "$24", "group": "A tiny model"],
                ["kind": "value", "id": "seats", "title": "Seats", "input": "=plans.B3", "group": "A tiny model"],
                ["kind": "value", "id": "monthly", "title": "Monthly revenue", "input": "=price * seats", "format": "currency", "group": "A tiny model"],
                ["kind": "value", "id": "yearly", "title": "Yearly revenue", "input": "=monthly * 12", "format": "compact", "unit": "$", "group": "A tiny model"],
                ["kind": "note", "id": "formulas", "title": "Formulas are wires", "color": "violet",
                 "body": "A value that starts with = is a formula, like Excel, but it names nodes instead of cells. The green wires show what feeds what. Change a seat count in Plans and watch Yearly revenue follow: {{yearly}}."],
                ["kind": "table", "id": "plans", "title": "Plans", "group": "A tiny model",
                 "columns": ["Plan", "Seats", "Price"], "rows": [["Team", "120", "$24"], ["Business", "60", "$24"], ["Total", "=SUM(B1:B2)", ""]]],
                ["kind": "note", "id": "agents", "title": "Agents can build boards too", "color": "ice",
                 "body": "Local agents drive chimeraNODE with the chimeranode command, the local API or MCP. They can dump findings anywhere and run tidy to lay the board out. Help ▸ Agent Guide explains how."],
                ["kind": "note", "id": "tidy", "title": "Arrange ▸ Tidy Up (⇧⌘T)", "color": "amber",
                 "body": "Lays the whole board out cleanly: links flow left to right, groups are packed, loose cards line up in columns."],
            ]],
            ["op": "connect", "links": [["from": "start", "to": "formulas", "label": "then"], ["from": "formulas", "to": "agents", "label": "then"], ["from": "agents", "to": "tidy", "label": "then"]]],
            ["op": "tidy"],
        ]], actor: "chimeraNODE")
        return id
    }
}
