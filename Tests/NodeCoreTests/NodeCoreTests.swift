import Foundation
import Testing
@testable import NodeCore

/// Boards in memory, for tests.
final class MemoryHost: BoardHost {
    var boards: [String: Board] = [:]
    var saves = 0
    var hostName: String { "memory" }
    var activeBoardId: String?
    func boardInfos() -> [BoardInfo] { boards.values.map(BoardInfo.init) }
    func loadBoard(_ id: String) throws -> Board {
        guard let b = boards[id] else { throw CommandError("no board \(id)") }
        return b
    }
    func saveBoard(_ board: Board, previous: Board?, actor: String, summary: String) throws { boards[board.id] = board; saves += 1 }
    func createBoard(_ board: Board) throws { boards[board.id] = board }
    func trashBoard(_ id: String) throws { boards[id] = nil }
    func sizer(for board: Board, calculator: Calculator) -> (Node) -> Size { { Metrics.estimate($0, calc: calculator) } }
    func show(board: String, nodes: [String]) -> Bool { false }
    func renderPNG(_ board: Board, to url: URL, scale: Double, maxSide: Double) throws -> Bool { false }
    let assets = FileManager.default.temporaryDirectory.appendingPathComponent("cn-assets-\(UUID().uuidString)")
    func importAsset(_ boardId: String, from url: URL) throws -> String {
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: assets.appendingPathComponent(url.lastPathComponent))
        try FileManager.default.copyItem(at: url, to: assets.appendingPathComponent(url.lastPathComponent))
        return url.lastPathComponent
    }
    func assetURL(_ boardId: String, _ name: String) -> URL? { assets.appendingPathComponent(name) }
}

func makeBoard(_ nodes: [Node]) -> Board {
    var b = Board(id: "t", title: "Test")
    b.nodes = nodes
    return b
}

func value(_ id: String, _ input: String, title: String? = nil, x: Double = 0, y: Double = 0) -> Node {
    var n = Node(id: id, kind: .value, title: title ?? id, x: x, y: y)
    n.input = input
    return n
}

func eval(_ board: Board, _ expr: String) -> Value { Calculator(board: board).evaluate(expression: expr) }

// MARK: - Literals and display

@Test func literalsReadLikeExcel() {
    #expect(Literal.parse("42") == .number(42))
    #expect(Literal.parse("1,250.5") == .number(1250.5))
    #expect(Literal.parse("-$4.5B") == .number(-4.5e9))
    #expect(Literal.parse("12%") == .number(0.12))
    #expect(Literal.parse("300k") == .number(300_000))
    #expect(Literal.parse("132 kWh") == .number(132))
    #expect(Literal.parse("$115 /kWh") == .number(115))
    #expect(Literal.parse("(500)") == .number(-500))
    #expect(Literal.parse("TRUE") == .bool(true))
    #expect(Literal.parse("3D printing") == .text("3D printing"))
    #expect(Literal.parse("3 to 5 years") == .text("3 to 5 years"))
    #expect(Literal.parse("1,23") == .text("1,23"))
    #expect(Literal.parse("Q3") == .text("Q3"))
    #expect(Literal.parse("") == .empty)
}

@Test func numbersDisplayConsistently() {
    #expect(Display.number(1234567) == "1,234,567")
    #expect(Display.number(3.14159) == "3.1416")
    #expect(Display.number(0.125, format: .percent) == "12.5%")
    #expect(Display.number(0.2, format: .percent) == "20%")
    #expect(Display.number(132, format: .currency) == "$132")
    #expect(Display.number(13.5, format: .currency) == "$13.50")
    #expect(Display.number(-4.5e9, format: .compact, unit: "$") == "-$4.5B")
    #expect(Display.number(1500, format: .compact) == "1.5K")
    #expect(Display.number(42, unit: "kWh") == "42 kWh")
    #expect(Display.number(115, format: .currency, unit: "€") == "€115")
    #expect(Display.number(1.5e20) == "1.500e20")
}

// MARK: - Formulas

@Test func arithmeticAndPrecedence() {
    let b = makeBoard([value("a", "10"), value("b", "4")])
    #expect(eval(b, "a + b * 2") == .number(18))
    #expect(eval(b, "(a + b) * 2") == .number(28))
    #expect(eval(b, "-2^2") == .number(-4))
    #expect(eval(b, "2^3^2") == .number(512))
    #expect(eval(b, "a / b") == .number(2.5))
    #expect(eval(b, "50%") == .number(0.5))
    #expect(eval(b, "a & \" items\"") == .text("10 items"))
    #expect(eval(b, "a > b") == .bool(true))
    #expect(eval(b, "a <> 10") == .bool(false))
    #expect(eval(b, "a ** 2") == .number(100))
    #expect(eval(b, "a / 0").error?.code == "#DIV/0!")
}

@Test func formulasReferenceNodesAndRecalculate() {
    var b = makeBoard([value("revenue", "1,000"), value("costs", "$600"), value("profit", "=revenue - costs"), value("margin", "=profit / revenue")])
    var c = Calculator(board: b)
    #expect(c.value(of: "profit") == .number(400))
    #expect(c.value(of: "margin") == .number(0.4))
    #expect(c.references["margin"] == ["profit", "revenue"])
    b.nodes[0].input = "2000"
    c = Calculator(board: b)
    #expect(c.value(of: "margin") == .number(0.7))
}

