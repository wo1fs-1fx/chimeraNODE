import Foundation

/// The files a command reads or writes for someone: pictures to add, a picture of the board or an export to save.
///
/// macOS asks a person before it lets a program into their Desktop, Documents or Downloads, and the read or write waits
/// for the answer. The app runs commands on its main thread, so waiting there would freeze it, for every agent too,
/// until someone came back. Whoever sends a command moves its files instead, by way of the app's own folder: the
/// command-line tool in its own process (which can often do it without asking), the app's server off the main thread.
public struct FileHandoff: Sendable {
    /// The command to run instead: its files are in the app's folder.
    public let command: JSON
    private let folder: URL
    /// A file the command saves, and where it was asked for.
    private let saved: (at: URL, to: URL)?

    static func folder(_ store: Store) -> URL { store.root.appendingPathComponent("Handoff", isDirectory: true) }

    /// Whether a command reads or writes a file by its full path.
    public static func needed(_ command: JSON) -> Bool {
        if savePath(command) != nil { return true }
        var found = false
        _ = swappingPictures(command) { _ in found = true; return nil }
        return found
    }

    /// Copies the pictures a command names. This is what waits if macOS asks. One that can't be read keeps its path, so
    /// the command reports it as usual.
    public init(_ command: JSON, store: Store) {
        let fm = FileManager.default
        let folder = Self.folder(store).appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.folder = folder
        // Left behind by a command that was cut off.
        for old in (try? fm.contentsOfDirectory(at: Self.folder(store), includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let made = (try? old.resourceValues(forKeys: [.creationDateKey]))?.creationDate, made < Date(timeIntervalSinceNow: -86_400) { try? fm.removeItem(at: old) }
        }
        if let (key, path) = Self.savePath(command), !path.hasPrefix(store.root.path + "/"), var o = command.object {
            let to = URL(fileURLWithPath: path), at = folder.appendingPathComponent(to.lastPathComponent)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            o[key] = .string(at.path)
            self.command = .object(o)
            self.saved = (at, to)
            return
        }
        var count = 0
        self.saved = nil
        self.command = Self.swappingPictures(command) { path in
            let src = URL(fileURLWithPath: path)
            guard !path.hasPrefix(store.root.path + "/"),
                  CommandEngine.imageExtensions.contains(src.pathExtension.lowercased()) || Store.imageSize(src) != nil,
                  let data = try? Data(contentsOf: src) else { return nil }
            // Under its own name, which the board keeps.
            let copy = folder.appendingPathComponent("\(count)", isDirectory: true).appendingPathComponent(src.lastPathComponent)
            do {
                try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: copy)
            } catch { return nil }
            count += 1
            return Store.imageSize(copy) == nil ? nil : copy.path
        }
    }

    /// Once the command has run: puts what it saved where it was asked for, and clears up. Gives the result to pass on.
    public func finish(_ result: CommandResult) -> CommandResult {
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let saved, result.ok else { return result }
        do {
            try Data(contentsOf: saved.at).write(to: saved.to, options: .atomic)
        } catch {
            return .failure("Couldn't save \(saved.to.path): \(error.localizedDescription)", board: result.board)
        }
        var r = result
        r.message = r.message.replacingOccurrences(of: saved.at.path, with: saved.to.path)
        if case .object(var o) = r.data, o["path"] != nil { o["path"] = .string(saved.to.path); r.data = .object(o) }
        return r
    }

    // MARK: Which files

    private static func op(_ command: JSON) -> String { Ops.canonical(command.first("op", "cmd", "command", "action", "tool")?.text ?? "") }

    /// Where a render or an export goes, and which field says so.
    private static func savePath(_ command: JSON) -> (key: String, path: String)? {
        guard ["render", "export"].contains(op(command)), let key = ["path", "file", "out", "output"].first(where: { command[$0]?.text != nil }) else { return nil }
        let path = ((command[key]?.text ?? "") as NSString).expandingTildeInPath
        return path.hasPrefix("/") ? (key, path) : nil
    }

    /// The command with each full picture path in its nodes put through `swap` (nil keeps it).
    private static func swappingPictures(_ command: JSON, _ swap: (String) -> String?) -> JSON {
        func node(_ spec: JSON) -> JSON {
            guard case .object(var o) = spec, let key = ["file", "image", "src", "path", "photo", "picture"].first(where: { o[$0] != nil && o[$0] != .null }),
                  let given = o[key]?.text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return spec }
            let path = given.hasPrefix("file://") ? (URL(string: given)?.path ?? given) : (given as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), let new = swap(path) else { return spec }
            o[key] = .string(new)
            return .object(o)
        }
        func each(_ keys: [String], _ change: (JSON) -> JSON) -> JSON? {
            guard case .object(var o) = command, let key = keys.first(where: { o[$0]?.items != nil }), let list = o[key]?.items else { return nil }
            o[key] = .array(list.map(change))
            return .object(o)
        }
        switch op(command) {
        case "add", "update":
            if let done = each(["nodes", "items", "cards", "updates"], node) { return done }
            if case .object(var o) = command, let one = o["node"], one.object != nil { o["node"] = node(one); return .object(o) }
            return node(command)
        case "batch":
            return each(["ops", "commands", "steps", "batch"]) { swappingPictures($0, swap) } ?? command
        default:
            return command
        }
    }
}
