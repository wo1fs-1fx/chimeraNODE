#!/usr/bin/env python3
"""Does the way chimeraNODE describes its tools break a local model's calls?

Asks Qwen4 for the same call with the tool described in different ways, and counts how many come back right.
Nothing is sent to chimeraNODE: only the model's call is read.

    python3 schema_order_test.py add    [tries] [only] [first try]     add_nodes: the order of a node's fields
    python3 schema_order_test.py mixed  [tries] [only]     the same, with values, a formula, a table and a linked note
    python3 schema_order_test.py update [tries] [only]     update_node: fields declared or only mentioned

"only" picks the descriptions whose name has that in it: "fixed" is the tool as chimeraNODE sends it since the fix.
tools_before_fix.json and tools_after_fix.json are its tools/list from before and after.

Every call Qwen4 made is kept in schema_order_calls.jsonl; this counts them again, asking nothing:

    python3 schema_order_test.py report
"""
import copy, json, os, sys, time, urllib.request
HERE = os.path.dirname(os.path.abspath(__file__))
QWEN = "http://127.0.0.1:8091/v1/chat/completions"
def tool(name, when="before"): return next(t for t in json.load(open(os.path.join(HERE, f"tools_{when}_fix.json"))) if t["name"] == name)
FIXED = "as the fixed app sends it"
MODE = sys.argv[1] if len(sys.argv) > 1 else "add"
TRIES = int(sys.argv[2]) if len(sys.argv) > 2 else 3
ONLY = sys.argv[3] if len(sys.argv) > 3 else ""             # run just the versions whose name has this in it
FIRST = int(sys.argv[4]) if len(sys.argv) > 4 else 0        # carry on from this try (each try has its own seed)
RAW = open(os.path.join(HERE, "schema_order_calls.jsonl"), "a")     # every call, as it came

add = tool("add_nodes")
NATURAL = ["kind", "id", "title", "body", "url", "file", "input", "format", "decimals", "unit", "columns", "rows", "group", "tags", "color", "links", "cites"]

def as_sent(s): return s                                                        # alphabetical
def natural(s):                                                                 # board first, fields in reading order
    item = s["properties"]["nodes"]["items"]; p = item["properties"]
    item["properties"] = {k: p[k] for k in NATURAL if k in p} | {k: v for k, v in p.items() if k not in NATURAL}
    s["properties"] = {"board": s["properties"]["board"], "nodes": s["properties"]["nodes"]}; s["required"] = ["board", "nodes"]
    return s
def loose(s):                                                                   # any object; the fields named in words
    p = s["properties"]["nodes"]["items"]["properties"]
    s["properties"]["nodes"]["items"] = {"type": "object", "description": "Fields: " + "; ".join(f"{k}: {v.get('description', v.get('type'))}" for k, v in p.items())}
    return s

def loose_required(s):                                                          # the same, and the board can't be left out
    s = loose(s); s["properties"] = {"board": s["properties"]["board"], "nodes": s["properties"]["nodes"]}; s["required"] = ["board", "nodes"]
    return s

WANT = {"src31": "CEG, Terramac RT14 rubber-track carrier", "src32": "Equipment World, Terramac RT14 launch", "src45": "John Deere 350 P-Tier excavator"}
ASK = ("Add three source nodes to the board \"Test\" in one add_nodes call. Give each node kind, id, title, url, body and group (\"Sources\"):\n"
       "- id src31, title \"CEG, Terramac RT14 rubber-track carrier\", url https://example.org/rt14, body \"28,000 lb carrying capacity.\"\n"
       "- id src32, title \"Equipment World, Terramac RT14 launch\", url https://example.org/launch, body \"7.5 psi loaded ground pressure.\"\n"
       "- id src45, title \"John Deere 350 P-Tier excavator\", url https://example.org/350p, body \"80,985 lb operating weight.\"")

