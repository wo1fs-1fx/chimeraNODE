# Tool calls with a local model

A local model kept getting chimeraNODE's agent tools wrong, and the way the tools were described turned out to be
the cause. This is what went wrong, what fixed it and the tests that show it, written down for anyone testing tool
calls in another app, such as Chimera.

**Setup:** Qwen4 35B A3B at 4 bits (`qwen4-35b-a3b-q4`), run by Chimera's own llama-server (1.1.1-dev) on an M4 Max
with 36 GB, and called at `/v1/chat/completions` with `tools`, at a temperature of 1.0. December 2026. Claude's calls
aren't held to a schema like this, so none of these faults show up when Claude tests a tool.

## Eight rules

1. **Declare every argument the tool takes.** One that's only mentioned in the description can't be written.
   `update_node` declared `board` and `id` and named the rest in its text. Qwen4 knew what it wanted to change, but
   sent `{"id":"capex_2026","board":"Test","board":"Test",…` until it was cut off, or a call with nothing in it. In a
   real job all 13 of its calls to that tool arrived empty, 6 of them in the first request.
2. **Don't declare the fields of objects inside a list.** Give the item no `properties` and describe the fields in
   words. Declared fields have to come in the order they're declared. One written out of turn can't use its own name,
   so it arrived as `input2`, `body_` or `kind ` and the app dropped it. A better order doesn't help: any order breaks
   when the request comes in another one.
3. **Mark an argument `required` if a call without it does harm.** While `board` was optional, Qwen4 left it out in 14
   of 40 calls, although the request named it. The change then goes to whichever board is open. Required: none of 96.
4. **Let the reply tell an empty call from a finished one.** `update_node` answered an empty call with "No change",
   which the model read as done. Now it's an error that lists what arrived and which fields there are, and a mistyped
   field gets a warning with the right name.
5. **Don't let one bad item cost the whole call.** One link to a node that didn't exist yet refused everything sent
   with it: two calls of about 3,850 tokens each in one job, a minute and a half of writing. Now the rest is kept and
   the reply lists the links still to make. The same goes for a picture that can't be found, or a change to a node that
   isn't there. Let the steps of a batch come in any order too: Qwen4 sent links ahead of the nodes they go to. And take
   what's clearly meant: it once closed a list of 22 nodes after two, so the other 20 came as steps of the batch with no
   `op`. That refused the whole batch, 2,800 tokens. Now they're added.
6. **Make the short form of a big result the default, and say that it's shorter.** Reading a 161-node board as JSON took
   59,019 tokens, and Qwen4 chose JSON for 5 of its 9 reads. Without spacing, positions and dates it takes 19,257. The
   plain outline takes 14,212.
7. **Don't leave to the guide what the tool can do itself.** The guide said that a live value in a text brings its own
   unit, and showed the wrong way as a warning: `not "{{mats}} mats"`. Qwen4 read it and still wrote the unit again after
   11 of 24 values ("1,320 mats mats"). Now the app leaves the second one out: 9 of 26 in the next run.
8. **Let the reply name what doesn't work.** Qwen4 sent `41*400` without the `=`, so the formula that added it up had an
   error. The reply was a plain "Added 23", and it found out six calls later, when it read the whole board. Now the
   reply to the call itself names both. Worst is what goes wrong without an error: "~1,800" in a table was text, `SUM`
   skips text as Excel does, and a total came to 3,417 instead of 5,517. Now it counts as a number.

`"additionalProperties": true` is not a way round rules 1 and 2. The old tools had it in both places. It didn't let
undeclared arguments through, and inside lists it's probably what let the mangled names through.

## The numbers

