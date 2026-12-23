#!/usr/bin/env python3
"""Counts what became of Qwen4's calls in its first go at a job, from the run's log.
   python3 count_calls.py ../qwen4-grid/build.log ../qwen4-grid/rebuild.log"""
import collections, re, sys
for path in sys.argv[1:]:
    lines = open(path).read().splitlines(); tools = collections.Counter(); bad = []; empty = refused = blank = 0; start = end = None; words = 0
    call = None
    for l in lines:
        m = re.match(r"(\d\d):(\d\d):(\d\d) (.*)", l)
        if not m: continue
        t = int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]); rest = m[4]; start = t if start is None else start; end = t
        if s := re.search(r", (\d+) out", rest): words += int(s[1])
        if rest.strip().startswith("REFUSED"): refused += 1; bad.append(rest.strip()[:150])
        if c := re.match(r"\s{2}([a-z_]+) (\{.*|null)", rest): call = c[1]; tools[call] += 1; args = c[2]
        if r := re.match(r"\s{4}→ ['\"](.*)", rest):
            if call == "update_node" and "No change" in r[1]: empty += 1
            elif r[1].startswith("Error") or "had nothing in" in r[1] or "ignored '" in r[1] or "needs \"board\"" in r[1]: bad.append(f"{call}: {r[1][:170]}")
        if rest.strip() == "DONE": break                                      # the first request only
    print(f"\n{path.split('/')[-1]}: {(end - start) % 86400 / 60:.0f} minutes, {words:,} tokens written, {sum(tools.values())} calls: " + ", ".join(f"{n} {k}" for k, n in tools.most_common()))
    print(f"   update_node calls that arrived empty: {empty} of {tools['update_node']} · refused for want of a board: {refused} · other trouble: {len(bad) - refused}")
    for b in bad: print("   -", b)
