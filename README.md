<p align="center">
  <img src="docs/icon.png" width="110" alt="chimeraNODE: Chimera's dot-matrix mark with a green node in the middle">
</p>

<h1 align="center">chimeraNODE 0.1.1</h1>

<p align="center">
  <b>A spreadsheet you can see.</b><br>
  Values, formulas, tables, sources and notes as nodes on a canvas, joined by the links between them.<br>
  For people, and for the local AI agents that work for them.
</p>

<p align="center">
  <a href="AGENTS.md">Agent guide</a> ·
  <a href="#build-it">Build it</a> ·
  <a href="#formulas">Formulas</a> ·
  <a href="#keyboard">Keyboard</a>
</p>

<p align="center">
  <img src="docs/screenshots/app.jpg" width="860" alt="chimeraNODE showing a research board: groups of values and formulas wired together, sources and notes">
</p>

## What it is

In Excel the logic hides inside cells: you click one to find out what feeds it. chimeraNODE puts each
cell on a canvas as a **node**, and draws the links. A formula like `=revenue - costs` is a green wire
from *revenue* and *costs* into the result, so you can read how a model works by looking at it.

- **Values and formulas.** A value node holds what you type (`42`, `$4.5B`, `12%`, `300k`, `~1,800`, `132 kWh`) or a
  formula (`=CHANGE(price_2023, price_2024)`). Formulas use Excel's functions and recalculate as you type.
- **Tables.** Small spreadsheets inside a node, with A1-style cell formulas. Paste rows from Excel or
  Numbers onto the canvas and they become a table. Formulas reach into them: `=SUM(sales.revenue)`.
- **Notes and sources.** Findings, ideas and questions, and where they came from. `{{expression}}` in a
  note shows a live value: *"Payback is {{payback}}."*
- **Groups.** Frames around related nodes: the sections of the board. Its text introduces it. A group also
  works as a range: `=SUM(costs)`.
- **Pictures.** Photos, renders and drawings as image nodes: drop or paste them on the canvas, or
  have an agent add them from files. They're copied into the board.
- **Tidy Up.** One command lays the board out: links flow left to right, groups are packed, loose
  cards line up in columns. Agents dump nodes anywhere and run it when they're done.
- **Built for agents.** Every change a person can make, an agent can make through the `chimeranode`
  command, a local HTTP API, or MCP. With the app open you watch it happen (new nodes glow green), and
  undo it if you don't like it. With the app closed, agents edit the board files directly.

It's a real Mac app: AppKit and SwiftUI, drawn natively. No web view, no browser engine.

## Build it

You need macOS 14 or newer and the Xcode Command Line Tools (`xcode-select --install`).

```bash
scripts/build-app.sh
```

That makes `dist/chimeraNODE.app` (with the `chimeranode` command inside it). Open it from Finder, or:

```bash
open dist/chimeraNODE.app
```

To install it, run `scripts/install.sh`: it copies the app into Applications (quitting an older copy
first) and links the `chimeranode` command into `~/.local/bin`. Run it again after a rebuild to update.
(You can also drag the app into Applications and use **chimeraNODE ▸ Install Command-Line Tool…**.)

Other scripts:

| Command | What it does |
|---|---|
| `swift test` | Runs the engine tests (formulas, commands, layout) |
| `swift scripts/make-icons.swift` | Redraws the app icon from code (ChimeraLink's mark, green node) |
| `scripts/install.sh` | Installs (or updates) /Applications/chimeraNODE.app and the `chimeranode` command |
| `swift build` | Builds everything for debugging |

## Using it

- **Add** a node by double-clicking empty space (a note), from the **+** button, or with a key on the
  canvas: **N** note, **V** value, **T** table, **S** source, **G** group.
- **Edit** by double-clicking text, or in the inspector on the right, which shows everything about the
  selected node: its formula and result, what it uses, what uses it, its links, its formula name.
- **Link** by dragging from the dot on a node's right edge onto another node. Drop it on empty space to
  make a new linked note. Pick a label in the inspector (*supports, contradicts, cites…*).
- **Group** with ⌘G, or by dragging nodes into a group's frame.
- **Tidy** with ⇧⌘T (or the wand in the toolbar). **Fix Overlaps** only nudges nodes apart.
- **Paste** rows from Excel to make a table, a link to make a source, a number or `=formula` to make a value.
- **Drop** CSV files on the canvas to import them as tables.
- Everything is undoable, including what agents did (each agent command is one undo step).
- **Read** a board in View mode (⌘E, or the eye in the toolbar). Nothing can be changed by accident: a
  click on a node shows it in the side panel as a clean read, with its picture or number, its text with
  live values, what it's worked out from, the pictures and notes it links to, and its sources. A click
  on a section reads the whole section, pictures first. Whatever isn't linked to what you clicked fades
  back on the board. ← → step through a section, ↑ goes up to it, Esc shows the board's contents.

Boards are saved as you work, one JSON file each (pictures in a `<board>.assets` folder beside it), in
`~/Library/Application Support/chimeraNODE/Boards/` (**File ▸ Show Boards Folder**). Set
`CHIMERANODE_HOME` to keep them somewhere else. Deleted boards go to `Boards/.trash`.

## Agents

Local agents can build and read boards three ways, all running the same commands:

| Way | Best for | How |
|---|---|---|
| `chimeranode` command | agents that run shell commands | `chimeranode note "Finding" -b my_board --cite src_1` |
| MCP server | MCP clients (Claude Code and others) | `claude mcp add chimeranode -- "/Applications/chimeraNODE.app/Contents/Helpers/chimeranode" mcp` |
| HTTP API | scripts and agent frameworks | `POST http://127.0.0.1:47820/v1/command` with the token from `agent.json` |

A typical overnight run: make a board, add findings as they come (sources, notes that cite them, numbers
as value nodes, groups by theme), log progress, and **tidy** at the end. In the morning the board reads
like a map of what was found.

<p align="center">
  <img src="docs/screenshots/agent-board.png" width="860" alt="A coffee-shop payback model an agent built over MCP and tidied: inputs flow into results and a conclusion">
  <br><sub>A model an agent built over MCP in one call, then tidied (rendered with <code>chimeranode render</code>).</sub>
</p> **[AGENTS.md](AGENTS.md)** has the commands, the JSON ops and the rules for
building boards people can read. `chimeranode guide` prints the short version.

**[agent-tests/](agent-tests/README.md)** has the tool-call tests with a local model (Qwen4 on llama-server), and eight rules for
describing tools that came out of them.

The agent API only listens on 127.0.0.1 and needs a token that only you can read; requests from web
pages are refused.

## Formulas

A value (or a table cell) whose input starts with `=` is a formula.

| You write | Means |
|---|---|
| `=revenue - costs` | other nodes, by their formula name (shown in the inspector) |
| `=[Total revenue] * 2` | a node by its title |
| `=SUM(sales.revenue)` | a table column, by its header |
| `=sales.B2`, `=SUM(sales.B2:B9)` | a table cell, a range (row 1 is the first row under the header) |
| `=B1 * C1` | inside a table: cells of the same table |
| `=AVERAGE(prices)` | a group: the values inside it |
| `=CHANGE(old, new)` | relative change, (new − old) / old |
| `=CAGR(start, end, years)` | compound annual growth rate |

Operators: `+ - * / ^ %`, `&` (join text), `= <> < <= > >=`. Functions are Excel's: SUM, AVERAGE,
MEDIAN, MIN, MAX, COUNT, COUNTA, PRODUCT, STDEV, VAR, SUMPRODUCT, PERCENTILE, LARGE, SMALL, ROUND,
ROUNDUP, ROUNDDOWN, INT, ABS, SQRT, POWER, EXP, LN, LOG, MOD, SIGN, PI, FLOOR, CEILING, IF, IFS, IFERROR,
AND, OR, NOT, XOR, CONCAT, TEXTJOIN, LEN, UPPER, LOWER, PROPER, TRIM, LEFT, RIGHT, MID, SUBSTITUTE, FIND,
SEARCH, CONTAINS, REPT, TEXT, FIXED, VALUE, ISNUMBER, ISTEXT, ISBLANK, ISERROR, COUNTIF, SUMIF, AVERAGEIF,
XLOOKUP, MATCH, INDEX, ROWS, CLAMP.

Errors say what's wrong: `#REF! no node named 'revnue' (did you mean 'revenue'?)`, `#CYCLE!`,
`#DIV/0!`. A board's problems are listed in the inspector when nothing is selected.

Number formats: automatic, number, percent, currency, compact (1.2M), scientific, with decimals and a
unit (`kWh`, `/kWh`, or a currency symbol like `€`). A sign or unit you typed with the number stays.

## Keyboard

| Keys | Does |
|---|---|
| Double-click empty space | new note |
| N · V · T · S · G | add a note, value, table, source or group at the pointer |
| Return | edit the selected node's title (Tab goes on to its text or value) |
| Tab (node selected) | new note linked to the right |
| ⇧⌘T · ⌥⌘T | tidy up the board · the selection |
| ⌘G · ⇧⌘G | group · ungroup |
| ⌘D · ⌫ | duplicate · delete |
| Arrows | nudge (⇧ for 10) |
| Space-drag, two-finger scroll | pan |
| Pinch, ⌘-scroll | zoom · ⌘9 fit · ⌘0 actual size · F fit |
| ⌘F | find nodes |
| ⌘E | switch between Edit and View mode |

## How it's built

```
Sources/
  NodeCore/        the board model, formula engine, auto-layout and command set (Foundation only)
  NodeRender/      AppKit drawing: nodes, wires, the dotted canvas, PNG export, text measurement
  ChimeraNodeApp/  the app: canvas, inspector, board list, menus, the local agent server
  NodeCLI/         chimeranode: the command line and the MCP server
Tests/NodeCoreTests  formulas, commands and layout
Resources/         Info.plist, the icon, the Archivo typeface (SIL OFL 1.1)
scripts/           build-app.sh, make-icons.swift
```

The app, the command line and the MCP server all run the same `CommandEngine`, so an agent's command
does exactly what the same change would do in the app.

The look is Chimera's: machined graphite, brushed silver, the Archivo typeface, and the LED dot-matrix
mark, with green in place of ChimeraLink's ice.

## License

chimeraNODE is released under the [MIT License](LICENSE).

The MIT License covers chimeraNODE's code and documentation. It grants no rights to the Chimera and
chimeraNODE names, the mark, the icons or other branding, and a fork uses its own name and icon. The Archivo
font keeps its own license, the [SIL Open Font License 1.1](Resources/Archivo-OFL.txt).
