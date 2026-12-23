import Foundation
import NodeCore

// chimeranode: chimeraNODE from the command line, for people and local agents.

let usage = """
chimeranode \(version) — drive chimeraNODE boards from the command line (and as an MCP server).
Talks to the chimeraNODE app when it is open (changes show up live); otherwise edits the board
files directly.

Usage: chimeranode <command> [arguments] [options]

Boards
  boards                          list boards
  new <title> [--summary text]    make a board (or use the one with that title)
  show [board] [--md|--json] [--detail]
                                  read a board (an outline by default; --json leaves out
                                  positions, dates and authors unless you add --detail)
  open [board] [--node id]        show a board in the app
  rename-board <title> [--summary text]
  delete-board <board>            move a board to the trash folder

Nodes  (add -b <board> to any of these, or set CHIMERANODE_BOARD)
  add <kind> <title> [fields]     kind: note, value, table, source, group, image
  note|value|source|table|group|image <title> [fields]
                                  shorthand for add
      fields: --body text  --input "=a+b" | --value 42  --url u  --tags a,b  --group "Title"
              --color green|ice|amber|brick|violet|rose|slate  --id my_id
              --link id[:label] (repeat)  --cite source_id (repeat)
              --format percent|currency|compact|number  --decimals 1  --unit kWh
              --columns "A,B"  --row "1,2" (repeat)  --csv file.csv   --x 0 --y 0  --pin
              --file photo.jpg (image: copied into the board)
              --no-dedupe (make a new node even if one has the same title)
  set <node> [fields] [--new-id id] [--append text]
                                  change a node
  rm <node>...                    delete nodes
  link <from> <to> [--label l]    link two nodes
  unlink <from> <to>
  group <title> <node>... [--body text] [--color c]
                                  put nodes in a section; --body introduces it
  ungroup <group>
  cell <table> <A1> <input>       set a table cell (row 1 is under the headings, B0 is a heading)
  rows <table> --row "a,b"...     append rows

Reading and maths
  get <node>                      one node in full
  find <text> [--kind k] [--tag t]
  eval <expression>               e.g. eval "SUM(sales.revenue) * 1.2"
  values                          every value node's result

Layout
  tidy [--down] [--spacing tight|roomy] [--group-by tag|kind] [--only id,id]
       [--order "Section,Section"] auto-arrange the board; --order says which sections to read first
  untangle                        only push overlapping nodes apart

More
  log <text>                      write in the board's activity log
  apply [file|-]                  run JSON ops: one op, a list of ops, or {"ops": [...]}
  export [--md|--json|--outline|--csv <table>] [-o file]
  render <out.png> [--scale 2]    save a picture of the board
  import <file.csv> [--title t] [--id id]
                                  add a CSV file as a table node
  guide                           how to build good boards (for agents)
  ops                             every JSON op
  mcp                             run as an MCP server on stdin/stdout
  status                          is the app running, where are the files

Options
  -b, --board <board>   board id or title (default: CHIMERANODE_BOARD, the board open in
                        the app, or the most recently changed board)
  --json                print the full JSON result
  --agent <name>        who is making changes (default: CHIMERANODE_AGENT or "agent")
  --offline             edit the files even if the app is running
  --home <dir>          board folder (default: CHIMERANODE_HOME or
                        ~/Library/Application Support/chimeraNODE)
"""

// MARK: Arguments

struct Args {
    var positional: [String] = []
    var options: [String: [String]] = [:]
    var flags: Set<String> = []

    static let booleans: Set<String> = ["json", "offline", "help", "h", "md", "markdown", "detail", "down", "right", "pin", "pinned",
                                        "no-dedupe", "atomic", "outline", "version", "quiet", "q", "with-contents", "formula-cells"]
    static let short: [String: String] = ["b": "board", "o": "out", "t": "title", "h": "help", "q": "quiet"]

    init(_ argv: [String]) {
        var i = 0
        var rest = false
        while i < argv.count {
            let a = argv[i]
            if rest || !a.hasPrefix("-") || a == "-" || Double(a) != nil {
                positional.append(a)
                i += 1
                continue
            }
            if a == "--" { rest = true; i += 1; continue }
            var name = a.hasPrefix("--") ? String(a.dropFirst(2)) : String(a.dropFirst())
            var inline: String?
            if let eq = name.firstIndex(of: "=") {
                inline = String(name[name.index(after: eq)...])
                name = String(name[..<eq])
            }
            if !a.hasPrefix("--"), let long = Args.short[name] { name = long }
            if Args.booleans.contains(name) && inline == nil {
                flags.insert(name)
                i += 1
                continue
            }
            if let v = inline {
                options[name, default: []].append(v)
                i += 1
            } else if i + 1 < argv.count {
                options[name, default: []].append(argv[i + 1])
                i += 2
            } else {
                flags.insert(name)
                i += 1
            }
        }
    }

