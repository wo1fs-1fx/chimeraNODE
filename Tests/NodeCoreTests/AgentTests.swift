import Foundation
import Testing
@testable import NodeCore

// What agents send and what they get back. Most of these come from watching a local model (Qwen4) build a
// board: runs/grid-compare/findings.md says what went wrong and why.

/// An engine with one board, "b", holding a value.
private func boardB() -> (CommandEngine, MemoryHost) {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [["kind": "value", "id": "cap", "title": "Capex", "input": "725"]]])
    return (e, h)
}

private func sections(_ b: Board) -> [String] { Reading.members(of: nil, in: b).filter { $0.kind == .group }.map(\.title) }

// MARK: - The tools

@Test func toolsCanBeCalledByModelsHeldToTheirSchemas() throws {
    /// Whether a schema fixes the fields of the things in a list.
    func fixesItems(_ s: JSON) -> Bool {
        if let i = s["items"], i["properties"] != nil || fixesItems(i) { return true }
        return ["anyOf", "oneOf"].contains { s[$0]?.array?.contains { $0["properties"] != nil || fixesItems($0) } == true }
    }
    #expect(Set(AgentTools.all.map(\.name)).count == AgentTools.all.count)
    for t in AgentTools.all {
        #expect(Ops.all.contains { $0.name == t.op }, "\(t.name) runs \(t.op)")
        #expect(Ops.canonical(t.name) == t.op, "\(t.name) also works as an op, in a batch or over HTTP")
        for a in t.arguments {
            #expect(a.schema["type"] != nil, "\(t.name).\(a.name)")
            #expect(!fixesItems(a.schema), "\(t.name).\(a.name) lists its items' fields: describe them in words")
        }
        if Ops.changesABoard(t.op) { #expect(t.arguments.first?.name == "board" && t.arguments.first?.required == true, "\(t.name) changes a board") }

        // The listing is JSON with the arguments in their order.
        let j = try JSON.parse(t.listing)
        #expect(j["name"]?.text == t.name && j["description"]?.text == t.about)
        #expect(j["inputSchema"]?["required"]?.strings == t.arguments.filter(\.required).map(\.name))
        #expect(Set((j["inputSchema"]?["properties"]?.object ?? [:]).keys) == Set(t.arguments.map(\.name)))
        let places = t.arguments.compactMap { t.listing.range(of: "\"\($0.name)\":{")?.lowerBound }
        #expect(places.count == t.arguments.count && places == places.sorted())
    }
    // Everything an update can say is declared, and means something to the engine.
    let update = try #require(AgentTools.named("update_node")).arguments.map(\.name)
    #expect(CommandEngine.mainFields.allSatisfy(update.contains))
    #expect(update.allSatisfy { $0 == "board" || $0 == "id" || CommandEngine.fieldNames.contains($0) })
    // And everything a new node can say is described.
    for f in CommandEngine.mainFields where !["append", "new_id"].contains(f) { #expect(AgentTools.nodeFields.contains("\(f): "), "\(f)") }
}

// MARK: - Which board

@Test func aChangeWithoutABoardSaysWhereItWent() {
    let (e, h) = boardB()
    let r = e.run(["op": "add", "title": "A thought"])
    #expect(r.ok && r.message.contains("On the board b"))
    #expect(!e.run(["op": "add", "board": "b", "title": "Another"]).message.contains("On the board"))
    #expect(h.boards["b"]?.nodes.count == 3)
}

@Test func aBatchGoesToTheBoardItsStepsName() throws {
    let (e, h) = boardB()
    _ = e.run(["op": "create_board", "title": "Open one"])
    h.activeBoardId = "open_one"
    // The board is named only by the steps, or only inside the nodes.
    let r = e.run(["op": "batch", "ops": [["op": "log", "text": "Hello"], ["op": "add", "board": "B", "nodes": [["title": "From a batch"]]]]])
    #expect(r.ok && r.board == "b", "\(r.message)")
    let s = e.run(["op": "add", "nodes": [["title": "Named inside", "board": "b"]]])
    #expect(s.ok && s.board == "b" && s.warnings.isEmpty, "\(s.message)")
    #expect(h.boards["open_one"]?.nodes.isEmpty == true)

    // A step for another board isn't put on this one.
    let t = e.run(["op": "batch", "board": "b", "ops": [["op": "add", "nodes": [["title": "Stays"]]], ["op": "add", "board": "open_one", "nodes": [["title": "Strays"]]]]])
    #expect(t.message.contains("for the board open_one"))
    #expect(h.boards["b"]?.nodes.contains { $0.title == "Stays" } == true)
    #expect(h.boards["b"]?.nodes.contains { $0.title == "Strays" } == false)
    #expect(h.boards["open_one"]?.nodes.isEmpty == true)
    #expect(CommandEngine.boardNamed(in: ["op": "tidy"]) == nil)
}

// MARK: - What arrived

@Test func anUpdateThatBringsNothingIsAnError() throws {
    let (e, h) = boardB()
    let saves = h.saves
    let empty = e.run(["op": "update", "board": "b", "id": "cap"])
    #expect(!empty.ok && empty.message.contains("nothing to change arrived for cap, only board, id"), "\(empty.message)")
    let mangled = e.run(["op": "update", "board": "b", "id": "cap", "body_": "From the chart"])
    #expect(!mangled.ok && mangled.message.contains("did you mean 'body'?"), "\(mangled.message)")
    #expect(!e.run(["op": "update", "board": "b", "id": "cap", "title": nil]).ok)
    #expect(!e.run(["op": "update", "board": "b", "nodes": [["id": "cap"], ["id": "cap"]]]).ok)
    #expect(h.saves == saves)
    // In a list, the ones that do bring something are kept.
    let some = e.run(["op": "update", "board": "b", "nodes": [["id": "cap", "unit": "B"], ["id": "cap"]]])
    #expect(some.ok && some.message.contains("Updated 1: cap. 1 couldn't be changed: cap: nothing to change arrived"), "\(some.message)")
    #expect(h.boards["b"]?.node("cap")?.unit == "B")
    // Fields that arrive but match what's there are fine.
    let same = e.run(["op": "update", "board": "b", "id": "cap", "title": "Capex"])
    #expect(same.ok && same.message.contains("No change to cap"))
}

@Test func misnamedFieldsAreReportedNotDroppedInSilence() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let r = e.run(["op": "add", "board": "b", "nodes": [
        ["title ": "Spaced", "kind": "note", " body": "Kept"],
        ["title": "Mangled", "body_": "Lost", "bodyXX": "Lost", "group_name": "Costs"],
        ["title": "Odd", "zebra": 1],
    ]])
    #expect(r.ok)
    let b = try #require(h.boards["b"])
    #expect(b.resolve("Spaced")?.body == "Kept")
    #expect(r.warnings.count == 2, "\(r.warnings)")
    #expect(r.warnings.first == "Mangled: ignored 'bodyXX', 'body_', 'group_name' (did you mean 'body', 'group'?)")
    #expect(r.warnings.last?.contains("Odd: ignored 'zebra' (a node's fields are kind, id, title") == true)
    #expect(e.likelyField("titel") == "title" && e.likelyField("input2") == "input" && e.likelyField("id2") == "id" && e.likelyField("idea") == nil)
}

@Test func blankNodesAreLeftOut() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let r = e.run(["op": "add", "board": "b", "nodes": [["title": "Real"], ["kind": "source", "group": "Sources"], ["id": "v", "input": "3"]]])
    #expect(r.ok && r.message.contains("Added 2") && r.message.contains("node 2 had nothing in it"), "\(r.message)")
    #expect(h.boards["b"]?.nodes.count == 2)
    let saves = h.saves
    let none = e.run(["op": "add", "board": "b", "nodes": [["kind": "value", "input2": "$4B"], ["kind": "note", "title": " "]]])
    #expect(!none.ok && none.message.contains("node 1, node 2 had nothing in them") && none.message.contains("did you mean 'input'"), "\(none.message)")
    #expect(h.saves == saves)
    // A node that's there can still be changed this way.
    #expect(e.run(["op": "add", "board": "b", "nodes": [["id": "v", "color": "green"]]]).ok)
    #expect(h.boards["b"]?.node("v")?.color == "green")
}

