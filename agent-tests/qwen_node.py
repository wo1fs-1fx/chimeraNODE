#!/usr/bin/env python3
"""Qwen4 as an agent on chimeraNODE.

Chimera's own chat can't reach other apps, so this small loop gives its local Qwen4 model chimeraNODE's
real MCP tools (all of them, as any MCP client would see them), plus tools to read one PDF, and logs
every step.

    python3 qwen_node.py navigate ask_navigate.md --may-change my_board
    python3 qwen_node.py build    ask_build.md --pdf
    python3 qwen_node.py build    ask_fix.md --pdf --continue      (same conversation, next message)
    python3 qwen_node.py build    ask_build.md --pdf --resume      (pick up a run that stopped part-way)
    … --polite      (stop Qwen4 and wait whenever a Blender render or an Ollama model needs the memory)

CHIMERANODE picks another build of chimeranode, and CHIMERANODE_HOME another boards folder, for a try-out.

It writes <run>.log (one line a step), <run>.messages.json (the whole conversation) and <run>.answer.md.
"""
import argparse, base64, json, os, re, subprocess, sys, threading, time, urllib.error, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
QWEN = "http://127.0.0.1:8091"                       # the llama-server Chimera runs for this model
CHIMERA = "http://127.0.0.1:7470"
ENGINE = "qwen4-35b-a3b-q4"
NODE = os.environ.get("CHIMERANODE", "/Applications/chimeraNODE.app/Contents/Helpers/chimeranode")     # CHIMERANODE_HOME, if set, picks its boards
PAGES, PICTURES = os.path.join(HERE, "pdf/pages"), os.path.join(HERE, "pdf/pictures")

ap = argparse.ArgumentParser()
ap.add_argument("run"); ap.add_argument("ask")
ap.add_argument("--pdf", action="store_true", help="offer the tools that read the PDF")
ap.add_argument("--continue", dest="cont", action="store_true", help="carry on an earlier conversation")
ap.add_argument("--resume", action="store_true", help="pick up a run that stopped part-way, with no new message")
ap.add_argument("--compact", action="store_true", help="drop the steps before the latest request first, to make room")
ap.add_argument("--may-change", action="append", default=[], help="a board that exists already and may be changed")
ap.add_argument("--rounds", type=int, default=90); ap.add_argument("--minutes", type=float, default=50)
ap.add_argument("--effort", default="high")
ap.add_argument("--polite", action="store_true", help="step aside for renders and other models")
A = ap.parse_args()
path = lambda ext: os.path.join(HERE, f"{A.run}.{ext}")
logf = open(path("log"), "a")
T0 = time.time()

def say(*a):
    line = time.strftime("%H:%M:%S ") + " ".join(str(x) for x in a)
    print(line, flush=True); logf.write(line + "\n"); logf.flush()

# ── The engine ───────────────────────────────────────────────────────────────────────────────
def start_engine(wait=True):
    req = urllib.request.Request(f"{CHIMERA}/api/engines/{ENGINE}/start", data=b"", method="POST", headers={"X-Chimera": "1"})
    urllib.request.urlopen(req, timeout=60).read()
    for _ in range(80 if wait else 0):
        try:
            if b'"ok"' in urllib.request.urlopen(QWEN + "/health", timeout=2).read(): return
        except Exception: pass
        time.sleep(1.5)

paused, asking, waited = False, False, 0
def stop_engine():
    urllib.request.urlopen(urllib.request.Request(f"{CHIMERA}/api/engines/{ENGINE}/stop", data=b"", method="POST", headers={"X-Chimera": "1"}), timeout=60).read()

def keep_awake():                                    # Chimera stops an engine it thinks is idle
    while True:
        time.sleep(240)
        try: paused or (A.polite and busy()) or start_engine(wait=False)
        except Exception: pass

NEEDS_MEMORY = re.compile(r"(?m)^/Applications/Blender[^/\n]*\.app/Contents/MacOS/Blender\s.*-b\b|^/Applications/Ollama\.app/Contents/Resources/llama-server|^\S*ollama runner"
                          r"|^\S*bash (?!-)[^\n]*job_chain\w*\.sh\b")          # a series of renders: it waits while a model is loaded
def busy():
    return bool(NEEDS_MEMORY.search(subprocess.run(["ps", "-axo", "command"], capture_output=True, text=True).stdout))