    func value(_ names: String...) -> String? { for n in names { if let v = options[n]?.last { return v } }; return nil }
    func values(_ names: String...) -> [String] { names.flatMap { options[$0] ?? [] } }
    func has(_ name: String) -> Bool { flags.contains(name) || options[name] != nil }
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("chimeranode: \(message)\n".utf8))
    exit(code)
}

func absolute(_ path: String) -> String {
    let p = (path as NSString).expandingTildeInPath
    return p.hasPrefix("/") ? p : FileManager.default.currentDirectoryPath + "/" + p
}

func readInput(_ path: String) -> String {
    if path == "-" {
        return String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    }
    guard let d = FileManager.default.contents(atPath: absolute(path)) else { fail("can't read \(path)") }
    return String(decoding: d, as: UTF8.self)
}

// MARK: Building commands

/// Node fields from options.
func nodeFields(_ a: Args, into o: inout [String: JSON]) {
    if let v = a.value("title") { o["title"] = .string(v) }
    if let v = a.value("body", "text") { o["body"] = .string(v) }
    if let v = a.value("append") { o["append"] = .string(v) }
    if let v = a.value("input", "value") { o["input"] = .string(v) }
    if let v = a.value("formula") { o["formula"] = .string(v) }
    if let v = a.value("url") { o["url"] = .string(v) }
    if let v = a.value("file", "image", "picture") { o["file"] = .string(absolute(v)) }
    if let v = a.value("tags") { o["tags"] = .string(v) }
    if let v = a.value("tag") { o["add_tags"] = .string(v) }
    if let v = a.value("group", "in") { o["group"] = .string(v) }
    if let v = a.value("color", "colour") { o["color"] = .string(v) }
    if let v = a.value("id") { o["id"] = .string(v) }
    if let v = a.value("new-id", "rename") { o["new_id"] = .string(v) }
    if let v = a.value("format") { o["format"] = .string(v) }
    if let v = a.value("decimals") { o["decimals"] = .string(v) }
    if let v = a.value("unit") { o["unit"] = .string(v) }
    if let v = a.value("currency") { o["currency"] = .string(v) }
    if let v = a.value("x") { o["x"] = .string(v) }
    if let v = a.value("y") { o["y"] = .string(v) }
    if let v = a.value("width", "w") { o["w"] = .string(v) }
    if a.has("pin") || a.has("pinned") { o["pinned"] = true }
    if let v = a.value("unpin") { _ = v; o["pinned"] = false }
    if let v = a.value("columns", "cols") { o["columns"] = .string(v) }
    let rows = a.values("row")
    if !rows.isEmpty { o["rows"] = .array(rows.map { .string($0) }) }
    if let f = a.value("csv") { o["csv"] = .string(readInput(f)) }
    let links = a.values("link", "to")
    if !links.isEmpty {
        o["links"] = .array(links.map { l in
            if let c = l.firstIndex(of: ":") { return ["to": .string(String(l[..<c])), "label": .string(String(l[l.index(after: c)...]))] }
            return .string(l)
        })
    }
    let cites = a.values("cite")
    if !cites.isEmpty { o["cites"] = .list(cites) }
    if a.has("no-dedupe") { o["dedupe"] = false }
}

