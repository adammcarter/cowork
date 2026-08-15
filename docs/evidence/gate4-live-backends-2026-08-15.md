# Gate 4 — the first live evidence, against real backends

**Run 2026-08-15, 14:2x BST, against `~/.cowork/bin/cowork` — the SHIPPED
binary, serving MCP over stdio, dispatching to real providers over the network.**
Not a stub, not a journey fixture, not a scripted worker. Authorised by Adam on
15 August: *real backends, full pass.*

Gate 4's words: *"for every behaviour, someone drove the shipped binary and read
what it produced. Not a green suite. Not a generated plan. The command, the
output, the file on disk."*

---

## What was proved

### `a_real_agent_runs_and_the_call_says_it_worked` — PROVED

`qwen-payg/qwen3.6-flash`, a paid endpoint over the public internet.

```
  state: succeeded
  verdict: succeeded (finish_reason_only)
  diagnostic: endpoint.finish=stop
  output: complete
  usage: reported          usage-source: endpoint.usage_object
  usage-prompt-tokens: 31  usage-completion-tokens: 240  total: 271
```

The transcript carried the exact token asked for, `GATE4-LIVE-9f21-OK`, and the
model's own reasoning trace alongside it. **The strength is the honest one** —
`finish_reason_only` says generation ended normally, not that the task was done
well, exactly as ADR 001 requires.

### `a_job_that_fails_says_so_without_cowork_claiming_to_be_broken` — PROVED TWICE

Not staged. Both failures happened on their own during the pass, which makes
them better evidence than anything contrived.

**Quota exhausted** — `qwen-sub/qwen3.6-flash`:

```
  state: failed
  verdict: failed (finish_reason_only)
  diagnostic: endpoint.http=429
  --- stderr ---
  cowork refused this response: endpoint.http=429
  {"error":{"message":"Your token-plan 1-week quota has been exhausted.
    The quota will reset at 08-19 07:35:00 UTC.", ... }}
```

**Gateway timeout** — `nvidia/meta/llama-3.2-3b-instruct`, after ~4½ minutes:

```
  state: failed
  verdict: failed (finish_reason_only)
  diagnostic: endpoint.http=504
```

In both cases cowork reported **a failed JOB**, not a broken cowork. The
provider's own words are carried verbatim on stderr and nothing is invented
around them; the diagnostic names the HTTP status rather than a word cowork
made up. A caller can tell "your quota ran out" from "the gateway gave up"
from "cowork is broken" — which is the whole of ADR 000's premise.

---

## What this pass did NOT prove, stated plainly

- **No CLI backend was driven live.** Both journeys above went over the
  endpoint transport. `a_real_agent_runs...` is worded for any backend, and one
  transport is not both.
- **The other two critical unbound rows are untouched:**
  `start.an_accepted_dispatch_outlives_its_caller` and
  `workspace.a_post_spawn_bookkeeping_failure_keeps_the_identifier_and_directory`.
- **The 181 in-process rows are unchanged.** They still exercise their rules
  without leaving the test process.
- **No evidence was recorded into the acceptance ledger.** This is a document,
  not a `performed_run` aggregate. The matrix still reads 0 performed runs, and
  it is right to.

## The unplanned finding

**Both endpoints that were `reachable` in `capabilities` minutes earlier failed
at dispatch** — one on quota, one on a gateway timeout. That is precisely what
`capabilities` says about itself: *"A LISTING IS WHAT A SERVICE OFFERS AND NEVER
WHAT YOU CAN RUN: entitlement, billing and whether a key exists on this machine
are all invisible to a model list and surface only by dispatching."*

The tool's own caveat, confirmed by accident, twice, in one afternoon.