@Test func unknownNamesSuggestFixes() {
    let b = makeBoard([value("revenue", "10"), value("x", "=revnue * 2")])
    let v = Calculator(board: b).value(of: "x")
    #expect(v.error?.code == "#REF!")
    #expect(v.error?.message.contains("did you mean 'revenue'") == true)
    let f = eval(b, "SUMM(1, 2)")
    #expect(f.error?.code == "#NAME?")
    #expect(f.error?.message.contains("SUM") == true)
}

@Test func cyclesAreCaught() {
    let b = makeBoard([value("a", "=b + 1"), value("b", "=a + 1"), value("c", "=a")])
    let calc = Calculator(board: b)
    #expect(calc.value(of: "a").error?.code == "#CYCLE!")
    #expect(calc.value(of: "b").error?.code == "#CYCLE!")
}

@Test func titleReferencesAndSlugFallback() {
    let b = makeBoard([value("rev_total", "100", title: "Total revenue"), value("x", "=[Total revenue] * 2"), value("y", "=total_revenue + 1")])
    let calc = Calculator(board: b)
    #expect(calc.value(of: "x") == .number(200))
    #expect(calc.value(of: "y") == .number(101))
}

@Test func excelFunctions() {
    let b = makeBoard([])
    #expect(eval(b, "SUM(1, 2, 3)") == .number(6))
    #expect(eval(b, "AVERAGE(2, 4)") == .number(3))
    #expect(eval(b, "ROUND(2.345, 2)") == .number(2.35))
    #expect(eval(b, "ROUND(-2.5)") == .number(-3))
    #expect(eval(b, "IF(1 > 2, \"yes\", \"no\")") == .text("no"))
    #expect(eval(b, "IF(TRUE, 1, 1/0)") == .number(1))
    #expect(eval(b, "IFERROR(1/0, -1)") == .number(-1))
    #expect(eval(b, "AND(TRUE, 1 < 2)") == .bool(true))
    #expect(eval(b, "CHANGE(144, 115)").number.map { abs($0 - (-0.2013888)) < 1e-4 } == true)
    #expect(eval(b, "CAGR(100, 121, 2)").number.map { abs($0 - 0.1) < 1e-9 } == true)
    #expect(eval(b, "TEXT(0.256, \"0.0%\")") == .text("25.6%"))
    #expect(eval(b, "TEXT(1234.5, \"$#,##0.00\")") == .text("$1,234.50"))
    #expect(eval(b, "LEFT(\"chimera\", 3)") == .text("chi"))
    #expect(eval(b, "CONTAINS(\"Solid State\", \"state\")") == .bool(true))
    #expect(eval(b, "STDEV.S(2, 4, 4, 4, 5, 5, 7, 9)").number.map { abs($0 - 2.13809) < 1e-4 } == true)
    #expect(eval(b, "MEDIAN(5, 1, 3)") == .number(3))
}

@Test func tablesWorkLikeSheets() {
    var t = Node(id: "sales", kind: .table, title: "Sales")
    t.table = TableData(columns: ["Region", "Units", "Price", "Revenue"],
                        rows: [["EU", "10", "2.5", "=B1*C1"], ["US", "20", "$3", "=B2*C2"], ["Asia", "5", "4", "=B3*C3"]])
    let b = makeBoard([t, value("total", "=SUM(sales.revenue)"), value("units", "=sum(sales.B1:B3)")])
    let calc = Calculator(board: b)
    #expect(calc.cell(of: "sales", 0, 3) == .number(25))
    #expect(calc.value(of: "total") == .number(105))
    #expect(calc.value(of: "units") == .number(35))
    #expect(eval(b, "XLOOKUP(\"US\", sales.region, sales.revenue)") == .number(60))
    #expect(eval(b, "SUMIF(sales.units, \">8\", sales.revenue)") == .number(85))
    #expect(eval(b, "COUNTIF(sales.region, \"A*\")") == .number(1))
    #expect(eval(b, "sales.price * sales.units") == .list([.number(25), .number(60), .number(20)]))
    #expect(calc.references["total"] == ["sales"])
    #expect(eval(b, "sales.nope").error?.message.contains("columns: region, units, price, revenue") == true)
}

@Test func groupsActAsRanges() {
    var g = Node(id: "costs", kind: .group, title: "Costs")
    g.w = 400; g.h = 300
    var a = value("rent", "1200", y: 10); a.group = "costs"
    var c = value("staff", "3000", y: 100); c.group = "costs"
    let b = makeBoard([g, a, c, value("total", "=SUM(costs)"), value("one", "=costs.staff")])
    let calc = Calculator(board: b)
    #expect(calc.value(of: "total") == .number(4200))
    #expect(calc.value(of: "one") == .number(3000))
}

@Test func templatesShowLiveValues() {
    var note = Node(id: "n", kind: .note, title: "Summary")
    note.body = "Profit is {{profit}} and margin {{ profit / 1000 }}."
    var p = value("profit", "=250*2")
    p.format = "currency"
    let b = makeBoard([p, note])
    let calc = Calculator(board: b)
    #expect(calc.renderText(note.body!, in: note) == "Profit is $500 and margin 0.5.")
    #expect(calc.references["n"] == ["profit"])
}

@Test func renamingRewritesFormulas() {
    #expect(Formula.renameId(in: "=rev - SUM(rev, x.rev) + rev2", from: "rev", to: "revenue") == "=revenue - SUM(revenue, x.rev) + rev2")
    #expect(Formula.renameTitle(in: "=[Old name] * 2", from: "old name", to: "New") == "=[New] * 2")
    #expect(Formula.renameIdInTemplates("a {{rev}} b {{ other }}", from: "rev", to: "r") == "a {{r}} b {{ other }}")
}

