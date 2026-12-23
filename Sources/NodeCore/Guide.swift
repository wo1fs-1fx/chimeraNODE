import Foundation

/// The guide agents read before they build a board (the `guide` op, the MCP tool, AGENTS.md).
public enum Guide {
    public static let text = """
    chimeraNODE — a board of nodes that people and agents both read. Aim for a board a person can
    understand at a glance the next morning.

    NODE KINDS
    - note: one idea, finding, claim or question. A short headline title (under ~70 characters);
      the detail goes in body (1-4 sentences).
    - value: one number or fact, like a spreadsheet cell. input: "132", "$4.5B", "12%", "300k",
      "42 kWh", "TRUE", or a formula "=revenue - costs". format: number|percent|currency|compact|
      scientific, decimals, unit ("kWh", or "€" for currency).
    - table: a small spreadsheet: columns + rows (lists, or objects keyed by column), or csv text.
      Cells can be formulas ("=B1*C1": row 1 is the first row under the header). A column of labels
      can have a blank heading: "columns": ["", "2023", "2024"].
    - source: where something came from: url, title, and a 1-3 sentence summary in body.
    - group: a section of the board (a theme, a question, a step). Put a node in one with
      "group": "Group title" (the group is made if it doesn't exist yet). Its body introduces it.
    - image: a picture from a file on this computer: "file": "/full/path/photo.jpg" (it is copied
      into the board). title is its caption; body says what it shows. Put pictures in the group
      of the thing they show, and link them to the nodes that explain them ("shows").

    HOW PEOPLE READ IT
    People read boards in View mode: every group is a section, and a click on anything opens it in a
    side panel, together with what it's linked to. So:
    - Give the board a summary and every group a body: 1-3 sentences on what it shows and why it
      matters. They're read first. ({"kind": "group", "title": "Costs", "body": "…"})
    - Link each picture to the notes, values and sources that explain it, at least two notes or
      values. The panel puts them together, so a click on the picture tells its whole story.
    - Sections read in the order you add them. So start by adding them all, with their bodies: the
      answer, then the story, sources last. Then fill them, sources before the claims that cite
      them. To change the order: {"op": "tidy", "order": ["Summary", "Costs", "Sources"]}.

    FORMULAS (value inputs and table cells that start with "=")
    - Use node ids: =revenue - costs · =SUM(sales.revenue) · =CHANGE(cost_2020, cost_2024)
      · =AVERAGE(prices) where prices is a group (a group stands for the values inside it).
    - Tables: sales.revenue (a column, by its header), sales.B2 (a cell), sales.B2:B9 (a range).
    - [Node Title] works too. Functions are Excel's: SUM AVERAGE MIN MAX COUNT MEDIAN ROUND IF
      IFERROR AND OR SUMIF COUNTIF AVERAGEIF XLOOKUP INDEX MATCH TEXT CONCAT LEN … plus
      CHANGE(old, new) and CAGR(start, end, years).
    - The app draws formula links by itself: don't also connect them by hand.
    - {{expression}} inside a note's body shows a live value, unit included: "Crews laid {{mats}}".
    - Errors explain themselves: #REF! no node named 'revnue' (did you mean 'revenue'?). The reply to
      each change lists the formulas that don't work out.

    LINKS
    connect from → to with a short label: supports, contradicts, cites, causes, leads to,
    part of, example of, answers, depends on. Inline when adding: "links": [{"to": "id",
    "label": "supports"}] or "cites": ["source_id"]. In one batch the order doesn't matter; a link
    to a node that isn't there by the end is left out, and the reply lists it to connect later.

    BUILDING A GOOD BOARD
    1. One board per topic. create_board returns the existing board if the title is taken. Name the
       board in every command: without one, a change goes to whichever board is open.
    2. Say what you're doing with log ("Researching X", "Done: 18 sources, 3 open questions").
       People see it in the app's activity list.
    3. One idea per node. Many short nodes beat one long one.
    4. Every claim links to its source ("cites"). Put numbers in value nodes rather than inside
       note text, so formulas can use them and people can check them.
    5. Group by theme: 3-12 nodes per group. Tag nodes (#question, #risk, #todo, #assumption).
       Colours: green = solid, amber = unsure, brick = problem/contradiction, violet = idea,
       ice = context.
    6. Don't set x/y. New nodes land in a staging column; when you've finished adding (and now
       and then on long runs) run tidy, which lays the board out cleanly. tidy group_by "tag"
       puts ungrouped nodes into groups by their first tag. Tidying again moves nothing, and
       whatever a person dragged keeps the place they gave it.
    7. Give nodes ids you'll want to refer to ("id": "cell_cost_2024"); otherwise the id comes
       from the title ("Cell cost 2024" → cell_cost_2024). Ids are what formulas use.
    8. Adding a node whose title and kind match an existing node updates that node instead of
       duplicating it, so re-running a batch changes only what is different. Pass
       "dedupe": false to really make a second one.
    9. Send many changes at once with batch: {"op": "batch", "board": "…", "ops": [ … ]}. It is
       faster, saves once, and people can undo it as one step.
    10. Read the board (read_board) before adding to a board that already has content. The outline
        is the shortest; get_node gives one node in full.

    EXAMPLE (one batch)
    {"op": "batch", "board": "EV batteries", "ops": [
      {"op": "add", "nodes": [
        {"kind": "group", "title": "Prices", "body": "What a pack costs, and how fast that's falling."},
        {"kind": "source", "id": "bnef_2024", "title": "BNEF battery price survey 2024",
         "url": "https://example.org/bnef-2024", "body": "Pack prices fell 20% to $115/kWh.", "group": "Sources"},
        {"kind": "value", "id": "pack_2023", "title": "Pack price 2023", "input": "$144", "unit": "/kWh", "group": "Prices"},
        {"kind": "value", "id": "pack_2024", "title": "Pack price 2024", "input": "$115", "unit": "/kWh", "group": "Prices",
         "cites": ["bnef_2024"]},
        {"kind": "value", "id": "pack_drop", "title": "Drop in one year", "input": "=CHANGE(pack_2023, pack_2024)",
         "format": "percent", "group": "Prices"},
        {"kind": "note", "title": "Prices are falling faster than forecast", "color": "green", "group": "Prices",
         "body": "{{pack_drop}} in a year, ahead of most 2020 forecasts.", "links": [{"to": "pack_drop", "label": "based on"}]}
      ]},
      {"op": "log", "text": "Added 2024 pack prices"},
      {"op": "tidy"}
    ]}
    """
}
