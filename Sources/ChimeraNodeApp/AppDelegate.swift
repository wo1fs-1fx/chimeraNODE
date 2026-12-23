import AppKit
import NodeCore
import NodeRender
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var app: AppModel!
    var windowController: MainWindowController!
    var server: AgentServer!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Fonts.register()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        app = AppModel()
        buildMenu()
        windowController = MainWindowController(app: app)
        app.openInitialBoard()
        windowController.showWindow(nil)
        server = AgentServer(model: app)
        server.onState = { [weak self] port, error in
            self?.app.agentPort = port
            self?.app.agentError = error
        }
        server.start()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { windowController.showWindow(nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        app.current?.saveNow()
        server.stop()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls where u.pathExtension.lowercased() == "csv" || u.pathExtension.lowercased() == "tsv" { importCSV(at: u) }
    }

    var canvas: CanvasView { windowController.canvas }

    // MARK: Menu

    private func buildMenu() {
        let main = NSMenu()
        func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            if let target { i.target = target }
            menu.addItem(i)
        }
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            item.submenu = m
            main.addItem(item)
            return m
        }

        let appMenu = submenu("chimeraNODE")
        add(appMenu, "About chimeraNODE", #selector(about(_:)), target: self)
        appMenu.addItem(.separator())
        add(appMenu, "Install Command-Line Tool…", #selector(installCommandLineTool(_:)), target: self)
        add(appMenu, "Copy Command-Line Setup", #selector(copyCLISetup(_:)), target: self)
        add(appMenu, "Copy MCP Setup", #selector(copyMCPSetup(_:)), target: self)
        appMenu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = NSMenu()
        NSApp.servicesMenu = services.submenu
        appMenu.addItem(services)
        appMenu.addItem(.separator())
        add(appMenu, "Hide chimeraNODE", #selector(NSApplication.hide(_:)), "h")
        add(appMenu, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(appMenu, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        appMenu.addItem(.separator())
        add(appMenu, "Quit chimeraNODE", #selector(NSApplication.terminate(_:)), "q")

        let file = submenu("File")
        add(file, "New Board", #selector(newBoard(_:)), "n", target: self)
        add(file, "Import CSV as Table…", #selector(importCSVPanel(_:)), "i", [.command, .shift], target: self)
        file.addItem(.separator())
        add(file, "Export as Markdown…", #selector(exportMarkdown(_:)), "e", [.command, .shift], target: self)
        add(file, "Export as Picture (PNG)…", #selector(exportPNG(_:)), target: self)
        add(file, "Export as JSON…", #selector(exportJSON(_:)), target: self)
        file.addItem(.separator())
        add(file, "Show Boards Folder", #selector(showBoardsFolder(_:)), target: self)
        file.addItem(.separator())
        add(file, "Close Window", #selector(NSWindow.performClose(_:)), "w")

        let edit = submenu("Edit")
        add(edit, "Undo", Selector(("undo:")), "z")
        add(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Duplicate", #selector(CanvasView.duplicate(_:)), "d")
        add(edit, "Delete", #selector(CanvasView.delete(_:)), "")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Find Nodes", #selector(MainWindowController.focusSearch(_:)), "f")

        let insert = submenu("Insert")
        add(insert, "Note", #selector(CanvasView.addNote(_:)), "1", [.command, .option])
        add(insert, "Value or Formula", #selector(CanvasView.addValue(_:)), "2", [.command, .option])
        add(insert, "Table", #selector(CanvasView.addTable(_:)), "3", [.command, .option])
        add(insert, "Source", #selector(CanvasView.addSource(_:)), "4", [.command, .option])
        add(insert, "Group", #selector(CanvasView.addGroup(_:)), "5", [.command, .option])

        let arrange = submenu("Arrange")
        add(arrange, "Tidy Up Board", #selector(CanvasView.tidyUp(_:)), "t", [.command, .shift])
        add(arrange, "Tidy Up, Top to Bottom", #selector(CanvasView.tidyUpDown(_:)))
        add(arrange, "Tidy Up and Group by Tag", #selector(CanvasView.tidyByTag(_:)))
        add(arrange, "Tidy Up Selection", #selector(CanvasView.tidySelection(_:)), "t", [.command, .option])
        add(arrange, "Fix Overlaps", #selector(CanvasView.fixOverlaps(_:)))
        arrange.addItem(.separator())
        add(arrange, "Group", #selector(CanvasView.groupSelection(_:)), "g")
        add(arrange, "Ungroup", #selector(CanvasView.ungroupSelection(_:)), "g", [.command, .shift])
        add(arrange, "Remove from Group", #selector(CanvasView.removeFromGroup(_:)))
        add(arrange, "Pin / Unpin", #selector(CanvasView.togglePin(_:)), "p", [.command, .option])

        let view = submenu("View")
        add(view, "Viewer Mode", #selector(toggleViewerMode(_:)), "e", target: self)
        view.addItem(.separator())
        add(view, "Zoom In", #selector(CanvasView.zoomIn(_:)), "=")
        add(view, "Zoom Out", #selector(CanvasView.zoomOut(_:)), "-")
        add(view, "Actual Size", #selector(CanvasView.actualSize(_:)), "0")
        add(view, "Zoom to Fit", #selector(CanvasView.zoomToFitAction(_:)), "9")
        view.addItem(.separator())
        add(view, "Show Board List", #selector(MainWindowController.toggleBoardList(_:)), "s", [.command, .control])
        add(view, "Show Inspector", #selector(MainWindowController.toggleInspector(_:)), "i", [.command, .option])
        add(view, "Show Minimap", #selector(toggleMinimap(_:)), "m", [.command, .option], target: self)
        view.addItem(.separator())
        add(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let window = submenu("Window")
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Zoom", #selector(NSWindow.performZoom(_:)))
        add(window, "Show Main Window", #selector(showMainWindow(_:)), "0", [.command, .shift], target: self)
        window.addItem(.separator())
        add(window, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window

        let help = submenu("Help")
        add(help, "chimeraNODE Help", #selector(showHelp(_:)), "?", target: self)
        add(help, "Agent Guide", #selector(showAgentGuide(_:)), target: self)
        add(help, "Keyboard Shortcuts", #selector(showShortcuts(_:)), target: self)
        NSApp.helpMenu = help

        NSApp.mainMenu = main
    }

    // Undo when no window is key (the window handles it otherwise).
    @objc func undo(_ sender: Any?) { app.current?.undo.undo() }
    @objc func redo(_ sender: Any?) { app.current?.undo.redo() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            item.title = app.current?.undo.undoMenuItemTitle ?? "Undo"
            return app.current?.undo.canUndo ?? false
        case #selector(redo(_:)):
            item.title = app.current?.undo.redoMenuItemTitle ?? "Redo"
            return app.current?.undo.canRedo ?? false
        case #selector(exportMarkdown(_:)), #selector(exportPNG(_:)), #selector(exportJSON(_:)):
            return app.current != nil
        case #selector(toggleViewerMode(_:)):
            item.state = app.viewing ? .on : .off
            return true
        case #selector(toggleMinimap(_:)):
            item.state = (UserDefaults.standard.object(forKey: "showMinimap") as? Bool ?? true) ? .on : .off
            return true
        default:
            return true
        }
    }

    // MARK: Actions

    @objc func showMainWindow(_ sender: Any?) { windowController.showWindow(nil) }

    @objc func about(_ sender: Any?) {
        let credits = NSAttributedString(string: "A node-graph spreadsheet for people and local AI agents.\nPart of the Chimera family.\n\nArchivo typeface © The Archivo Project Authors (SIL OFL 1.1).",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationName: "chimeraNODE"])
    }

    @objc func newBoard(_ sender: Any?) {
        windowController.showWindow(nil)
        let alert = NSAlert()
        alert.messageText = "New Board"
        alert.informativeText = "What is this board about?"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "e.g. Q3 pricing model"
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard let w = windowController.window else { return }
        alert.beginSheetModal(for: w) { [weak self] r in
            guard r == .alertFirstButtonReturn, let self else { return }
            let t = field.stringValue.trimmingCharacters(in: .whitespaces)
            self.app.createBoard(title: t.isEmpty ? "Untitled board" : t)
        }
    }

    @objc func showBoardsFolder(_ sender: Any?) {
        if let c = app.current { NSWorkspace.shared.activateFileViewerSelecting([app.store.url(for: c.id)]) }
        else { NSWorkspace.shared.open(app.store.boardsDir) }
    }

    @objc func toggleViewerMode(_ sender: Any?) { app.viewing.toggle() }
    @objc func switchToEditMode(_ sender: Any?) { app.viewing = false }

    @objc func toggleMinimap(_ sender: Any?) {
        let on = UserDefaults.standard.object(forKey: "showMinimap") as? Bool ?? true
        UserDefaults.standard.set(!on, forKey: "showMinimap")
        canvas.needsDisplay = true
    }

    @objc func importCSVPanel(_ sender: Any?) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for u in p.urls { importCSV(at: u) }
    }

    func importCSV(at u: URL) {
        guard app.current != nil, let text = try? String(contentsOf: u, encoding: .utf8) else { return }
        let at = CGPoint(x: canvas.visibleBoardRect.midX - 150, y: canvas.visibleBoardRect.midY - 100)
        canvas.pasteText(text, at: at)
        if let m = app.current, let id = m.selection.first, m.node(id)?.kind == .table {
            m.updateNode(id, "Name Table") { $0.title = u.deletingPathExtension().lastPathComponent }
        }
    }

    private func save(_ data: Data, name: String, type: UTType) {
        let p = NSSavePanel()
        p.allowedContentTypes = [type]
        p.nameFieldStringValue = name
        guard let w = windowController.window else { return }
        p.beginSheetModal(for: w) { r in
            if r == .OK, let url = p.url { try? data.write(to: url, options: .atomic) }
        }
    }

    @objc func exportMarkdown(_ sender: Any?) {
        guard let m = app.current else { return }
        let store = app.store, id = m.board.id
        save(Data(Export.markdown(m.board, calc: m.calc, assetURL: { store.assetURL(id, $0) }).utf8), name: m.board.title + ".md", type: UTType(filenameExtension: "md") ?? .plainText)
    }

    @objc func exportJSON(_ sender: Any?) {
        guard let m = app.current else { return }
        var b = m.board
        b.stampResults(m.calc)
        if let d = try? Store.encode(b) { save(d, name: m.board.title + ".json", type: .json) }
    }

    @objc func exportPNG(_ sender: Any?) {
        guard let m = app.current, let d = app.renderer.png(m.board, scale: 2) else { return }
        save(d, name: m.board.title + ".png", type: .png)
    }

    // MARK: Agents

    var cliPath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/chimeranode").path }

    @objc func installCommandLineTool(_ sender: Any?) {
        let binDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin")
        let link = binDir.appendingPathComponent("chimeranode")
        let alert = NSAlert()
        alert.messageText = "Install the chimeranode command?"
        alert.informativeText = "This puts a link to chimeraNODE's command-line tool at \(link.path), so you and your local agents can type chimeranode in Terminal. Remove that file to uninstall it."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let done = NSAlert()
        do {
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil || FileManager.default.fileExists(atPath: link.path) {
                try FileManager.default.removeItem(at: link)
            }
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: cliPath)
            done.messageText = "Installed chimeranode"
            done.informativeText = "Try it in Terminal:  chimeranode status\n\nIf the command isn't found, add ~/.local/bin to your PATH."
        } catch {
            done.messageText = "Couldn't install the command"
            done.informativeText = error.localizedDescription
        }
        done.runModal()
    }

    @objc func copyCLISetup(_ sender: Any?) {
        let text = """
        # chimeraNODE command line (works with or without the app open)
        "\(cliPath)" status
        "\(cliPath)" guide            # how to build good boards
        "\(cliPath)" new "My research"
        "\(cliPath)" note "An idea" -b my_research --body "Details" --tags idea

        # Local HTTP API while the app is open: POST JSON commands with the token from
        # \(app.store.agentFile.path)
        curl -s http://127.0.0.1:\(app.agentPort > 0 ? app.agentPort : AgentLink.defaultPort)/v1/command \\
          -H "Authorization: Bearer $(python3 -c 'import json;print(json.load(open("\(app.store.agentFile.path)"))["token"])')" \\
          -d '{"op": "list_boards"}'
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func copyMCPSetup(_ sender: Any?) {
        let text = """
        # Claude Code
        claude mcp add chimeranode -- "\(cliPath)" mcp

        # Other MCP clients (mcpServers JSON)
        {
          "mcpServers": {
            "chimeranode": { "command": "\(cliPath)", "args": ["mcp"] }
          }
        }
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        let a = NSAlert()
        a.messageText = "MCP setup copied"
        a.informativeText = "Paste it into your agent's MCP settings. The server runs chimeraNODE's commands as tools; changes show up here live."
        a.runModal()
    }

    private func openDoc(_ name: String, fallback: String) {
        if let u = Bundle.main.url(forResource: name, withExtension: "md") {
            NSWorkspace.shared.open(u)
        } else {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).md")
            try? Data(fallback.utf8).write(to: tmp)
            NSWorkspace.shared.open(tmp)
        }
    }

    @objc func showAgentGuide(_ sender: Any?) { openDoc("AGENTS", fallback: Guide.text) }
    @objc func showHelp(_ sender: Any?) { openDoc("README", fallback: Guide.text) }

    @objc func showShortcuts(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = "Keyboard Shortcuts"
        a.informativeText = """
        Double-click empty space: new note · Double-click text: edit it
        N / V / T / S / G: add note, value, table, source, group at the pointer
        Return: edit title · Tab (while editing): next field · Tab (node selected): new linked note
        Drag from a node's edge dot: link it · Drop on empty space: new linked note
        Space-drag or two-finger scroll: pan · Pinch or ⌘-scroll: zoom · F or ⌘9: fit
        ⇧⌘T: tidy up · ⌥⌘T: tidy up selection · ⌘G / ⇧⌘G: group / ungroup
        Arrows: nudge (⇧ for 10) · ⌫: delete · ⌘D: duplicate
        Paste rows from Excel or Numbers: a new table · Paste a link: a source
        ⌘E: View mode (read the board; click anything to read it in the side panel)
        View mode: ← → step through a section · ↑ up to the section · Return: open a picture or link
        """
        a.runModal()
    }
}