@Test func parseErrorsAreFriendly() {
    if case .failure(let e) = Formula.parse("1 +") { #expect(e.code == "#PARSE!") } else { Issue.record("expected an error") }
    if case .failure(let e) = Formula.parse("a && b") { #expect(e.message.contains("AND")) } else { Issue.record("expected an error") }
    if case .failure = Formula.parse("SUM(1, 2") {} else { Issue.record("expected an error") }
}

@Test func slugsAreFormulaSafe() {
    #expect(Slug.make("Cell cost (2024)") == "cell_cost_2024")
    #expect(Slug.make("2024 revenue") == "n_2024_revenue")
    #expect(Slug.make("Café ünder 12%") == "cafe_under_12_pct")
    #expect(Slug.make("true") == "true_n")
    #expect(Slug.isIdentifier("abc_1"))
    #expect(!Slug.isIdentifier("1abc"))
}

@Test func csvParsing() {
    let rows = Export.parseCSV("Name,Note\r\n\"Smith, J\",\"said \"\"hi\"\"\"\nLee,\n")
    #expect(rows == [["Name", "Note"], ["Smith, J", "said \"hi\""], ["Lee", ""]])
    #expect(Export.parseCSV("a\tb\n1\t2") == [["a", "b"], ["1", "2"]])
}

// MARK: - Commands

func engine() -> (CommandEngine, MemoryHost) {
    let h = MemoryHost()
    return (CommandEngine(host: h), h)
}

@Test func createBoardIsIdempotent() {
    let (e, h) = engine()
    let r1 = e.run(["op": "create_board", "title": "EV batteries"])
    #expect(r1.ok)
    #expect(r1.board == "ev_batteries")
    let r2 = e.run(["op": "new", "title": "ev batteries"])
    #expect(r2.ok && r2.board == "ev_batteries")
    #expect(h.boards.count == 1)
}

@Test func addNodesLinkGroupAndPlace() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "Research"])
    let r = e.run([
        "op": "add", "board": "research",
        "nodes": [
            ["kind": "source", "id": "paper", "title": "A paper", "url": "https://example.org/p", "body": "It says things."],
            ["kind": "value", "id": "v2023", "title": "Price 2023", "input": "$144", "group": "Prices"],
            ["kind": "value", "id": "v2024", "title": "Price 2024", "input": "$115", "group": "Prices", "cites": ["paper"]],
            ["kind": "formula", "title": "Drop", "formula": "CHANGE(v2023, v2024)", "format": "percent", "group": "Prices"],
            ["title": "Prices fall fast", "body": "Drop was {{drop}}.", "links": [["to": "drop", "label": "based on"]], "color": "green"],
        ],
    ], actor: "tester")
    #expect(r.ok, "\(r.message)")
    let b = try #require(h.boards["research"])
    #expect(b.nodes.count == 6)  // 5 + the "Prices" group
    let group = try #require(b.nodes.first { $0.kind == .group })
    #expect(group.title == "Prices")
    #expect(b.nodes.filter { $0.group == group.id }.count == 3)
    #expect(b.edges.count == 2)
    #expect(b.node("drop")?.result == "-20.1%")
    #expect(b.activity.last?.who == "tester")
    // Every node got a position, members inside their group, nothing overlapping at the top level.
    let size: (Node) -> Size = { Metrics.estimate($0, calc: Calculator(board: b)) }
    for n in b.nodes where n.group == group.id {
        #expect(Layout.rect(of: group, size).contains(Layout.rect(of: n, size)))
    }
    let top = b.nodes.filter { $0.group == nil }.map { Layout.rect(of: $0, size) }
    for i in top.indices { for j in top.indices where i < j { #expect(!top[i].intersects(top[j])) } }
}

@Test func addingTheSameTitleUpdatesInsteadOfDuplicating() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "kind": "note", "title": "Idea", "body": "first"])
    let r = e.run(["op": "add", "board": "b", "kind": "note", "title": "idea", "body": "second"])
    #expect(r.ok)
    #expect(r.message.contains("Updated"))
    let b = try #require(h.boards["b"])
    #expect(b.nodes.count == 1)
    #expect(b.nodes[0].body == "second")
    _ = e.run(["op": "add", "board": "b", "kind": "note", "title": "Idea", "dedupe": false])
    #expect(h.boards["b"]!.nodes.count == 2)
}

@Test func connectWithSuggestions() {
    let (e, _) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [["title": "Alpha"], ["title": "Beta"]]])
    let ok = e.run(["op": "link", "board": "b", "from": "alpha", "to": "Beta", "label": "supports"])
    #expect(ok.ok)
    let bad = e.run(["op": "connect", "board": "b", "from": "alpah", "to": "beta"])
    #expect(!bad.ok)
    #expect(bad.message.contains("did you mean 'alpha'"))
}

