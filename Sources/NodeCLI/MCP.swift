import Foundation
import NodeCore

/// `chimeranode mcp`: a Model Context Protocol server over stdin/stdout, so MCP-capable agents
/// (Claude Code, local agent frameworks, …) get chimeraNODE's commands as tools.
final class MCPServer {
    let store: Store
    var runner: Runner
    let knownVersions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]

    init(store: Store, actor: String, offline: Bool) {
        self.store = store
        runner = Runner(store: store, actor: actor, offline: offline)
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            guard let msg = try? JSON.parse(t) else {
                send(["jsonrpc": "2.0", "id": .null, "error": ["code": -32700, "message": "parse error"]])
                continue
            }
            if let batch = msg.array { for m in batch { handle(m) } } else { handle(msg) }
        }
    }

    func send(_ j: JSON) { sendLine(j.string()) }

    func sendLine(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }

    func reply(_ id: JSON?, _ result: JSON) {
        guard let id else { return }
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    func fail(_ id: JSON?, _ code: Int, _ message: String) {
        guard let id else { return }
        send(["jsonrpc": "2.0", "id": id, "error": ["code": .num(code), "message": .string(message)]])
    }

    func handle(_ msg: JSON) {
        let id = msg["id"]
        let method = msg["method"]?.text ?? ""
        let params = msg["params"] ?? [:]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.text ?? ""
            let v = knownVersions.contains(asked) ? asked : knownVersions[2]
            if let client = params["clientInfo"]?["name"]?.text, !client.isEmpty,
               ProcessInfo.processInfo.environment["CHIMERANODE_AGENT"] == nil {
                runner = Runner(store: store, actor: client, offline: runner.offline)
            }
            reply(id, [
                "protocolVersion": .string(v),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "chimeranode", "title": "chimeraNODE", "version": .string(version)],
                "instructions": .string("chimeraNODE boards: nodes (notes, values, tables, sources, groups) with links and Excel-style formulas, shown live in the chimeraNODE app. Call guide once before building a board. Name the board in every call. Add many nodes per call, then tidy_board when done."),
            ])
        case "notifications/initialized", "notifications/cancelled", "initialized":
            return
        case "ping":
            reply(id, [:])
        case "tools/list":
            guard let id else { return }
            sendLine("{\"jsonrpc\":\"2.0\",\"id\":\(id.string()),\"result\":{\"tools\":[\(AgentTools.all.map(\.listing).joined(separator: ","))]}}")
        case "tools/call":
            guard let name = params["name"]?.text else { return fail(id, -32602, "tools/call needs a name") }
            let args = params["arguments"] ?? [:]
            reply(id, call(name, args))
        case "resources/list":
            reply(id, ["resources": []])
        case "prompts/list":
            reply(id, ["prompts": []])
        default:
            if id != nil { fail(id, -32601, "no method \(method)") }
        }
    }

    // MARK: Tools

    func call(_ name: String, _ args: JSON) -> JSON {
        func failed(_ message: String) -> JSON { ["content": [["type": "text", "text": .string(message)]], "isError": true] }
        guard let op = AgentTools.named(name)?.op ?? (Ops.all.contains { $0.name == Ops.canonical(name) } ? Ops.canonical(name) : nil) else {
            return failed("Unknown tool \(name).")
        }
        var o = args.object ?? [:]
        o["op"] = .string(op)
        // A change with no board would go to whichever board a person has open.
        let named = CommandEngine.boardNamed(in: .object(o)) != nil
        if !named && Ops.changesABoard(op) {
            return failed("\(name) needs \"board\", so nothing was changed. Give the board's id or title.\nBoards:\n" + runner.run(["op": "list_boards"]).message)
        }
        var tempPNG: URL?
        if op == "render" {
            let path = o["path"]?.text.map { ($0 as NSString).expandingTildeInPath }
            let url = path.map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("chimeranode-\(UUID().uuidString).png")
            if path == nil { tempPNG = url }
            o["path"] = .string(url.path)
            if o["max_side"] == nil { o["max_side"] = 2000 }
        }
        let r = runner.run(.object(o))
        var text = r.message
        if op == "read_board", o["format"]?.text == "json", let b = r.data["board"] { text = b.string() }
        else if !named, r.ok, !["read_board", "create_board"].contains(op), let b = r.board { text += "\n(On the board \(b): the call didn't name one.)" }
        if !r.warnings.isEmpty { text += "\nWarnings:\n- " + r.warnings.joined(separator: "\n- ") }
        var content: [JSON] = [["type": "text", "text": .string(text)]]
        if op == "render", r.ok, let p = r.data["path"]?.text, let data = FileManager.default.contents(atPath: p) {
            content.append(["type": "image", "data": .string(data.base64EncodedString()), "mimeType": "image/png"])
            if let t = tempPNG { try? FileManager.default.removeItem(at: t) }
        }
        return ["content": .array(content), "isError": .bool(!r.ok)]
    }
}
