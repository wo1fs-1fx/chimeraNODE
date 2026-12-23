import Foundation

/// A tool agents get over MCP (`chimeranode mcp`), and the command it runs.
public struct AgentTool: Sendable {
    public struct Argument: Sendable {
        public let name: String
        public let required: Bool
        public let schema: JSON
    }

    public let name: String
    /// The op it runs (see `Ops`).
    public let op: String
    public let about: String
    public let arguments: [Argument]

    /// The tool as MCP lists it. Put together here rather than by the JSON encoder, which would sort the
    /// arguments by name: models tend to write them in the order they're listed (some can only do that),
    /// so the board comes first, then what it's about.
    public var listing: String {
        func quoted(_ s: String) -> String { JSON.string(s).string() }
        let properties = arguments.map { quoted($0.name) + ":" + $0.schema.string() }.joined(separator: ",")
        let required = JSON.list(arguments.filter(\.required).map(\.name)).string()
        return "{\"name\":\(quoted(name)),\"description\":\(quoted(about)),\"inputSchema\":{\"type\":\"object\",\"properties\":{\(properties)},\"required\":\(required),\"additionalProperties\":true}}"
    }
}

/// The tools agents get over MCP.
///
/// Local models are held to a tool's schema while they write a call (llama-server does this), so how a tool
/// is declared decides what they can say. Three rules, each of which broke real calls when it wasn't kept:
///
/// 1. Declare every argument. One that is only mentioned in the description can't be written at all.
/// 2. Describe what goes inside a list in words, never with `properties`. Declared fields can only be written
///    in the order they're listed; one out of turn comes out mangled (`input2`, `body_`) and is lost.
/// 3. Make whatever a change can't do without `required`, the board above all. Optional ones get left out.
public enum AgentTools {
    public static func named(_ name: String) -> AgentTool? { all.first { $0.name == name } }

    // MARK: Pieces

    private static func need(_ name: String, _ schema: JSON) -> AgentTool.Argument { .init(name: name, required: true, schema: schema) }
    private static func may(_ name: String, _ schema: JSON) -> AgentTool.Argument { .init(name: name, required: false, schema: schema) }
    private static func text(_ about: String) -> JSON { ["type": "string", "description": .string(about)] }
    private static func choice(_ options: [String], _ about: String) -> JSON { ["type": "string", "enum": .list(options), "description": .string(about)] }
    private static func flag(_ about: String) -> JSON { ["type": "boolean", "description": .string(about)] }
    private static func texts(_ about: String) -> JSON { ["type": "array", "items": ["type": "string"], "description": .string(about)] }
    private static func objects(_ about: String) -> JSON { ["type": "array", "items": ["type": "object"], "description": .string(about)] }

    private static let kinds = NodeKind.allCases.map(\.rawValue)
    /// The board a change goes to.
    private static let board = need("board", text("The board's id or title."))
    /// The board to read.
    private static let anyBoard = may("board", text("The board's id or title. Left out: the board open in the app, else the latest."))

    static let nodeFields = """
    The nodes to add. Each is an object with these fields, in any order: \
    kind: note, value, table, source, group or image; \
    id: a short name for links and formulas to use (letters, digits, _), otherwise made from the title; \
    title: a short headline (under ~70 characters); \
    body: the detail in 1-4 sentences, where {{expr}} shows a live value with its unit (on a group: the section's introduction); \
    group: the section it goes in, by title or id (made if missing); \
    input: a value's number ("132", "$4.5B", "12%") or formula ("=a - b"); \
    format: number, percent, currency, compact or scientific; \
    decimals: how many; \
    unit: "kWh"; \
    url: a source's address; \
    file: an image's full path on this computer (it's copied into the board); \
    columns: a table's headings, ["Region", "Sales"]; \
    rows: a table's rows, [["EU", "10"], ["US", "20"]]; \
    links: [{"to": "id", "label": "supports"}]; \
    cites: ids of its sources; \
    tags: ["risk"]; \
    color: green, ice, amber, brick, violet, rose or slate.
    """