@Test func batchSavesOnceAndReportsFailures() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let before = h.saves
    let r = e.run(["op": "batch", "board": "b", "ops": [
        ["op": "add", "title": "One"],
        ["op": "update", "id": "missing", "title": "?"],
        ["op": "connect", "from": "one", "to": "missing"],
        ["op": "add", "title": "Two"],
        ["op": "log", "text": "Working"],
    ]])
    #expect(r.ok)
    #expect(h.saves == before + 1)
    #expect(h.boards["b"]!.nodes.count == 2)
    #expect(r.warnings.contains { $0.contains("step 2") })
    #expect(r.message.contains("Not linked") && r.message.contains("one → missing"), "\(r.message)")
    let atomic = e.run(["op": "batch", "board": "b", "atomic": true, "ops": [["op": "add", "title": "Three"], ["op": "delete", "ids": ["nope"]]]])
    #expect(!atomic.ok)
    #expect(h.boards["b"]!.nodes.count == 2)
}

@Test func tablesThroughCommands() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let r = e.run(["op": "add", "board": "b", "kind": "table", "id": "sales", "title": "Sales",
                   "columns": ["Region", "Revenue"], "rows": [["EU", 10], ["region": "US", "revenue": 20]]])
    #expect(r.ok, "\(r.message)")
    _ = e.run(["op": "set_cells", "board": "b", "id": "sales", "cells": ["B3": "=B1+B2", "A3": "Total"]])
    let v = e.run(["op": "eval", "board": "b", "expr": "sales.B3"])
    #expect(v.message.hasSuffix("= 30"))
    _ = e.run(["op": "add_rows", "board": "b", "id": "sales", "rows": [["Asia", "5"]]])
    #expect(try #require(h.boards["b"]?.node("sales")?.table).rowCount == 4)
}

@Test func renameIdThroughUpdate() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [["id": "rev", "input": "5"], ["id": "dbl", "input": "=rev*2"]]])
    let r = e.run(["op": "update", "board": "b", "id": "rev", "new_id": "revenue"])
    #expect(r.ok, "\(r.message)")
    #expect(try #require(h.boards["b"]?.node("dbl")).input == "=revenue*2")
    #expect(h.boards["b"]!.node("dbl")!.result == "10")
}

@Test func deleteWarnsAboutBrokenFormulas() {
    let (e, _) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [["id": "a", "input": "5"], ["id": "b2", "input": "=a*2"]]])
    let r = e.run(["op": "delete", "board": "b", "ids": ["a"]])
    #expect(r.ok)
    #expect(r.warnings.contains { $0.contains("b2") })
}

@Test func outlineReadsWell() {
    let (e, _) = engine()
    _ = e.run(["op": "create_board", "title": "B", "summary": "Testing"])
    _ = e.run(["op": "add", "board": "b", "nodes": [
        ["id": "a", "title": "A value", "input": "5", "group": "Numbers"],
        ["id": "b2", "title": "Doubled", "input": "=a*2", "group": "Numbers"],
        ["title": "Loose idea", "body": "Something", "links": ["a"]],
    ]])
    let r = e.run(["op": "read", "board": "b"])
    #expect(r.message.contains("## Numbers  [group numbers]"))
    #expect(r.message.contains("- value b2: Doubled = 10   (=a*2)"))
    #expect(r.message.contains("## Not in a group"))
    #expect(r.message.contains("→ a"))
}

// MARK: - Layout

func randomBoard(_ count: Int, edges: Int, seed: UInt64) -> Board {
    var rng = SeededRandom(seed)
    var b = Board(id: "r", title: "R")
    for i in 0..<count {
        var n = Node(id: "n\(i)", kind: [.note, .value, .source][Int(rng.next() % 3)], title: "Node \(i)")
        n.body = String(repeating: "word ", count: Int(rng.next() % 40))
        n.input = "\(i)"
        n.x = Double(rng.next() % 50)  // dumped on top of each other
        n.y = Double(rng.next() % 50)
        b.nodes.append(n)
    }
    for k in 0..<edges {
        let a = Int(rng.next() % UInt64(count)), c = Int(rng.next() % UInt64(count))
        if a != c { b.edges.append(Edge(id: "e\(k)", from: "n\(a)", to: "n\(c)")) }
    }
    return b
}

