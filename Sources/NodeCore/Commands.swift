import Foundation

public struct CommandError: Error, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    /// The message as part of a list: with the name of the node it's about, unless it says it, and no full stop.
    func about(_ name: String) -> String {
        let said = message.hasSuffix(".") ? String(message.dropLast()) : message
        return said.hasPrefix(name) || said.contains("'\(name)'") ? said : "\(name): \(said)"
    }
}

/// Whoever holds the boards: the running app (live, with undo) or the board files.
public protocol BoardHost: AnyObject {
    var hostName: String { get }
    func boardInfos() -> [BoardInfo]
    func loadBoard(_ id: String) throws -> Board
    /// Saves a changed board; `previous` is how it was before (the app makes it undoable).
    func saveBoard(_ board: Board, previous: Board?, actor: String, summary: String) throws
    func createBoard(_ board: Board) throws
    func trashBoard(_ id: String) throws
    /// The board open in the app, if any.
    var activeBoardId: String? { get }
    /// Node sizes as they are drawn.
    func sizer(for board: Board, calculator: Calculator) -> (Node) -> Size
    /// Brings a board (and nodes) into view in the app. False when there is no app.
    func show(board: String, nodes: [String]) -> Bool
    /// Draws the board to a PNG. False when drawing is not available here.
    func renderPNG(_ board: Board, to url: URL, scale: Double, maxSide: Double) throws -> Bool
    /// Copies a picture into the board's assets folder; returns its name there.
    func importAsset(_ boardId: String, from url: URL) throws -> String
    /// Where a board's asset is on disk.
    func assetURL(_ boardId: String, _ name: String) -> URL?
}

public struct CommandResult: Sendable {
    public var ok: Bool
    public var message: String
    public var board: String?
    public var data: JSON
    public var warnings: [String]

    public init(ok: Bool, message: String, board: String? = nil, data: JSON = .null, warnings: [String] = []) {
        self.ok = ok
        self.message = message
        self.board = board
        self.data = data
        self.warnings = warnings
    }

    public static func failure(_ message: String, board: String? = nil) -> CommandResult {
        CommandResult(ok: false, message: message, board: board)
    }

    public var json: JSON {
        var o: [String: JSON] = ["ok": .bool(ok), "message": .string(message)]
        if let board { o["board"] = .string(board) }
        if data != .null { o["data"] = data }
        if !warnings.isEmpty { o["warnings"] = .list(warnings) }
        return .object(o)
    }

    public init(json: JSON) {
        ok = json["ok"]?.bool ?? false
        message = json["message"]?.text ?? (json["error"]?.text ?? "")
        board = json["board"]?.text
        data = json["data"] ?? .null
        warnings = json["warnings"]?.strings ?? []
    }
}

// MARK: - The op names

public enum Ops {
    /// Every op with a one-line description (shown by `help` and used for MCP tools).
    public static let all: [(name: String, args: String, about: String)] = [
        ("list_boards", "", "List the boards."),
        ("create_board", "title, summary?", "Make a board (returns the existing one if the title is taken)."),
        ("read_board", "board, format?: outline|markdown|json, detail?", "Read a board: an outline by default (the shortest). detail: full text and, in json, positions, dates and authors."),
        ("add", "board, nodes: [{kind, title, body?, input?, url?, file?, tags?, group?, color?, links?, columns?, rows?, id?, x?, y?}]", "Add nodes (one, or a list). kind image + file: a picture from this computer. Same title + kind updates instead of duplicating."),
        ("update", "board, id, fields…", "Change a node: title, body, input, url, tags, group, color, format, new_id…"),
        ("delete", "board, ids", "Delete nodes (a group's contents are kept unless with_contents)."),
        ("connect", "board, from, to, label?  |  links: [{from, to, label}]", "Link nodes."),
        ("disconnect", "board, from, to  |  edge", "Remove links."),
        ("group", "board, title, ids, body?, color?", "Put nodes in a group, which is a section of the board (made if needed). body introduces it."),
        ("ungroup", "board, id", "Remove a group, keeping what was inside."),
        ("set_table", "board, id, columns?, rows?, csv?", "Replace a table's cells."),
        ("set_cells", "board, id, cells: {\"B2\": \"=A2*2\"}", "Set table cells. Row 0 is the headings: {\"B0\": \"Cost\"}."),
        ("add_rows", "board, id, rows", "Append rows to a table."),
        ("evaluate", "board, expr", "Work out a formula against the board."),
        ("find", "board, query, kind?, tag?", "Search titles, text, urls, tags and cells."),
        ("get_node", "board, id", "One node in full, with its value and links."),
        ("values", "board", "Every value node's current value."),
        ("tidy", "board, order?: [sections], direction?: right|down, spacing?, group_by?: tag|kind, ids?", "Auto-arrange the board (or some nodes) so it reads cleanly. order: which sections to read first."),
        ("untangle", "board", "Only push overlapping nodes apart."),
        ("log", "board, text", "Write a line in the board's activity log (what you're doing)."),
        ("rename_board", "board, title?, summary?", "Retitle a board or set its summary."),
        ("delete_board", "board", "Move a board to the trash folder."),
        ("open", "board, ids?", "Show a board (and nodes) in the app."),
        ("render", "board, path, scale?", "Save a PNG picture of the board."),
        ("export", "board, format: markdown|json|csv, path?, id?", "Export a board (or a table as CSV)."),
        ("batch", "board, ops: [{op, …}], atomic?", "Run many ops in one go (one save, one undo step)."),
        ("guide", "", "How to build good boards (read this first)."),
        ("help", "", "This list."),
    ]

    static let aliases: [String: String] = [
        "boards": "list_boards", "list": "list_boards", "ls": "list_boards",
        "new": "create_board", "create": "create_board", "new_board": "create_board", "make_board": "create_board",
        "read": "read_board", "show": "read_board", "get_board": "read_board", "outline": "read_board", "view": "read_board", "get": "read_board", "cat": "read_board",
        "add_node": "add", "add_nodes": "add", "create_node": "add", "create_nodes": "add", "insert": "add", "upsert": "add", "note": "add", "put": "add",
        "set": "update", "update_node": "update", "update_nodes": "update", "edit": "update", "modify": "update", "change": "update",
        "rm": "delete", "remove": "delete", "delete_node": "delete", "delete_nodes": "delete", "remove_nodes": "delete", "del": "delete",
        "link": "connect", "add_edge": "connect", "add_link": "connect", "link_nodes": "connect", "add_links": "connect", "edge": "connect",
        "unlink": "disconnect", "remove_edge": "disconnect", "delete_edge": "disconnect", "remove_link": "disconnect", "delete_link": "disconnect",
        "group_nodes": "group", "make_group": "group", "add_to_group": "group",
        "table": "set_table", "set_cell": "set_cells", "cell": "set_cells", "cells": "set_cells",
        "add_row": "add_rows", "append_rows": "add_rows", "append_row": "add_rows",
        "eval": "evaluate", "calc": "evaluate", "compute": "evaluate", "calculate": "evaluate",
        "search": "find", "query": "find", "find_nodes": "find", "grep": "find",
        "node": "get_node", "inspect": "get_node", "describe": "get_node",
        "results": "values", "computed": "values",
        "layout": "tidy", "arrange": "tidy", "auto_layout": "tidy", "organize": "tidy", "organise": "tidy", "cleanup": "tidy",
        "clean_up": "tidy", "tidy_board": "tidy", "sort": "tidy", "auto_sort": "tidy", "tidy_up": "tidy", "autolayout": "tidy",
        "fix_overlaps": "untangle", "declutter": "untangle", "spread": "untangle",
        "status": "log", "post_status": "log", "message": "log", "activity": "log", "log_activity": "log", "say": "log",
        "retitle": "rename_board", "set_summary": "rename_board", "describe_board": "rename_board",
        "remove_board": "delete_board", "trash_board": "delete_board",
        "focus": "open", "open_board": "open", "show_board": "open", "reveal": "open",
        "render_board": "render", "snapshot": "render", "png": "render", "screenshot": "render", "picture": "render", "image": "render",
        "apply": "batch", "apply_ops": "batch", "ops": "batch", "run": "batch",
        "instructions": "guide", "how": "guide", "readme": "guide",
        "commands": "help", "schema": "help", "?": "help",
    ]

    /// Ops that change a board.
    static let mutating: Set<String> = [
        "add", "update", "delete", "connect", "disconnect", "group", "ungroup", "set_table", "set_cells", "add_rows",
        "tidy", "untangle", "log", "rename_board",
    ]

    /// Whether an op changes what's on a board, so it matters which board it goes to.
    public static func changesABoard(_ op: String) -> Bool { mutating.contains(op) || op == "batch" || op == "delete_board" }

    /// Ops that only read a board.
    static let reading: Set<String> = ["evaluate", "find", "get_node", "values", "read_board"]

    public static func canonical(_ op: String) -> String {
        let k = op.lowercased().trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        if all.contains(where: { $0.name == k }) { return k }
        return aliases[k] ?? k
    }

    public static var helpText: String {
        var s = "chimeraNODE ops (send {\"op\": name, …}; \"board\" is an id or title):\n"
        for o in all { s += "  \(o.name)\(o.args.isEmpty ? "" : "  {\(o.args)}")\n      \(o.about)\n" }
        return s
    }
}

// MARK: - The engine

/// Runs commands against boards. The app, the command line and the MCP server all use this, so
/// agents and people get the same behaviour everywhere.
public final class CommandEngine {
    public let host: BoardHost

    public init(host: BoardHost) { self.host = host }

    struct Report {
        var added: [String] = []
        var updated: [String] = []
        var removed: [String] = []
        var linked: [String] = []
        /// Links the reply said were waiting for their nodes, and have been made since.
        var linkedLater: [String] = []
        var unlinked: [String] = []
        var notes: [String] = []
        var warnings: [String] = []
        var logText: String?
        var data: [String: JSON] = [:]
        var placed: Set<String> = []

        /// What changed, without the logged line.
        var changes: String {
            var parts: [String] = []
            func n(_ c: Int, _ word: String) -> String { "\(c) \(word)\(c == 1 ? "" : "s")" }
            if !added.isEmpty { parts.append("added " + n(added.count, "node")) }
            if !updated.isEmpty { parts.append("updated " + n(Set(updated).count, "node")) }
            if !removed.isEmpty { parts.append("deleted " + n(removed.count, "node")) }
            if !linked.isEmpty { parts.append("linked " + n(linked.count, "pair")) }
            if !unlinked.isEmpty { parts.append("unlinked " + n(unlinked.count, "pair")) }
            parts += notes
            return parts.isEmpty ? "no changes" : parts.joined(separator: ", ")
        }

        var summary: String {
            guard let logText else { return changes }
            return changes == "no changes" ? logText : "\(logText) (\(changes))"
        }
    }

    struct Context {
        var board: Board
        let actor: String
        var report = Report()
        /// Nodes this command made, or moved into a group, that still need a place.
        var unplaced: [String] = []
        /// Group nodes this command made.
        var newGroups: Set<String> = []
        /// Links to a node that isn't there (yet): tried again before each step, and once every step has run.
        var waiting: [Waiting] = []
        /// The batch has steps after this one, which may add a node that isn't there yet.
        var moreToCome = false
        /// The batch asked for all or nothing, so a node that can't be made is an error rather than a note.
        var strict = false
    }

    /// A link as it was asked for.
    struct Waiting {
        var from: String
        var to: String
        var label: String?
        /// The reply says it's waiting, so it also has to say when it's made.
        var said = false

        var text: String { "\(from) → \(to)" + (label.map { " (\($0))" } ?? "") }
    }

    // MARK: Entry