// MARK: - Tables

@Test func blankHeadingsStayOverTheirColumns() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let r = e.run(["op": "add", "board": "b", "nodes": [["kind": "table", "id": "spec", "title": "Machines", "columns": ["", "MR-1", "TF-1"],
                                                        "rows": [["Weight (t)", "36", "28"], ["", "", ""]]]]])
    #expect(r.ok)
    let b = try #require(h.boards["b"])
    #expect(b.node("spec")?.table?.columns == ["", "MR-1", "TF-1"])
    #expect(eval(b, "spec.mr_1").json == [36, nil])
    #expect(eval(b, "spec.tf_1 * 1") == .list([.number(28), .number(0)]))
    let loaded = try Store.decode(try Store.encode(b))
    #expect(loaded.node("spec")?.table?.columns == ["", "MR-1", "TF-1"])
    #expect(e.run(["op": "read_board", "board": "b"]).message.contains("[table 3×2: \"\" | MR-1 | TF-1]"))
    // As text, and by the blank heading.
    _ = e.run(["op": "set_table", "board": "b", "id": "spec", "columns": ",MR-1,\"Pads, pair\"", "rows": [["": "Reach", "MR-1": 9]]])
    #expect(h.boards["b"]?.node("spec")?.table == TableData(columns: ["", "MR-1", "Pads, pair"], rows: [["Reach", "9", ""]]))
}

@Test func rowsAsObjectsMakeTheirOwnColumns() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [
        ["kind": "table", "id": "sales", "title": "Sales", "rows": [["Region": "EU", "Revenue": 10], ["Region": "US", "Revenue": 20]]],
        ["kind": "table", "id": "nested", "title": "Nested", "table": ["columns": ["$", "€"], "rows": [["1", "2"]]]],
        ["kind": "table", "id": "blank", "title": "Blank"],
    ]])
    let b = try #require(h.boards["b"])
    #expect(b.node("sales")?.table == TableData(columns: ["Region", "Revenue"], rows: [["EU", "10"], ["US", "20"]]))
    #expect(b.node("nested")?.table == TableData(columns: ["$", "€"], rows: [["1", "2"]]))
    #expect(b.node("blank")?.table?.columns == ["A", "B"])
    // Headings with nothing an id can use are told apart as written.
    _ = e.run(["op": "add_rows", "board": "b", "id": "nested", "rows": [["€": "4", "$": "3"]]])
    #expect(h.boards["b"]?.node("nested")?.table?.rows.last == ["3", "4"])
}

@Test func setCellsReachesTheHeadings() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [["kind": "table", "id": "t", "title": "T", "columns": ["Item", "Cost"], "rows": [["Pump", "4"]]]]])
    #expect(e.run(["op": "set_cells", "board": "b", "id": "t", "cells": ["B0": "Cost ($k)", "Item0": "Part", "D0": "Note", "B1": "5"]]).ok)
    #expect(h.boards["b"]?.node("t")?.table == TableData(columns: ["Part", "Cost ($k)", "C", "Note"], rows: [["Pump", "5", "", ""]]))
    #expect(!e.run(["op": "set_cells", "board": "b", "id": "t", "cells": ["0": "x"]]).ok)
    #expect(eval(try #require(h.boards["b"]), "t.B0").isError)  // formulas still start at row 1
}

// MARK: - Sections