struct SeededRandom {
    var state: UInt64
    init(_ s: UInt64) { state = s &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
}

@Test(arguments: [(12, 10, UInt64(1)), (40, 45, 2), (80, 60, 3), (30, 0, 4)])
func tidyLeavesNoOverlaps(count: Int, edges: Int, seed: UInt64) {
    var b = randomBoard(count, edges: edges, seed: seed)
    let calc = Calculator(board: b)
    let size: (Node) -> Size = { Metrics.estimate($0, calc: calc) }
    let r = Layout.tidy(&b, size: size)
    #expect(r.moved > 0)
    let rects = b.nodes.map { Layout.rect(of: $0, size) }
    for i in rects.indices { for j in rects.indices where i < j { #expect(!rects[i].intersects(rects[j]), "\(b.nodes[i].id) overlaps \(b.nodes[j].id)") } }
}

@Test func tidyFlowsLinksLeftToRight() {
    var b = makeBoard([value("a", "1", x: 500), value("b", "=a*2", x: 0), value("c", "=b+1", x: 250)])
    let calc = Calculator(board: b)
    let size: (Node) -> Size = { Metrics.estimate($0, calc: calc) }
    _ = Layout.tidy(&b, links: calc.formulaLinks, size: size)
    #expect(b.node("a")!.x < b.node("b")!.x)
    #expect(b.node("b")!.x < b.node("c")!.x)
    var d = b
    _ = Layout.tidy(&d, options: { var o = TidyOptions(); o.direction = .down; return o }(), links: calc.formulaLinks, size: size)
    #expect(d.node("a")!.y < d.node("b")!.y)
}

@Test func tidyGroupsByTagAndKeepsMembersInside() {
    var b = Board(id: "g", title: "G")
    for i in 0..<9 {
        var n = Node(id: "n\(i)", kind: .note, title: "Note \(i)")
        n.tags = [i % 3 == 0 ? "cost" : (i % 3 == 1 ? "risk" : "idea")]
        b.nodes.append(n)
    }
    let size: (Node) -> Size = { Metrics.estimate($0, calc: nil) }
    var o = TidyOptions()
    o.groupBy = "tag"
    let r = Layout.tidy(&b, options: o, size: size)
    #expect(r.groupsCreated.count == 3)
    for g in b.nodes where g.kind == .group {
        let gr = Layout.rect(of: g, size)
        let kids = b.nodes.filter { $0.group == g.id }
        #expect(kids.count == 3)
        for k in kids { #expect(gr.contains(Layout.rect(of: k, size))) }
    }
    let tops = b.nodes.filter { $0.group == nil }.map { Layout.rect(of: $0, size) }
    for i in tops.indices { for j in tops.indices where i < j { #expect(!tops[i].intersects(tops[j])) } }
}

@Test func pinnedNodesStayPut() {
    var b = randomBoard(10, edges: 6, seed: 9)
    b.nodes[0].pinned = true
    b.nodes[0].x = 77
    b.nodes[0].y = 33
    let size: (Node) -> Size = { Metrics.estimate($0, calc: nil) }
    _ = Layout.tidy(&b, size: size)
    #expect(b.nodes[0].x == 77 && b.nodes[0].y == 33)
    let pinned = Layout.rect(of: b.nodes[0], size)
    for n in b.nodes.dropFirst() { #expect(!Layout.rect(of: n, size).intersects(pinned)) }
}

@Test func untangleSeparatesStacks() {
    var b = makeBoard((0..<15).map { i in var n = Node(id: "n\(i)", kind: .note, title: "Stacked \(i)"); n.x = 100; n.y = 100; return n })
    let size: (Node) -> Size = { Metrics.estimate($0, calc: nil) }
    let moved = Layout.untangle(&b, size: size)
    #expect(moved >= 14)
    let rects = b.nodes.map { Layout.rect(of: $0, size) }
    for i in rects.indices { for j in rects.indices where i < j { #expect(!rects[i].intersects(rects[j])) } }
}

@Test func filesRoundTrip() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cn-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(root: dir)
    let host = FileHost(store: store)
    let e = CommandEngine(host: host)
    let r = e.runLocked(["op": "create_board", "title": "Disk"], actor: "t", store: store)
    #expect(r.ok)
    _ = e.runLocked(["op": "add", "board": "disk", "nodes": [["title": "Hello", "tags": "a, b"]]], actor: "t", store: store)
    let b = try store.load("disk")
    #expect(b.nodes.first?.tags == ["a", "b"])
    // Hand-edited files with odd values still load.
    let messy = #"{"title": "Messy", "nodes": [{"id": "1 bad id", "kind": "formula", "input": 5, "x": "10", "tags": "x"}, {"id": "1 bad id", "title": "dup"}], "edges": [{"from": "a", "to": "b"}]}"#
    try Data(messy.utf8).write(to: store.url(for: "messy"))
    let m = try store.load("messy")
    #expect(m.nodes.count == 2)
    #expect(m.nodes[0].kind == .value)
    #expect(m.nodes[0].input == "5")
    #expect(m.nodes[0].x == 10)
    #expect(Set(m.nodes.map(\.id)).count == 2)
}


@Test func logOnItsOwnIsSaved() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let before = try #require(h.boards["b"]).activity.count
    let r = e.run(["op": "log", "board": "b", "text": "Done for tonight"], actor: "researcher")
    #expect(r.ok)
    let b = try #require(h.boards["b"])
    #expect(b.activity.count == before + 1)
    #expect(b.activity.last?.text == "Done for tonight")
    #expect(b.activity.last?.who == "researcher")
}

@Test func logWithChangesKeepsBoth() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "batch", "board": "b", "ops": [["op": "log", "text": "Starting"], ["op": "add", "title": "One"]]], actor: "r")
    let texts = try #require(h.boards["b"]).activity.suffix(2).map(\.text)
    #expect(texts == ["Starting", "added 1 node"])
}

@Test func groupsThatFeedOutsideStackInAColumn() {
    var b = Board(id: "c", title: "C")
    var g = Node(id: "inputs", kind: .group, title: "Inputs")
    g.w = 400; g.h = 300
    b.nodes.append(g)
    for i in 0..<4 {
        var n = Node(id: "in\(i)", kind: .value, title: "Input \(i)")
        n.input = "\(i)"
        n.group = "inputs"
        b.nodes.append(n)
    }
    var out = Node(id: "total", kind: .value, title: "Total")
    out.input = "=in0+in1+in2+in3"
    b.nodes.append(out)
    let calc = Calculator(board: b)
    let size: (Node) -> Size = { Metrics.estimate($0, calc: calc) }
    _ = Layout.tidy(&b, links: calc.formulaLinks, size: size)
    let xs = Set((0..<4).map { b.node("in\($0)")!.x })
    #expect(xs.count == 1)
    #expect(b.node("total")!.x > b.node("in0")!.x)
}

@Test func longChainsWrapIntoBands() {
    var b = Board(id: "chain", title: "Chain")
    for i in 0..<60 {
        var n = Node(id: "v\(i)", kind: .value, title: "Year \(2000 + i)")
        n.input = i == 0 ? "100" : "=v\(i - 1) * 1.05"
        b.nodes.append(n)
    }
    let calc = Calculator(board: b)
    let size: (Node) -> Size = { Metrics.estimate($0, calc: calc) }
    _ = Layout.tidy(&b, links: calc.formulaLinks, size: size)
    let rects = b.nodes.map { Layout.rect(of: $0, size) }
    let bounds = Rect.bounding(rects)!
    #expect(bounds.w <= 3600, "a 60-step chain should wrap, got \(bounds.w) wide")
    for i in rects.indices { for j in rects.indices where i < j { #expect(!rects[i].intersects(rects[j])) } }
    // Still reads in order: each step is right of, or below, the one before.
    for i in 1..<60 {
        let a = b.node("v\(i - 1)")!, c = b.node("v\(i)")!
        #expect(c.x > a.x || c.y > a.y)
    }
}

#if canImport(ImageIO)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@Test func imageNodesCopyTheirPicture() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cn-img-\(UUID().uuidString).png")
    let ctx = try #require(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: 0.5, green: 0.9, blue: 0.6, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    let dest = try #require(CGImageDestinationCreateWithURL(tmp as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), nil)
    #expect(CGImageDestinationFinalize(dest))
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "Pics"])
    let r = e.run(["op": "add", "board": "pics", "nodes": [["title": "A render", "file": .string(tmp.path)]]])
    #expect(r.ok, "\(r.message)")
    let n = try #require(h.boards["pics"]?.nodes.first)
    #expect(n.kind == .image)
    #expect(n.imageW == 40 && n.imageH == 30)
    let name = try #require(n.image)
    let stored = try #require(h.assetURL("pics", name))
    #expect(FileManager.default.fileExists(atPath: stored.path))
    let bad = e.run(["op": "add", "board": "pics", "kind": "image", "title": "Nope", "file": "/no/such/file.jpg"])
    #expect(!bad.ok)
    let outline = e.run(["op": "read", "board": "pics"]).message
    #expect(outline.contains("[image "))
}
#endif


@Test func nestedGroupsKeepTheirMembersWhenPlaced() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "Nest"])
    let r = e.run(["op": "batch", "board": "nest", "ops": [
        ["op": "add", "nodes": [
            ["title": "First topic note", "group": "Topic A"],
            ["kind": "group", "id": "inner", "title": "Inner", "group": "Topic B"],
            ["title": "Inside inner 1", "group": "Inner"],
            ["title": "Inside inner 2", "group": "Inner"],
            ["title": "Topic B note", "group": "Topic B"],
            ["title": "Topic C note", "group": "Topic C"],
        ]],
        ["op": "group", "title": "Topic B", "color": "green"],
    ]])
    #expect(r.ok, "\(r.message)")
    let b = try #require(h.boards["nest"])
    let size: (Node) -> Size = { Metrics.estimate($0, calc: nil) }
    // Every node sits inside each group around it.
    for n in b.nodes {
        for a in b.ancestors(of: n.id) {
            let g = try #require(b.node(a))
            #expect(Layout.rect(of: g, size).contains(Layout.rect(of: n, size)), "\(n.id) is outside \(a)")
        }
    }
    // Top-level groups were staged in a row, in the order they were made.
    let tops = b.nodes.filter { $0.kind == .group && $0.group == nil }
    #expect(tops.map(\.title) == ["Topic A", "Topic B", "Topic C"])
    #expect(Set(tops.map(\.y)).count == 1)
    #expect(tops[0].x < tops[1].x && tops[1].x < tops[2].x)
}


