# chimeraNODE for agents

chimeraNODE boards are graphs of nodes (notes, values with Excel-style formulas, tables, sources and
groups) joined by labelled links. People read and edit them in the chimeraNODE app. You can build and
read them with the `chimeranode` command, over MCP, or over a local HTTP API. All three run the same
commands, and changes show up live in the app (new nodes glow green; people can undo your changes).

## Connect

**Command line.** The tool is inside the app: `/Applications/chimeraNODE.app/Contents/Helpers/chimeranode`
(or `dist/chimeraNODE.app/…` in this folder). **chimeraNODE ▸ Install Command-Line Tool…** links it as
`chimeranode` in `~/.local/bin`. It works whether or not the app is open: with the app open it sends
commands to it; otherwise it edits the board files directly (with a lock, so parallel agents are safe).

```bash
chimeranode status                 # is the app running, where are the boards
chimeranode guide                  # the rules for good boards (below)
chimeranode ops                    # every JSON op
```

**MCP.** Run `chimeranode mcp` as a stdio MCP server. Claude Code:

```bash
claude mcp add chimeranode -- "/Applications/chimeraNODE.app/Contents/Helpers/chimeranode" mcp
```

Other clients (`mcpServers` JSON):

```json
{ "mcpServers": { "chimeranode": { "command": "/Applications/chimeraNODE.app/Contents/Helpers/chimeranode", "args": ["mcp"] } } }
```

Tools: `guide`, `list_boards`, `create_board`, `read_board`, `get_node`, `find_nodes`, `add_nodes`,
`update_node`, `delete_nodes`, `connect`, `disconnect`, `group_nodes`, `set_cells`, `evaluate`,
`tidy_board`, `log_activity`, `batch`, `render_board` (returns a PNG of the board, to check how it
looks), `open_board` (shows a board, or a node on it, to the person). The ones that change a board need
its `board`. Your client's name is used as your name in the board's activity log.