@Test func newSectionsKeepTheOrderTheyWereAddedIn() throws {
    let titles = (1...15).map { "Section \($0)" }
    // Made by name, as groups with an introduction, and with the group op: one call or many.
    let ways: [[JSON]] = [
        [["op": "add", "nodes": .array(titles.flatMap { t in (0..<3).map { ["title": .string("\(t) point \($0)"), "group": .string(t)] } })]],
        [["op": "add", "nodes": .array(titles.map { ["kind": "group", "title": .string($0), "body": "What this shows."] })],
         ["op": "add", "nodes": .array(titles.flatMap { t in (0..<3).map { ["title": .string("\(t) point \($0)"), "group": .string(t)] } })]],
        titles.flatMap { t -> [JSON] in [["op": "add", "nodes": [["title": .string("\(t) point")]]], ["op": "group", "title": .string(t), "ids": [.string("\(t) point")], "body": "What this shows."]] },
    ]
    for (k, steps) in ways.enumerated() {
        for together in [true, false] {
            let (e, h) = engine()
            _ = e.run(["op": "create_board", "title": "B"])
            if together { #expect(e.run(["op": "batch", "board": "b", "ops": .array(steps)]).ok) }
            else { for s in steps { var o = s.object!; o["board"] = "b"; #expect(e.run(.object(o)).ok) } }
            let b = try #require(h.boards["b"])
            if together || k < 2 { #expect(sections(b) == titles, "way \(k), together \(together)") }
            // Nothing overlaps, and members are inside.
            let size: (Node) -> Size = { Metrics.estimate($0, calc: Calculator(board: b)) }
            let top = b.nodes.filter { $0.group == nil }.map { Layout.rect(of: $0, size) }
            for i in top.indices { for j in top.indices where i < j { #expect(!top[i].intersects(top[j]), "way \(k), together \(together)") } }
            for n in b.nodes { if let g = n.group.flatMap({ b.node($0) }) { #expect(Layout.rect(of: g, size).contains(Layout.rect(of: n, size)), "way \(k), together \(together)") } }
            if together || k < 2 {
                _ = e.run(["op": "tidy", "board": "b"])
                #expect(sections(try #require(h.boards["b"])) == titles, "way \(k), together \(together), tidied")
            }
        }
    }
}

@Test func tidyPutsSectionsInTheOrderGiven() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "T"])
    h.boards["t"] = topicBoard()
    _ = e.run(["op": "tidy", "board": "t"])
    let before = sections(try #require(h.boards["t"]))
    let r = e.run(["op": "tidy", "board": "t", "order": ["Topic 5", "g2", "Topc 1"]])
    #expect(r.ok && r.warnings.count == 1 && r.warnings.first?.hasPrefix("no section 'Topc 1' to put in order (did you mean 'g1'") == true, "\(r.warnings)")
    let after = sections(try #require(h.boards["t"]))
    #expect(after == ["Topic 5", "Topic 2"] + before.filter { !["Topic 5", "Topic 2"].contains($0) })
    #expect(r.message.contains("Its sections now read: Topic 5 · Topic 2 · "))
    // Tidying again keeps it, also when something is added.
    #expect(e.run(["op": "tidy", "board": "t"]).message.contains("0 nodes moved"))
    #expect(sections(try #require(h.boards["t"])) == after)
    _ = e.run(["op": "add", "board": "t", "nodes": [["title": "Late", "group": "Topic 2", "body": "x"]]])
    _ = e.run(["op": "tidy", "board": "t"])
    #expect(sections(try #require(h.boards["t"])) == after)
    // Sources last: the common wish.
    _ = e.run(["op": "tidy", "board": "t", "order": .list(after.filter { $0 != "Sources" })])
    #expect(sections(try #require(h.boards["t"])).last == "Sources")
}

@Test func aGroupTakesItsIntroductionAndMembers() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [["id": "rent", "title": "Rent"], ["id": "power", "title": "Power"], ["id": "loose", "title": "Loose"]]])
    #expect(e.run(["op": "group", "board": "b", "title": "Costs", "ids": ["rent"], "body": "What it costs to run."]).ok)
    #expect(h.boards["b"]?.node("costs")?.body == "What it costs to run.")
    let r = e.run(["op": "add", "board": "b", "nodes": [["kind": "group", "title": "Costs", "members": ["power"]], ["kind": "group", "title": "New", "members": "loose"]]])
    #expect(r.ok, "\(r.message)")
    #expect(e.run(["op": "update", "board": "b", "id": "rent", "members": ["power"]]).warnings == ["rent isn't a group, so nothing was put in it"])
    let b = try #require(h.boards["b"])
    #expect(b.node("power")?.group == "costs" && b.node("loose")?.group == "new")
    let size: (Node) -> Size = { Metrics.estimate($0, calc: Calculator(board: b)) }
    for n in b.nodes { if let g = n.group.flatMap({ b.node($0) }) { #expect(Layout.rect(of: g, size).contains(Layout.rect(of: n, size)), "\(n.id)") } }
}

@Test func aSectionDoesntListItsContentsAsLinks() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [
        ["kind": "source", "id": "inside", "title": "Inside", "url": "https://example.org/a", "group": "Costs"],
        ["kind": "source", "id": "outside", "title": "Outside", "url": "https://example.org/b"],
        ["id": "costs", "cites": ["inside", "outside"]],
    ]])
    let b = try #require(h.boards["b"])
    let r = try #require(Reading.of("costs", in: b, calc: Calculator(board: b)))
    #expect(r.members.map(\.id) == ["inside"] && r.sources.map(\.id) == ["outside"])
}

// MARK: - Reading a board

@Test func jsonLeavesOutWhatOnlyTheCanvasNeeds() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "T", "summary": "What this is"])
    h.boards["t"] = topicBoard()
    _ = e.run(["op": "tidy", "board": "t", "order": ["Topic 3"]])
    let short = try #require(e.run(["op": "read_board", "board": "t", "format": "json"]).data["board"])
    let full = try #require(e.run(["op": "read_board", "board": "t", "format": "json", "detail": true]).data["board"])
    let nodes = try #require(short["nodes"]?.array)
    #expect(nodes.count == full["nodes"]?.array?.count)
    #expect(nodes.first?["id"] == "g3" && nodes.dropFirst().first?["group"] == "g3")
    #expect(nodes.allSatisfy { n in ["x", "y", "w", "h", "tidied", "created", "updated", "by"].allSatisfy { n[$0] == nil } })
    #expect(short["edges"]?.array?.first == ["from": "n0_1", "to": "s0", "label": "cites"])
    #expect(full["nodes"]?.array?.first?["x"] != nil && full["activity"] != nil)
    #expect(short.string().count < full.string().count * 3 / 4)
}

@Test func theOutlineReadsInViewModesOrder() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "T"])
    h.boards["t"] = topicBoard()
    _ = e.run(["op": "tidy", "board": "t", "order": ["Topic 7", "Topic 0"]])
    for format in ["outline", "markdown"] {
        let text = e.run(["op": "read_board", "board": "t", "format": .string(format)]).message
        let found = text.split(separator: "\n").filter { $0.hasPrefix("## ") }.map { String($0.dropFirst(3).prefix { $0 != "[" }).trimmingCharacters(in: .whitespaces) }
        #expect(found == sections(h.boards["t"]!) && found.first == "Topic 7")
    }
}

@Test func findAndGetNodeSayWhatAnAgentNeeds() {
    let (e, _) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [
        ["kind": "source", "id": "bnef", "title": "BNEF survey", "url": "https://example.org/bnef"],
        ["kind": "value", "id": "pack", "title": "Pack price", "input": "$725B", "format": "compact", "group": "Prices", "cites": ["bnef"]],
        ["kind": "value", "id": "half", "title": "Half", "input": "=pack / 2"],
        ["kind": "note", "id": "fall", "title": "Falling", "body": "Down again.", "links": [["to": "pack", "label": "based on"]]],
    ]])
    let found = e.run(["op": "find", "board": "b", "query": "pack price"])
    #expect(found.message.contains("pack  [value]  Pack price = $725B"))
    #expect(found.message.contains("in prices · input $725B · format compact · → bnef (cites) · ← fall (based on)"), "\(found.message)")
    #expect(found.data["matches"]?.array?.first?["links_in"] == [["from": "fall", "label": "based on"]])
    #expect(e.run(["op": "find", "board": "b", "query": "bnef"]).message.contains("https://example.org/bnef · ← pack (cites)"))
    let one = e.run(["op": "get_node", "board": "b", "id": "pack"]).message
    for part in ["→ bnef (cites)", "← fall (based on)", "in the group prices: Prices", "format compact", "used by half"] { #expect(one.contains(part), "\(part) in \(one)") }
}

// MARK: - Numbers