@Test func aNodeMayShareItsGroupsTitle() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "Kits"])
    let r = e.run(["op": "add", "board": "kits", "nodes": [
        ["kind": "table", "id": "kits_overview", "title": "Three kits at a glance", "group": "Three kits at a glance", "columns": ["Kit"], "rows": [["HR-2"]]],
        ["title": "Another note", "group": "Three kits at a glance"],
    ]])
    #expect(r.ok, "\(r.message)")
    let b = try #require(h.boards["kits"])
    let g = try #require(b.nodes.first { $0.kind == .group })
    #expect(g.title == "Three kits at a glance")
    #expect(b.node("kits_overview")?.group == g.id)
    #expect(b.nodes.filter { $0.group == g.id }.count == 2)
}


@Test func percentTrapIsFlagged() {
    let (e, _) = engine()
    _ = e.run(["op": "create_board", "title": "P"])
    let r = e.run(["op": "add", "board": "p", "nodes": [["id": "share", "input": "73", "format": "percent"], ["id": "ok", "input": "73%", "format": "percent"]]])
    #expect(r.ok)
    #expect(r.warnings.count == 1)
    #expect(r.warnings.first?.contains("write \"73%\"") == true)
}

/// A board shaped like an agent's: topic groups of different sizes, cards of different heights,
/// and claims citing a group of sources.
func topicBoard() -> Board {
    var b = Board(id: "t", title: "T")
    b.nodes.append(Node(id: "sources", kind: .group, title: "Sources"))
    for s in 0..<10 {
        var n = Node(id: "s\(s)", kind: .source, title: "Source \(s)")
        n.body = String(repeating: "Summary. ", count: 2 + s % 4)
        n.group = "sources"
        b.nodes.append(n)
    }
    for (gi, count) in [6, 3, 9, 4, 7, 2, 5, 8].enumerated() {
        b.nodes.append(Node(id: "g\(gi)", kind: .group, title: "Topic \(gi)"))
        for k in 0..<count {
            var n = Node(id: "n\(gi)_\(k)", kind: k % 3 == 0 ? .value : .note, title: "Point \(k) about topic \(gi)")
            if n.kind == .value { n.input = "\(k * 7 + gi)" } else { n.body = String(repeating: "Some detail that wraps. ", count: 1 + (k * 5 + gi * 3) % 9) }
            n.group = "g\(gi)"
            b.nodes.append(n)
            if k == 1 { b.edges.append(Edge(id: "e\(gi)", from: n.id, to: "s\(gi)", label: "cites")) }
        }
    }
    return b
}