    // MARK: The list

    public static let all: [AgentTool] = [
        AgentTool(name: "guide", op: "guide", about: "Read this first: how chimeraNODE boards work and how to build one people can read at a glance.", arguments: []),
        AgentTool(name: "list_boards", op: "list_boards", about: "List the boards, and which one is open in the app.", arguments: []),
        AgentTool(name: "create_board", op: "create_board", about: "Create a board (returns the existing one if the title is taken).", arguments: [
            need("title", text("What the board is about.")),
            may("summary", text("The board's introduction, 1-3 sentences: people read it first.")),
        ]),
        AgentTool(name: "read_board", op: "read_board",
                  about: "Read a board. The outline (the default) is the shortest and has what most jobs need: ids, values, formulas, links, addresses, and the sections in reading order. For one node in full use get_node; to look something up use find_nodes.", arguments: [
            anyBoard,
            may("format", choice(["outline", "markdown", "json"], "json is a third to a half longer than the outline.")),
            may("detail", flag("Full text (the outline cuts it at 240 characters) and, in json, positions, dates and authors.")),
        ]),
        AgentTool(name: "get_node", op: "get_node", about: "One node in full: all its text, its value and formula, format, address, section, and links both ways.", arguments: [
            need("id", text("The node's id or title.")),
            anyBoard,
        ]),
        AgentTool(name: "find_nodes", op: "find",
                  about: "Search titles, text, addresses, tags and table cells. Each match comes with its value, section, address and links.", arguments: [
            may("query", text("What to look for.")),
            may("kind", choice(kinds, "Only this kind of node.")),
            may("tag", text("Only nodes with this tag.")),
            anyBoard,
        ]),
        AgentTool(name: "add_nodes", op: "add",
                  about: "Add nodes: notes, values with formulas, tables, sources, groups (sections) and images from files, with their links. A node whose title and kind match one that's there updates it instead of duplicating. Leave out x and y; run tidy_board when you're done.", arguments: [
            board,
            need("nodes", objects(nodeFields)),
        ]),
        AgentTool(name: "update_node", op: "update", about: "Change a node. Give only what changes; the rest stays as it is.", arguments: [
            board,
            need("id", text("The node's id or title.")),
            may("title", text("A new headline.")),
            may("body", text("New text, in place of what's there. On a group: the section's introduction.")),
            may("append", text("Text to add after what's there.")),
            may("input", text("A value's number (\"132\", \"$4.5B\", \"12%\") or formula (\"=a - b\").")),
            may("format", choice(ValueFormat.allCases.map(\.rawValue), "How a number is shown.")),
            may("decimals", ["type": "integer"]),
            may("unit", text("\"kWh\", \"/kWh\", or a currency sign.")),
            may("url", text("A source's address.")),
            may("file", text("A new picture for an image: its full path on this computer.")),
            may("group", text("The section to move it to, by title or id (made if missing).")),
            may("tags", texts("All its tags, in place of the ones there.")),
            may("color", choice(Palette.names + ["none"], "What it says about the node: green is solid, amber unsure, brick a problem, violet an idea, ice context.")),
            may("links", ["type": "array", "items": ["anyOf": [["type": "object"], ["type": "string"]]], "description": "Links to add: [{\"to\": \"id\", \"label\": \"supports\"}]."]),
            may("cites", texts("Ids of sources to cite.")),
            may("columns", texts("All of a table's headings.")),
            may("rows", ["type": "array", "items": ["type": "array", "items": ["type": "string"]], "description": "All of a table's rows, as lists of cells. set_cells changes single cells."]),
            may("kind", choice(kinds, "What kind of node it should become.")),
            may("new_id", text("A new id; links and formulas follow.")),
        ]),
        AgentTool(name: "delete_nodes", op: "delete", about: "Delete nodes. A group's contents stay unless with_contents is true.", arguments: [
            board,
            need("ids", texts("The nodes' ids or titles.")),
            may("with_contents", flag("Also delete what's inside the groups.")),
        ]),
        AgentTool(name: "connect", op: "connect", about: "Link nodes, from → to, with a short label. Formula links are drawn automatically.", arguments: [
            board,
            need("links", objects("The links to make, each {\"from\": \"id\", \"to\": \"id\", \"label\": \"supports\"}. Labels: supports, contradicts, cites, shows, causes, leads to…")),
        ]),
        AgentTool(name: "disconnect", op: "disconnect", about: "Remove the link between two nodes.", arguments: [
            board,
            need("from", text("A node's id or title.")),
            need("to", text("The other node's id or title.")),
        ]),
        AgentTool(name: "group_nodes", op: "group", about: "Put nodes into a group, which is a section of the board (made if it doesn't exist).", arguments: [
            board,
            need("title", text("The section's title.")),
            need("ids", texts("The nodes to put in it.")),
            may("body", text("The section's introduction, 1-3 sentences: what it shows and why it matters.")),
            may("color", choice(Palette.names, "The group's colour.")),
        ]),
        AgentTool(name: "set_cells", op: "set_cells",
                  about: "Set table cells, A1 style: {\"B2\": \"=A2*2\"}. Row 1 is the first row under the headings; row 0 is the headings, so {\"B0\": \"Cost\"} renames a column.", arguments: [
            board,
            need("id", text("The table's id or title.")),
            need("cells", ["type": "object", "description": "Cell addresses and what goes in them."]),
        ]),
        AgentTool(name: "evaluate", op: "evaluate", about: "Work out a formula against the board, without changing it.", arguments: [
            need("expr", text("For example SUM(sales.revenue).")),
            anyBoard,
        ]),
        AgentTool(name: "tidy_board", op: "tidy",
                  about: "Arrange the board so it reads cleanly (links flow left to right, groups packed, cards in columns), and set the order its sections are read in. Run it after adding a batch of nodes.", arguments: [
            board,
            may("order", texts("Sections by title or id, in the order to read them. Any you leave out follow in the order they have now.")),
            may("direction", choice(["right", "down"], "Which way links flow.")),
            may("spacing", choice(["tight", "normal", "roomy"], "How much room to leave.")),
            may("group_by", choice(["tag", "kind"], "First put ungrouped nodes into groups by their first tag, or by kind.")),
            may("ids", texts("Only arrange these.")),
        ]),
        AgentTool(name: "log_activity", op: "log", about: "Write a line in the board's activity log, so people see what you're doing.", arguments: [
            board,
            need("text", text("For example \"Done: 18 sources, 3 open questions\".")),
        ]),
        AgentTool(name: "batch", op: "batch", about: "Run several changes to one board in one go: one save, and one undo step for people.", arguments: [
            board,
            need("ops", objects("The steps in order, like {\"op\": \"add\", \"nodes\": […]}, {\"op\": \"update\", \"id\": \"x\", \"title\": \"…\"}, {\"op\": \"connect\", \"from\": \"x\", \"to\": \"y\", \"label\": \"supports\"}, {\"op\": \"group\", \"title\": \"…\", \"ids\": […]}, {\"op\": \"delete\", \"ids\": […]}, {\"op\": \"tidy\"}.")),
            may("atomic", flag("Change nothing if any step fails. Otherwise the steps that work are kept.")),
        ]),
        AgentTool(name: "render_board", op: "render", about: "A picture of the board (PNG), to check how it looks.", arguments: [
            anyBoard,
            may("path", text("Where to save the PNG (optional).")),
        ]),
        AgentTool(name: "open_board", op: "open", about: "Show a board, or some of its nodes, to the person in the app.", arguments: [
            board,
            may("ids", texts("Nodes to bring into view and select.")),
        ]),
    ]
}