@Test func aNumberKeepsTheSignAndUnitItWasTypedWith() {
    func shown(_ input: String, _ format: String? = nil, decimals: Int? = nil, unit: String? = nil) -> String {
        var n = value("v", input)
        n.format = format
        n.decimals = decimals
        n.unit = unit
        let b = makeBoard([n])
        return Calculator(board: b).display(b.nodes[0])
    }
    #expect(shown("$725B", "compact") == "$725B")
    #expect(shown("$725B", "currency") == "$725,000,000,000")
    #expect(shown("-€1.25M", "compact", decimals: 2) == "-€1.25M")
    #expect(shown("€144", "currency") == "€144")
    #expect(shown("$115", "currency", unit: "/kWh") == "$115/kWh")
    #expect(shown("115", "currency", unit: "/kWh") == "$115/kWh")
    #expect(shown("115", "currency", unit: "€/kWh") == "€115/kWh")
    #expect(shown("$144.5", decimals: 2) == "$144.50")
    #expect(shown("$4.5B", decimals: 2) == "$4.50B")
    #expect(shown("12%", decimals: 1) == "12.0%")
    #expect(shown("132.25 kWh", decimals: 1) == "132.3 kWh")
    #expect(shown("1320", "number", unit: "mats") == "1,320 mats")
    // Unchanged: as typed when no format is set, and formulas.
    #expect(shown("$115", unit: "/kWh") == "$115/kWh" && shown("$4.5B") == "$4.5B" && shown("132", unit: "kWh") == "132 kWh")
    #expect(shown("=2 * 60", "currency") == "$120" && shown("=0.5", "percent") == "50%")
    #expect(shown("$5", "currency", unit: "€") == "€5")
    #expect(shown("$115", unit: "$") == "$115" && shown("$115", unit: "$/kWh") == "$115/kWh" && shown("$115", "currency", unit: "$/kWh") == "$115/kWh")
}

@Test func aLinkAheadOfItsNodeLosesNothingElse() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    // The photo's note comes in a later call: the photo and the rest are kept, and the link is listed.
    let r = e.run(["op": "add", "board": "b", "nodes": [
        ["id": "photo", "title": "The runner", "links": [["to": "concept", "label": "shows"], ["to": "facts"]]],
        ["id": "facts", "title": "Facts", "cites": ["src_1"]],
    ]])
    #expect(r.ok && r.message.contains("Added 2") && r.message.contains("photo → concept (shows); facts → src_1 (cites)"), "\(r.message)")
    #expect(h.boards["b"]!.edges.map { "\($0.from)>\($0.to)" } == ["photo>facts"])
    #expect(r.data["not_linked"]?.array?.first == ["from": "photo", "to": "concept", "label": "shows"])
    // In one batch a later step may bring it.
    let b = e.run(["op": "batch", "board": "b", "ops": [
        ["op": "add", "id": "claim", "title": "Claim", "cites": ["src_1", "src_2"]],
        ["op": "add", "nodes": [["kind": "source", "id": "src_1", "title": "One"], ["kind": "source", "id": "src_2", "title": "Two"]]],
    ]])
    #expect(b.ok && !b.message.contains("Not linked"), "\(b.message)")
    #expect(h.boards["b"]!.edges.count == 3)
    // One bad link among several in connect; then only bad ones.
    let c = e.run(["op": "connect", "board": "b", "links": [["from": "facts", "to": "src_1"], ["from": "facts", "to": "src_3"]]])
    #expect(c.ok && c.message.contains("Linked 1") && c.message.contains("facts → src_3.") && !c.message.contains("did you mean"), "\(c.message)")   // src_1 is another source, not a slip
    let none = e.run(["op": "connect", "board": "b", "links": [["from": "facts", "to": "src_8"], ["from": "nobody", "to": "facts"]]])
    #expect(!none.ok && none.message.contains("no node 'src_8' to link to") && none.message.contains("no node 'nobody' to link from"), "\(none.message)")
    // A change that comes with a bad link is kept; a bad link alone is an error.
    let u = e.run(["op": "update", "board": "b", "id": "claim", "title": "A claim", "cites": ["src_9"]])
    #expect(u.ok && u.message.contains("Updated claim") && u.message.contains("claim → src_9"), "\(u.message)")
    let only = e.run(["op": "update", "board": "b", "id": "claim", "cites": ["src_9"]])
    #expect(!only.ok && only.message.contains("no node 'src_9' to link to"), "\(only.message)")
    // All or nothing stays all or nothing.
    let before = h.boards["b"]!
    let a = e.run(["op": "batch", "board": "b", "atomic": true, "ops": [["op": "add", "title": "New", "links": ["nowhere"]]]])
    #expect(!a.ok && h.boards["b"]! == before)
}

@Test func connectWaitsForNodesThatLaterStepsAdd() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "id": "road", "title": "Road"])
    func links() -> Set<String> { Set(h.boards["b"]!.edges.map { "\($0.from)>\($0.to) \($0.label ?? "")" }) }
    // The way Qwen4 sent it: the links first, then the nodes.
    let r = e.run(["op": "batch", "board": "b", "ops": [
        ["op": "connect", "links": [["from": "road", "to": "runner", "label": "leads to"], ["from": "road", "to": "never", "label": "leads to"], ["from": "road", "to": "footer"]]],
        ["op": "add", "nodes": [["id": "runner", "title": "Runner"], ["id": "footer", "title": "Footer"]]],
        ["op": "tidy"],
    ]])
    #expect(r.ok && !r.message.contains("FAILED") && r.warnings.isEmpty, "\(r.message) \(r.warnings)")
    #expect(r.message.contains("1. 3 links wait for their nodes."), "\(r.message)")
    #expect(r.message.contains("Linked 2 once their nodes were there: road → runner (leads to); road → footer."), "\(r.message)")
    #expect(r.message.contains("Not linked") && r.message.contains("road → never (leads to)") && r.data["not_linked"]?.array?.count == 1, "\(r.message)")
    #expect(links() == ["road>runner leads to", "road>footer "])
    // Tidy came after the links, so it could use them: what the road leads to is beside it, not under it.
    let b = h.boards["b"]!
    #expect(b.node("runner")!.x > b.node("road")!.x && b.node("footer")!.x > b.node("road")!.x)
    // One that turns out to go from a node to itself isn't said to be made.
    let itself = e.run(["op": "batch", "board": "b", "ops": [
        ["op": "connect", "links": [["from": "rig", "to": "The rig"], ["from": "rig", "to": "road"]]],
        ["op": "add", "id": "rig", "title": "The rig"],
    ]])
    #expect(itself.message.contains("Linked 1 once its node was there: rig → road."), "\(itself.message)")
    #expect(itself.warnings == ["rig can't link to itself, so that link was left out"], "\(itself.warnings)")
    // A hint only for a likely slip: another machine's node isn't what was meant.
    let ahead = e.run(["op": "add", "board": "b", "id": "note", "title": "Note", "links": ["bunner", "runnr", "runner_2"]])
    #expect(ahead.ok && ahead.message.contains("note → bunner; note → runnr (did you mean 'runner'?); note → runner_2."), "\(ahead.message)")
    // With no step to come it fails as before, on its own and as the last step.
    let alone = e.run(["op": "connect", "board": "b", "from": "road", "to": "nowhere"])
    #expect(!alone.ok && alone.message.contains("no node 'nowhere' to link to"), "\(alone.message)")
    let last = e.run(["op": "batch", "board": "b", "ops": [["op": "add", "id": "x", "title": "X"], ["op": "connect", "from": "x", "to": "nowhere"]]])
    #expect(last.ok && last.message.contains("2. FAILED: no node 'nowhere' to link to") && !last.message.contains("Not linked"), "\(last.message)")
    let all = e.run(["op": "batch", "board": "b", "atomic": true, "ops": [["op": "connect", "from": "x", "to": "nowhere"], ["op": "add", "id": "y", "title": "Y"]]])
    #expect(!all.ok && all.message.contains("nothing was changed") && h.boards["b"]!.node("y") == nil, "\(all.message)")
    // A link from a node to itself is left out, and an empty list is an error.
    let own = e.run(["op": "connect", "board": "b", "links": [["from": "x", "to": "x"], ["from": "x", "to": "road"]]])
    #expect(own.ok && own.message == "Linked 1: x → road." && own.warnings.contains { $0.contains("x can't link to itself") }, "\(own.message) \(own.warnings)")
    #expect(!e.run(["op": "connect", "board": "b", "links": []]).ok)
}