    public func run(_ request: JSON, actor: String = "agent") -> CommandResult {
        guard case .object = request else {
            return .failure("A command is a JSON object, like {\"op\": \"add\", \"board\": \"…\", \"title\": \"…\"}.")
        }
        guard let raw = request.first("op", "cmd", "command", "action", "tool")?.text else {
            return .failure("Missing \"op\". Ops: " + Ops.all.map(\.name).joined(separator: ", "))
        }
        let op = Ops.canonical(raw)
        let actor = request["actor"]?.text ?? request["agent"]?.text ?? actor
        do {
            switch op {
            case "list_boards": return listBoards()
            case "create_board": return try createBoard(request, actor)
            case "delete_board": return try deleteBoard(request)
            case "open": return try open(request)
            case "render": return try render(request)
            case "export": return try export(request)
            case "guide": return CommandResult(ok: true, message: Guide.text, data: ["text": .string(Guide.text)])
            case "help": return CommandResult(ok: true, message: Ops.helpText, data: .array(Ops.all.map { ["op": .string($0.name), "args": .string($0.args), "about": .string($0.about)] }))
            case "batch": return try batch(request, actor)
            default:
                if Ops.reading.contains(op) {
                    let id = try resolveBoard(request)
                    var ctx = Context(board: try host.loadBoard(id), actor: actor)
                    let msg = try apply(op, request, &ctx)
                    return CommandResult(ok: true, message: msg, board: id, data: dataJSON(ctx.report), warnings: ctx.report.warnings)
                }
                if Ops.mutating.contains(op) { return try mutate([request], ops: [op], actor: actor, atomic: true) }
                let near = Ops.all.map(\.name).min { Slug.distance($0, op) < Slug.distance($1, op) }
                return .failure("Unknown op '\(raw)'." + (near.map { " Did you mean '\($0)'?" } ?? "") + " Run {\"op\": \"help\"} for the list.")
            }
        } catch let e as CommandError {
            return .failure(e.message, board: request["board"]?.text)
        } catch {
            return .failure("\(error)", board: request["board"]?.text)
        }
    }

    func dataJSON(_ r: Report) -> JSON { r.data.isEmpty ? .null : .object(r.data) }

    // MARK: Boards

    /// The boards a request names: its own, then any named by a batch's steps or by nodes to add.
    static func boardsNamed(in req: JSON) -> [String] {
        var out: [String] = []
        if let b = req.first("board", "board_id", "boardId")?.text?.trimmingCharacters(in: .whitespaces), !b.isEmpty { out.append(b) }
        for key in ["ops", "commands", "steps", "batch", "nodes", "items", "cards", "updates"] {
            for part in req[key]?.items ?? [] { for b in boardsNamed(in: part) where !out.contains(b) { out.append(b) } }
        }
        return out
    }

    /// The board a request is for, or nil if it doesn't say.
    public static func boardNamed(in req: JSON) -> String? { boardsNamed(in: req).first }

    func resolveBoard(_ req: JSON) throws -> String {
        let infos = host.boardInfos()
        if let ref = CommandEngine.boardNamed(in: req), ref.lowercased() != "current" {
            if let b = infos.first(where: { $0.id == ref }) { return b.id }
            let l = ref.lowercased()
            if let b = infos.first(where: { $0.id.lowercased() == l || $0.title.lowercased() == l }) { return b.id }
            let s = Slug.make(ref)
            if let b = infos.first(where: { $0.id == s }) { return b.id }
            let prefixed = infos.filter { $0.title.lowercased().hasPrefix(l) || $0.id.hasPrefix(s) }
            if prefixed.count == 1 { return prefixed[0].id }
            let near = infos.min { Slug.distance($0.title.lowercased(), l) < Slug.distance($1.title.lowercased(), l) }
            let list = infos.prefix(12).map { "\($0.id) (\"\($0.title)\")" }.joined(separator: ", ")
            throw CommandError("No board '\(ref)'." + (near.map { " Did you mean '\($0.id)'?" } ?? "") + (infos.isEmpty ? " There are no boards yet: create one with create_board." : " Boards: \(list)."))
        }
        if let a = host.activeBoardId, infos.contains(where: { $0.id == a }) { return a }
        if let latest = infos.max(by: { $0.updated < $1.updated }) { return latest.id }
        throw CommandError("There are no boards yet. Create one first: {\"op\": \"create_board\", \"title\": \"…\"}.")
    }

    func listBoards() -> CommandResult {
        let infos = host.boardInfos().sorted { $0.updated > $1.updated }
        let lines = infos.map { "\($0.id)  \"\($0.title)\"  \($0.nodeCount) node\($0.nodeCount == 1 ? "" : "s"), \($0.groupCount) group\($0.groupCount == 1 ? "" : "s"), \($0.edgeCount) link\($0.edgeCount == 1 ? "" : "s"), updated \(ISO.string($0.updated))\($0.lastActor.map { " by \($0)" } ?? "")" }
        let msg = infos.isEmpty ? "No boards yet." : lines.joined(separator: "\n")
        let data = JSON.array(infos.map {
            ["id": .string($0.id), "title": .string($0.title), "nodes": .num($0.nodeCount), "groups": .num($0.groupCount), "links": .num($0.edgeCount),
             "updated": .string(ISO.string($0.updated)), "summary": .str($0.summary), "active": .bool($0.id == host.activeBoardId)]
        })
        return CommandResult(ok: true, message: msg, data: data)
    }