/// Tidies like the app does, and says how many nodes moved.
func tidyMoves(_ b: inout Board) -> Int {
    let calc = Calculator(board: b)
    return Layout.tidy(&b, links: calc.formulaLinks, size: { Metrics.estimate($0, calc: calc) }).moved
}

@Test func tidyingTwiceMovesNothing() {
    var b = topicBoard()
    _ = tidyMoves(&b)
    let first = b.nodes.map { [$0.x, $0.y, $0.w ?? 0, $0.h ?? 0] }
    #expect(tidyMoves(&b) == 0)
    #expect(tidyMoves(&b) == 0)
    #expect(b.nodes.map { [$0.x, $0.y, $0.w ?? 0, $0.h ?? 0] } == first)
}

@Test func tidyKeepsItsOrderWhenACardGrows() throws {
    var b = topicBoard()
    _ = tidyMoves(&b)
    let ranks = Dictionary(uniqueKeysWithValues: b.nodes.map { ($0.id, $0.tidied?.rank) })
    #expect(ranks.values.allSatisfy { $0 != nil })
    let i = try #require(b.index(of: "n2_1"))
    b.nodes[i].body = String(repeating: "Much more to say about this now. ", count: 30)
    _ = tidyMoves(&b)
    #expect(b.nodes.allSatisfy { ranks[$0.id] == $0.tidied?.rank })
}

@Test func aGroupMovedByHandKeepsItsNewPlace() throws {
    var b = topicBoard()
    _ = tidyMoves(&b)
    let last = try #require(b.nodes.filter { $0.kind == .group }.max { $0.tidied!.rank < $1.tidied!.rank })
    let memberRanks = b.nodes.filter { $0.group == last.id }.map { [$0.id: $0.tidied!.rank] }
    let minX = b.nodes.map(\.x).min()!, minY = b.nodes.map(\.y).min()!
    Layout.move(&b, last.id, dx: minX - 3000 - last.x, dy: minY - 3000 - last.y)
    _ = tidyMoves(&b)
    #expect(b.node(last.id)?.tidied?.rank == 0)
    // Dragging the group doesn't count as moving what's inside it.
    #expect(b.nodes.filter { $0.group == last.id }.map { [$0.id: $0.tidied!.rank] } == memberRanks)
    #expect(tidyMoves(&b) == 0)
}

@Test func reapplyingTheSameNodesChangesNothing() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "R"])
    _ = e.run(["op": "add", "board": "r", "nodes": [["id": "a", "title": "A", "body": "x"], ["id": "b", "title": "B", "input": "5", "format": "percent"]]])
    let before = try #require(h.boards["r"]).activity.count
    let r = e.run(["op": "add", "board": "r", "nodes": [["id": "a", "title": "A", "body": "x"], ["id": "b", "title": "B", "input": "0.05", "format": "percent"]]], actor: "qwen")
    #expect(r.message.contains("Updated 1 that already existed: b"))
    #expect(r.message.contains("1 already up to date"))
    let b = try #require(h.boards["r"])
    #expect(b.activity.count == before + 1)
    #expect(b.activity.last?.text == "updated 1 node")
    _ = e.run(["op": "tidy", "board": "r"])
    let tidied = try #require(h.boards["r"]).activity.count
    _ = e.run(["op": "batch", "board": "r", "ops": [["op": "add", "nodes": [["id": "a", "title": "A", "body": "x"]]], ["op": "tidy"]]])
    #expect(try #require(h.boards["r"]).activity.count == tidied)  // a re-run that changes nothing leaves no trace
    let again = e.run(["op": "update", "board": "r", "id": "a", "body": "x"])
    #expect(again.message.contains("No change to a"))
    #expect(try #require(h.boards["r"]).activity.count == tidied)
}

@Test func addingSeveralNodesToAGroupKeepsItsFrameInPlace() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "G"])
    var b0 = Board(id: "g", title: "G")
    var g = Node(id: "costs", kind: .group, title: "Costs", x: 3000, y: 2000)
    g.w = 400; g.h = 300
    b0.nodes.append(g)
    for (k, y) in [2054.0, 2160.0].enumerated() {
        var n = Node(id: "old\(k)", kind: .note, title: "Old \(k)", x: 3024, y: y)
        n.group = "costs"
        b0.nodes.append(n)
    }
    h.boards["g"] = b0
    _ = e.run(["op": "add", "board": "g", "nodes": [["title": "New one", "group": "Costs"], ["title": "New two", "group": "Costs"], ["title": "New three", "group": "Costs"]]])
    let b = try #require(h.boards["g"])
    let after = try #require(b.node("costs"))
    #expect(after.x == 3000 && after.y == 2000)
    for id in ["new_one", "new_two", "new_three"] {
        let n = try #require(b.node(id))
        #expect(n.y > 2160 && n.x == 3024)
    }
}

