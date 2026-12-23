import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

/// The board files: ~/Library/Application Support/chimeraNODE/Boards/<id>.json, one per board.
/// Set CHIMERANODE_HOME to keep them somewhere else.
public final class Store: @unchecked Sendable {
    public let root: URL

    public init(root: URL = Store.defaultRoot()) {
        self.root = root
    }

    public static func defaultRoot() -> URL {
        if let env = ProcessInfo.processInfo.environment["CHIMERANODE_HOME"], !env.isEmpty {
            return URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("chimeraNODE", isDirectory: true)
    }

    public var boardsDir: URL { root.appendingPathComponent("Boards", isDirectory: true) }
    public var trashDir: URL { boardsDir.appendingPathComponent(".trash", isDirectory: true) }
    public var agentFile: URL { root.appendingPathComponent("agent.json") }
    var lockFile: URL { root.appendingPathComponent(".lock") }

    public func ensure() throws {
        try FileManager.default.createDirectory(at: boardsDir, withIntermediateDirectories: true)
    }

    public func url(for id: String) -> URL { boardsDir.appendingPathComponent("\(id).json") }

    /// A board's pictures: Boards/<id>.assets/
    public func assetsDir(_ id: String) -> URL { boardsDir.appendingPathComponent("\(id).assets", isDirectory: true) }

    public func assetURL(_ id: String, _ name: String) -> URL { assetsDir(id).appendingPathComponent(name) }

    /// Copies a file into a board's assets folder and returns its name there. The same file
    /// added twice is stored once.
    public func importAsset(_ id: String, from src: URL) throws -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.path) else { throw CommandError("No file at \(src.path).") }
        let dir = assetsDir(id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if src.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL { return src.lastPathComponent }
        let ext = src.pathExtension.lowercased()
        var base = Slug.make(src.deletingPathExtension().lastPathComponent, maxLength: 48)
        if base == "node" { base = "image" }
        let data = try Data(contentsOf: src)
        var name = ext.isEmpty ? base : "\(base).\(ext)"
        var k = 2
        while fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            if let existing = fm.contents(atPath: dir.appendingPathComponent(name).path), existing == data { return name }
            name = ext.isEmpty ? "\(base)_\(k)" : "\(base)_\(k).\(ext)"
            k += 1
        }
        try data.write(to: dir.appendingPathComponent(name), options: .atomic)
        return name
    }

    /// Whether macOS lets us read a file. Never waits, as opening a pipe would.
    static func canOpen(_ url: URL) -> Bool {
        let f = open(url.path, O_RDONLY | O_NONBLOCK)
        if f >= 0 { close(f) }
        return f >= 0
    }

    /// A picture's size in pixels, or nil if the file isn't a picture.
    public static func imageSize(_ url: URL) -> (w: Double, h: Double)? {
        #if canImport(ImageIO)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return nil }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 ? (h, w) : (w, h)
        #else
        return nil
        #endif
    }

    public func exists(_ id: String) -> Bool { FileManager.default.fileExists(atPath: url(for: id).path) }

    public func ids() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: boardsDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    public func load(_ id: String) throws -> Board {
        let u = url(for: id)
        guard FileManager.default.fileExists(atPath: u.path) else { throw CommandError("No board file \(u.lastPathComponent).") }
        let data = try Data(contentsOf: u)
        do {
            var b = try Store.decode(data)
            b.id = id  // the file name is the id
            return b
        } catch {
            throw CommandError("Board \(id) could not be read (\(u.path)): \(error.localizedDescription)")
        }
    }

    public func save(_ board: Board) throws {
        try ensure()
        try Store.encode(board).write(to: url(for: board.id), options: .atomic)
    }

    public func infos() -> [BoardInfo] {
        ids().compactMap { try? load($0) }.map(BoardInfo.init)
    }

    public func modificationDate(_ id: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url(for: id).path))?[.modificationDate] as? Date
    }

    /// Moves a board file into Boards/.trash (with a time stamp), where it can be restored.
    public func trash(_ id: String) throws {
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let stamp = ISO.string(Date()).replacingOccurrences(of: ":", with: "-")
        try FileManager.default.moveItem(at: url(for: id), to: trashDir.appendingPathComponent("\(id) \(stamp).json"))
        if FileManager.default.fileExists(atPath: assetsDir(id).path) {
            try? FileManager.default.moveItem(at: assetsDir(id), to: trashDir.appendingPathComponent("\(id) \(stamp).assets"))
        }
    }

    /// Runs `body` holding the library lock, so two writers never interleave.
    public func withLock<T>(_ body: () throws -> T) throws -> T {
        try ensure()
        let fd = open(lockFile.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return try body() }
        defer { close(fd) }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    public static func encode(_ board: Board) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try e.encode(board)
    }

    public static func decode(_ data: Data) throws -> Board {
        try JSONDecoder().decode(Board.self, from: data)
    }
}

/// Boards straight from the files: what the command line uses when the app is not running.
public final class FileHost: BoardHost {
    public let store: Store
    /// Node sizes as drawn (set by whoever can measure text); estimates otherwise.
    public var sizerFactory: ((Board, Calculator) -> (Node) -> Size)?
    /// Draws a PNG (set by whoever can draw).
    public var renderer: ((Board, URL, Double, Double) throws -> Void)?

    public init(store: Store) { self.store = store }

    public var hostName: String { "files" }
    public var activeBoardId: String? { nil }

    public func boardInfos() -> [BoardInfo] { store.infos() }
    public func loadBoard(_ id: String) throws -> Board { try store.load(id) }

    public func saveBoard(_ board: Board, previous: Board?, actor: String, summary: String) throws {
        try store.save(board)
    }

    public func createBoard(_ board: Board) throws {
        guard !store.exists(board.id) else { throw CommandError("A board with id \(board.id) already exists.") }
        try store.save(board)
    }

    public func trashBoard(_ id: String) throws { try store.trash(id) }

    public func importAsset(_ boardId: String, from url: URL) throws -> String { try store.importAsset(boardId, from: url) }
    public func assetURL(_ boardId: String, _ name: String) -> URL? { store.assetURL(boardId, name) }

    public func sizer(for board: Board, calculator: Calculator) -> (Node) -> Size {
        if let f = sizerFactory { return f(board, calculator) }
        return { Metrics.estimate($0, calc: calculator) }
    }

    public func show(board: String, nodes: [String]) -> Bool { false }

    public func renderPNG(_ board: Board, to url: URL, scale: Double, maxSide: Double) throws -> Bool {
        guard let r = renderer else { return false }
        try r(board, url, scale, maxSide)
        return true
    }
}

extension CommandEngine {
    /// Runs a command against the files, holding the library lock so parallel agents don't
    /// overwrite each other.
    public func runLocked(_ request: JSON, actor: String, store: Store) -> CommandResult {
        do {
            return try store.withLock { run(request, actor: actor) }
        } catch {
            return .failure("\(error)")
        }
    }
}
