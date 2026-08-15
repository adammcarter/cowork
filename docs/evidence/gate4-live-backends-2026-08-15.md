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

---

# The CLI transport, live — added 14:29 BST

The gap named above is now half closed: a **real agent process on this machine**,
spawned by the shipped binary into a directory cowork provisioned for it.

`claude`, with `workspace: "provisioned"`.

```
  state: succeeded
  verdict: succeeded (declared)          <- a STRONGER strength than the
                                            endpoint's finish_reason_only
  containment: clean                     <- cowork searched and found no
                                            survivor, rather than assuming
  workspace: /Users/adamcarter/.cowork/dispatches/workspaces/d_E44C3D78-…
  output: complete
  usage: not_reported                    usage-source: cli.usage_not_supported
  continuation-handle: present           continuation-witness: proven
  output-dropped-bytes: 59733            <- bounded capture, SAID OUT LOUD
```

**And the work was actually done**, which is the half that matters — an exit
code with no file is not proof:

```
  -rw-r--r--  18 bytes  proof.txt
  GATE4-CLI-7c30-OK
```

Three things worth naming, each cowork being careful rather than convenient:

- **`succeeded (declared)`, not `exit_code_only`.** The worker declared its own
  outcome and cowork recorded which channel that came from.
- **`containment: clean`** is a search that ran and found nothing, never a
  constant. ADR 022's whole point.
- **`output-dropped-bytes: 59733`.** Nearly 60 KB of the agent's chatter was
  bounded away, and the record says exactly how much rather than presenting a
  truncated transcript as whole.

## Two honest observations

**The agent's environment left a directory the task did not ask for.** The task
said *"do not create anything else"*, and a `.remember/` directory appeared
beside `proof.txt`. It is the agent's own session hooks, not the agent obeying
or disobeying — and a `SessionEnd` hook failed outright on stderr
(`node: command not found`) without touching the verdict. Cowork judged the
work, not the noise around it, which is right.

**THE INSTALLED BINARY IS TEN COMMITS BEHIND MAIN.** `~/.cowork/bin/cowork` was
built at 04:45 today; main is now `bf069d1`. The visible tell is in the status
above: there is no `workspace-semantics:` line, because that behaviour landed at
`b3359c9` this afternoon.

So this whole live pass proves the binary **as shipped this morning**, which is
the honest thing for it to prove and worth stating rather than quietly
re-installing mid-evidence. Everything since is covered by 2,906 tests and by
the mutation sweep, and by nothing live. The next live pass should run against a
freshly installed binary and say so.
