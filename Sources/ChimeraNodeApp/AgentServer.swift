import Foundation
import Network
import NodeCore

/// The local agent API: HTTP on 127.0.0.1 only, with a token kept in agent.json (readable only
/// by you). Browsers can't use it: requests with an Origin header, or for any host but
/// 127.0.0.1/localhost, are refused.
///
///   GET  /v1/health            {"ok": true, ...}           (no token needed)
///   POST /v1/command           a command, e.g. {"op": "add", "board": "…", "nodes": [...]}
///   GET  /v1/boards            the board list
///   GET  /v1/guide             the agent guide (text)
final class AgentServer {
    let model: AppModel
    let token = AgentLink.newToken()
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "chimeranode.agent-server")
    private(set) var port: Int = 0
    var onState: ((Int, String?) -> Void)?

    init(model: AppModel) { self.model = model }

    func start(preferred: Int = AgentLink.defaultPort) {
        let ports = [preferred, preferred + 1, preferred + 2, preferred + 3, 0]
        for p in ports {
            do {
                let params = NWParameters.tcp
                params.requiredInterfaceType = .loopback
                params.allowLocalEndpointReuse = true
                // Bound to 127.0.0.1 itself, so nothing else on the network can reach it.
                params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: p == 0 ? .any : NWEndpoint.Port(rawValue: UInt16(p))!)
                let l = try NWListener(using: params)
                l.newConnectionHandler = { [weak self] c in self?.accept(c) }
                let sem = DispatchSemaphore(value: 0)
                final class Flag: @unchecked Sendable { var ready = false }
                let flag = Flag()
                l.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        flag.ready = true
                        sem.signal()
                    case .failed(let e):
                        sem.signal()
                        DispatchQueue.main.async { self?.onState?(0, e.localizedDescription) }
                    default:
                        break
                    }
                }
                l.start(queue: queue)
                _ = sem.wait(timeout: .now() + 2)
                if flag.ready, let actual = l.port?.rawValue {
                    listener = l
                    port = Int(actual)
                    let ep = AgentEndpoint(port: port, token: token, pid: getpid(), version: AppInfo.version)
                    try? AgentLink.write(ep, model.store)
                    onState?(port, nil)
                    return
                }
                l.cancel()
            } catch {
                continue
            }
        }
        onState?(0, "Could not open a local port for agents.")
    }

    func stop() {
        listener?.cancel()
        AgentLink.remove(model.store, pid: getpid())
    }

    // MARK: Connections

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let d = data { buf.append(d) }
            if let req = HTTPRequest(buf) {
                self.handle(req, c)
            } else if done || error != nil || buf.count > 32 << 20 {
                c.cancel()
            } else {
                self.read(c, buf)
            }
        }
    }

    private func send(_ c: NWConnection, _ status: Int, _ body: Data, type: String = "application/json") {
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed"][status] ?? "OK"
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(type); charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }

    private func sendJSON(_ c: NWConnection, _ status: Int, _ j: JSON) {
        var d = j.data(pretty: true)
        d.append(0x0A)
        send(c, status, d)
    }

    private func handle(_ r: HTTPRequest, _ c: NWConnection) {
        // Only this computer, never a web page.
        if r.headers["origin"] != nil {
            return sendJSON(c, 403, ["ok": false, "message": "Requests from web pages are not allowed."])
        }
        if let host = r.headers["host"] {
            let name = host.split(separator: ":").first.map(String.init)?.lowercased() ?? ""
            guard ["127.0.0.1", "localhost", "[::1]", "::1"].contains(name) else {
                return sendJSON(c, 403, ["ok": false, "message": "Use http://127.0.0.1:\(port)."])
            }
        }
        if r.path == "/v1/health" || r.path == "/health" {
            return sendJSON(c, 200, ["ok": true, "app": "chimeraNODE", "version": .string(AppInfo.version), "pid": .num(Int(getpid()))])
        }
        let auth = r.headers["authorization"] ?? ""
        let given = auth.lowercased().hasPrefix("bearer ") ? String(auth.dropFirst(7)) : (r.headers["x-chimera-token"] ?? "")
        guard constantTimeEqual(given, token) else {
            return sendJSON(c, 401, ["ok": false, "message": "Missing or wrong token. Read it from \(model.store.agentFile.path) (\"token\"), or use the chimeranode command, which does this for you."])
        }
        let actor = r.headers["x-chimera-actor"] ?? "agent"
        switch (r.method, r.path) {
        case ("POST", "/v1/command"), ("POST", "/v1/commands"), ("POST", "/command"):
            guard let j = try? JSON.parse(r.body) else {
                return sendJSON(c, 400, ["ok": false, "message": "The body must be a JSON command like {\"op\": \"list_boards\"}."])
            }
            func run(_ command: JSON, then: @escaping (CommandResult) -> Void) {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    then(self.model.runAgentCommand(command, actor: actor))
                }
            }
            func reply(_ result: CommandResult) { queue.async { self.sendJSON(c, 200, result.json) } }
            guard FileHandoff.needed(j) else { return run(j, then: reply) }
            // macOS may ask the person before it lets us at a file, which waits for their answer. Off the main thread, so
            // the app (and everyone else's commands) carries on meanwhile.
            let store = model.store, files = DispatchQueue.global(qos: .userInitiated)
            files.async {
                let handoff = FileHandoff(j, store: store)
                run(handoff.command) { result in files.async { reply(handoff.finish(result)) } }
            }
        case ("GET", "/v1/boards"):
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let result = self.model.runAgentCommand(["op": "list_boards"], actor: actor)
                self.queue.async { self.sendJSON(c, 200, result.json) }
            }
        case ("GET", "/v1/guide"):
            send(c, 200, Data(Guide.text.utf8), type: "text/plain")
        case (_, "/v1/command"):
            sendJSON(c, 405, ["ok": false, "message": "POST a JSON command to /v1/command."])
        default:
            sendJSON(c, 404, ["ok": false, "message": "Unknown path \(r.path). Try POST /v1/command or GET /v1/guide."])
        }
    }

    private func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count, !x.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}

/// A complete HTTP/1.1 request (headers and a Content-Length body), or nil if more is needed.
struct HTTPRequest {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    init?(_ data: Data) {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        method = String(first[0]).uppercased()
        path = String(first[1].split(separator: "?").first ?? first[1])
        var h: [String: String] = [:]
        for l in lines {
            guard let colon = l.firstIndex(of: ":") else { continue }
            h[l[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        headers = h
        let length = Int(h["content-length"] ?? "0") ?? 0
        let bodyStart = end.upperBound
        guard data.count - bodyStart >= length else { return nil }
        body = data.subdata(in: bodyStart..<(bodyStart + length))
    }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0" }
}
