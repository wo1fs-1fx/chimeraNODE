import Foundation

/// How agents find the running app: it writes agent.json (port, token, pid) next to the boards,
/// readable only by you. Commands go to http://127.0.0.1:<port>/v1/command with the token.
public struct AgentEndpoint: Codable, Equatable, Sendable {
    public var port: Int
    public var token: String
    public var pid: Int32
    public var version: String
    public var started: String

    public init(port: Int, token: String, pid: Int32, version: String) {
        self.port = port
        self.token = token
        self.pid = pid
        self.version = version
        self.started = ISO.string(Date())
    }

    public var commandURL: URL { URL(string: "http://127.0.0.1:\(port)/v1/command")! }
}

public enum AgentLink {
    public static let defaultPort = 47820

    /// The running app's endpoint, or nil when the app is not running.
    public static func read(_ store: Store) -> AgentEndpoint? {
        guard let d = try? Data(contentsOf: store.agentFile),
              let e = try? JSONDecoder().decode(AgentEndpoint.self, from: d) else { return nil }
        guard e.pid > 0, kill(e.pid, 0) == 0 || errno == EPERM else { return nil }
        return e
    }

    public static func write(_ e: AgentEndpoint, _ store: Store) throws {
        try store.ensure()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(e).write(to: store.agentFile, options: .atomic)
        chmod(store.agentFile.path, 0o600)
    }

    public static func remove(_ store: Store, pid: Int32) {
        if let e = read(store), e.pid != pid { return }
        try? FileManager.default.removeItem(at: store.agentFile)
    }

    public static func newToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        arc4random_buf(&bytes, bytes.count)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Sends one command to the running app.
    public static func send(_ command: JSON, actor: String, to e: AgentEndpoint, timeout: TimeInterval = 120) throws -> CommandResult {
        var req = URLRequest(url: e.commandURL)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(e.token)", forHTTPHeaderField: "Authorization")
        req.setValue(actor, forHTTPHeaderField: "X-Chimera-Actor")
        req.httpBody = command.data()
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var data: Data?; var error: Error?; var status = 0 }
        let box = Box()
        let task = URLSession.shared.dataTask(with: req) { data, resp, err in
            box.data = data
            box.error = err
            box.status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + timeout + 2) == .timedOut {
            task.cancel()
            throw CommandError("chimeraNODE did not answer within \(Int(timeout)) s.")
        }
        if let err = box.error { throw CommandError("Could not reach chimeraNODE: \(err.localizedDescription)") }
        guard let data = box.data, let json = try? JSON.parse(data) else {
            throw CommandError("chimeraNODE answered with HTTP \(box.status) and no JSON.")
        }
        return CommandResult(json: json)
    }

    /// True if the app answers its health check.
    public static func ping(_ e: AgentEndpoint) -> Bool {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(e.port)/v1/health")!)
        req.timeoutInterval = 2
        let done = DispatchSemaphore(value: 0)
        final class Flag: @unchecked Sendable { var ok = false }
        let flag = Flag()
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            flag.ok = (resp as? HTTPURLResponse)?.statusCode == 200
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 3)
        return flag.ok
    }
}