@Test func aGroupThatOnlyGrewKeepsItsPlaceInTheOrder() throws {
    var b = topicBoard()
    _ = tidyMoves(&b)
    let order = b.nodes.filter { $0.kind == .group }.sorted { $0.tidied!.rank < $1.tidied!.rank }.map(\.id)
    // The last group's frame grows up and to the left (as if something were added there),
    // but nothing inside it moves.
    let i = try #require(b.index(of: order.last!))
    b.nodes[i].x -= 5000; b.nodes[i].y -= 5000
    b.nodes[i].w = (b.nodes[i].w ?? 0) + 5000; b.nodes[i].h = (b.nodes[i].h ?? 0) + 5000
    _ = tidyMoves(&b)
    #expect(b.nodes.filter { $0.kind == .group }.sorted { $0.tidied!.rank < $1.tidied!.rank }.map(\.id) == order)
}

@Test func tidyKeepsGroupOrderWhenGroupsGetNewMembers() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "T"])
    h.boards["t"] = topicBoard()
    _ = e.run(["op": "tidy", "board": "t"])
    func groupOrder() -> [String] {
        (h.boards["t"]?.nodes ?? []).filter { $0.kind == .group }.sorted { $0.tidied!.rank < $1.tidied!.rank }.map(\.id)
    }
    let order = groupOrder()
    let r = e.run(["op": "batch", "board": "t", "ops": [
        ["op": "add", "nodes": [["title": "Sheet A", "group": "g7", "body": "x"], ["title": "Sheet B", "group": "g7"],
                                ["title": "Sheet C", "group": "g2"], ["title": "Sheet D", "group": "g2"]]],
        ["op": "tidy"]]])
    #expect(r.ok)
    #expect(groupOrder() == order)
}

/// A small picture on disk, for image nodes in tests.
func testPicture() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cn-read-\(UUID().uuidString).png")
    let ctx = try #require(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: 0.5, green: 0.9, blue: 0.6, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), nil)
    #expect(CGImageDestinationFinalize(dest))
    return url
}

@Test func readingPutsANodeTogether() throws {
    let pic = try testPicture()
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "R"])
    let r0 = e.run(["op": "add", "board": "r", "nodes": [
        ["kind": "source", "id": "src", "title": "Survey", "url": "https://www.example.org/report", "body": "Prices fell."],
        ["kind": "value", "id": "load", "title": "Arm load", "input": "360", "unit": "kg", "group": "HR-2"],
        ["kind": "value", "id": "lift", "title": "Lift", "input": "1154", "unit": "kg", "group": "HR-2"],
        ["kind": "value", "id": "margin", "title": "Margin", "input": "=lift / load", "decimals": 1, "group": "HR-2"],
        ["kind": "note", "id": "swap", "title": "Five-step swap", "body": "Margin is {{margin}}.", "group": "HR-2",
         "cites": ["src"], "links": [["to": "pic", "label": "shown in"]]],
        ["kind": "image", "id": "pic", "title": "Head close-up", "file": .string(pic.path), "group": "HR-2", "body": "Clamps and cups."],
    ]])
    #expect(r0.ok, "\(r0.message)")
    let b = try #require(h.boards["r"])
    let calc = Calculator(board: b)

    let note = try #require(Reading.of("swap", in: b, calc: calc))
    #expect(note.text == "Margin is 3.2.")
    #expect(note.path.map(\.title) == ["HR-2"])
    #expect(note.pictures.map(\.id) == ["pic"] && note.pictures.first?.label == "shown in")
    #expect(note.sources.map(\.id) == ["src"] && note.sources.first?.detail == "example.org")

    let margin = try #require(Reading.of("margin", in: b, calc: calc))
    #expect(margin.value == "3.2" && margin.formula == "=lift / load")
    #expect(Set(margin.inputs.map(\.id)) == ["lift", "load"])
    #expect(margin.inputs.first { $0.id == "lift" }?.detail?.contains("1154") == true)
    #expect(try #require(Reading.of("load", in: b, calc: calc)).usedBy.map(\.id) == ["margin"])

    let source = try #require(Reading.of("src", in: b, calc: calc))
    #expect(source.related.map(\.id) == ["swap"] && source.related.first?.outgoing == false && source.related.first?.label == "cites")

    let picture = try #require(Reading.of("pic", in: b, calc: calc))
    #expect(picture.text == "Clamps and cups." && picture.related.map(\.id) == ["swap"])

    // A group reads pictures first, then notes, then numbers in the order they were written.
    let group = try #require(Reading.of("hr_2", in: b, calc: calc))
    #expect(group.members.map(\.id) == ["pic", "swap", "load", "lift", "margin"])
    #expect(group.members.first { $0.id == "margin" }?.detail == "3.2")
}

@Test func boardReadingListsSectionsInTheirOrder() {
    var b = topicBoard()
    _ = tidyMoves(&b)
    b.nodes[b.index(of: "n3_1")!].tags = ["question"]
    let r = BoardReading.of(b, calc: Calculator(board: b))
    let order = b.nodes.filter { $0.kind == .group }.sorted { $0.tidied!.rank < $1.tidied!.rank }.map(\.id)
    #expect(r.sections.map(\.id) == order)
    #expect(r.sections.first { $0.id == "g2" }?.detail == "9 items")
    #expect(r.questions.map(\.id) == ["n3_1"])
    #expect(r.loose.isEmpty && r.sources == 10)
}