    func createBoard(_ req: JSON, _ actor: String) throws -> CommandResult {
        guard let title = req.first("title", "name", "board")?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            throw CommandError("create_board needs a title.")
        }
        let infos = host.boardInfos()
        if req["new"]?.bool != true, let existing = infos.first(where: { $0.title.lowercased() == title.lowercased() }) {
            return CommandResult(ok: true, message: "Board \"\(existing.title)\" already exists (id \(existing.id)); using it.", board: existing.id,
                                 data: ["id": .string(existing.id), "existed": true])
        }
        var id = Slug.make(req["id"]?.text ?? title, maxLength: 48)
        if infos.contains(where: { $0.id == id }) {
            var k = 2
            while infos.contains(where: { $0.id == "\(id)_\(k)" }) { k += 1 }
            id = "\(id)_\(k)"
        }
        var board = Board(id: id, title: title)
        board.summary = req.first("summary", "description", "about")?.text
        board.log(actor, "created the board")
        try host.createBoard(board)
        return CommandResult(ok: true, message: "Created board \"\(title)\" (id \(id)).", board: id, data: ["id": .string(id)])
    }

    func deleteBoard(_ req: JSON) throws -> CommandResult {
        guard req.first("board", "id")?.text?.isEmpty == false else { throw CommandError("delete_board needs the board's id or title.") }
        var r = req
        if r["board"] == nil, let id = r["id"] { if case .object(var o) = r { o["board"] = id; r = .object(o) } }
        let id = try resolveBoard(r)
        try host.trashBoard(id)
        return CommandResult(ok: true, message: "Moved board \(id) to the trash folder (Boards/.trash); move it back to restore it.", board: id)
    }

    func open(_ req: JSON) throws -> CommandResult {
        let id = try resolveBoard(req)
        let board = try host.loadBoard(id)
        let refs = req.first("ids", "nodes", "id", "node")?.strings ?? []
        let ids = refs.compactMap { board.resolve($0)?.id }
        let missing = refs.filter { board.resolve($0) == nil }.map { "no node '\($0)' to show" + hint($0, board) }
        let shown = host.show(board: id, nodes: ids)
        let what = ids.isEmpty ? id : "\(ids.joined(separator: ", ")) on \(id)"
        return CommandResult(ok: true, message: shown ? "Showing \(what) in chimeraNODE." : "The app is not running; open chimeraNODE to see \(what).", board: id, warnings: missing)
    }

    func render(_ req: JSON) throws -> CommandResult {
        let id = try resolveBoard(req)
        let board = try host.loadBoard(id)
        let path = req.first("path", "file", "out", "output")?.text ?? "\(id).png"
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let scale = req["scale"]?.double ?? 1
        let maxSide = req.first("max_side", "maxSide", "max")?.double ?? 12_000
        guard try host.renderPNG(board, to: url, scale: max(0.1, min(4, scale)), maxSide: max(200, min(16_000, maxSide))) else {
            throw CommandError("Drawing pictures is not available here.")
        }
        return CommandResult(ok: true, message: "Saved a picture of \(id) to \(url.path).", board: id, data: ["path": .string(url.path)])
    }

    func export(_ req: JSON) throws -> CommandResult {
        let id = try resolveBoard(req)
        let board = try host.loadBoard(id)
        let calc = Calculator(board: board)
        let format = (req.first("format", "as", "type")?.text ?? "markdown").lowercased()
        let text: String
        switch format {
        case "md", "markdown": text = Export.markdown(board, calc: calc, assetURL: { self.host.assetURL(board.id, $0) })
        case "outline", "text", "txt": text = Export.outline(board, calc: calc, detail: true)
        case "json":
            var b = board
            b.stampResults(calc)
            text = String(decoding: try Store.encode(b), as: UTF8.self)
        case "csv", "tsv":
            guard let ref = req.first("id", "node", "table")?.text, let n = board.resolve(ref), n.kind == .table else {
                throw CommandError("CSV export needs a table node: {\"op\": \"export\", \"format\": \"csv\", \"id\": \"<table id>\"}.")
            }
            text = Export.csv(n, calc: calc, separator: format == "tsv" ? "\t" : ",")
        default:
            throw CommandError("Unknown export format '\(format)'. Use markdown, outline, json or csv.")
        }
        if let path = req.first("path", "file", "out", "output")?.text {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            try Data(text.utf8).write(to: url, options: .atomic)
            return CommandResult(ok: true, message: "Exported \(id) as \(format) to \(url.path).", board: id, data: ["path": .string(url.path)])
        }
        return CommandResult(ok: true, message: text, board: id, data: ["text": .string(text)])
    }

    // MARK: Changing boards

    func batch(_ req: JSON, _ actor: String) throws -> CommandResult {
        guard let ops = req.first("ops", "commands", "steps", "batch")?.items, !ops.isEmpty else {
            throw CommandError("batch needs \"ops\": a list of commands like [{\"op\": \"add\", …}, {\"op\": \"connect\", …}].")
        }
        let names = ops.map { Ops.canonical($0.first("op", "cmd", "command", "action")?.text ?? "") }
        let meant = zip(names, ops).map { $0.isEmpty ? CommandEngine.opMeant(by: $1) : $0 }
        let guessed = zip(names, meant).filter { $0.isEmpty && !$1.isEmpty }.count
        let note = "\(guessed) step\(guessed == 1 ? "" : "s") had no op: the nodes and links in \(guessed == 1 ? "it" : "them") were added"
        return try mutate(ops, ops: meant, actor: actor, atomic: req["atomic"]?.bool ?? false, boardRequest: req, warnings: guessed > 0 ? [note] : [])
    }

    /// What a batch's step without an op is for. It's usually a node or a link whose list was closed too early, and that
    /// slip shouldn't cost an agent the whole batch.
    static func opMeant(by step: JSON) -> String {
        if step.first("from") != nil, step.first("to") != nil { return "connect" }
        return step.first("kind", "title", "nodes") != nil && step["ids"] == nil ? "add" : ""
    }

    /// Applies steps to one board and saves once.
    func mutate(_ steps: [JSON], ops: [String], actor: String, atomic: Bool, boardRequest: JSON? = nil, warnings: [String] = []) throws -> CommandResult {
        let id = try resolveBoard(boardRequest ?? steps[0])
        let previous = try host.loadBoard(id)
        var ctx = Context(board: previous, actor: actor)
        ctx.strict = atomic && boardRequest != nil
        ctx.report.warnings = warnings
        var messages: [String] = []
        var failures: [String] = []
        // One call changes one board: a step or a node meant for another one is refused, not put on this one.
        let named = CommandEngine.boardNamed(in: boardRequest ?? steps[0])
        var ids = [id: id]
        if let named { ids[named] = id }
        func checkBoard(_ step: JSON) throws {
            for ref in CommandEngine.boardsNamed(in: step) {
                if ids[ref] == nil { ids[ref] = try resolveBoard(["board": .string(ref)]) }
                if let other = ids[ref], other != id { throw CommandError("this is for the board \(other), but the call changes \(id): send it in a call of its own") }
            }
        }
        for (k, step) in steps.enumerated() {
            ctx.waiting = settle(&ctx)
            ctx.moreToCome = k + 1 < steps.count
            let saved = ctx
            do {
                try checkBoard(step)
                let m = try apply(ops[k], step, &ctx)
                messages.append(steps.count > 1 ? "\(k + 1). \(m)" : m)
            } catch {
                let text = (error as? CommandError)?.message ?? "\(error)", op = ops[k].isEmpty ? "no op" : ops[k]
                if atomic {
                    let where_ = steps.count > 1 ? " (step \(k + 1), \(op); nothing was changed)" : ""
                    throw CommandError(text + where_)
                }
                ctx = saved
                failures.append("step \(k + 1) (\(op)): \(text)")
                messages.append("\(k + 1). FAILED: \(text)")
            }
        }
        // A link that still has no node to go to is reported. It's an error only if it was all there was to do, or if a
        // batch asked for all or nothing.
        let unmade = settle(&ctx)
        let nothingElse = ctx.board == previous && failures.isEmpty && ctx.report.logText == nil
        if let w = unmade.first, let why = missing(w.from, w.to, ctx.board), nothingElse || ctx.strict {
            throw CommandError(why + (boardRequest != nil ? " (nothing was changed)" : ""))
        }
        placeNewNodes(&ctx)
        var board = ctx.board
        if board != previous || ctx.report.logText != nil {
            board.revision = previous.revision + 1
            board.updated = Date()
            if let line = ctx.report.logText { board.log(actor, line) }
            if ctx.report.changes != "no changes" { board.log(actor, ctx.report.changes) }
            let calc = Calculator(board: board)
            ctx.report.warnings += complaints(calc, about: Set(ctx.report.added + ctx.report.updated), since: previous)
            board.stampResults(calc)
            try host.saveBoard(board, previous: previous, actor: actor, summary: ctx.report.summary)
        }
        var msg = messages.joined(separator: "\n")
        if !failures.isEmpty { msg += failures.count == steps.count ? "\nNothing was changed." : "\n\(failures.count) step\(failures.count == 1 ? "" : "s") failed; the rest were saved." }
        let later = ctx.report.linkedLater
        if !later.isEmpty { msg += "\nLinked \(later.count) once \(later.count == 1 ? "its node was" : "their nodes were") there: \(later.joined(separator: "; "))." }
        if !unmade.isEmpty {
            let list = unmade.map { w in w.text
                // A few may be mistyped; many are nodes still to come.
                + (unmade.count <= 5 ? hint(ctx.board.resolve(w.from) == nil ? w.from : w.to, ctx.board, slips: true) : "") }
            msg += "\nNot linked, because one end isn't on the board: \(list.joined(separator: "; ")). The rest was saved. Once it's there, make \(unmade.count == 1 ? "this link" : "these links") with connect."
        }
        if ctx.report.added.count >= 6 && !ops.contains("tidy") && board.nodes.count > 8 {
            msg += "\nTip: run tidy when you've finished adding, to arrange the board."
        }
        if named == nil || named?.lowercased() == "current" { msg += "\n(On the board \(id): no board was named.)" }
        var data = ctx.report.data
        if !ctx.report.added.isEmpty { data["added"] = .list(ctx.report.added) }
        if !ctx.report.updated.isEmpty { data["updated"] = .list(Array(Set(ctx.report.updated)).sorted()) }
        if !unmade.isEmpty { data["not_linked"] = .array(unmade.map { ["from": .string($0.from), "to": .string($0.to), "label": .str($0.label)] }) }
        data["revision"] = .num(board.revision)
        return CommandResult(ok: failures.isEmpty || failures.count < steps.count, message: msg, board: id, data: .object(data),
                             warnings: ctx.report.warnings + failures)
    }

    /// The formulas that don't work out: those of the nodes a command touched, and any it broke elsewhere. An agent
    /// should hear it now, not when it next reads the board.
    func complaints(_ calc: Calculator, about touched: Set<String>, since previous: Board) -> [String] {
        func all(_ c: Calculator) -> [(id: String, text: String)] { c.board.nodes.compactMap { n in c.complaint(n).map { (n.id, "\(n.id): \($0)") } } }
        let now = all(calc)
        guard !now.isEmpty else { return [] }
        let before = Set(all(Calculator(board: previous)).map(\.text))
        let new = now.filter { touched.contains($0.id) || !before.contains($0.text) }.map(\.text)
        return new.prefix(8) + (new.count > 8 ? ["\(new.count - 8) more don't work out: read_board lists them under Problems"] : [])
    }

    func sizer(_ board: Board) -> (Node) -> Size {
        host.sizer(for: board, calculator: Calculator(board: board))
    }

    /// Applies one op to the board in `ctx`; returns a short message.
    func apply(_ op: String, _ req: JSON, _ ctx: inout Context) throws -> String {
        switch op {
        case "add": return try opAdd(req, &ctx)
        case "update": return try opUpdate(req, &ctx)
        case "delete": return try opDelete(req, &ctx)
        case "connect": return try opConnect(req, &ctx)
        case "disconnect": return try opDisconnect(req, &ctx)
        case "group": return try opGroup(req, &ctx)
        case "ungroup": return try opUngroup(req, &ctx)
        case "set_table": return try opSetTable(req, &ctx)
        case "set_cells": return try opSetCells(req, &ctx)
        case "add_rows": return try opAddRows(req, &ctx)
        case "tidy": return opTidy(req, &ctx)
        case "untangle": return opUntangle(&ctx)
        case "log":
            guard let t = req.first("text", "message", "status", "msg", "note")?.text, !t.isEmpty else { throw CommandError("log needs text.") }
            ctx.report.logText = String(t.prefix(600))
            return "Logged."
        case "rename_board":
            if let t = req.first("title", "name", "new_title")?.text, !t.isEmpty { ctx.board.title = t }
            if let s = req.first("summary", "description", "about") { ctx.board.summary = s.text }
            ctx.report.notes.append("renamed the board")
            return "Board is now \"\(ctx.board.title)\"."
        case "evaluate": return try opEvaluate(req, &ctx)
        case "find": return try opFind(req, &ctx)
        case "get_node": return try opGetNode(req, &ctx)
        case "values": return opValues(&ctx)
        case "read_board": return try opRead(req, &ctx)
        case "": throw CommandError("say what to do, like {\"op\": \"add\", …}")
        default: throw CommandError("'\(op)' can't run inside a batch (only board changes and reads can)")
        }
    }

    // MARK: add / update

    /// What a node's fields are called (`applyFields`, `applyLinks` and `applyMembers` read them).
    static let fieldNames: Set<String> = [
        "kind", "type", "title", "name", "label", "heading", "question", "claim",
        "body", "text", "content", "description", "summary", "details", "notes", "snippet", "quote", "append", "append_body", "add_text",
        "input", "value", "formula", "format", "currency", "decimals", "places", "dp", "unit", "units", "suffix",
        "url", "href", "source_url", "link_url", "link", "file", "image", "src", "path", "photo", "picture",
        "columns", "rows", "csv", "tsv", "table", "header", "tags", "add_tags", "tag", "remove_tags", "color", "colour",
        "group", "in", "parent", "frame", "inside", "members", "children", "contains",
        "links", "link_to", "links_to", "connect", "connect_to", "edges", "cites", "linked_from", "links_from", "from_nodes", "incoming",
        "position", "pos", "x", "y", "w", "width", "h", "height", "pinned", "pin", "new_id", "rename_to", "rename", "newId",
    ]
    /// Names that may come with them: which node it is, the command around it, and what a saved node carries.
    static let otherNames: Set<String> = [
        "id", "key", "ref", "node", "target", "dedupe", "op", "cmd", "command", "action", "tool", "actor", "agent",
        "board", "board_id", "boardId", "nodes", "items", "cards", "updates",
        "image_w", "image_h", "result", "tidied", "created", "updated", "by",
    ]
    /// The names to suggest.
    static let mainFields = ["kind", "id", "title", "body", "group", "input", "format", "decimals", "unit", "url", "file", "columns", "rows", "links", "cites",
                             "tags", "color", "append", "new_id"]

    /// A spec with stray spaces taken off its field names ("title " is title), and what to say about any the app
    /// doesn't know. They're never dropped in silence: a mistyped name is lost content.
    func fields(of spec: JSON) -> (spec: JSON, unknown: String?) {
        guard case .object(var o) = spec else { return (spec, nil) }
        func known(_ k: String) -> Bool { Self.fieldNames.contains(k) || Self.otherNames.contains(k) }
        var unknown: [String] = []
        for k in o.keys.sorted() where !known(k) {
            let clean = k.trimmingCharacters(in: .whitespacesAndNewlines)
            if known(clean), o[clean] == nil { o[clean] = o.removeValue(forKey: k) } else { unknown.append(k) }
        }
        guard !unknown.isEmpty else { return (.object(o), nil) }
        var meant: [String] = []
        for k in unknown { if let m = likelyField(k), !meant.contains(m) { meant.append(m) } }
        let names = unknown.prefix(5).map { "'\($0.prefix(40))'" }.joined(separator: ", ") + (unknown.count > 5 ? " and \(unknown.count - 5) more" : "")
        let hint = meant.isEmpty ? "a node's fields are \(Self.mainFields.joined(separator: ", "))" : "did you mean \(meant.map { "'\($0)'" }.joined(separator: ", "))?"
        return (.object(o), "ignored \(names) (\(hint))")
    }

    /// The field a wrong name was probably meant to be: `body_`, `input2` and `group_name` start with it, `titel` is close.
    func likelyField(_ name: String) -> String? {
        let n = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let starts = Self.mainFields.filter { f in n.hasPrefix(f) && (f.count > 3 || n.dropFirst(f.count).first?.isLetter == false) }
        if let f = starts.max(by: { $0.count < $1.count }) { return f }
        let near = Self.mainFields.map { ($0, Slug.distance($0, n)) }.min { $0.1 < $1.1 }!
        return near.1 <= (n.count > 4 ? 2 : 1) ? near.0 : nil
    }

    /// Whether a spec says anything to put in a new node.
    func hasContent(_ s: JSON) -> Bool {
        ["title", "name", "label", "heading", "question", "claim", "body", "text", "content", "description", "summary", "details", "notes", "snippet", "quote",
         "append", "append_body", "add_text", "input", "value", "formula", "url", "href", "source_url", "link_url", "link",
         "file", "image", "src", "path", "photo", "picture", "columns", "rows", "csv", "tsv", "table", "members", "children", "contains"].contains { k in
            switch s[k] {
            case nil, .null?: return false
            case .string(let t)?: return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .array(let a)?: return !a.isEmpty
            default: return true
            }
        }
    }

    func nodeSpecs(_ req: JSON) throws -> [JSON] {
        if let given = req.first("nodes", "items", "cards"), !given.isNull {
            guard let list = given.items else { throw CommandError("nodes has to be a list of objects, like [{\"kind\": \"note\", \"title\": \"…\"}]") }
            return list
        }
        if let n = req["node"], case .object = n { return [n] }
        return [req]
    }

    func opAdd(_ req: JSON, _ ctx: inout Context) throws -> String {
        let specs = try nodeSpecs(req)
        guard !specs.isEmpty else { throw CommandError("add needs nodes: [{\"kind\": \"note\", \"title\": \"…\"}].") }
        let dedupe = req["dedupe"]?.bool ?? true
        var made: [(String, JSON)] = []
        var added: [String] = [], updated: [String] = [], blank: [String] = [], failed: [String] = [], same = 0
        for (k, raw) in specs.enumerated() {
            guard case .object = raw else { throw CommandError("node \(k + 1) is not an object.") }
            let (spec, unknown) = fields(of: raw)
            let name = spec.first("id", "key", "ref", "title", "name")?.text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? (specs.count > 1 ? "node \(k + 1)" : "the node")
            if let unknown { ctx.report.warnings.append("\(name): \(unknown)") }
            // Nothing in it, and no such node to update: it would only be an empty box.
            if !hasContent(spec), spec.first("id", "key", "ref")?.text.flatMap({ ctx.board.index(of: Slug.isIdentifier($0) ? $0 : Slug.make($0)) }) == nil {
                blank.append(name)
                continue
            }
            let before = ctx
            do {
                let r = try addOne(spec, dedupe: spec["dedupe"]?.bool ?? dedupe, &ctx)
                made.append((r.id, spec))
                if r.isNew { added.append(r.id) } else if r.changed { updated.append(r.id) } else { same += 1 }
            } catch let e as CommandError {
                // One that can't be made (a picture that isn't there, say) doesn't cost the others.
                if specs.count == 1 || ctx.strict { throw e }
                ctx = before
                failed.append(e.about(name))
            }
        }
        let empty = blank.isEmpty ? "" : "\(blank.joined(separator: ", ")) had nothing in \(blank.count == 1 ? "it" : "them"), so \(blank.count == 1 ? "it wasn't" : "they weren't") added: give each node at least a title (or a body, input, url, file or rows)"
        guard !made.isEmpty else {
            throw CommandError((failed + [empty].filter { !$0.isEmpty }).joined(separator: "; ") + (ctx.report.warnings.isEmpty ? "" : ". " + ctx.report.warnings.joined(separator: "; ")))
        }
        // Links and members after every node exists, so nodes in one add can refer to each other.
        for (id, spec) in made {
            try applyLinks(spec, from: id, &ctx)
            try applyMembers(spec, of: id, &ctx)
        }
        var parts: [String] = []
        if !added.isEmpty { parts.append("Added \(added.count): \(added.joined(separator: ", "))") }
        if !updated.isEmpty { parts.append("Updated \(updated.count) that already existed: \(updated.joined(separator: ", "))") }
        if same > 0 { parts.append("\(same) already up to date") }
        if !blank.isEmpty { parts.append(empty) }
        if !failed.isEmpty { parts.append("\(failed.count) couldn't be added; the rest \(made.count == 1 ? "was" : "were"): \(failed.joined(separator: "; "))") }
        return parts.joined(separator: ". ") + "."
    }

    /// Adds one node, or updates the node it matches (same id, or same title and kind).
    func addOne(_ spec: JSON, dedupe: Bool, _ ctx: inout Context) throws -> (id: String, isNew: Bool, changed: Bool) {
        let explicitId = spec.first("id", "key", "ref")?.text.map { Slug.isIdentifier($0) ? $0 : Slug.make($0) }
        let kindText = spec.first("kind", "type")?.text
        var kind = kindText.flatMap(NodeKind.parse)
        if kindText != nil && kind == nil { ctx.report.warnings.append("unknown kind '\(kindText!)'; used note (kinds: note, value, table, source, group)") }
        if kind == nil { kind = inferKind(spec) }
        let title = spec.first("title", "name", "label", "heading", "question", "claim")?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if let eid = explicitId, let i = ctx.board.index(of: eid) {
            var n = ctx.board.nodes[i]
            let changed = try applyFields(spec, &n, &ctx, isNew: false)
            ctx.board.nodes[i] = n
            return (n.id, false, changed)
        }
        if dedupe, explicitId == nil, !title.isEmpty,
           let i = ctx.board.nodes.firstIndex(where: { $0.kind == kind && $0.title.lowercased() == title.lowercased() }) {
            var n = ctx.board.nodes[i]
            let changed = try applyFields(spec, &n, &ctx, isNew: false)
            ctx.board.nodes[i] = n
            return (n.id, false, changed)
        }
        let seed = explicitId ?? (title.isEmpty ? (spec.first("body", "text", "content")?.text.map { String($0.prefix(40)) } ?? kind!.rawValue) : title)
        let id = explicitId.map { ctx.board.index(of: $0) == nil ? $0 : ctx.board.uniqueNodeId(from: $0) } ?? ctx.board.uniqueNodeId(from: seed)
        var n = Node(id: id, kind: kind!, title: title)
        n.by = ctx.actor
        n.created = Date()
        if kind == .table {
            n.table = spec.first("columns", "rows", "csv", "tsv", "table") == nil ? TableData(columns: ["A", "B"], rows: [["", ""]]) : TableData(columns: [], rows: [])
        }
        var positioned = false
        if spec.first("x", "y", "position", "pos") != nil { positioned = true }
        ctx.board.nodes.append(n)
        let i = ctx.board.nodes.count - 1
        var copy = ctx.board.nodes[i]
        try applyFields(spec, &copy, &ctx, isNew: true)
        if let j = ctx.board.index(of: id) { ctx.board.nodes[j] = copy }
        if copy.title.isEmpty, let j = ctx.board.index(of: id) {
            ctx.board.nodes[j].title = copy.body.map { String($0.split(separator: "\n").first?.prefix(60) ?? "") } ?? copy.kind.label
        }
        if !positioned {
            ctx.unplaced.append(id)
            if copy.kind == .group { ctx.newGroups.insert(id) }
        }
        ctx.report.added.append(id)
        return (id, true, true)
    }

    public static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "tif", "tiff", "webp", "bmp"]

    func inferKind(_ spec: JSON) -> NodeKind {
        if let f = spec.first("file", "image", "src", "path", "photo", "picture")?.text,
           CommandEngine.imageExtensions.contains((f as NSString).pathExtension.lowercased()) { return .image }
        if spec.first("url", "href", "source_url") != nil { return .source }
        if spec.first("columns", "rows", "csv", "tsv", "table") != nil { return .table }
        if spec.first("input", "value", "formula") != nil { return .value }
        if spec.first("members", "children", "contains") != nil { return .group }
        return .note
    }

    /// Sets a node's fields from a spec (see `fields(of:)` for names it doesn't know). Says whether
    /// the node changed (a new node always has).
    @discardableResult
    func applyFields(_ s: JSON, _ n: inout Node, _ ctx: inout Context, isNew: Bool) throws -> Bool {
        let before = n
        /// Makes the node another kind. A section with nodes in it stays one, or they'd be left in nothing.
        func become(_ kind: NodeKind) throws {
            guard kind != n.kind else { return }
            if n.kind == .group, ctx.board.nodes.contains(where: { $0.group == n.id }) {
                throw CommandError("\(n.id) is a section with nodes in it, so it can't become a \(kind.rawValue). To put a \(kind.rawValue) in it, add one with \"group\": \"\(n.id)\"")
            }
            n.kind = kind
        }
        if let k = s.first("kind", "type")?.text, let kind = NodeKind.parse(k), kind != n.kind {
            try become(kind)
            if kind == .table && n.table == nil { n.table = TableData() }
        }
        if let t = s.first("title", "name", "label", "heading", "question", "claim")?.text {
            var title = t.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            if title.count > 110 {
                let cut = shorten(title, to: 80)
                if (n.body ?? "").isEmpty && s.first("body", "text", "content", "description", "summary", "details") == nil { n.body = title }
                ctx.report.warnings.append("\(n.id): title was \(title.count) characters; shortened it (keep titles short, put detail in body)")
                title = cut
            }
            if !isNew && title != n.title && !n.title.isEmpty { renameTitleReferences(&ctx.board, from: n.title, to: title, skip: n.id) }
            n.title = title
        }
        if let b = s.first("body", "text", "content", "description", "summary", "details", "notes", "snippet", "quote") {
            n.body = b.isNull ? nil : b.text.map { String($0.prefix(20_000)) }
        }
        if let a = s.first("append", "append_body", "add_text")?.text, !a.isEmpty {
            n.body = ((n.body ?? "").isEmpty ? "" : n.body! + "\n") + a
        }
        if let f = s["formula"]?.text {
            let t = f.trimmingCharacters(in: .whitespaces)
            n.input = t.hasPrefix("=") ? t : "=" + t
            if n.kind != .table { try become(.value) }
        }
        if let v = s.first("input", "value") {
            switch v {
            case .number(let d): n.input = Functions.plain(d)
            case .bool(let b): n.input = b ? "TRUE" : "FALSE"
            case .string(let str): n.input = str
            case .null: n.input = nil
            default: break
            }
            // "41*400" is only text until it starts with "=". Say so, or what adds it up fails for no clear reason.
            if n.kind == .value, let raw = n.input?.trimmingCharacters(in: .whitespacesAndNewlines), raw.contains("*"), !raw.hasPrefix("="),
               Literal.number(raw) == nil, case .success = Formula.parse(raw) {
                ctx.report.warnings.append("\(n.id): \(raw) is kept as text. To work it out, start it with =: \"=\(raw)\"")
            }
        }
        if let u = s.first("url", "href", "source_url", "link_url"), let url = u.text { n.url = url.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let u = s["link"], case .string(let url) = u, url.contains("://") || url.hasPrefix("www.") { n.url = url }
        if let tags = s.first("tags")?.strings { n.tags = cleanTags(tags) }
        if let add = (s["add_tags"] ?? s["tag"])?.strings { n.tags = cleanTags(n.tags + add) }
        if let rem = s["remove_tags"]?.strings { let r = Set(rem.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "# ")) }); n.tags.removeAll { r.contains($0.lowercased()) } }
        if let c = s.first("color", "colour") {
            if Palette.isClear(c.text) || c.isNull { n.color = nil }
            else if let name = Palette.canonical(c.text) { n.color = name }
            else { ctx.report.warnings.append("\(n.id): unknown color '\(c.text ?? "")' (use \(Palette.names.joined(separator: ", ")))") }
        }
        if let p = s.first("position", "pos") {
            if let a = p.array, a.count >= 2, let x = a[0].double, let y = a[1].double { n.x = x; n.y = y }
            else if let x = p["x"]?.double, let y = p["y"]?.double { n.x = x; n.y = y }
        }
        if let x = s["x"]?.double, x.isFinite { n.x = x }
        if let y = s["y"]?.double, y.isFinite { n.y = y }
        if let w = s.first("w", "width")?.double, w.isFinite { n.w = max(120, min(2400, w)) }
        if let h = s.first("h", "height")?.double, h.isFinite, n.kind == .group { n.h = max(80, min(4000, h)) }
        if let p = s.first("pinned", "pin")?.bool { n.pinned = p ? true : nil }
        if let f = s["format"] {
            if f.isNull { n.format = nil }
            else if let vf = ValueFormat.parse(f.text) { n.format = vf == .auto ? nil : vf.rawValue }
            else { ctx.report.warnings.append("\(n.id): unknown format '\(f.text ?? "")' (use \(ValueFormat.allCases.map(\.rawValue).joined(separator: ", ")))") }
        }
        if let cur = s["currency"]?.text { n.format = ValueFormat.currency.rawValue; n.unit = cur }
        if let d = s.first("decimals", "places", "dp") { n.decimals = d.int.map { max(0, min(10, $0)) } }
        if let u = s.first("unit", "units", "suffix") { n.unit = u.text?.trimmingCharacters(in: .whitespaces).nilIfEmpty }
        // The percent trap: 73 shown as a percent is 7,300% (as in Excel). Say so.
        if ValueFormat.parse(n.format) == .percent, let raw = n.input?.trimmingCharacters(in: .whitespaces),
           !raw.hasPrefix("="), !raw.contains("%"), let v = Literal.number(raw), abs(v) > 1 {
            ctx.report.warnings.append("\(n.id): \(raw) with the percent format shows as \(Display.number(v, format: .percent)); for \(raw)% write \"\(raw)%\" (or \(Functions.plain(v / 100)))")
        }

        // A picture: copied into the board's assets folder.
        if let f = s.first("file", "image", "src", "path", "photo", "picture")?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty {
            if f.hasPrefix("http://") || f.hasPrefix("https://") {
                if n.url == nil { n.url = f }
                ctx.report.warnings.append("\(n.id): chimeraNODE copies pictures from files on this computer; download \(f) first and pass its path")
            } else {
                let path = f.hasPrefix("file://") ? (URL(string: f)?.path ?? f) : (f as NSString).expandingTildeInPath
                let src = URL(fileURLWithPath: path)
                if path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) {
                    guard let size = Store.imageSize(src) else {
                        throw CommandError(!Store.canOpen(src)
                            ? "macOS didn't let chimeraNODE open \(path) (System Settings ▸ Privacy & Security ▸ Files and Folders), or it can't be read"
                            : "\(path) is not a picture chimeraNODE can read")
                    }
                    try become(.image)
                    n.image = try host.importAsset(ctx.board.id, from: src)
                    n.imageW = size.w
                    n.imageH = size.h
                } else if let existing = host.assetURL(ctx.board.id, f), FileManager.default.fileExists(atPath: existing.path) {
                    try become(.image)
                    n.image = f
                    if let size = Store.imageSize(existing) { n.imageW = size.w; n.imageH = size.h }
                } else {
                    throw CommandError("no picture at \(f) (give the full path of a file on this computer)")
                }
            }
        }

        // Table content
        if s.first("columns", "rows", "csv", "tsv", "table") != nil {
            try become(.table)
            var t = n.table ?? TableData(columns: [], rows: [])
            try fillTable(&t, from: s, replace: true)
            n.table = t
        }
        if n.kind == .table && n.table == nil { n.table = TableData() }

        // Group membership
        if let g = s.first("group", "in", "parent", "frame", "inside") {
            if g.isNull || (g.text ?? "").isEmpty { n.group = nil }
            else if let gt = g.text { n.group = try groupId(for: gt, &ctx, member: n.id) }
        }
        if n.group == n.id { n.group = nil }

        // A new id (renames references everywhere)
        if !isNew, let newId = s.first("new_id", "rename_to", "rename", "newId")?.text {
            let clean = Slug.isIdentifier(newId) ? newId : Slug.make(newId)
            if clean != n.id {
                guard ctx.board.index(of: clean) == nil else { throw CommandError("can't rename \(n.id) to \(clean): that id is taken") }
                let old = n.id
                renameReferences(&ctx.board, from: old, to: clean)
                n.id = clean
                if n.group == old { n.group = nil }
            }
        }
        guard isNew || n != before else { return false }
        // Moved into a group: it needs a place inside.
        if !isNew, n.group != nil, n.group != before.group, s.first("x", "y", "position", "pos") == nil, !ctx.unplaced.contains(n.id) { ctx.unplaced.append(n.id) }
        n.updated = Date()
        if !isNew { ctx.report.updated.append(n.id) }
        return true
    }

    func shorten(_ s: String, to max: Int) -> String {
        guard s.count > max else { return s }
        let head = String(s.prefix(max))
        if let sp = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: sp) > max / 2 { return String(head[..<sp]) + "…" }
        return head + "…"
    }

    func cleanTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for t in tags {
            let c = t.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
            guard !c.isEmpty, c.count <= 40, seen.insert(c.lowercased()).inserted else { continue }
            out.append(c)
        }
        return Array(out.prefix(12))
    }

    /// The group node for a name, made if there is none yet.
    func groupId(for ref: String, _ ctx: inout Context, member: String) throws -> String {
        if let g = ctx.board.group(named: ref) {
            if g.id == member { throw CommandError("a group can't be inside itself") }
            return g.id
        }
        let id = ctx.board.uniqueNodeId(from: ref)
        var g = Node(id: id, kind: .group, title: ref)
        g.by = ctx.actor
        g.created = Date()
        ctx.board.nodes.append(g)
        ctx.unplaced.append(id)
        ctx.newGroups.insert(id)
        ctx.report.added.append(id)
        return id
    }

    func fillTable(_ t: inout TableData, from spec: JSON, replace: Bool) throws {
        // Also "table": {"columns": …, "rows": …}, or just its rows.
        var s = spec
        if let inner = spec["table"] {
            if inner.object != nil { s = inner } else if inner.array != nil { s = ["rows": inner, "columns": spec["columns"] ?? .null] }
        }
        if let csv = s.first("csv", "tsv")?.text {
            let rows = Export.parseCSV(csv)
            guard let header = rows.first else { throw CommandError("the CSV is empty") }
            let hasHeader = s["header"]?.bool ?? true
            t.columns = hasHeader ? header : (0..<header.count).map(TableData.columnName)
            t.rows = hasHeader ? Array(rows.dropFirst()) : rows
            t.normalize()
            return
        }
        if let cols = s["columns"]?.cells { t.columns = cols }
        if let rows = s["rows"]?.array {
            let parsed = try parseRows(rows, columns: &t.columns)
            t.rows = replace ? parsed : t.rows + parsed
        }
        if t.columns.isEmpty { t.columns = ["A", "B"] }
        t.normalize()
    }

    /// Rows from [["EU", 10], …] or [{"Region": "EU", "Revenue": 10}, …].
    func parseRows(_ rows: [JSON], columns: inout [String]) throws -> [[String]] {
        var out: [[String]] = []
        for r in rows {
            switch r {
            case .array(let cells):
                out.append(cells.map { cellText($0) })
            case .object(let o):
                var row = [String](repeating: "", count: columns.count)
                for (k, v) in o.sorted(by: { $0.key < $1.key }) {
                    var c = TableData(columns: columns, rows: []).column(named: k)
                    if c == nil { columns.append(k); row.append(""); c = columns.count - 1 }
                    row[c!] = cellText(v)
                }
                out.append(row)
            case .string(let line):
                out.append(Export.parseCSV(line).first ?? [line])
            default:
                out.append([cellText(r)])
            }
        }
        return out
    }

    func cellText(_ v: JSON) -> String {
        switch v {
        case .number(let d): return Functions.plain(d)
        case .bool(let b): return b ? "TRUE" : "FALSE"
        case .string(let s): return s
        case .null: return ""
        default: return v.string()
        }
    }

    /// Outgoing links from a spec: "links": ["id", {"to": "id", "label": "cites"}], "cites": [...],
    /// and incoming ones: "linked_from": [...].
    func applyLinks(_ spec: JSON, from id: String, _ ctx: inout Context) throws {
        func items(_ v: JSON?) -> [(String, String?)] {
            guard let v else { return [] }
            if let a = v.array {
                return a.compactMap { e in
                    if let t = e.text { return (t, nil) }
                    if let to = e.first("to", "id", "target", "node", "from")?.text { return (to, e.first("label", "as", "relation", "type")?.text) }
                    return nil
                }
            }
            if let t = v.text { return t.split(separator: ",").map { (String($0).trimmingCharacters(in: .whitespaces), nil) } }
            if let to = v.first("to", "id", "target")?.text { return [(to, v.first("label", "as")?.text)] }
            return []
        }
        for (target, label) in items(spec.first("links", "link_to", "links_to", "connect", "connect_to", "edges")) {
            try linkOrWait(id, target, label, &ctx)
        }
        for (target, _) in items(spec["cites"]) { try linkOrWait(id, target, "cites", &ctx) }
        for (source, label) in items(spec.first("linked_from", "links_from", "from_nodes", "incoming")) {
            try linkOrWait(source, id, label, &ctx)
        }
    }

    /// Links two nodes. If one isn't there, the link waits for the end of the command, as a later step may add it: a
    /// link ahead of its node shouldn't cost an agent everything it sent along with it.
    func linkOrWait(_ a: String, _ b: String, _ label: String?, _ ctx: inout Context) throws {
        guard let na = ctx.board.resolve(a), let nb = ctx.board.resolve(b) else { ctx.waiting.append(Waiting(from: a, to: b, label: label)); return }
        if na.id == nb.id, !ctx.strict { ctx.report.warnings.append("\(na.id) can't link to itself, so that link was left out"); return }
        try link(from: a, to: b, label: label, &ctx)
    }

    /// Makes the links that were waiting and now have both ends. Gives back the others.
    func settle(_ ctx: inout Context) -> [Waiting] {
        let waiting = ctx.waiting
        ctx.waiting = []
        return waiting.filter { w in
            guard let a = ctx.board.resolve(w.from), let b = ctx.board.resolve(w.to) else { return true }
            guard a.id != b.id else { ctx.report.warnings.append("\(a.id) can't link to itself, so that link was left out"); return false }
            _ = try? link(from: w.from, to: w.to, label: w.label, &ctx)
            if w.said { ctx.report.linkedLater.append(w.text) }
            return false
        }
    }

    /// Why two nodes can't be linked: one isn't there.
    func missing(_ a: String, _ b: String, _ board: Board) -> String? {
        if board.resolve(a) == nil { return "no node '\(a)' to link from" + hint(a, board, slips: true) }
        if board.resolve(b) == nil { return "no node '\(b)' to link to" + hint(b, board, slips: true) }
        return nil
    }

    @discardableResult
    func link(from a: String, to b: String, label: String?, _ ctx: inout Context) throws -> String {
        guard let na = ctx.board.resolve(a), let nb = ctx.board.resolve(b) else { throw CommandError(missing(a, b, ctx.board) ?? "no such node to link") }
        guard na.id != nb.id else { throw CommandError("can't link \(na.id) to itself") }
        let lbl = label?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty.map { String($0.prefix(60)) }
        if let i = ctx.board.edges.firstIndex(where: { $0.from == na.id && $0.to == nb.id }) {
            if let lbl, ctx.board.edges[i].label != lbl { ctx.board.edges[i].label = lbl; ctx.report.updated.append(na.id) }
            return ctx.board.edges[i].id
        }
        var e = Edge(id: ctx.board.nextEdgeId(), from: na.id, to: nb.id, label: lbl)
        e.by = ctx.actor
        ctx.board.edges.append(e)
        ctx.report.linked.append("\(na.id)→\(nb.id)")
        return e.id
    }

    func hint(_ ref: String, _ board: Board, slips: Bool = false) -> String {
        let s = board.suggestions(for: ref, slips: slips)
        return s.isEmpty ? "" : " (did you mean \(s.map { "'\($0)'" }.joined(separator: " or "))?)"
    }

    func node(_ req: JSON, _ ctx: Context, keys: [String] = ["id", "node", "target", "name", "title"]) throws -> Node {
        for k in keys {
            if let ref = req[k]?.text, !ref.isEmpty {
                if let n = ctx.board.resolve(ref) { return n }
                throw CommandError("no node '\(ref)' on \(ctx.board.id)" + hint(ref, ctx.board))
            }
        }
        throw CommandError("which node? give \"id\" (or the node's title)")
    }

    /// Moves nodes into a group from its own spec: "members": ["rent", "power"].
    func applyMembers(_ spec: JSON, of id: String, _ ctx: inout Context) throws {
        guard let refs = spec.first("members", "children", "contains")?.strings, !refs.isEmpty else { return }
        guard ctx.board.node(id)?.kind == .group else { ctx.report.warnings.append("\(id) isn't a group, so nothing was put in it"); return }
        for ref in refs {
            guard let n = ctx.board.resolve(ref) else { ctx.report.warnings.append("no node '\(ref)' to put in \(id)" + hint(ref, ctx.board)); continue }
            guard n.id != id, !ctx.board.ancestors(of: id).contains(n.id) else { throw CommandError("\(n.id) contains \(id); a group can't go inside itself") }
            guard n.group != id, let i = ctx.board.index(of: n.id) else { continue }
            ctx.board.nodes[i].group = id
            if !ctx.unplaced.contains(n.id) { ctx.unplaced.append(n.id) }
            if !ctx.report.added.contains(n.id) { ctx.report.updated.append(n.id) }
        }
    }

    /// An update's spec, checked: one that brings nothing but the id is an error. (A model held to a tool's schema can
    /// lose every other field on the way, and "no change" would tell it the work was done.)
    func updateSpec(_ raw: JSON, _ id: String, _ ctx: inout Context) throws -> JSON {
        let (spec, unknown) = fields(of: raw)
        guard let o = spec.object, o.contains(where: { Self.fieldNames.contains($0.key) && !$0.value.isNull }) else {
            let got = (raw.object ?? [:]).filter { !["op", "actor", "agent"].contains($0.key) }.map(\.key).sorted().joined(separator: ", ")
            throw CommandError("nothing to change arrived for \(id), only \(got)" + (unknown.map { "; \($0)" } ?? "")
                + ". Send the new values with the id, like {\"id\": \"\(id)\", \"title\": \"…\", \"body\": \"…\"}. Fields: \(Self.mainFields.dropFirst(2).joined(separator: ", ")).")
        }
        if let unknown { ctx.report.warnings.append("\(id): \(unknown)") }
        return spec
    }

    func opUpdate(_ req: JSON, _ ctx: inout Context) throws -> String {
        if let list = req.first("nodes", "updates", "items")?.items {
            var done: [String] = [], same: [String] = [], failed: [String] = []
            for (k, raw) in list.enumerated() {
                let before = ctx
                do {
                    let n = try node(fields(of: raw).spec, ctx, keys: ["id", "node", "target"])
                    let spec = try updateSpec(raw, n.id, &ctx)
                    var copy = n
                    let changed = try applyFields(spec, &copy, &ctx, isNew: false)
                    if let i = ctx.board.index(of: n.id) { ctx.board.nodes[i] = copy }
                    let links = ctx.report.linked.count
                    try applyLinks(spec, from: copy.id, &ctx)
                    try applyMembers(spec, of: copy.id, &ctx)
                    if changed || ctx.report.linked.count > links { done.append(copy.id) } else { same.append(copy.id) }
                } catch let e as CommandError {
                    if list.count == 1 || ctx.strict { throw e }
                    ctx = before
                    failed.append(e.about(raw.first("id", "node", "target")?.text ?? "change \(k + 1)"))
                }
            }
            guard !(done + same).isEmpty else { throw CommandError(failed.isEmpty ? "update needs nodes: [{\"id\": \"…\", …}]" : failed.joined(separator: "; ")) }
            var parts: [String] = []
            if !done.isEmpty { parts.append("Updated \(done.count): \(done.joined(separator: ", "))") }
            if !same.isEmpty { parts.append("No change to \(same.joined(separator: ", ")) (already like that)") }
            if !failed.isEmpty { parts.append("\(failed.count) couldn't be changed: \(failed.joined(separator: "; "))") }
            return parts.joined(separator: ". ") + "."
        }
        let n = try node(fields(of: req).spec, ctx, keys: ["id", "node", "target"])
        let spec = try updateSpec(req, n.id, &ctx)
        var copy = n
        let touched = ctx.report.updated.count
        let changed = try applyFields(spec, &copy, &ctx, isNew: false)
        if let i = ctx.board.index(of: n.id) { ctx.board.nodes[i] = copy }
        let links = ctx.report.linked.count, waiting = ctx.waiting.count
        try applyLinks(spec, from: copy.id, &ctx)
        try applyMembers(spec, of: copy.id, &ctx)
        if !changed && ctx.report.linked.count == links && ctx.report.updated.count == touched {
            return ctx.waiting.count > waiting ? "\(copy.id) has a link to make." : "No change to \(copy.id): it was already like that."
        }
        return "Updated \(copy.id)."
    }

    func opDelete(_ req: JSON, _ ctx: inout Context) throws -> String {
        let refs = req.first("ids", "nodes", "id", "node")?.strings ?? []
        guard !refs.isEmpty else { throw CommandError("delete needs ids: [\"…\"]") }
        var ids = Set<String>()
        for r in refs {
            guard let n = ctx.board.resolve(r) else { ctx.report.warnings.append("no node '\(r)' to delete" + hint(r, ctx.board)); continue }
            ids.insert(n.id)
            if n.kind == .group && req["with_contents"]?.bool == true { ids.formUnion(ctx.board.descendants(of: n.id)) }
        }
        guard !ids.isEmpty else { throw CommandError("nothing to delete") }
        // Children of deleted groups move up to the group's parent.
        for i in ctx.board.nodes.indices {
            if let g = ctx.board.nodes[i].group, ids.contains(g), !ids.contains(ctx.board.nodes[i].id) {
                ctx.board.nodes[i].group = ctx.board.node(g)?.group
            }
        }
        ctx.board.removeNodes(ids)
        ctx.report.removed += ids.sorted()
        return "Deleted \(ids.count): \(ids.sorted().joined(separator: ", "))."
    }

    func opConnect(_ req: JSON, _ ctx: inout Context) throws -> String {
        var pairs: [(String, String, String?)] = []
        if let list = req.first("links", "edges", "pairs")?.items {
            for l in list {
                if let a = l.array, a.count >= 2, let f = a[0].text, let t = a[1].text { pairs.append((f, t, a.count > 2 ? a[2].text : nil)); continue }
                guard let f = l.first("from", "source", "a")?.text, let t = l.first("to", "target", "b")?.text else { throw CommandError("each link needs from and to") }
                pairs.append((f, t, l.first("label", "as", "relation", "type")?.text))
            }
        } else {
            guard let f = req.first("from", "source", "a")?.text else { throw CommandError("connect needs from and to") }
            let label = req.first("label", "as", "relation", "type")?.text
            guard let tos = req.first("to", "target", "b")?.strings, !tos.isEmpty else { throw CommandError("connect needs to") }
            for t in tos { pairs.append((f, t, label)) }
        }
        guard !pairs.isEmpty else { throw CommandError("connect needs from and to, or links: [{\"from\": \"…\", \"to\": \"…\"}]") }
        var made: [String] = [], later = 0
        for (f, t, l) in pairs {
            guard let a = ctx.board.resolve(f), let b = ctx.board.resolve(t) else {
                ctx.waiting.append(Waiting(from: f, to: t, label: l, said: ctx.moreToCome))
                later += 1
                continue
            }
            if a.id == b.id, pairs.count > 1, !ctx.strict { ctx.report.warnings.append("\(a.id) can't link to itself, so that link was left out"); continue }
            try link(from: f, to: t, label: l, &ctx)
            made.append("\(a.id) → \(b.id)\(l.map { " (\($0))" } ?? "")")
        }
        // One that can't be made doesn't hold up the others. When none can, it has failed, unless a later step may add its node.
        if made.isEmpty, later > 0, !ctx.moreToCome { throw CommandError(pairs.prefix(8).compactMap { missing($0.0, $0.1, ctx.board) }.joined(separator: "; ")) }
        let wait = later > 0 && ctx.moreToCome ? " \(later) \(later == 1 ? "link waits for its node" : "links wait for their nodes")." : ""
        return made.isEmpty && !wait.isEmpty ? String(wait.dropFirst()) : "Linked \(made.count)\(made.isEmpty ? "" : ": " + made.joined(separator: "; ")).\(wait)"
    }

    func opDisconnect(_ req: JSON, _ ctx: inout Context) throws -> String {
        if let eid = req.first("edge", "edge_id", "link_id")?.text {
            guard let i = ctx.board.edges.firstIndex(where: { $0.id == eid }) else { throw CommandError("no link with id \(eid)") }
            let e = ctx.board.edges.remove(at: i)
            ctx.report.unlinked.append("\(e.from)→\(e.to)")
            return "Removed link \(e.from) → \(e.to)."
        }
        guard let f = req.first("from", "source", "a")?.text, let t = req.first("to", "target", "b")?.text else {
            throw CommandError("disconnect needs from and to (or edge: id)")
        }
        guard let a = ctx.board.resolve(f) else { throw CommandError("no node '\(f)'" + hint(f, ctx.board)) }
        guard let b = ctx.board.resolve(t) else { throw CommandError("no node '\(t)'" + hint(t, ctx.board)) }
        let both = req["both"]?.bool ?? true
        let before = ctx.board.edges.count
        ctx.board.edges.removeAll { ($0.from == a.id && $0.to == b.id) || (both && $0.from == b.id && $0.to == a.id) }
        let removed = before - ctx.board.edges.count
        if removed == 0 {
            let calc = Calculator(board: ctx.board)
            if (calc.references[b.id] ?? []).contains(a.id) || (calc.references[a.id] ?? []).contains(b.id) {
                throw CommandError("\(a.id) and \(b.id) are linked by a formula; change the formula to remove that link")
            }
            throw CommandError("\(a.id) and \(b.id) are not linked")
        }
        ctx.report.unlinked.append("\(a.id)→\(b.id)")
        return "Removed \(removed) link\(removed == 1 ? "" : "s") between \(a.id) and \(b.id)."
    }

    func opGroup(_ req: JSON, _ ctx: inout Context) throws -> String {
        let refs = req.first("ids", "nodes", "members", "children")?.strings ?? []
        let title = req.first("title", "name", "label", "group")?.text?.trimmingCharacters(in: .whitespaces) ?? ""
        let members = try refs.map { r -> Node in
            guard let n = ctx.board.resolve(r) else { throw CommandError("no node '\(r)'" + hint(r, ctx.board)) }
            return n
        }
        var gid: String
        var isNew = false
        if let ref = req.first("id", "group_id")?.text, let g = ctx.board.resolve(ref), g.kind == .group {
            gid = g.id
        } else if !title.isEmpty, let g = ctx.board.group(named: title) {
            gid = g.id
        } else {
            guard !title.isEmpty else { throw CommandError("group needs a title (or the id of an existing group)") }
            gid = req["id"]?.text.map { Slug.isIdentifier($0) && ctx.board.index(of: $0) == nil ? $0 : ctx.board.uniqueNodeId(from: $0) } ?? ctx.board.uniqueNodeId(from: title)
            var g = Node(id: gid, kind: .group, title: title)
            g.by = ctx.actor
            g.created = Date()
            // The new group sits where its members' common parent is.
            let parents = Set(members.map { $0.group ?? "" })
            if parents.count == 1, let p = parents.first, !p.isEmpty { g.group = p }
            ctx.board.nodes.append(g)
            ctx.report.added.append(gid)
            isNew = true
        }
        if let c = req.first("color", "colour")?.text, let gi = ctx.board.index(of: gid) { ctx.board.nodes[gi].color = Palette.canonical(c) }
        if let b = req.first("body", "summary", "description")?.text, let gi = ctx.board.index(of: gid) { ctx.board.nodes[gi].body = b }
        for m in members where m.id != gid {
            guard !ctx.board.ancestors(of: gid).contains(m.id) else { throw CommandError("\(m.id) contains \(gid); a group can't go inside itself") }
            if let i = ctx.board.index(of: m.id) { ctx.board.nodes[i].group = gid; ctx.report.updated.append(m.id) }
        }
        let size = sizer(ctx.board)
        if isNew && members.allSatisfy({ ctx.unplaced.contains($0.id) }) {
            // Nothing in it has a place yet: it goes in the row of new sections, in the order they were made.
            ctx.unplaced.append(gid)
            ctx.newGroups.insert(gid)
        } else if isNew {
            Layout.wrapGroup(&ctx.board, gid, size: size)
        } else {
            Layout.fitGroups(&ctx.board, size: size)
        }
        return "\(isNew ? "Made" : "Added to") group \(gid)" + (members.isEmpty ? "." : " with \(members.map(\.id).joined(separator: ", ")).")
    }

    func opUngroup(_ req: JSON, _ ctx: inout Context) throws -> String {
        let g = try node(req, ctx)
        guard g.kind == .group else { throw CommandError("\(g.id) is not a group") }
        for i in ctx.board.nodes.indices where ctx.board.nodes[i].group == g.id { ctx.board.nodes[i].group = g.group }
        ctx.board.removeNodes([g.id])
        ctx.report.removed.append(g.id)
        return "Removed group \(g.id); its nodes stay where they are."
    }

    func tableNode(_ req: JSON, _ ctx: inout Context) throws -> Int {
        let n = try node(req, ctx, keys: ["id", "node", "table", "target"])
        guard let i = ctx.board.index(of: n.id) else { throw CommandError("no node \(n.id)") }
        if ctx.board.nodes[i].kind != .table {
            guard ctx.board.nodes[i].kind == .note || ctx.board.nodes[i].kind == .value else { throw CommandError("\(n.id) is a \(n.kind.rawValue), not a table") }
            ctx.board.nodes[i].kind = .table
        }
        if ctx.board.nodes[i].table == nil { ctx.board.nodes[i].table = TableData(columns: [], rows: []) }
        return i
    }

    func opSetTable(_ req: JSON, _ ctx: inout Context) throws -> String {
        let i = try tableNode(req, &ctx)
        var t = ctx.board.nodes[i].table!
        try fillTable(&t, from: req, replace: true)
        ctx.board.nodes[i].table = t
        ctx.board.nodes[i].updated = Date()
        ctx.report.updated.append(ctx.board.nodes[i].id)
        return "Table \(ctx.board.nodes[i].id) now has \(t.columnCount) columns and \(t.rowCount) rows."
    }

    func opSetCells(_ req: JSON, _ ctx: inout Context) throws -> String {
        let i = try tableNode(req, &ctx)
        var t = ctx.board.nodes[i].table!
        var cells: [(String, JSON)] = []
        if let o = req["cells"]?.object { cells = o.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 } }
        else if let a = req.first("cell", "address", "at")?.text, let v = req.first("input", "value", "formula") { cells = [(a, v)] }
        guard !cells.isEmpty else { throw CommandError("set_cells needs cells: {\"B2\": \"=A2*2\"}") }
        // Every address means the table as it is now, also when the same call renames the heading it uses.
        let places = try cells.map { addr, v in
            guard let p = t.address(addr) else { throw CommandError("bad cell address '\(addr)' (use A1 style: column letter, row number; row 1 is under the headings, row 0 is the headings)") }
            return (addr, p, v)
        }
        for (addr, p, v) in places {
            // A mistyped row number would fill the table with empty rows up to it: a billion of them freeze the app.
            guard p.row < t.rowCount + 1_000, p.col < t.columnCount + 100 else {
                throw CommandError("\(addr) is far outside \(ctx.board.nodes[i].id), which has \(t.columnCount) columns and \(t.rowCount) rows (add_rows adds rows at the end)")
            }
            var text = cellText(v)
            if p.row < 0 {
                while t.columns.count <= p.col { t.columns.append(TableData.columnName(t.columns.count)) }
                t.columns[p.col] = text.trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            if req["formula"] != nil, !text.hasPrefix("=") { text = "=" + text }
            t.setCell(p.row, p.col, text)
        }
        t.normalize()
        ctx.board.nodes[i].table = t
        ctx.board.nodes[i].updated = Date()
        ctx.report.updated.append(ctx.board.nodes[i].id)
        return "Set \(cells.count) cell\(cells.count == 1 ? "" : "s") in \(ctx.board.nodes[i].id)."
    }

    func opAddRows(_ req: JSON, _ ctx: inout Context) throws -> String {
        let i = try tableNode(req, &ctx)
        var t = ctx.board.nodes[i].table!
        var rows = req.first("rows", "row")?.array ?? []
        if rows.isEmpty, let r = req["row"], case .object = r { rows = [r] }
        guard !rows.isEmpty else { throw CommandError("add_rows needs rows: [[…], …] or [{column: value}, …]") }
        let parsed = try parseRows(rows, columns: &t.columns)
        t.rows += parsed
        t.normalize()
        ctx.board.nodes[i].table = t
        ctx.board.nodes[i].updated = Date()
        ctx.report.updated.append(ctx.board.nodes[i].id)
        return "Added \(parsed.count) row\(parsed.count == 1 ? "" : "s") to \(ctx.board.nodes[i].id) (now \(t.rowCount))."
    }

    // MARK: layout

    func opTidy(_ req: JSON, _ ctx: inout Context) -> String {
        placeNewNodes(&ctx)
        var o = TidyOptions()
        if let d = LayoutDirection.parse(req.first("direction", "dir", "flow")?.text) { o.direction = d }
        if let s = req.first("spacing", "gap", "density") {
            switch s.text?.lowercased() {
            case "tight", "compact", "dense": o.spacing = 0.7
            case "roomy", "loose", "wide", "airy": o.spacing = 1.5
            case "normal", "default": o.spacing = 1
            default: o.spacing = max(0.4, min(3, s.double ?? 1))
            }
        }
        o.groupBy = req.first("group_by", "groupBy", "cluster_by", "by")?.text
        if let ids = req.first("ids", "nodes", "only", "selection")?.strings, !ids.isEmpty { o.only = Set(ids) }
        o.order = req.first("order", "sections", "section_order")?.strings ?? []
        let calc = Calculator(board: ctx.board)
        let r = Layout.tidy(&ctx.board, options: o, links: calc.formulaLinks, size: sizer(ctx.board))
        if r.moved > 0 { ctx.report.notes.append("tidied \(r.moved) node\(r.moved == 1 ? "" : "s")") }
        ctx.report.added += r.groupsCreated
        for name in r.notFound { ctx.report.warnings.append("no section '\(name)' to put in order" + hint(name, ctx.board)) }
        if let b = r.bounds { ctx.report.data["bounds"] = ["x": .number(b.x), "y": .number(b.y), "w": .number(b.w), "h": .number(b.h)] }
        var done = "Tidied the board: \(r.moved) node\(r.moved == 1 ? "" : "s") moved" + (r.groupsCreated.isEmpty ? "" : ", made groups \(r.groupsCreated.joined(separator: ", "))") + "."
        if !o.order.isEmpty {
            let sections = Reading.members(of: nil, in: ctx.board).filter { $0.kind == .group }.map(\.title)
            if !sections.isEmpty { done += " Its sections now read: \(sections.joined(separator: " · "))." }
            if r.moved == 0 && r.ranked > 0 { ctx.report.notes.append("reordered the sections") }
        }
        return done
    }

    func opUntangle(_ ctx: inout Context) -> String {
        placeNewNodes(&ctx)
        let moved = Layout.untangle(&ctx.board, size: sizer(ctx.board))
        ctx.report.notes.append("untangled \(moved) node\(moved == 1 ? "" : "s")")
        return moved == 0 ? "Nothing overlapped." : "Moved \(moved) node\(moved == 1 ? "" : "s") apart."
    }

    /// Gives new nodes without x/y a place: inside their group, next to what they link to, or in
    /// a column to the right of the board.
    func placeNewNodes(_ ctx: inout Context) {
        guard !ctx.unplaced.isEmpty else { return }
        let size = sizer(ctx.board)
        let pending = Set(ctx.unplaced)
        let newGroups = ctx.newGroups
        var obstacles = ctx.board.nodes.filter { !pending.contains($0.id) && $0.group == nil }.map { Layout.rect(of: $0, size) }
        let content = Rect.bounding(obstacles)
        var column = Point((content?.maxX ?? -120) + 120, content?.minY ?? 0)
        var columnBottom = column.y
        var placed = Set<String>()

        /// Puts a node at a spot; a group takes everything inside it along.
        func setOrigin(_ id: String, _ p: Point) {
            guard let n = ctx.board.node(id) else { return }
            Layout.move(&ctx.board, id, dx: p.x - n.x, dy: p.y - n.y)
        }

        func placeInGroup(_ id: String) {
            guard let i = ctx.board.index(of: id), let g = ctx.board.nodes[i].group, let gi = ctx.board.index(of: g) else { return }
            let gr = Layout.rect(of: ctx.board.nodes[gi], size)
            let siblings = ctx.board.nodes.filter { $0.group == g && $0.id != id && (!pending.contains($0.id) || placed.contains($0.id)) }
            let bottom = siblings.map { Layout.rect(of: $0, size).maxY }.max()
            setOrigin(id, Point(gr.x + Layout.padLeft, bottom.map { $0 + 20 } ?? (gr.y + Layout.padTop)))
            placed.insert(id)
        }

        func placeFree(_ id: String) {
            guard let i = ctx.board.index(of: id) else { return }
            let n = ctx.board.nodes[i]
            let s = n.kind == .group ? Size(n.w ?? Layout.defaultGroupSize.w, n.h ?? Layout.defaultGroupSize.h) : size(n)
            let spot: Point
            let linkedIds = ctx.board.edges.filter { $0.from == id || $0.to == id }.map { $0.from == id ? $0.to : $0.from }
            if let other = linkedIds.compactMap({ ctx.board.node($0) }).first(where: { ($0.group == nil) && (!pending.contains($0.id) || placed.contains($0.id)) }) {
                let r = Layout.rect(of: other, size)
                let outgoing = ctx.board.edges.contains { $0.from == other.id && $0.to == id }
                spot = Layout.freeSpot(for: s, near: Point(outgoing ? r.maxX + 90 : r.x - s.w - 90, r.y), avoiding: obstacles, margin: 20)
            } else {
                if columnBottom - column.y > 1400 {
                    column = Point(column.x + 330, content?.minY ?? 0)
                    columnBottom = column.y
                }
                spot = Layout.freeSpot(for: s, near: Point(column.x, columnBottom), avoiding: obstacles, margin: 16)
                columnBottom = max(columnBottom, spot.y + s.h + 24)
            }
            setOrigin(id, Point(spot.x.rounded(), spot.y.rounded()))
            placed.insert(id)
            obstacles.append(Rect(spot.x, spot.y, s.w, s.h))
        }

        // 1. New nodes in groups that were already there (and already placed). The groups are
        //    fitted once all are placed: until then the rest still sit at 0,0.
        var grown = Set<String>()
        for id in ctx.unplaced where !newGroups.contains(id) {
            if let g = ctx.board.node(id)?.group, !newGroups.contains(g), !pending.contains(g) {
                placeInGroup(id)
                grown.insert(g)
            }
        }
        if !grown.isEmpty { Layout.fitGroups(&ctx.board, size: size, only: grown) }
        // 2. New groups, in a row below the board in the order they were made (so tidy reads them
        //    in that order), each wrapped around what goes in it.
        var rowX = content?.minX ?? 0
        let rowY = (content?.maxY ?? -160) + 160
        for gid in ctx.unplaced where newGroups.contains(gid) {
            if ctx.board.node(gid)?.group != nil {
                placeInGroup(gid)
                for id in ctx.unplaced where ctx.board.node(id)?.group == gid && !placed.contains(id) { placeInGroup(id) }
                Layout.wrapGroup(&ctx.board, gid, size: size)
                continue
            }
            guard ctx.board.index(of: gid) != nil else { continue }
            setOrigin(gid, Point(rowX, rowY))
            placed.insert(gid)
            for id in ctx.unplaced where ctx.board.node(id)?.group == gid && !placed.contains(id) { placeInGroup(id) }
            Layout.wrapGroup(&ctx.board, gid, size: size)
            if let g = ctx.board.node(gid) {
                // wrapGroup keeps it where its members are; line it up in the row again.
                let r = Layout.rect(of: g, size)
                Layout.move(&ctx.board, gid, dx: rowX - r.x, dy: rowY - r.y)
                obstacles.append(Rect(rowX, rowY, r.w, r.h))
                rowX += r.w + 80
            }
        }
        if let all = Rect.bounding(obstacles), newGroups.contains(where: { ctx.board.node($0)?.group == nil }) {
            column = Point(max(column.x, all.maxX + 120), content?.minY ?? 0)
            columnBottom = column.y
        }
        // 3. Everything else.
        for id in ctx.unplaced where !placed.contains(id) {
            if ctx.board.node(id)?.group != nil { placeInGroup(id) } else { placeFree(id) }
        }
        Layout.fitGroups(&ctx.board, size: size)
        ctx.unplaced = []
        ctx.newGroups = []
    }

    // MARK: reading

    func opRead(_ req: JSON, _ ctx: inout Context) throws -> String {
        let calc = Calculator(board: ctx.board)
        let format = (req.first("format", "as")?.text ?? "outline").lowercased()
        switch format {
        case "json":
            var b = ctx.board
            b.stampResults(calc)
            guard req["detail"]?.bool == true else {
                ctx.report.data["board"] = Export.json(b)
                return "Board \(b.id) as JSON is in data.board (\(b.nodes.count) nodes, in reading order). Positions, dates and authors are left out; detail: true gives them."
            }
            b.activity = Array(b.activity.suffix(20))
            ctx.report.data["board"] = JSON.from(b)
            return "Board \(b.id) as JSON is in data.board (\(b.nodes.count) nodes)."
        case "markdown", "md":
            let boardId = ctx.board.id
            let t = Export.markdown(ctx.board, calc: calc, assetURL: { self.host.assetURL(boardId, $0) })
            ctx.report.data["text"] = .string(t)
            return t
        default:
            let t = Export.outline(ctx.board, calc: calc, detail: req["detail"]?.bool ?? false)
            ctx.report.data["text"] = .string(t)
            return t
        }
    }

    func opEvaluate(_ req: JSON, _ ctx: inout Context) throws -> String {
        guard let e = req.first("expr", "expression", "formula", "input", "q")?.text, !e.isEmpty else { throw CommandError("evaluate needs expr, like \"SUM(sales.revenue)\"") }
        let calc = Calculator(board: ctx.board)
        let v = calc.evaluate(expression: e)
        let shown = Display.string(v)
        ctx.report.data["value"] = v.json
        ctx.report.data["display"] = .string(shown)
        if let err = v.error { return "\(e) → \(err.code) \(err.message)" }
        return "\(e) = \(shown)"
    }

    func opFind(_ req: JSON, _ ctx: inout Context) throws -> String {
        let q = (req.first("query", "q", "text", "search")?.text ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        let kind = req["kind"]?.text.flatMap(NodeKind.parse)
        let tag = req["tag"]?.text?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard !q.isEmpty || kind != nil || tag != nil else { throw CommandError("find needs a query (or kind / tag)") }
        let calc = Calculator(board: ctx.board)
        var hits: [(Int, Node, String)] = []
        for n in ctx.board.nodes {
            if let kind, n.kind != kind { continue }
            if let tag, !n.tags.contains(where: { $0.lowercased() == tag }) { continue }
            var score = 0
            var snippet = ""
            if q.isEmpty { score = 1 }
            else {
                if n.title.lowercased() == q || n.id == q { score = 100 }
                else if n.title.lowercased().contains(q) { score = 60 }
                else if n.id.contains(q) { score = 50 }
                if n.tags.contains(where: { $0.lowercased() == q }) { score = max(score, 45) }
                if let b = n.body, let r = b.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
                    score = max(score, 30)
                    let start = b.index(r.lowerBound, offsetBy: -40, limitedBy: b.startIndex) ?? b.startIndex
                    let end = b.index(r.upperBound, offsetBy: 60, limitedBy: b.endIndex) ?? b.endIndex
                    snippet = (start == b.startIndex ? "" : "…") + b[start..<end].replacingOccurrences(of: "\n", with: " ") + (end == b.endIndex ? "" : "…")
                }
                if score == 0, let u = n.url, u.lowercased().contains(q) { score = 25 }
                if score == 0, let i = n.input, i.lowercased().contains(q) { score = 20 }
                if score == 0, let t = n.table, t.columns.contains(where: { $0.lowercased().contains(q) }) || t.rows.contains(where: { $0.contains { $0.lowercased().contains(q) } }) { score = 15 }
            }
            if score > 0 { hits.append((score, n, snippet)) }
        }
        hits.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.title < $1.1.title }
        let top = hits.prefix(req["limit"]?.int ?? 30)
        ctx.report.data["matches"] = .array(top.map { h in
            let n = h.1
            func ends(_ edges: [Edge], _ key: String, _ end: (Edge) -> String) -> JSON { .array(edges.map { [key: .string(end($0)), "label": .str($0.label)] }) }
            return ["id": .string(n.id), "kind": .string(n.kind.rawValue), "title": .string(n.title), "snippet": .str(h.2.nilIfEmpty),
                    "group": .str(n.group), "value": n.kind == .value ? .string(calc.display(n)) : .null,
                    "input": n.kind == .value ? .str(n.input) : .null, "format": .str(n.format), "url": .str(n.url),
                    "links_out": ends(ctx.board.edges.filter { $0.from == n.id }, "to") { $0.to },
                    "links_in": ends(ctx.board.edges.filter { $0.to == n.id }, "from") { $0.from }]
        })
        if top.isEmpty { return "No matches." }
        return top.map { h in
            var line = "\(h.1.id)  [\(h.1.kind.rawValue)]  \(h.1.title)" + (h.1.kind == .value ? " = \(calc.display(h.1))" : "")
            if !h.2.isEmpty { line += "\n    \(h.2)" }
            let more = facts(h.1, ctx.board)
            return line + (more.isEmpty ? "" : "\n    \(more)")
        }.joined(separator: "\n") + (hits.count > top.count ? "\n… \(hits.count - top.count) more" : "")
    }

    /// What a node's title doesn't say, on one line: "in prices · input $115 · format currency · → bnef_2024 (cites) · ← cover (shows)".
    func facts(_ n: Node, _ board: Board) -> String {
        var parts: [String] = []
        if let g = n.group { parts.append("in \(g)") }
        if let u = n.url, !u.isEmpty { parts.append(u) }
        if n.kind == .value {
            if n.format != nil || n.decimals != nil || n.isFormula, let i = n.input { parts.append("input \(i.trimmingCharacters(in: .whitespaces))") }
            if let f = n.format { parts.append("format \(f)") }
            if let d = n.decimals { parts.append("decimals \(d)") }
            if let u = n.unit { parts.append("unit \(u)") }
        }
        if n.kind == .image { parts.append(n.image.map { "picture \($0)" } ?? "no picture") }
        parts += board.edges.filter { $0.from == n.id }.map { "→ \($0.to)" + ($0.label.map { " (\($0))" } ?? "") }
        parts += board.edges.filter { $0.to == n.id }.map { "← \($0.from)" + ($0.label.map { " (\($0))" } ?? "") }
        return parts.joined(separator: " · ")
    }

    func opGetNode(_ req: JSON, _ ctx: inout Context) throws -> String {
        let n = try node(req, ctx)
        let calc = Calculator(board: ctx.board)
        var j = JSON.from(n)
        if case .object(var o) = j {
            o["display"] = .string(calc.display(n))
            if n.kind == .value || n.kind == .table { o["value"] = calc.value(of: n.id).json }
            if let p = calc.problem(n) { o["problem"] = .string("\(p.code) \(p.message)") }
            o["links_out"] = .array(ctx.board.edges.filter { $0.from == n.id }.map { ["to": .string($0.to), "label": .str($0.label), "edge": .string($0.id)] })
            o["links_in"] = .array(ctx.board.edges.filter { $0.to == n.id }.map { ["from": .string($0.from), "label": .str($0.label), "edge": .string($0.id)] })
            o["reads"] = .list(calc.references[n.id] ?? [])
            o["read_by"] = .list(ctx.board.nodes.filter { (calc.references[$0.id] ?? []).contains(n.id) }.map(\.id))
            if n.kind == .group { o["members"] = .list(ctx.board.children(of: n.id).map(\.id)) }
            j = .object(o)
        }
        ctx.report.data["node"] = j
        var text = Export.outlineLine(n, board: ctx.board, calc: calc, detail: true, indent: "")
        for e in ctx.board.edges where e.to == n.id { text += "    ← \(e.from)" + (e.label.map { " (\($0))" } ?? "") + "\n" }
        var more: [String] = []
        if let g = n.group.flatMap({ ctx.board.node($0) }) { more.append("in the group \(g.id): \(g.title)") }
        if n.kind == .group { more.append("holds " + (ctx.board.children(of: n.id).map(\.id).joined(separator: ", ").nilIfEmpty ?? "nothing")) }
        if n.kind == .value, let i = n.input, !n.isFormula { more.append("input \(i)") }
        if let f = n.format { more.append("format \(f)") }
        if let d = n.decimals { more.append("decimals \(d)") }
        if let u = n.unit { more.append("unit \(u)") }
        let readBy = ctx.board.nodes.filter { (calc.references[$0.id] ?? []).contains(n.id) }.map(\.id)
        if !readBy.isEmpty { more.append("used by \(readBy.joined(separator: ", "))") }
        if let p = calc.problem(n) { more.append("problem: \(p.code) \(p.message)") }
        return text + (more.isEmpty ? "" : "    " + more.joined(separator: "\n    ") + "\n")
    }

    func opValues(_ ctx: inout Context) -> String {
        let calc = Calculator(board: ctx.board)
        var o: [String: JSON] = [:]
        var lines: [String] = []
        for n in ctx.board.nodes where n.kind == .value {
            let shown = calc.display(n)
            o[n.id] = ["display": .string(shown), "value": calc.value(of: n.id).json, "input": .str(n.input)]
            lines.append("\(n.id) = \(shown)" + (n.isFormula ? "   \(n.input!)" : ""))
        }
        ctx.report.data["values"] = .object(o)
        return lines.isEmpty ? "No value nodes." : lines.joined(separator: "\n")
    }

    // MARK: renaming

    /// Renames a node id everywhere it is used: links, groups, formulas and {{ }} parts.
    public func renameReferences(_ board: inout Board, from old: String, to new: String) {
        CommandEngine.rename(&board, from: old, to: new)
    }

    public static func rename(_ board: inout Board, from old: String, to new: String) {
        for i in board.edges.indices {
            if board.edges[i].from == old { board.edges[i].from = new }
            if board.edges[i].to == old { board.edges[i].to = new }
        }
        for i in board.nodes.indices {
            if board.nodes[i].group == old { board.nodes[i].group = new }
            if let inp = board.nodes[i].input { board.nodes[i].input = Formula.renameId(in: inp, from: old, to: new) }
            if let b = board.nodes[i].body { board.nodes[i].body = Formula.renameIdInTemplates(b, from: old, to: new) }
            if var t = board.nodes[i].table {
                for r in t.rows.indices { for c in t.rows[r].indices { t.rows[r][c] = Formula.renameId(in: t.rows[r][c], from: old, to: new) } }
                board.nodes[i].table = t
            }
        }
    }

    func renameTitleReferences(_ board: inout Board, from old: String, to new: String, skip: String) {
        for i in board.nodes.indices {
            if let inp = board.nodes[i].input, inp.contains("[") { board.nodes[i].input = Formula.renameTitle(in: inp, from: old, to: new) }
            if var t = board.nodes[i].table {
                for r in t.rows.indices { for c in t.rows[r].indices where t.rows[r][c].contains("[") { t.rows[r][c] = Formula.renameTitle(in: t.rows[r][c], from: old, to: new) } }
                board.nodes[i].table = t
            }
        }
    }
}

extension Board {
    /// Saves each value node's displayed result in the file, for readers without the engine.
    public mutating func stampResults(_ calc: Calculator) {
        for i in nodes.indices {
            if nodes[i].kind == .value {
                let shown = calc.display(nodes[i])
                nodes[i].result = (nodes[i].isFormula || nodes[i].format != nil) ? shown : nil
            } else {
                nodes[i].result = nil
            }
        }
    }
}