/// The JSON command for a command line, or nil for commands handled here.
func command(_ verb: String, _ a: Args) -> JSON? {
    let p = a.positional
    var o: [String: JSON] = [:]
    if let b = a.value("board") ?? ProcessInfo.processInfo.environment["CHIMERANODE_BOARD"] { o["board"] = .string(b) }
    func need(_ n: Int, _ what: String) { if p.count < n { fail("\(verb) needs \(what). See chimeranode help.") } }
    func boardFromPositional() { if let first = p.first, o["board"] == nil { o["board"] = .string(first) } }

    switch verb {
    case "boards", "ls", "list":
        o["op"] = "list_boards"
    case "new", "create":
        need(1, "a title")
        o["op"] = "create_board"
        o["title"] = .string(p.joined(separator: " "))
        if let s = a.value("summary") { o["summary"] = .string(s) }
    case "show", "read", "cat", "outline":
        boardFromPositional()
        o["op"] = "read_board"
        o["format"] = .string(a.has("json") ? "json" : (a.has("md") || a.has("markdown") ? "markdown" : "outline"))
        if a.has("detail") { o["detail"] = true }
    case "open", "focus":
        boardFromPositional()
        o["op"] = "open"
        if let n = a.value("node") { o["ids"] = .string(n) }
    case "rename-board", "retitle":
        need(1, "a title")
        o["op"] = "rename_board"
        o["title"] = .string(p.joined(separator: " "))
        if let s = a.value("summary") { o["summary"] = .string(s) }
    case "delete-board":
        need(1, "the board")
        o["op"] = "delete_board"
        o["board"] = .string(p[0])
    case "add", "note", "value", "formula", "source", "table", "group-node", "frame", "image", "photo", "picture":
        var rest = p
        o["op"] = "add"
        if verb == "add" {
            need(1, "a kind and a title (e.g. add note \"An idea\")")
            if NodeKind.parse(rest[0]) != nil && rest.count >= 2 { o["kind"] = .string(rest.removeFirst()) }
            else if NodeKind.parse(rest[0]) != nil && a.value("title") != nil { o["kind"] = .string(rest.removeFirst()) }
        } else {
            o["kind"] = .string(verb == "formula" ? "value" : (verb == "group-node" || verb == "frame" ? "group" : (verb == "photo" || verb == "picture" ? "image" : verb)))
        }
        if !rest.isEmpty { o["title"] = .string(rest.joined(separator: " ")) }
        nodeFields(a, into: &o)
        if verb == "formula", let i = o["input"]?.text, !i.hasPrefix("=") { o["input"] = .string("=" + i) }
    case "set", "update", "edit":
        need(1, "a node")
        o["op"] = "update"
        o["id"] = .string(p[0])
        nodeFields(a, into: &o)
        if p.count > 1 && o["title"] == nil { o["title"] = .string(p.dropFirst().joined(separator: " ")) }
    case "rm", "delete", "remove":
        need(1, "the nodes to delete")
        o["op"] = "delete"
        o["ids"] = .list(p)
        if a.has("with-contents") { o["with_contents"] = true }
    case "link", "connect":
        need(2, "from and to")
        o["op"] = "connect"
        o["from"] = .string(p[0])
        o["to"] = .list(Array(p.dropFirst()))
        if let l = a.value("label", "as") { o["label"] = .string(l) }
    case "unlink", "disconnect":
        need(2, "from and to")
        o["op"] = "disconnect"
        o["from"] = .string(p[0])
        o["to"] = .string(p[1])
    case "group":
        need(1, "a title")
        o["op"] = "group"
        o["title"] = .string(p[0])
        o["ids"] = .list(Array(p.dropFirst()))
        if let c = a.value("color") { o["color"] = .string(c) }
        if let b = a.value("body", "text") { o["body"] = .string(b) }
    case "ungroup":
        need(1, "the group")
        o["op"] = "ungroup"
        o["id"] = .string(p[0])
    case "cell":
        need(3, "a table, a cell and its input (cell sales B2 \"=A2*2\")")
        o["op"] = "set_cells"
        o["id"] = .string(p[0])
        o["cells"] = .object([p[1]: .string(p.dropFirst(2).joined(separator: " "))])
    case "rows":
        need(1, "the table")
        o["op"] = "add_rows"
        o["id"] = .string(p[0])
        o["rows"] = .array(a.values("row").map { .string($0) })
    case "get", "node", "inspect":
        need(1, "a node")
        o["op"] = "get_node"
        o["id"] = .string(p[0])
    case "find", "search":
        o["op"] = "find"
        o["query"] = .string(p.joined(separator: " "))
        if let k = a.value("kind") { o["kind"] = .string(k) }
        if let t = a.value("tag") { o["tag"] = .string(t) }
    case "eval", "calc":
        need(1, "an expression")
        o["op"] = "evaluate"
        o["expr"] = .string(p.joined(separator: " "))
    case "values":
        boardFromPositional()
        o["op"] = "values"
    case "tidy", "layout", "arrange":
        boardFromPositional()
        o["op"] = "tidy"
        if a.has("down") { o["direction"] = "down" }
        if let d = a.value("direction") { o["direction"] = .string(d) }
        if let s = a.value("spacing") { o["spacing"] = .string(s) }
        if let g = a.value("group-by", "by") { o["group_by"] = .string(g) }
        if let only = a.value("only", "ids") { o["ids"] = .string(only) }
        // Once with commas, or once per section (for titles that have commas).
        let order = a.values("order")
        if !order.isEmpty { o["order"] = order.count == 1 ? .string(order[0]) : .list(order) }
    case "untangle":
        boardFromPositional()
        o["op"] = "untangle"
    case "log", "status-line", "say":
        need(1, "the text")
        o["op"] = "log"
        o["text"] = .string(p.joined(separator: " "))
    case "export":
        o["op"] = "export"
        if let t = a.value("csv") { o["format"] = "csv"; o["id"] = .string(t) }
        else if a.has("json") { o["format"] = "json" }
        else if a.has("outline") { o["format"] = "outline" }
        else { o["format"] = "markdown" }
        if let out = a.value("out", "output") { o["path"] = .string(absolute(out)) }
    case "render", "png", "snapshot":
        o["op"] = "render"
        o["path"] = .string(absolute(p.first ?? a.value("out") ?? "board.png"))
        if let s = a.value("scale") { o["scale"] = .string(s) }
    case "import":
        need(1, "a CSV file")
        o["op"] = "add"
        o["kind"] = "table"
        o["csv"] = .string(readInput(p[0]))
        o["title"] = .string(a.value("title") ?? ((p[0] as NSString).lastPathComponent as NSString).deletingPathExtension)
        if let id = a.value("id") { o["id"] = .string(id) }
        if let g = a.value("group") { o["group"] = .string(g) }
    case "guide":
        o["op"] = "guide"
    case "ops":
        o["op"] = "help"
    default:
        return nil
    }
    return .object(o)
}