The same request each time, with only the description of the tool changed. "Right" means a node's fields arrived under
their own names, with the title and values that were asked for. (A source's address and text only had to be there.)

| `add_nodes`, a list of objects | Three sources | Values, a formula, a table and a linked note | Names the board |
|---|---|---|---|
| Before: fields declared, in alphabetical order | 33 of 36 | 16 of 40 | 11 of 20 calls |
| Fields declared in reading order, board required | 0 of 12 | 6 of 20 | 8 of 8 |
| Fields described in words | 36 of 36 | 38 of 40 | 15 of 20 |
| Fields in words, board required | 108 of 108 | 40 of 40 | 44 of 44 |
| **After: as the fixed app sends it** | 105 of 108 | 40 of 40 | 44 of 44 |

| `update_node`, a tool's own arguments | The edit arrives |
|---|---|
| Before: only `board` and `id` declared | 0 of 8 |
| The same description, with the fields declared | 8 of 8 |
| **After: as the fixed app sends it** | 8 of 8 |

The three misses in the last `add_nodes` row are one call: well formed, but with three made-up trucks in place of the
sources it was given. That's the model, not the description, and it's why one try per version says little. Use at least
eight, each with its own seed.

**Why it happens.** llama-server holds the model to a grammar made from the tool's schema, so it can only write what the
schema allows. That a tool's own arguments may come in any order, while the fields inside a list may not, is what these
tests measured. llama.cpp's own notes (`grammars/README.md`) don't mention it, so check it again after updating llama-server.

## A whole job, before and after

The same request to the same model, with the app's real tools (`qwen_node.py`): turn a 12-page PDF brief with 14 pictures
and 59 sources into a board.

| | Before | After | After, again |
|---|---|---|---|
| Tool calls | 90 | 43 | 47 |
| Tokens written | 62,714 | 35,661 | 37,422 |
| Minutes answering | 27 | 10 | 10 |
| `update_node` calls that arrived empty | 6 of 6 | 0 of 1 | 0 of 7 |
| Pictures with 80 characters of text and two linked notes or numbers | 1 of 14 | 14 of 14 | 13 of 14 |
| Sections with an introduction | 0 of 15 | 8 of 8 | 8 of 8 |
| Facts from the brief on the board | 104 of 105 | 102 of 105 | 104 of 105 |
| Facts linked to the right source | 66 of 74 | 67 of 74 | 72 of 74 |
| Web addresses copied exactly | 56 of 59 | 55 of 59 | 55 of 59 |

The better tools, and a guide that says how people read a board, made Qwen4 quicker and the board better organised. How
much of the brief it got right hardly changed, though the last run linked more facts to the right source. These are single
runs, and part of the time of "Before" went on reading a long conversation again.

"After" is where rules 7 and 8 come from, so only "After, again" had them. That one in turn showed the list closed too
early and the total without an error. Played back against the app as it is now, its calls all go through and the total is
right at once.

## For tests against Chimera's engines

**Chimera stops an engine that another program is using.** `idleLoop` in `app/engines.go` (line 2909 in 1.2.0, commit
04a4faf) only counts requests that go through Chimera. A test that calls the engine's own port is cut off 20 minutes
after the engine started, even in the middle of an answer. The request ends with a 503, "server is shutting down", and
loading the model and reading a long conversation again takes two to three minutes. The scripts here start the engine
again and repeat the question. Asking the server whether it's busy before stopping it (llama-server has `/slots` for
that) might be a proper fix. That's untried.

## Run it

```bash
python3 agent-tests/schema_order_test.py report           # counts the recorded calls again; needs no model
python3 agent-tests/schema_order_test.py update 8         # update_node, 8 tries for each description
python3 agent-tests/schema_order_test.py add 12 fixed     # add_nodes, only as the fixed app sends it
python3 agent-tests/schema_order_test.py mixed 8 fixed    # the same, with mixed nodes
```

All but `report` need the engine on `127.0.0.1:8091` (`QWEN` in the script). They only read the model's calls: nothing is
sent to chimeraNODE. New calls are added to `schema_order_calls.jsonl`, so copy that file first to keep the recorded ones
apart.

**For another app:** save its `tools/list` result in the place of `tools_before_fix.json`, write a request with one right
answer (`ASK`), and a check that compares the call with it (`right`). Then change one thing about the description at a time.

| File | What it is |
|---|---|
| `schema_order_test.py` · `.txt` | the test, and its results |
| `schema_order_calls.jsonl` | every call Qwen4 made in it, as it came (160) |
| `tools_before_fix.json` · `tools_after_fix.json` | chimeraNODE's tools as an MCP client sees them, before and after |
| `qwen_node.py` | gives Qwen4 the app's real MCP tools for a whole job, and logs every step. Its PDF tools need a `pdf/` folder that isn't included |
| `count_calls.py` | counts what became of the calls in such a log |

In the app, the tools are in `Sources/NodeCore/AgentTools.swift`. The test `toolsCanBeCalledByModelsHeldToTheirSchemas` in
`Tests/NodeCoreTests/AgentTests.swift` keeps them this way.