@Test func aReplySaysWhichFormulasDontWorkOut() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let r = e.run(["op": "add", "board": "b", "nodes": [
        ["kind": "value", "id": "one_way", "input": "41*400", "unit": "ft"],
        ["kind": "value", "id": "total", "input": "=one_way + 8400"],
        ["kind": "value", "id": "typo", "input": "=one_wayy * 2"],
        ["kind": "note", "id": "said", "title": "Said", "body": "In all {{totl}}."],
        ["kind": "value", "id": "size", "input": "10*20 ft"],
        ["kind": "value", "id": "fine", "input": "=2*3"],
    ]])
    #expect(r.ok && r.warnings.contains("one_way: 41*400 is kept as text. To work it out, start it with =: \"=41*400\""), "\(r.warnings)")
    #expect(r.warnings.contains { $0.hasPrefix("total: #VALUE!") && $0.contains("41*400") }, "\(r.warnings)")
    #expect(r.warnings.contains { $0.hasPrefix("typo: #REF! no node named 'one_wayy' (did you mean 'one_way'?)") }, "\(r.warnings)")
    #expect(r.warnings.contains("said: unknown names totl") && r.warnings.count == 4, "\(r.warnings)")
    // Changing something else doesn't bring them up again, putting one right clears it, and breaking one says so.
    #expect(e.run(["op": "update", "board": "b", "id": "fine", "title": "Fine"]).warnings.isEmpty)
    #expect(e.run(["op": "update", "board": "b", "id": "one_way", "input": "=41*400"]).warnings.isEmpty)
    #expect(Calculator(board: h.boards["b"]!).display(h.boards["b"]!.node("total")!) == "24,800")
    let gone = e.run(["op": "delete", "board": "b", "ids": ["one_way"]])
    #expect(gone.ok && gone.warnings.contains { $0.hasPrefix("total: #REF! no node named 'one_way'") }, "\(gone.warnings)")
    let still = e.run(["op": "update", "board": "b", "id": "total", "input": "=one_way*/2"])
    #expect(still.ok && still.warnings.contains { $0.hasPrefix("total: #PARSE!") }, "\(still.warnings)")
}

@Test func aCellFarOutsideTheTableIsRefused() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "kind": "table", "id": "t", "title": "T", "columns": ["A", "Qty"], "rows": [["1", "2"]]])
    for far in ["A999999999", "Qty999999999", "A100000", "ZZZ1"] {
        let r = e.run(["op": "set_cells", "board": "b", "id": "t", "cells": .object([far: "x"])])
        #expect(!r.ok && r.message.contains("\(far) is far outside t, which has 2 columns and 1 rows"), "\(r.message)")
    }
    #expect(h.boards["b"]!.node("t")!.table!.rowCount == 1)
    // "Qty3" is the column called Qty, not column QTY, 12,000 columns away. "$B$2" and "C5" are as in Excel.
    #expect(e.run(["op": "set_cells", "board": "b", "id": "t", "cells": ["C5": "x", "Qty3": "7", "$B$2": "5", "Qty0": "Quantity"]]).ok)
    let t = h.boards["b"]!.node("t")!.table!
    func result(_ x: String) -> Value { Calculator(board: h.boards["b"]!).evaluate(expression: x) }
    #expect(result("t.B3") == .number(7) && result("t.Quantity3") == .number(7) && result("SUM(t.B1:B9)") == .number(14) && result("t.ZZ9") == .empty)
    #expect(result("t.B0").isError && result("t.Nope3").isError)
    #expect(t.columns == ["A", "Quantity", "C"] && t.rows == [["1", "2", ""], ["", "5", ""], ["", "7", ""], ["", "", ""], ["", "", "x"]], "\(t)")
}

@Test func aUnitTheTextSaysIsntSaidTwice() {
    var b = Board(id: "b", title: "B")
    for (id, input, unit) in [("mats", "=5280/4", "mats"), ("road", "16", "ft"), ("depth", "12-18", "in"), ("price", "$115", "/kWh"), ("cost", "$540", ""),
                              ("line", "~888", "mi"), ("base", "36", "t"), ("share", "59%", ""), ("area", "5000", "m²"), ("typed", "28,000 lb", ""), ("later", "TBD", "ft"), ("both", "3–4", "structures")] {
        var n = Node(id: id, kind: .value, title: id)
        n.input = input
        n.unit = unit.isEmpty ? nil : unit
        b.nodes.append(n)
    }
    b.nodes.append(Node(id: "n", kind: .note, title: "N"))
    let calc = Calculator(board: b)
    func say(_ text: String) -> String { calc.renderText(text, in: b.node("n")!) }
    #expect(say("Laid {{mats}} mats.") == "Laid 1,320 mats.")
    #expect(say("Laid {{mats}}, or {{mats}} Mats") == "Laid 1,320 mats, or 1,320 Mats")
    #expect(say("{{mats}} mat trucks; {{typed}} lbs") == "1,320 mat trucks; 28,000 lbs")
    #expect(say("a {{road}}-ft road, {{road}} ft wide") == "a 16-ft road, 16 ft wide")
    #expect(say("{{price}} /kWh, ${{cost}} a mat, {{share}}% of them") == "$115 /kWh, $540 a mat, 59% of them")
    #expect(say("{{area}} m² of grid") == "5,000 m² of grid" || say("{{area}} m² of grid") == "5000 m² of grid")
    #expect(say("{{road * 2}} ft") == "32 ft")
    // Not the unit again: another word, a dash, or a word that only looks like it.
    #expect(say("{{mats}} matter") == "1,320 mats matter" && say("{{mats}} - mats are wood") == "1,320 mats - mats are wood")
    #expect(say("moved {{depth}} in two days") == "moved 12-18 in in two days")
    #expect(say("at {{depth}} in depth, {{depth}} in deep; {{depth}} in.") == "at 12-18 in depth, 12-18 in deep; 12-18 in.")
    // The unit in other words is the unit again, if it's surely the same one: a "t" may not be a "ton".
    #expect(say("{{road}} feet, a {{road}}-foot road, {{line}} miles of line, {{share}} percent") == "16 feet, a 16-foot road, ~888 miles of line, 59 percent")
    #expect(say("{{base}} tons, {{base}} tonnes, {{line}} milestones") == "36 t tons, 36 tonnes, ~888 mi milestones")
    // Neither is "~", when the value brings its own.
    #expect(say("~{{line}} a year, about {{line}}") == "~888 mi a year, about ~888 mi")
    // A range has its unit; words don't get one.
    #expect(say("{{depth}} deep, {{both}} a mile, {{later}}") == "12-18 in deep, 3–4 structures a mile, TBD")
}