def step_aside():
    """Qwen4 fills most of this Mac's memory. While something else needs it, stop Qwen4; go on after a quiet minute."""
    global paused, waited
    if not busy(): return
    t = time.time(); paused = True; say("  something else needs the memory: Qwen4 is stopped until it's done")
    stop_engine()
    quiet = 0
    while quiet < 60: time.sleep(3); quiet = 0 if busy() else quiet + 3
    start_engine(); paused = False; waited += time.time() - t; say(f"  going on after {(time.time() - t) / 60:.1f} min")

def watch():                                         # mid-answer too: the question is asked again afterwards
    while True:
        time.sleep(3)
        try:
            if asking and not paused and busy(): stop_engine()
        except Exception: pass

def pack(m):
    """Pictures are kept as file paths in the saved conversation, and read in here."""
    if not isinstance(m.get("content"), list): return m
    parts = []
    for p in m["content"]:
        if p["type"] == "picture":
            kind = "png" if p["file"].endswith("png") else "jpeg"
            data = base64.b64encode(open(p["file"], "rb").read()).decode()
            parts.append({"type": "image_url", "image_url": {"url": f"data:image/{kind};base64,{data}"}})
        else: parts.append(p)
    return {**m, "content": parts}

def ask_qwen(messages, tools):
    global asking
    body = json.dumps({"messages": [pack(m) for m in messages], "tools": tools, "max_tokens": 30000,
                       "chat_template_kwargs": {"reasoning_effort": A.effort}}).encode()
    for attempt in range(8):
        try:
            req = urllib.request.Request(QWEN + "/v1/chat/completions", data=body, headers={"Content-Type": "application/json"})
            asking = True
            return json.load(urllib.request.urlopen(req, timeout=1500))
        except urllib.error.HTTPError as e:
            say(f"  engine error {e.code}: {e.read()[:300]!r}")
            if e.code == 400: raise
        except Exception as e:
            say(f"  engine went away ({e}); starting it again")
        finally: asking = False
        if A.polite: step_aside()
        time.sleep(6)                                # it may still be shutting down
        try: start_engine()
        except Exception as e: say("  could not start it:", e)
    raise SystemExit("Qwen4 stopped answering")

# ── chimeraNODE's MCP server ─────────────────────────────────────────────────────────────────
class MCP:
    def __init__(self):
        self.p = subprocess.Popen([NODE, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.n = 0
        r = self.rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "qwen4", "version": "1"}})
        self.instructions = r["result"].get("instructions", "")
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n"); self.p.stdin.flush()
        self.tools = self.rpc("tools/list")["result"]["tools"]
    def rpc(self, method, params=None):
        self.n += 1
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.n, "method": method, "params": params or {}}) + "\n"); self.p.stdin.flush()
        return json.loads(self.p.stdout.readline())
    def call(self, name, args):
        r = self.rpc("tools/call", {"name": name, "arguments": args})
        if "error" in r: return "Error: " + r["error"].get("message", "?"), []
        text, pics = [], []
        for c in r["result"]["content"]:
            if c["type"] == "text": text.append(c["text"])
            elif c["type"] == "image":
                f = os.path.join(HERE, "pdf", f"{A.run}_board_{int(time.time())}.png")
                open(f, "wb").write(base64.b64decode(c["data"]))
                subprocess.run(["sips", "-Z", "1800", f], capture_output=True)
                pics.append(f)
        return "\n".join(text), pics

CHANGES = {"add_nodes", "update_node", "delete_nodes", "connect", "disconnect", "group_nodes", "set_cells", "tidy_board", "log_activity", "batch"}
mine = set(A.may_change)                             # boards this run may change

def refuse(name, args):
    """Keeps a run off the user's other boards and files. Says why, so it can carry on."""
    for op in [args] + [o for o in (args.get("ops") or []) if isinstance(o, dict)]:
        p = op.get("path")
        if p and not os.path.abspath(os.path.expanduser(str(p))).startswith(HERE): return f"This run may only write files in {HERE}."
        if op.get("op") in ("delete_board", "rename_board"): return "This run may not delete or rename boards."
    if name in CHANGES:
        b = str(args.get("board") or "")
        if not b: return "No board given, so this would change the board that is open in the app. Give \"board\"."
        slug = re.sub(r"[^a-z0-9]+", "_", b.lower()).strip("_")
        if slug not in mine: return f"This run may only change {', '.join(sorted(mine)) or 'a board it created'}, not '{b}'."