// MARK: Main

var argv = Array(CommandLine.arguments.dropFirst())
guard let verb = argv.first?.lowercased() else { print(usage); exit(0) }
argv.removeFirst()
let args = Args(argv)

if verb == "help" || verb == "--help" || verb == "-h" { print(usage); exit(0) }
if verb == "version" || verb == "--version" { print("chimeranode \(version)"); exit(0) }

let store: Store = args.value("home").map { Store(root: URL(fileURLWithPath: absolute($0), isDirectory: true)) } ?? Store()
let actor = args.value("agent", "actor") ?? ProcessInfo.processInfo.environment["CHIMERANODE_AGENT"] ?? "agent"
let offline = args.has("offline")

if verb == "mcp" {
    MCPServer(store: store, actor: ProcessInfo.processInfo.environment["CHIMERANODE_AGENT"] ?? args.value("agent") ?? "mcp", offline: offline).run()
    exit(0)
}

let runner = Runner(store: store, actor: actor, offline: offline)

if verb == "status" {
    let ep = runner.app
    let reachable = ep.map(AgentLink.ping) ?? false
    let lines = [
        "chimeranode \(version)",
        "boards folder: \(store.boardsDir.path)",
        "boards: \(store.ids().count)",
        reachable ? "app: running (pid \(ep!.pid), agent API on http://127.0.0.1:\(ep!.port))" : "app: not running (commands edit the files directly)",
    ]
    if args.has("json") {
        print(JSON.object(["version": .string(version), "boards_folder": .string(store.boardsDir.path), "app_running": .bool(reachable),
                           "port": ep.map { .num($0.port) } ?? .null]).string(pretty: true))
    } else {
        print(lines.joined(separator: "\n"))
    }
    exit(0)
}

/// Picture paths in a batch are relative to the batch file (or the current folder).
func resolveFiles(_ j: JSON, base: String) -> JSON {
    switch j {
    case .object(var o):
        for key in ["file", "image", "src", "path", "photo", "picture"] {
            if let v = o[key]?.text, !v.isEmpty, !v.hasPrefix("/"), !v.hasPrefix("~"), !v.contains("://"),
               FileManager.default.fileExists(atPath: (base as NSString).appendingPathComponent(v)) {
                o[key] = .string((base as NSString).appendingPathComponent(v))
            }
        }
        for (k, v) in o where k != "file" { o[k] = resolveFiles(v, base: base) }
        return .object(o)
    case .array(let a):
        return .array(a.map { resolveFiles($0, base: base) })
    default:
        return j
    }
}

let request: JSON
if verb == "apply" || verb == "batch" {
    let source = args.positional.first ?? "-"
    let base = source == "-" ? FileManager.default.currentDirectoryPath : (absolute(source) as NSString).deletingLastPathComponent
    let text = readInput(source)
    guard let parsed = try? JSON.parse(text) else { fail("apply needs JSON: an op, a list of ops, or {\"ops\": [...]}") }
    let j = resolveFiles(parsed, base: base)
    var o: [String: JSON] = [:]
    if let b = args.value("board") ?? ProcessInfo.processInfo.environment["CHIMERANODE_BOARD"] { o["board"] = .string(b) }
    switch j {
    case .array(let ops):
        o["op"] = "batch"
        o["ops"] = .array(ops)
    case .object(let obj):
        // The JSON's own fields win, except that -b picks the board when the JSON names none.
        o.merge(obj) { _, fromJSON in fromJSON }
        if obj["op"] == nil, obj["ops"] != nil { o["op"] = "batch" }
    default:
        fail("apply needs a JSON object or list")
    }
    if args.has("atomic") { o["atomic"] = true }
    request = .object(o)
} else if let c = command(verb, args) {
    request = c
} else {
    fail("unknown command '\(verb)'. Run chimeranode help.")
}

let result = runner.run(request)
if args.has("json") {
    print(result.json.string(pretty: true))
} else {
    if !args.has("quiet") || !result.ok { print(result.message) }
    for w in result.warnings { FileHandle.standardError.write(Data("warning: \(w)\n".utf8)) }
}
exit(result.ok ? 0 : 1)