def together(first, more):                                                      # an edit may come as several calls: one a field
    out = {}
    for t in [first, *more]:
        try: a = json.loads(t)
        except ValueError: continue
        if not out or a.get("id") == out.get("id"): out.update(a)
    return out

VERSION = ""
def ask(offer, text, k):
    body = {"messages": [{"role": "user", "content": text}], "tools": [{"type": "function", "function": offer}], "max_tokens": 700 if MODE == "update" else 3000, "seed": 100 + k, "chat_template_kwargs": {"reasoning_effort": "low"}}
    for again in range(6):                                                      # Chimera stops the engine every 20 minutes: start it and ask again
        try: r = json.load(urllib.request.urlopen(urllib.request.Request(QWEN, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}), timeout=300)); break
        except OSError:
            if again == 5: raise
            try: urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:7470/api/engines/qwen4-35b-a3b-q4/start", data=b"{}", headers={"X-Chimera": "1", "Content-Type": "application/json"}), timeout=60).read()
            except OSError: pass
            time.sleep(8)
    if r["choices"][0]["finish_reason"] == "length": print("    (an answer was cut off: too long)", flush=True)
    calls = r["choices"][0]["message"].get("tool_calls") or []
    raw = calls[0]["function"]["arguments"] if calls else ""
    print(json.dumps({"mode": MODE, "version": VERSION, "try": k, "args": raw, "more": [c["function"]["arguments"] for c in calls[1:]], "said": (r["choices"][0]["message"].get("content") or "")[:300]}, ensure_ascii=False), file=RAW, flush=True)
    if MODE == "update": return raw, together(raw, [c["function"]["arguments"] for c in calls[1:]])
    try: return raw, json.loads(raw)
    except ValueError: return raw, {}

if MODE == "update":
    up, now = tool("update_node"), tool("update_node", "after")
    declared = copy.deepcopy(up["inputSchema"])
    declared["properties"] = {"board": declared["properties"]["board"], "id": declared["properties"]["id"]} | {k: add["inputSchema"]["properties"]["nodes"]["items"]["properties"][k] for k in ("title", "body", "input", "format", "unit", "group", "tags", "color")}
    for name, about, schema in (("as the app sends it (only board and id declared)", up["description"], up["inputSchema"]), ("with the fields declared", up["description"], declared), (FIXED, now["description"], now["inputSchema"])):
        if ONLY not in name: continue
        good = 0; shown = ""; VERSION = name
        for k in range(FIRST, FIRST + TRIES):
            raw, a = ask({"name": "update_node", "description": about, "parameters": schema}, "On the board \"Test\", change the format of the value node capex_2026 to compact and its title to \"AI capex, 2026\". Use update_node.", k)
            good += a.get("format") == "compact" and a.get("title") == "AI capex, 2026" and a.get("id") == "capex_2026"; shown = shown or raw[:200]
        print(f"{name}: {good} of {TRIES} updates right\n    first call: {shown}", flush=True)
    sys.exit()

MIXED = ("Add these five nodes to the board \"Test\" in one add_nodes call, all in the group \"Costs\":\n"
         "- a value, id pack_2023, title \"Pack price 2023\", input $144, unit /kWh\n"
         "- a value, id pack_2024, title \"Pack price 2024\", input $115, unit /kWh, citing the source bnef\n"
         "- a value, id pack_drop, title \"Drop in one year\", input =CHANGE(pack_2023, pack_2024), format percent, decimals 1\n"
         "- a table, id mix, title \"Chemistry mix\", columns Chemistry and Share, rows LFP 45% and NMC 48%\n"
         "- a note, id falling, title \"Prices fell faster than forecast\", body \"A {{pack_drop}} drop in a year.\", color green, linked to pack_drop with the label \"based on\"")
