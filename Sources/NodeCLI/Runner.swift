import AppKit
import Foundation
import NodeCore
import NodeRender

let version = "0.1.1"

/// Sends commands to the running app, or works on the board files when it isn't running.
final class Runner {
    let store: Store
    let actor: String
    let offline: Bool
    lazy var host: FileHost = {
        let h = FileHost(store: store)
        let renderer = BoardRenderer()
        renderer.assetURL = { [store] board, name in store.assetURL(board, name) }
        h.sizerFactory = { _, calc in renderer.looks.sizer(calc) }
        h.renderer = { board, url, scale, maxSide in
            guard let data = renderer.png(board, scale: CGFloat(scale), maxSide: CGFloat(maxSide)) else { throw CommandError("could not draw the board") }
            try data.write(to: url, options: .atomic)
        }
        return h
    }()
    lazy var engine = CommandEngine(host: host)
    private(set) var usedApp = false

    init(store: Store, actor: String, offline: Bool) {
        self.store = store
        self.actor = actor
        self.offline = offline
    }

    var app: AgentEndpoint? { offline ? nil : AgentLink.read(store) }

    func run(_ command: JSON) -> CommandResult {
        if let ep = app {
            do {
                // Files are read and saved here: macOS would make the app ask before opening someone's Desktop or Downloads.
                let handoff = FileHandoff.needed(command) ? FileHandoff(command, store: store) : nil
                do {
                    let r = try AgentLink.send(handoff?.command ?? command, actor: actor, to: ep)
                    usedApp = true
                    return handoff?.finish(r) ?? r
                } catch {
                    _ = handoff?.finish(.failure(""))
                    throw error
                }
            } catch {
                FileHandle.standardError.write(Data("chimeranode: the app isn't answering (\(error)); working on the files directly.\n".utf8))
            }
        }
        return engine.runLocked(command, actor: actor, store: store)
    }
}