# ── Reading the PDF ──────────────────────────────────────────────────────────────────────────
def pdf_text():
    t = re.split(r"(?m)^=+ ?page ?(\d+).*$", open(os.path.join(HERE, "pdf/text.txt")).read(), flags=re.I)
    return {int(t[i]): t[i + 1].strip() for i in range(1, len(t) - 1, 2)}

def fn(name, about, props, need):
    return {"type": "function", "function": {"name": name, "description": about, "parameters": {"type": "object", "properties": props, "required": need}}}

PDF_TOOLS = [
    fn("read_pdf", "The text of the PDF's pages.", {"first": {"type": "integer", "description": "First page (1-12)"}, "last": {"type": "integer", "description": "Last page"}}, ["first"]),
    fn("look_at_page", "See a page of the PDF as a picture: its layout, photos, labels and charts.", {"page": {"type": "integer"}}, ["page"]),
    fn("list_pdf_pictures", "The photos inside the PDF, saved as files: page and full path of each.", {}, []),
    fn("look_at_picture", "See one of the PDF's photos.", {"file": {"type": "string", "description": "Full path, from list_pdf_pictures"}}, ["file"])]

def pdf_call(name, a):
    if name == "read_pdf":
        t = pdf_text(); lo = int(a.get("first", 1)); hi = int(a.get("last") or lo)
        return "\n\n".join(f"=== page {p} ===\n{t[p]}" for p in range(max(1, lo), min(12, hi) + 1)) or "The PDF has pages 1 to 12.", []
    if name == "look_at_page":
        p = int(a["page"]); f = os.path.join(PAGES, f"page_{p:02d}.jpg")
        return (f"Page {p}:", [f]) if os.path.exists(f) else ("The PDF has pages 1 to 12.", [])
    if name == "list_pdf_pictures":
        return "\n".join(f"page {int(f[5:7])}: {os.path.join(PICTURES, f)}" for f in sorted(os.listdir(PICTURES))), []
    f = str(a.get("file", "")); f = f if f.startswith("/") else os.path.join(PICTURES, f)
    if not (os.path.abspath(f).startswith(PICTURES) and os.path.exists(f)): return "No such picture; use a path from list_pdf_pictures.", []
    small = os.path.join(HERE, "pdf", "seen_" + os.path.basename(f))
    if not os.path.exists(small): subprocess.run(["sips", "-Z", "1100", f, "--out", small], capture_output=True)
    return os.path.basename(f) + ":", [small]

# ── The conversation ─────────────────────────────────────────────────────────────────────────
if A.polite: step_aside()
start_engine(); threading.Thread(target=keep_awake, daemon=True).start()
if A.polite: threading.Thread(target=watch, daemon=True).start()
mcp = MCP()
tools = [{"type": "function", "function": {"name": t["name"], "description": t["description"], "parameters": t["inputSchema"]}} for t in mcp.tools]
if A.pdf: tools += PDF_TOOLS
ask = open(os.path.join(HERE, A.ask)).read().strip()
LIMIT = 60_000                                       # agent apps cut long results too (Claude Code: 25,000 tokens)
def cut(text):
    if len(text) <= LIMIT: return text
    return text[:LIMIT] + f"\n[Cut here: the whole result is {len(text):,} characters, too long to show. Ask for less: the outline, a search, or one value.]"

def compact(messages):
    """Drops the steps before the latest request, as agent apps do when the window fills: the first request, the
    model's own summary of that work and everything since stay. Says how many messages went."""
    u = max(i for i, x in enumerate(messages) if x["role"] == "user")
    if u < 4: return 0
    done = messages[u - 1]
    note = "\n\n[The earlier steps were cleared to save room. Everything made so far is on the board; read_board shows it.]"
    keep = messages[:2] + [{"role": "assistant", "content": done["content"] + note}] + messages[u:]
    plans = [x for x in keep if x.get("reasoning_content")]
    for x in plans[:-2]: del x["reasoning_content"]
    gone = len(messages) - len(keep); messages[:] = keep
    return gone