**HTTP.** While the app is open it listens on `127.0.0.1:47820` (the next free port if that's taken).
`~/Library/Application Support/chimeraNODE/agent.json` holds the port and a token (readable only by
the user). Send JSON commands to `POST /v1/command` with `Authorization: Bearer <token>`; set
`X-Chimera-Actor` to your name. `GET /v1/health` needs no token. Requests that carry an `Origin` header
(web pages) are refused.

```python
import json, pathlib, urllib.request

info = json.loads((pathlib.Path.home() / "Library/Application Support/chimeraNODE/agent.json").read_text())

def node(command):
    req = urllib.request.Request(
        f"http://127.0.0.1:{info['port']}/v1/command",
        data=json.dumps(command).encode(),
        headers={"Authorization": f"Bearer {info['token']}", "Content-Type": "application/json",
                 "X-Chimera-Actor": "overnight-researcher"})
    return json.load(urllib.request.urlopen(req))

board = node({"op": "create_board", "title": "Solid-state batteries"})["board"]
node({"op": "add", "board": board, "nodes": [{"kind": "note", "title": "First finding", "body": "…"}]})
```

Every reply is `{"ok": true|false, "message": "…", "board": "<id>", "data": {…}, "warnings": […]}`.
`message` is written to be read by you: it lists what changed, and errors say how to fix them
(`no node 'profitt' (did you mean 'profit'?)`).

## The rules for good boards

People read your board the next morning. Make it something they understand at a glance.

They read it in **View mode**: every group is a section, and a click on anything opens it in a side panel
together with what it's linked to. That makes three things worth doing on every board:

- **Introduce it.** Give the board a `summary` and every group a `body`: 1–3 sentences on what it shows and
  why it matters. They're read first.
- **Link each picture** to the notes, values and sources that explain it, at least two notes or values. A
  click on the picture then tells its whole story.
- **Order the sections.** They read in the order you add them. So start by adding them all, with their
  bodies: the answer, then the story, sources last. Then fill them, sources before the claims that cite
  them. To change the order: `{"op": "tidy", "order": ["Summary", "Costs", "Sources"]}`.

The rest of the rules:

1. **One board per topic.** `create_board` returns the existing board if the title is taken. Name the board
   in every command.
2. **Say what you're doing**: `{"op": "log", "text": "Researching X"}` … `"Done: 18 sources, 3 open
   questions"`. It shows in the app's activity list.
3. **One idea per node.** Titles are headlines (under ~70 characters); detail goes in `body`
   (1–4 sentences). Long titles get shortened for you.
4. **Cite.** Add a `source` node for each source (url, title, 1–3 sentence summary), and link claims to
   it with `"cites": ["source_id"]`.
5. **Numbers go in value nodes**, not inside note text, so formulas can use them and people can check
   them. Derive numbers with formulas rather than computing them yourself: `=CHANGE(a, b)`.
6. **Show pictures** where they help: an `image` node with `"file": "/full/path.jpg"`, in the group of
   the thing it shows, captioned with what it shows. A batch run with `chimeranode apply` can give
   paths relative to the batch file.
7. **Group by theme**: `"group": "Costs"` (made if missing), 3–12 nodes per group. Tag (`#question`,
   `#risk`, `#todo`, `#assumption`). Colours: green = solid, amber = unsure, brick = problem or
   contradiction, violet = idea, ice = context.
8. **Don't place nodes yourself.** Leave out `x`/`y`; new nodes land in a staging column. When you've
   finished adding (and now and then on long runs), **tidy**. `group_by: "tag"` first puts ungrouped
   nodes into groups named after their first tag. Tidy remembers its order: tidying again moves
   nothing, new nodes fit in, and anything a person dragged keeps the place they gave it.
9. **Name things you'll refer to**: `"id": "cell_cost_2024"`. Otherwise the id comes from the title
   (`"Cell cost 2024"` → `cell_cost_2024`). Ids are what formulas use.
10. **Re-running is safe.** Adding a node whose title and kind match an existing node updates it instead
   of duplicating it, and only nodes that really change count as updated. Pass `"dedupe": false` to
   really make a second one.
11. **Batch.** Send many ops in one `batch`: it's faster, saves once, and is one undo step for people.
12. **Read before you add** to a board that has content: `read_board` gives a compact outline, `get_node`
   one node in full.

## Nodes

| kind | what | main fields |
|---|---|---|
| `note` | an idea, finding, claim or question | `title`, `body` |
| `value` | one number or fact, or a formula | `input` (`"132"`, `"$4.5B"`, `"12%"`, `"=a*b"`), `format`, `decimals`, `unit` |
| `table` | a small spreadsheet | `columns`, `rows` (lists, or objects keyed by column), or `csv` |
| `source` | where something came from | `url`, `title`, `body` (summary) |
| `group` | a section: a frame around nodes | `title`, `body` (its introduction); members set `"group": "<title or id>"`, or list them: `"members": ["id"]` |
| `image` | a picture: a photo, render or drawing | `file` (full path of a picture on this computer; it's copied into the board), `title` (caption), `body` |

Fields any node takes: `id`, `title`, `body`, `tags` (list or `"a, b"`), `color` (`green ice amber brick
violet rose slate`), `group`, `links` (outgoing: `["id", {"to": "id", "label": "supports"}]`),
`cites` (outgoing links labelled *cites*), `linked_from` (incoming), `pinned` (tidy leaves it alone),
`x`, `y`, `w`. `update` also takes `new_id` (renames it everywhere, formulas included) and `append`
(adds text to the body). A field name the app doesn't know is ignored, and the reply warns you
(`ignored 'body_' (did you mean 'body'?)`); an update that brings nothing to change is an error. A link to a
node that isn't there is left out and listed in the reply (and in `data.not_linked`), to `connect` later; in
one batch the order doesn't matter. Kinds and colours are read leniently (`"formula"` is a value, `"red"` is
brick).

Value `format`: `number`, `percent`, `currency` (`unit` is the symbol, default `$`), `compact` (1.2M),
`scientific`. Literals keep what you typed unless you set a format: `"$4.5B"` shows as `$4.5B` and
counts as 4,500,000,000, and `"~1,800"` counts as 1,800. A currency sign or unit typed with the number stays when you do set one: `"$725B"`
as compact is `$725B`, and `"$115"` as currency with the unit `/kWh` is `$115/kWh`.

## Formulas

`=` starts a formula, in a value's `input` or a table cell.

- Node ids: `=revenue - costs`. Titles in brackets: `=[Total revenue] * 2`.
- Tables: `sales.revenue` (a column by header), `sales.B2` (a cell), `sales.B2:B9` (a range); inside a
  table, `=B1*C1` means that table's cells. Row 1 is the first row under the header. A heading may be
  blank (`"columns": ["", "2023", "2024"]`): use that column's letter.
- Groups: `=SUM(costs)` adds the values inside the group `costs`; `costs.rent` is one member.
- Excel functions (SUM, AVERAGE, ROUND, IF, IFERROR, SUMIF, COUNTIF, XLOOKUP, TEXT, …) plus
  `CHANGE(old, new)` and `CAGR(start, end, years)`. Lists (columns, ranges, groups) work like Excel
  ranges; arithmetic on two lists goes element by element (`=SUMPRODUCT(t.price, t.qty)`).
- `{{expression}}` in a note's body shows a live value, unit included: `"Payback is {{payback}}."`
- The reply to each change lists the formulas that don't work out.
- The app draws formula links (green wires) by itself. Don't also `connect` them.
- `evaluate` works out any expression against a board without changing it.

## Ops

Send `{"op": "<name>", "board": "<id or title>", …}`. Always give `board`: without it the command goes to
the board open in the app, or the most recently changed one, and the reply says which. One command changes
one board; a batch's steps can't go to different ones.

| op | arguments | does |
|---|---|---|
| `list_boards` | | the boards |
| `create_board` | `title`, `summary?` | makes a board (or returns the one with that title) |
| `read_board` | `format?: outline\|markdown\|json`, `detail?` | reads a board, sections in reading order. The outline is the shortest. `json` leaves out positions, dates and authors unless `detail` is true |
| `add` | `nodes: [ … ]` (or one node's fields) | adds nodes; one that can't be made is reported, and the rest are kept |
| `update` | `id`, fields… (or `nodes: [ … ]`) | changes nodes, the same way |
| `delete` | `ids`, `with_contents?` | deletes nodes |
| `connect` | `from`, `to`, `label?` (or `links: [ … ]`) | links nodes |
| `disconnect` | `from`, `to` (or `edge`) | removes links |
| `group` | `title`, `ids`, `body?`, `color?` | puts nodes in a group; `body` introduces it |
| `ungroup` | `id` | removes a group, keeps what was inside |
| `set_table` · `set_cells` · `add_rows` | `id`, `columns`/`rows`/`csv` · `cells: {"B2": "=A2*2"}` · `rows` | table cells; row 0 is the headings (`{"B0": "Cost"}`) |
| `evaluate` | `expr` | works out a formula |
| `find` | `query`, `kind?`, `tag?` | searches; each match comes with its value, address, group and links |
| `get_node` | `id` | one node in full, with its value and links |
| `values` | | every value node's result |
| `tidy` | `order?: ["section", …]`, `direction?: right\|down`, `spacing?: tight\|normal\|roomy`, `group_by?: tag\|kind`, `ids?` | lays the board out; `order` sets which sections are read first (the rest keep their order) |
| `untangle` | | only pushes overlapping nodes apart |
| `log` | `text` | writes in the activity log |
| `rename_board` | `title?`, `summary?` | |
| `delete_board` | | moves the board to `Boards/.trash` |
| `open` | `ids?` | shows the board (and nodes) in the app |
| `render` | `path`, `scale?` | saves a PNG of the board |
| `export` | `format: markdown\|outline\|json\|csv`, `path?`, `id?` (csv: the table) | exports |
| `batch` | `ops: [ … ]`, `atomic?` | runs many ops, saves once; without `atomic`, failed steps are reported and the rest saved |
| `guide` · `help` | | the rules above · the op list |

## Command line

```bash
chimeranode new "EV battery costs" --summary "Where pack prices are heading"
chimeranode source "BNEF price survey 2024" -b ev_battery_costs --id bnef_2024 \
    --url https://about.bnef.com/ --body "Pack prices fell 20% to \$115/kWh." --group Sources
chimeranode value "Pack price 2024" -b ev_battery_costs --id pack_2024 --input '$115' --unit /kWh --group Prices --cite bnef_2024
chimeranode value "Pack price 2023" -b ev_battery_costs --id pack_2023 --input '$144' --unit /kWh --group Prices
chimeranode formula "Drop in one year" -b ev_battery_costs --input "CHANGE(pack_2023, pack_2024)" --format percent --group Prices
chimeranode note "Falling faster than forecast" -b ev_battery_costs --body "{{drop_in_one_year}} in a year." --color green --group Prices --link drop_in_one_year:"based on"
chimeranode table "Chemistry mix" -b ev_battery_costs --columns "Chemistry,Share" --row "LFP,45%" --row "NMC,48%"
chimeranode image "Cell line, Gigafactory 2" -b ev_battery_costs --file ~/Pictures/cell-line.jpg --group Supply
chimeranode group Prices -b ev_battery_costs --body "What a pack costs, and how fast that's falling."
chimeranode tidy -b ev_battery_costs --order "Prices,Supply,Sources"
chimeranode show ev_battery_costs          # outline (--md, --json, --detail)
chimeranode eval -b ev_battery_costs "pack_2024 * 0.8"
chimeranode render board.png -b ev_battery_costs
chimeranode apply -b ev_battery_costs ops.json   # JSON: one op, a list of ops, or {"ops": [...]}
```

Options on every command: `-b/--board`, `--json` (print the full reply), `--agent <name>` (or
`CHIMERANODE_AGENT`), `--offline` (edit files even if the app is open), `--home <dir>` (or
`CHIMERANODE_HOME`). `CHIMERANODE_BOARD` sets the default board.

## Example batch

```json
{"op": "batch", "board": "EV battery costs", "ops": [
  {"op": "log", "text": "Adding 2024 pack prices"},
  {"op": "add", "nodes": [
    {"kind": "group", "title": "Prices", "body": "What a pack costs, and how fast that's falling."},
    {"kind": "source", "id": "bnef_2024", "title": "BNEF battery price survey 2024",
     "url": "https://about.bnef.com/", "body": "Pack prices fell 20% to $115/kWh.", "group": "Sources"},
    {"kind": "value", "id": "pack_2023", "title": "Pack price 2023", "input": "$144", "unit": "/kWh", "group": "Prices"},
    {"kind": "value", "id": "pack_2024", "title": "Pack price 2024", "input": "$115", "unit": "/kWh", "group": "Prices", "cites": ["bnef_2024"]},
    {"kind": "value", "id": "pack_drop", "title": "Drop in one year", "input": "=CHANGE(pack_2023, pack_2024)", "format": "percent", "group": "Prices"},
    {"kind": "note", "title": "Prices are falling faster than forecast", "color": "green", "group": "Prices",
     "body": "{{pack_drop}} in a year, ahead of most 2020 forecasts.", "links": [{"to": "pack_drop", "label": "based on"}]}
  ]},
  {"op": "tidy"}
]}
```

## Files

Each board is a JSON file: `~/Library/Application Support/chimeraNODE/Boards/<id>.json` (or under
`CHIMERANODE_HOME`), with its pictures in `Boards/<id>.assets/`. Prefer commands, but hand edits work: the app reloads a board when its file
changes, missing fields get defaults, and `result` holds each formula's last displayed value for
readers that don't run the formula engine. `tidied` is tidy's note of where it last put a node; you
can leave it out.
