import AppKit
import Combine
import NodeCore
import NodeRender
import SwiftUI

/// The window: boards on the left, the canvas in the middle, the inspector on the right.
final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuDelegate, NSSearchFieldDelegate {
    let app: AppModel
    let canvas: CanvasView
    private let split = NSSplitViewController()
    private var sidebarItem: NSSplitViewItem!
    private var inspectorItem: NSSplitViewItem!
    private var subscriptions = Set<AnyCancellable>()
    private var boardSubscription: AnyCancellable?
    private var zoomItem: NSMenuToolbarItem?
    private var agentItem: NSMenuToolbarItem?
    private var modeItem: NSToolbarItemGroup?
    private var addItem: NSToolbarItem?
    private var tidyItem: NSToolbarItem?
    private var wasViewing = false
    private weak var searchField: NSSearchField?

    init(app: AppModel) {
        self.app = app
        canvas = CanvasView(renderer: app.renderer)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "chimeraNODE"
        window.minSize = NSSize(width: 900, height: 560)
        window.backgroundColor = Theme.graphite
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .line
        window.delegate = self
        window.isReleasedWhenClosed = false

        let sidebarVC = NSHostingController(rootView: SidebarView(app: app))
        sidebarVC.sizingOptions = []
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 340
        sidebarItem.canCollapse = true

        let canvasVC = NSViewController()
        canvasVC.view = canvas
        let contentItem = NSSplitViewItem(viewController: canvasVC)
        contentItem.minimumThickness = 420

        let inspectorVC = NSHostingController(rootView: InspectorRoot(app: app))
        inspectorVC.sizingOptions = []
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspectorVC)
        inspectorItem.minimumThickness = 280
        inspectorItem.maximumThickness = 640
        inspectorItem.canCollapse = true

        split.splitViewItems = [sidebarItem, contentItem, inspectorItem]
        split.splitView.autosaveName = "chimeraNODE.split"
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1440, height: 900))
        window.center()
        window.setFrameAutosaveName("chimeraNODE.main")

        let toolbar = NSToolbar(identifier: "chimeraNODE.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        canvas.onZoomChange = { [weak self] z in self?.zoomItem?.title = "\(Int((z * 100).rounded()))%" }
        app.$viewing.receive(on: RunLoop.main).sink { [weak self] v in self?.applyMode(v) }.store(in: &subscriptions)

        app.$current.receive(on: RunLoop.main).sink { [weak self] m in self?.show(m) }.store(in: &subscriptions)
        app.onShow = { [weak self] _, nodes in
            guard let self else { return }
            if self.window?.isVisible == false { self.window?.orderFront(nil) }
            if !nodes.isEmpty { DispatchQueue.main.async { self.canvas.focus(on: nodes) } }
        }
    }

    required init?(coder: NSCoder) { nil }

    private func show(_ m: BoardModel?) {
        canvas.model = m
        boardSubscription = m?.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateTitle() }
        }
        updateTitle()
        window?.makeFirstResponder(canvas)
    }

    private func updateTitle() {
        guard let w = window else { return }
        if let b = app.current?.board {
            w.title = b.title
            let nodes = b.nodes.filter { $0.kind != .group }.count
            w.subtitle = "\(nodes) node\(nodes == 1 ? "" : "s") · \(b.edges.count) link\(b.edges.count == 1 ? "" : "s")"
        } else {
            w.title = "chimeraNODE"
            w.subtitle = ""
        }
    }

    /// View mode: the canvas is read-only, adding and tidying are put away, and the side panel
    /// (which reads what you click) is shown.
    private func applyMode(_ viewing: Bool) {
        canvas.viewing = viewing
        modeItem?.selectedIndex = viewing ? 1 : 0
        if #available(macOS 15.0, *) {
            addItem?.isHidden = viewing
            tidyItem?.isHidden = viewing
        }
        if viewing && !wasViewing { showInspector() }
        wasViewing = viewing
    }

    @objc func modeChanged(_ sender: NSToolbarItemGroup) { app.viewing = sender.selectedIndex == 1 }

    func showInspector() {
        if inspectorItem.isCollapsed { inspectorItem.animator().isCollapsed = false }
    }

    @objc func toggleInspector(_ sender: Any?) { inspectorItem.animator().isCollapsed.toggle() }
    @objc func toggleBoardList(_ sender: Any?) { sidebarItem.animator().isCollapsed.toggle() }
    @objc func focusSearch(_ sender: Any?) { if let f = searchField { window?.makeFirstResponder(f) } }

    // Board actions work wherever the keyboard focus is.
    override func supplementalTarget(forAction action: Selector, sender: Any?) -> Any? {
        if canvas.responds(to: action) { return canvas }
        return super.supplementalTarget(forAction: action, sender: sender)
    }

    private let fieldUndo = UndoManager()

    /// The canvas undoes board changes; text fields undo typing.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        if window.firstResponder is NSTextView { return fieldUndo }
        return app.current?.undo
    }

    // MARK: Toolbar

    private enum ID {
        static let mode = NSToolbarItem.Identifier("mode")
        static let add = NSToolbarItem.Identifier("add")
        static let tidy = NSToolbarItem.Identifier("tidy")
        static let fit = NSToolbarItem.Identifier("fit")
        static let zoom = NSToolbarItem.Identifier("zoom")
        static let agent = NSToolbarItem.Identifier("agent")
        static let search = NSToolbarItem.Identifier("search")
        static let inspector = NSToolbarItem.Identifier("inspector")
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, ID.mode, ID.add, ID.tidy, ID.fit, ID.zoom, .flexibleSpace, ID.agent, ID.search, .inspectorTrackingSeparator, ID.inspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case ID.mode:
            let images = [NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit")!, NSImage(systemSymbolName: "eye", accessibilityDescription: "View")!]
            let group = NSToolbarItemGroup(itemIdentifier: id, images: images, selectionMode: .selectOne, labels: ["Edit", "View"],
                                           target: self, action: #selector(modeChanged(_:)))
            group.label = "Mode"
            group.controlRepresentation = .expanded
            group.subitems[0].toolTip = "Edit mode: change the board (⌘E switches)"
            group.subitems[1].toolTip = "View mode: click anything to read it in the side panel (⌘E switches)"
            group.selectedIndex = app.viewing ? 1 : 0
            modeItem = group
            return group
        case ID.add:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "plus.rectangle.on.rectangle", accessibilityDescription: "Add")
            item.label = "Add"
            item.toolTip = "Add a node (N, V, T, S, G on the canvas)"
            let menu = NSMenu()
            for (title, symbol, action) in [("Note", "text.alignleft", #selector(CanvasView.addNote(_:))), ("Value or Formula", "function", #selector(CanvasView.addValue(_:))),
                                            ("Table", "tablecells", #selector(CanvasView.addTable(_:))), ("Source", "link", #selector(CanvasView.addSource(_:))),
                                            ("Group", "square.dashed", #selector(CanvasView.addGroup(_:)))] {
                let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
                mi.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                mi.target = canvas
                menu.addItem(mi)
            }
            item.menu = menu
            item.showsIndicator = true
            item.target = canvas
            item.action = #selector(CanvasView.addNote(_:))
            addItem = item
            return item
        case ID.tidy:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: "Tidy Up")
            item.label = "Tidy Up"
            item.toolTip = "Tidy Up: lay the board out cleanly (⇧⌘T)"
            let menu = NSMenu()
            for (title, action) in [("Tidy Up Board", #selector(CanvasView.tidyUp(_:))), ("Tidy Up, Top to Bottom", #selector(CanvasView.tidyUpDown(_:))),
                                    ("Tidy Up and Group by Tag", #selector(CanvasView.tidyByTag(_:))), ("Tidy Up Selection", #selector(CanvasView.tidySelection(_:))),
                                    ("Fix Overlaps Only", #selector(CanvasView.fixOverlaps(_:)))] {
                let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
                mi.target = canvas
                menu.addItem(mi)
            }
            item.menu = menu
            item.showsIndicator = true
            item.target = canvas
            item.action = #selector(CanvasView.tidyUp(_:))
            tidyItem = item
            return item
        case ID.fit:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Zoom to Fit")
            item.label = "Fit"
            item.toolTip = "Zoom to fit the board (⌘9)"
            item.target = canvas
            item.action = #selector(CanvasView.zoomToFitAction(_:))
            return item
        case ID.zoom:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.title = "100%"
            item.label = "Zoom"
            let menu = NSMenu()
            for (title, action) in [("Zoom In", #selector(CanvasView.zoomIn(_:))), ("Zoom Out", #selector(CanvasView.zoomOut(_:))),
                                    ("Actual Size", #selector(CanvasView.actualSize(_:))), ("Zoom to Fit", #selector(CanvasView.zoomToFitAction(_:)))] {
                let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
                mi.target = canvas
                menu.addItem(mi)
            }
            item.menu = menu
            item.showsIndicator = false
            zoomItem = item
            return item
        case ID.agent:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "point.3.filled.connected.trianglepath.dotted", accessibilityDescription: "Agents")
            item.label = "Agents"
            item.toolTip = "Connecting local agents"
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            item.showsIndicator = false
            agentItem = item
            return item
        case ID.search:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.searchField.placeholderString = "Find nodes"
            item.searchField.delegate = self
            item.searchField.target = self
            item.searchField.action = #selector(searchSubmitted(_:))
            item.searchField.sendsWholeSearchString = false
            item.preferredWidthForSearchField = 200
            searchField = item.searchField
            return item
        case ID.inspector:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Inspector")
            item.label = "Inspector"
            item.toolTip = "Show or hide the inspector"
            item.target = self
            item.action = #selector(toggleInspector(_:))
            return item
        default:
            return nil
        }
    }

    // The agents menu is rebuilt each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func info(_ t: String) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
        if app.agentPort > 0 { info("Agents can connect on 127.0.0.1:\(app.agentPort)") } else { info(app.agentError ?? "The agent API is off") }
        if let last = app.lastAgent { info("Last: \(last.who): \(last.what) (\(relativeTime(last.at)))") }
        menu.addItem(.separator())
        for (title, action) in [("Copy Command-Line Setup", #selector(AppDelegate.copyCLISetup(_:))), ("Copy MCP Setup", #selector(AppDelegate.copyMCPSetup(_:))),
                                ("Install Command-Line Tool…", #selector(AppDelegate.installCommandLineTool(_:))), ("Agent Guide", #selector(AppDelegate.showAgentGuide(_:)))] {
            menu.addItem(NSMenuItem(title: title, action: action, keyEquivalent: ""))
        }
    }

    // MARK: Search

    func controlTextDidChange(_ obj: Notification) {
        guard let f = obj.object as? NSSearchField, f === searchField else { return }
        select(matching: f.stringValue, focus: false)
    }

    @objc func searchSubmitted(_ sender: NSSearchField) { select(matching: sender.stringValue, focus: true) }

    private func select(matching q: String, focus: Bool) {
        guard let m = app.current else { return }
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return }
        let hits = m.board.nodes.filter { n in
            n.title.lowercased().contains(t) || n.id.contains(t) || (n.body?.lowercased().contains(t) ?? false) || n.tags.contains { $0.lowercased() == t }
                || (n.url?.lowercased().contains(t) ?? false)
        }.map(\.id)
        m.selection = Set(hits)
        canvas.needsDisplay = true
        if focus && !hits.isEmpty { canvas.focus(on: hits) }
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        app.current?.saveNow()
    }
}