@Test func oneBadNodeDoesntCostTheOthers() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let r = e.run(["op": "add", "board": "b", "nodes": [
        ["id": "good", "title": "Good", "links": ["photo", "good"]],
        ["kind": "image", "id": "photo", "title": "Photo", "file": "/nowhere/photo.jpg", "group": "Photos"],
        ["id": "also", "title": "Also good", "group": "Notes"],
    ]])
    #expect(r.ok && r.message.contains("Added 2: good, also. 1 couldn't be added; the rest were: photo: no picture at /nowhere/photo.jpg"), "\(r.message)")
    #expect(r.message.contains("Not linked") && r.message.contains("good → photo"), "\(r.message)")
    #expect(r.warnings.contains { $0.contains("good can't link to itself") }, "\(r.warnings)")
    #expect(h.boards["b"]!.nodes.map(\.id).sorted() == ["also", "good", "notes"])   // and no empty section "Photos" either
    // The same for a list of changes.
    let u = e.run(["op": "update", "board": "b", "nodes": [["id": "good", "title": "Better"], ["id": "goood", "title": "?"], ["id": "also", "color": "green"]]])
    #expect(u.ok && u.message.contains("Updated 2: good, also. 1 couldn't be changed: no node 'goood'"), "\(u.message)")
    // One on its own is an error, and so is one in a batch that asked for all or nothing.
    let one = e.run(["op": "add", "board": "b", "kind": "image", "title": "Photo", "file": "/nowhere/photo.jpg"])
    #expect(!one.ok && one.message.hasPrefix("no picture at"), "\(one.message)")
    let before = h.boards["b"]!
    let all = e.run(["op": "batch", "board": "b", "atomic": true, "ops": [["op": "add", "nodes": [["title": "New"], ["kind": "image", "title": "Photo", "file": "/nowhere/photo.jpg"]]]]])
    #expect(!all.ok && h.boards["b"]! == before, "\(all.message)")
    let none = e.run(["op": "update", "board": "b", "nodes": [["id": "x1", "title": "?"], ["id": "x2", "title": "?"]]])
    #expect(!none.ok && none.message.contains("no node 'x1'") && none.message.contains("no node 'x2'"), "\(none.message)")
}

@Test func aSectionWithNodesInItStaysASection() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    _ = e.run(["op": "add", "board": "b", "nodes": [["kind": "group", "title": "Costs"], ["title": "Rent", "group": "Costs"], ["kind": "group", "title": "Empty"]]])
    for change in [["columns": ["A", "B"]], ["kind": "note"], ["formula": "1+1"], ["csv": "A,B"]] as [[String: JSON]] {
        let r = e.run(.object(change.merging(["op": "update", "board": "b", "id": "costs"]) { a, _ in a }))
        #expect(!r.ok && r.message.contains("costs is a section with nodes in it") && r.message.contains("\"group\": \"costs\""), "\(r.message)")
    }
    #expect(h.boards["b"]!.node("costs")?.kind == .group && h.boards["b"]!.node("rent")?.group == "costs")
    #expect(e.run(["op": "update", "board": "b", "id": "empty", "kind": "note"]).ok && h.boards["b"]!.node("empty")?.kind == .note)
    // A person can change it in the inspector: what was inside moves up one level.
    _ = e.run(["op": "add", "board": "b", "nodes": [["kind": "group", "title": "Year"], ["kind": "group", "id": "costs", "title": "Costs", "group": "Year"]]])
    var b = h.boards["b"]!
    b.changeKind("costs", to: .table)
    #expect(b.node("costs")?.kind == .table && b.node("costs")?.table != nil && b.node("rent")?.group == "year")
    b.changeKind("year", to: .note)
    #expect(b.node("year")?.kind == .note && b.node("rent")?.group == nil && b.node("costs")?.group == nil)
    b.changeKind("rent", to: .group)
    #expect(b.node("rent")?.kind == .group && b.node("rent")?.w == 420)
}

@Test func pinnedSectionsTakeTheirTurnInTheReadingOrder() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    for g in ["Costs", "Story", "Sources"] { _ = e.run(["op": "add", "board": "b", "nodes": [["kind": "group", "title": .string(g)], ["title": .string("In \(g)"), "group": .string(g)]]]) }
    _ = e.run(["op": "tidy", "board": "b"])
    _ = e.run(["op": "update", "board": "b", "id": "story", "pinned": true])
    let at = h.boards["b"]!.node("story")!
    let r = e.run(["op": "tidy", "board": "b", "order": ["Sources", "Story", "Costs"]])
    #expect(r.message.contains("Its sections now read: Sources · Story · Costs."), "\(r.message)")
    #expect(h.boards["b"]!.node("story")!.x == at.x && h.boards["b"]!.node("story")!.y == at.y)
    let again = e.run(["op": "tidy", "board": "b"])
    #expect(again.message.contains("0 nodes moved"), "\(again.message)")
    #expect(Reading.members(of: nil, in: h.boards["b"]!).map(\.id) == ["sources", "story", "costs"])
    // With every section pinned nothing may move, but the order still counts.
    _ = e.run(["op": "update", "board": "b", "nodes": [["id": "costs", "pinned": true], ["id": "sources", "pinned": true]]])
    let places = h.boards["b"]!.nodes.map { [$0.x, $0.y] }
    let all = e.run(["op": "tidy", "board": "b", "order": ["Costs", "Story", "Sources"]])
    #expect(all.message.contains("Its sections now read: Costs · Story · Sources."), "\(all.message)")
    #expect(h.boards["b"]!.nodes.map { [$0.x, $0.y] } == places)
}