def right(n):                                                                   # is this mixed node all there, as the app would read it?
    n = {**n, "kind": str(n.get("kind")).lower()}                               # the app takes "Value" as value
    g = lambda *kv: n.get("group") == "Costs" and all(n.get(k) == v for k, v in kv)
    return {"pack_2023": lambda: g(("kind", "value"), ("title", "Pack price 2023"), ("input", "$144"), ("unit", "/kWh")),
            "pack_2024": lambda: g(("kind", "value"), ("title", "Pack price 2024"), ("input", "$115"), ("unit", "/kWh")) and "bnef" in str(n.get("cites")),
            "pack_drop": lambda: g(("kind", "value"), ("title", "Drop in one year"), ("format", "percent")) and str(n.get("decimals")) == "1" and str(n.get("input")).replace(" ", "") in ("=CHANGE(pack_2023,pack_2024)", "=pack_2024/pack_2023-1"),
            "mix": lambda: g(("kind", "table"), ("title", "Chemistry mix"), ("columns", ["Chemistry", "Share"])) and len(n.get("rows") or []) == 2,
            "falling": lambda: g(("kind", "note"), ("title", "Prices fell faster than forecast"), ("color", "green")) and "{{pack_drop}}" in str(n.get("body")) and "pack_drop" in str(n.get("links"))}.get(n.get("id"), lambda: False)()
if MODE == "mixed": ASK = MIXED
if MODE == "report":
    from collections import OrderedDict
    rows = OrderedDict()
    for line in open(RAW.name):
        d = json.loads(line); r = rows.setdefault((d["mode"], d["version"]), {"calls": 0, "good": 0, "clean": 0, "board": 0, "first": d["args"][:150]})
        try: a = together(d["args"], d.get("more", [])) if d["mode"] == "update" else json.loads(d["args"])
        except ValueError: a = {}
        r["calls"] += 1; r["board"] += a.get("board") == "Test"
        if d["mode"] == "update": g, of = int(a.get("format") == "compact" and a.get("title") == "AI capex, 2026" and a.get("id") == "capex_2026"), 1
        else:
            ns = [n for n in a.get("nodes") or [] if isinstance(n, dict)]; of = 5 if d["mode"] == "mixed" else 3
            g = sum(right(n) if d["mode"] == "mixed" else n.get("title") == WANT.get(n.get("id")) and bool(n.get("url")) and bool(n.get("body")) for n in ns)
        r["good"] += g; r["clean"] += g == of; r["of"] = of
    for (mode, version), r in sorted(rows.items(), key=lambda x: ["add", "mixed", "update"].index(x[0][0])):
        what = "updates" if mode == "update" else "nodes"
        print(f"{ {'update': 'update_node', 'add': 'add_nodes, sources only', 'mixed': 'add_nodes, mixed nodes'}[mode] } | {version}: {r['good']} of {r['of'] * r['calls']} {what} right, {r['clean']} of {r['calls']} calls wholly right, board named in {r['board']} of {r['calls']}\n    first call: {r['first']}")
    sys.exit()

now = tool("add_nodes", "after")
for name, change in (("as the app sends it (alphabetical)", as_sent), ("board first, fields in reading order", natural), ("fields described in words only", loose), ("in words, and the board required", loose_required), (FIXED, None)):
    if ONLY not in name: continue
    good = board = 0; shown = ""; VERSION = name
    for k in range(FIRST, FIRST + TRIES):
        offer = {"name": "add_nodes", "description": add["description"], "parameters": change(copy.deepcopy(add["inputSchema"]))} if change else {"name": "add_nodes", "description": now["description"], "parameters": now["inputSchema"]}
        raw, a = ask(offer, ASK, k)
        ns = [n for n in a.get("nodes") or [] if isinstance(n, dict)]
        if MODE == "mixed": good += sum(right(n) for n in ns)
        else: good += sum(n.get("title") == WANT.get(n.get("id")) and bool(n.get("url")) and bool(n.get("body")) for n in ns)
        board += a.get("board") == "Test"
        shown = shown or raw[:170]
    print(f"{name}: {good} of {(5 if MODE == "mixed" else 3) * TRIES} nodes right, board named in {board} of {TRIES} calls\n    first call: {shown}", flush=True)