if A.cont or A.resume:
    saved = json.load(open(path("messages.json"))); messages = saved["messages"]; mine |= set(saved["mine"])
    for x in messages:
        if x["role"] == "tool" and isinstance(x["content"], str): x["content"] = cut(x["content"])
else:
    messages = [{"role": "system", "content": "You are Qwen4, a local AI agent on this Mac. Work in steps with your tools until the job is finished. "
                 "Nobody can answer questions while you work. When you are done, reply with a short summary and no tool call.\n\n" + mcp.instructions}]
if not A.resume: messages.append({"role": "user", "content": ask})
if A.compact: say(f"  (cleared {compact(messages)} earlier messages to make room)")
save = lambda: json.dump({"messages": messages, "mine": sorted(mine)}, open(path("messages.json"), "w"), ensure_ascii=False, indent=1)
say(f"── {A.run}: {'picking up where it stopped' if A.resume else A.ask} · {len(tools)} tools · thinking {A.effort}")
made = 0
CLEARED = "[Old result cleared to save room. Call the tool again if you need it.]"
for r in range(1, A.rounds + 1):
    if time.time() - T0 - waited > A.minutes * 60: say("out of time"); break
    if A.polite: step_aside()
    t = time.time(); d = ask_qwen(messages, tools); c = d["choices"][0]; m = c["message"]; u = d["usage"]; made += u["completion_tokens"]
    msg = {"role": "assistant", "content": m.get("content") or ""}
    if m.get("reasoning_content"): msg["reasoning_content"] = m["reasoning_content"]
    if m.get("tool_calls"): msg["tool_calls"] = m["tool_calls"]
    messages.append(msg)
    say(f"[{r}] {time.time() - t:.0f}s · {u['prompt_tokens']} in, {u['completion_tokens']} out · {c['finish_reason']}")
    if u["prompt_tokens"] + u["completion_tokens"] > 100_000:         # its window is 131,072 tokens
        gone = compact(messages)
        if gone: say(f"  (window nearly full: cleared {gone} earlier messages)")
        old = [] if gone else [x for x in messages if x["role"] == "tool"][:-6]; n = 0
        for x in old:
            if x["content"] != CLEARED and (isinstance(x["content"], list) or len(x["content"]) > 1500): x["content"] = CLEARED; n += 1
        if n: say(f"  (window nearly full: cleared {n} old tool results)")
    if not m.get("tool_calls"):
        save()
        if c["finish_reason"] == "length":
            messages.append({"role": "user", "content": "Your reply was cut off because it was too long. Carry on, in smaller steps."}); continue
        open(path("answer.md"), "a" if A.cont else "w").write((m.get("content") or "").strip() + "\n\n")
        say("DONE"); break
    for call in m["tool_calls"]:
        name = call["function"]["name"]; raw = call["function"]["arguments"] or "{}"
        try: args = json.loads(raw) if isinstance(raw, str) else raw
        except ValueError as e: args = None; text, pics = f"Error: the arguments were not valid JSON ({e}). Nothing was done.", []
        if args is not None:
            stop = refuse(name, args) if name not in {t["function"]["name"] for t in PDF_TOOLS} else None
            if stop: say("  REFUSED", name, stop); text, pics = "Error: " + stop, []
            else:
                try:
                    text, pics = pdf_call(name, args) if name in {t["function"]["name"] for t in PDF_TOOLS} else mcp.call(name, args)
                    if name == "create_board":
                        b = re.search(r"\(id ([a-z0-9_]+)\)", text)
                        if b and "already exists" not in text: mine.add(b.group(1))
                except Exception as e: text, pics = f"Error: {e}", []
        if len(text) > LIMIT: say(f"  (result cut: {len(text):,} characters)"); text = cut(text)
        messages.append({"role": "tool", "tool_call_id": call["id"],
                         "content": [{"type": "text", "text": text}] + [{"type": "picture", "file": f} for f in pics] if pics else text})
        say(f"  {name} {json.dumps(args, ensure_ascii=False)[:230]}"); say(f"    → {text[:260]!r}{' +picture' if pics else ''}")
    save()
else: say("out of rounds")
save(); mcp.p.stdin.close()
say(f"{(time.time() - T0 - waited) / 60:.1f} min{f' and {waited / 60:.1f} waiting' if waited else ''} · {made} tokens written · {sum(1 for m in messages if m['role'] == 'tool')} tool calls in the conversation")