@Test func aPastedTableKeepsItsBlankCorner() {
    let t = Export.pastedTable("\tMR-1\tTF-1\nBase\tCarrier\t36 t excavator\n")
    #expect(t?.columns == ["", "MR-1", "TF-1"])
    #expect(t?.rows == [["Base", "Carrier", "36 t excavator"]])
    #expect(Export.pastedTable("\t2023\t2024\nCost\t10\t20")?.rows == [["", "2023", "2024"], ["Cost", "10", "20"]])   // numbers on top aren't headings
    #expect(Export.pastedTable("Item,Cost\nMats,10")?.columns == ["Item", "Cost"])
    #expect(Export.pastedTable("\tAn indented paragraph, with a comma.") == nil)
    #expect(Export.pastedTable("Just a sentence.") == nil)
}

@Test func phrasesArentNumbers() {
    for text in ["36 t excavator", "36 t excavator (base)", "6 One operator", "12.8 m box mast", "2 or more", "3 machines in one"] { #expect(Literal.number(text) == nil, "\(text)") }
    for (text, n) in [("132 kWh", 132), ("40 $/kWh", 40), ("$115 /kWh", 115), ("3 years", 3), ("1,200 sq ft", 1200), ("5 MW AC", 5), ("80 tons per day", 80), ("40 hours a week", 40), ("2,500 lb each", 2500), ("18 ft long", 18),
                      ("$4.5 billion", 4.5e9), ("2 Million", 2e6), ("3.5 million tons", 3.5e6), ("$5million", 5e6), ("12 %", 0.12), ("7 thousandths", 7)] {
        #expect(Literal.number(text) == n, "\(text)")
    }
}

@Test func aboutSoMuchIsANumber() {
    for (text, n) in [("~1,800", 1800), ("≈ 300", 300), ("~$4.5B", 4.5e9), ("~12%", 0.12), ("~5 kWh", 5), ("~-3", -3)] { #expect(Literal.number(text) == n, "\(text)") }
    for text in ["~", "~~5", "~3,970 kg front / 2,830 kg side (confirm)", "~ish", "5~6", "~5-6"] { #expect(Literal.number(text) == nil, "\(text)") }
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    // Qwen4's table: the total came to 3,417, without a word about the two it left out.
    let r = e.run(["op": "add", "board": "b", "nodes": [
        ["kind": "table", "id": "lines", "title": "Lines", "columns": ["Grid", "Miles"], "rows": [["ERCOT", "2,468"], ["MISO", "~1,800"], ["SPP", "949"], ["PJM", "~300"], ["Total", "=SUM(B1:B4)"]]],
        ["kind": "value", "id": "need", "title": "Need", "input": "~5,000", "unit": "mi"],
        ["kind": "value", "id": "capex", "title": "Capex", "input": "~$725B", "format": "compact"],
        ["kind": "value", "id": "mat", "title": "Mat", "input": "~540", "unit": "$"],
        ["kind": "value", "id": "twice", "title": "Twice", "input": "=need*2"],
    ]])
    #expect(r.ok && r.warnings.isEmpty, "\(r.message) \(r.warnings)")
    let b = h.boards["b"]!, calc = Calculator(board: b)
    #expect(calc.displayCell(b.node("lines")!, 4, 1) == "5,517" && calc.displayCell(b.node("lines")!, 1, 1) == "~1,800")
    #expect(["need", "capex", "mat", "twice"].map { calc.display(b.node($0)!) } == ["~5,000 mi", "~$725B", "~$540", "10,000"])
    func shown(_ input: String, _ unit: String?, _ format: String? = nil) -> String {
        var n = Node(id: "x", kind: .value, title: "X")
        (n.input, n.unit, n.format) = (input, unit, format)
        var b = Board(id: "x", title: "X")
        b.nodes = [n]
        return Calculator(board: b).display(n)
    }
    #expect([shown("~$540", "$"), shown("~$115", "$/kWh"), shown("≈ 300", "€"), shown("~12", "%"), shown("~2", "×"), shown("~5,000 mi", "mi")] == ["~$540", "~$115/kWh", "≈ €300", "~12%", "~2×", "~5,000 mi"])
    #expect([shown("~1800", "mi", "number"), shown("~$725B", "$", "currency"), shown("~12%", nil, "percent"), shown("~1,234.5", nil, "compact")] == ["~1,800 mi", "~$725,000,000,000", "~12%", "~1.2K"])
}

@Test func aBatchKeepsNodesSentAsSteps() {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    // Qwen4 closed the list of nodes after two, so the rest came as steps with no op. It cost the whole batch, twice.
    let r = e.run(["op": "batch", "board": "b", "ops": [
        ["op": "add", "nodes": [["kind": "group", "title": "Footers"], ["kind": "note", "id": "parts", "title": "Parts", "group": "Footers"]]],
        ["kind": "value", "id": "weight", "title": "Weight", "input": "80,985", "unit": "lb", "group": "Footers"],
        ["kind": "note", "id": "modes", "title": "Modes", "group": "Footers", "links": [["to": "weight", "label": "uses"]]],
        ["from": "parts", "to": "weight", "label": "weighs"],
        ["op": "log", "text": "Footers done"],
    ]])
    #expect(r.ok && !r.message.contains("FAILED"), "\(r.message)")
    #expect(r.warnings == ["3 steps had no op: the nodes and links in them were added"], "\(r.warnings)")
    let b = h.boards["b"]!
    #expect(b.nodes.count == 4 && b.node("weight")?.group == b.node("parts")?.group && b.node("weight")?.group != nil)
    #expect(Set(b.edges.map { "\($0.from)>\($0.to) \($0.label ?? "")" }) == ["modes>weight uses", "parts>weight weighs"])
    // A step that can't run costs only itself, unless the batch asked for all or nothing.
    let steps: JSON = [["op": "add", "title": "Kept"], ["op": "open_the_pod_bay_doors"], ["text": "?"], ["title": "Two of them", "ids": ["parts"]]]
    let some = e.run(["op": "batch", "board": "b", "ops": steps])
    #expect(some.ok && h.boards["b"]!.node("kept") != nil && h.boards["b"]!.nodes.count == 5, "\(some.message)")
    #expect(some.message.contains("2. FAILED: 'open_the_pod_bay_doors' can't run inside a batch") && some.message.contains("3. FAILED: say what to do"), "\(some.message)")
    #expect(some.warnings.contains { $0.hasPrefix("step 4 (no op): say what to do") } && some.message.contains("3 steps failed; the rest were saved."), "\(some.warnings)")
    let before = h.boards["b"]!
    let all = e.run(["op": "batch", "board": "b", "atomic": true, "ops": [["op": "add", "title": "Not kept"], ["text": "?"]]])
    #expect(!all.ok && all.message.contains("(step 2, no op; nothing was changed)") && h.boards["b"]! == before, "\(all.message)")
    let none = e.run(["op": "batch", "board": "b", "ops": [["op": "nope"]]])
    #expect(!none.ok && none.message.hasSuffix("Nothing was changed.") && !none.message.contains("saved"), "\(none.message)")
}

@Test func aListCanBeOneThingOrText() throws {
    let (e, h) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    #expect(e.run(["op": "add", "board": "b", "nodes": ["kind": "note", "title": "One"]]).message == "Added 1: one.")
    #expect(e.run(["op": "add", "board": "b", "nodes": "[{\"title\": \"Two\"}, {\"title\": \"Three\"}]"]).message == "Added 2: two, three.")
    #expect(e.run(["op": "update", "board": "b", "nodes": ["id": "one", "body": "Changed."]]).ok)
    #expect(e.run(["op": "connect", "board": "b", "links": ["from": "one", "to": "two", "label": "then"]]).ok)
    #expect(e.run(["op": "batch", "board": "b", "ops": ["op": "add", "nodes": ["title": "Four"]]]).ok)
    let b = try #require(h.boards["b"])
    #expect(b.nodes.map(\.id).sorted() == ["four", "one", "three", "two"] && b.node("one")?.body == "Changed." && b.edges.count == 1)
    // The board is found in there too, and what can't be read is said plainly.
    #expect(CommandEngine.boardNamed(in: ["op": "add", "nodes": ["board": "b", "title": "x"]]) == "b")
    let bad = e.run(["op": "add", "board": "b", "nodes": "a note about costs"])
    #expect(!bad.ok && bad.message.contains("nodes has to be a list of objects"), "\(bad.message)")
    #expect(e.run(["op": "tidy", "board": "b", "order": ["Nope"]]).message.contains("read") == false)
}

// MARK: - Files

@Test(.timeLimit(.minutes(1))) func aPipeIsNotAPictureAndIsNeverWaitedFor() throws {
    let pipe = FileManager.default.temporaryDirectory.appendingPathComponent("cn-\(UUID().uuidString).png")
    #expect(mkfifo(pipe.path, 0o600) == 0)
    defer { try? FileManager.default.removeItem(at: pipe) }
    let (e, _) = engine()
    _ = e.run(["op": "create_board", "title": "B"])
    let r = e.run(["op": "add", "board": "b", "title": "Pipe", "file": .string(pipe.path)])
    #expect(!r.ok && r.message.contains("is not a picture chimeraNODE can read"), "\(r.message)")
}

@Test func filesAreHandedOverByWhoeverSendsTheCommand() throws {
    let pic = try testPicture()
    let fm = FileManager.default
    let store = Store(root: fm.temporaryDirectory.appendingPathComponent("cn-handoff-\(UUID().uuidString)"))
    try store.ensure()
    let text = fm.temporaryDirectory.appendingPathComponent("cn-\(UUID().uuidString).png")
    try Data("not a picture".utf8).write(to: text)

    let command: JSON = ["op": "batch", "board": "b", "ops": [
        ["op": "add", "nodes": [["kind": "image", "title": "One", "file": .string(pic.path)], ["title": "Path in words", "body": .string(pic.path)]]],
        ["op": "update_node", "id": "x", "image": .string(pic.absoluteString)],
        ["op": "add", "nodes": [["title": "Missing", "file": "/no/such.png"], ["title": "Web", "file": "https://example.org/a.png"], ["title": "Text", "file": .string(text.path)]]],
    ]]
    #expect(FileHandoff.needed(command))
    let handoff = FileHandoff(command, store: store)
    let folder = FileHandoff.folder(store).path
    func left() -> [String] { (try? fm.contentsOfDirectory(atPath: folder)) ?? [] }
    let steps = try #require(handoff.command["ops"]?.array)
    let first = try #require(steps[0]["nodes"]?.array?.first?["file"]?.text)
    #expect(first.hasPrefix(folder) && (first as NSString).lastPathComponent == pic.lastPathComponent)
    #expect(try Data(contentsOf: URL(fileURLWithPath: first)) == Data(contentsOf: pic))
    #expect(steps[1]["image"]?.text?.hasPrefix(folder) == true)
    // Only pictures that can be read, and only where a node names one.
    #expect(steps[0]["nodes"]?.array?[1] == command["ops"]?.array?[0]["nodes"]?.array?[1])
    #expect(steps[2] == command["ops"]?.array?[2])

    // The board keeps the picture's own name, and the copies go.
    let e = CommandEngine(host: FileHost(store: store))
    _ = e.run(["op": "create_board", "title": "B"])
    let added = e.run(["op": "add", "board": "b", "nodes": steps[0]["nodes"] ?? []])
    #expect(added.ok && handoff.finish(added).message == added.message)
    #expect(left() == [])
    let kept = try #require(try store.load("b").nodes.first { $0.kind == .image }?.image)
    #expect(kept == Slug.make(pic.deletingPathExtension().lastPathComponent, maxLength: 48) + ".png")
    let single = FileHandoff(["op": "add", "board": "b", "nodes": ["kind": "image", "file": .string(pic.path)]], store: store)
    #expect(single.command["nodes"]?.array?.first?["file"]?.text?.hasPrefix(folder) == true)
    _ = single.finish(.failure(""))
    // One already in the store is left where it is.
    let own: JSON = ["op": "add", "board": "b", "title": "Again", "file": .string(store.assetURL("b", kept).path)]
    #expect(FileHandoff(own, store: store).command == own)

    // An export is written in the app's folder, then put where it was asked for.
    let wanted = fm.temporaryDirectory.appendingPathComponent("cn-\(UUID().uuidString).md")
    let export = FileHandoff(["op": "export", "board": "b", "path": .string(wanted.path)], store: store)
    #expect(export.command["path"]?.text?.hasPrefix(folder) == true)
    let ran = e.run(export.command)
    #expect(!fm.fileExists(atPath: wanted.path))
    let done = export.finish(ran)
    #expect(done.ok && done.message.hasSuffix("to \(wanted.path).") && done.data["path"]?.text == wanted.path, "\(done.message)")
    #expect(try String(contentsOf: wanted, encoding: .utf8).hasPrefix("# B") && left() == [])
    let nowhere = FileHandoff(["op": "export", "board": "b", "path": "/no/such/folder/b.md"], store: store)
    let failed = nowhere.finish(e.run(nowhere.command))
    #expect(!failed.ok && failed.message.contains("/no/such/folder/b.md") && left() == [])
    for c: JSON in [["op": "render", "path": "board.png"], ["op": "export"], ["op": "read_board", "path": "/x"]] { #expect(!FileHandoff.needed(c)) }
}
