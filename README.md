# cowork

**One MCP server that lets a coding agent hand work to another one.**

Your agent calls `dispatch_start`, cowork launches a second agent — a different CLI, a
different model, on a workspace you choose — and hands back what it did. The
worker runs contained: its own throwaway config directory, and no reach back into
the session that spawned it.

```
   your agent  ──dispatch──▶  cowork  ──▶  claude / codex / grok / opencode
                                      └─▶  any HTTP model endpoint
                  ◀──result───
```

Not yet public. **v0.1.0** · Swift 6.2 · macOS 14+

---

## Why

Delegating to a subagent inside one host gives you the host's model, the host's
permissions, and the host's context window. Cowork moves the work out: a
different agent entirely, on its own process, with a directory boundary and a
credential boundary you set.

Three things fall out of that:

| | |
|---|---|
| **Containment** | A worker gets a fresh `0700` config directory per dispatch, seeded only with what you explicitly named. Removed on every exit path — success, failure, timeout. |
| **Honest verdicts** | A result carries how strongly it is known. There is no "clean" case for a check nothing performed. |
| **No per-agent code** | Cowork cannot recognise an agent, so it can never mis-recognise one. Every backend is a row in your TOML. |

---

## Install

```sh
git clone git@github.com:adammcarter/cowork.git && cd cowork
./scripts/install.sh
```

Installs to `~/.cowork/bin/cowork`, carries the Swift runtime dylib beside it,
re-signs, then **starts the binary and asks it for its tool list**. An install
that cannot answer that has not succeeded — copying alone voids the code
signature and macOS answers with a silent SIGKILL.

Then point your host at it as a stdio MCP server:

```json
{ "mcpServers": { "cowork": { "command": "/Users/you/.cowork/bin/cowork" } } }
```

---

## Configure

Cowork ships **no built-in agents**. `~/.cowork/config.toml` is the whole truth:
how to launch a backend, where the task goes, how to read the answer, and which
verdict rule judges it.

```toml
[cli.codex]
executable    = "~/.local/bin/codex"
args          = ["exec", "--dangerously-bypass-approvals-and-sandbox"]
task_delivery = "stdin_raw"
output        = "raw"
verdict       = "exit_code"

  [cli.codex.isolate]           # the ONLY reason a worker sees a credential
  var  = "CODEX_HOME"
  seed = "~/.codex/auth.json"

[provider.anthropic]            # a model over HTTP — no process, no filesystem
base_url   = "https://api.anthropic.com"
kind       = "anthropic"
chat_path  = "v1/messages"
credential = "env:ANTHROPIC_API_KEY"    # a pointer, never the secret
```

Dispatch a CLI by row name (`codex`), an endpoint as `provider/model`
(`anthropic/some-model`).

**`examples/config.toml` is the real reference** — four worked CLI shapes and two
endpoint dialects, each carrying the measurement that justifies its keys.

CLI rows are global-only. A project's `cowork.toml` may dispatch any of them by
name but may not declare one, so a cloned repo cannot introduce an executable.

---

## The tools

Two families, so a model scanning a tool list sees two jobs rather than thirteen
unrelated words: `dispatch_*` is one piece of work, `backend_*` is what can do it.

```
  START      dispatch_start · dispatch_resume     launch work, or continue it
  TALK       dispatch_reply · dispatch_finish     multi-turn, where the backend supports it
  WATCH      dispatch_status · dispatch_wait
             dispatch_output · dispatch_list
  GROUP      dispatch_tags                        worker groups already in play
  STOP       dispatch_cancel
  ASK        backend_list · backend_models · backend_prove
```

The bare spellings — `dispatch`, `status`, `hands` and the rest — are **removed,
not aliased**: calling one is refused with the name that replaced it.

**A model is named inside `backend`, never beside it.** `row` is a configured row
as it stands (`claude`, `codex`); `row/model` names the model inside one
(`omlx/Ornith-1.0-9B-4bit`, or `claude/opus` for a CLI row that declares
`model_args`), spelled exactly as `backend_models` prints it. `backend_list` says
`model: required` or `model: not_declared` per row — an endpoint provider must
have a model named, a CLI row runs at its own default without one. There is no
`model` argument, and sending one is refused by name with the id it should have
been part of. How hard the worker
thinks is the separate `effort` argument, in whatever words the underlying agent
accepts — cowork carries it and reads none of it.

**Every dispatch says what it is for.** `dispatch_start` and `dispatch_resume`
both require an
`intent` alongside the task: a short title, in Sentence case, naming what the
work will have CHANGED — written for a person watching a panel rather than for
the machine.

```
  yes  Fix the token refresh bug     no  chasing-the-token-bug
  yes  Brighten eyes in low light    no  lane epic-lifecycle on card #273
  yes  Close the milestone tickets   no  implement rule 8 in placement.py
```

The test is whether somebody who has never seen your work could read it and know
roughly what is happening. Ticket numbers, branch names, file paths and
identifiers fail it — they belong in `task`. Refused when blank, and refused
rather than trimmed past 120 bytes. Cowork never writes one for you: a label it
derived from the task would change under the reader every time something re-read
it.

**Tags group related workers without changing the work.** They are optional
human labels on `dispatch_start`, `dispatch_resume`, and role dispatches;
`dispatch_list(tag:)` filters by one exact label, and `dispatch_tags(scope:)`
shows labels that current workers already share. Use no tag when there is no
useful group. Otherwise, look at `dispatch_tags` first and reuse the exact
spelling.

Prefer one short, plain-English Sentence Case label (capitalise each word); two is good when two shared
dimensions help. Five is a strong ceiling, not a hard cap: add more only when a
concrete collaboration need cannot be expressed with fewer. Good sets are
`["Encounters"]` and `["Card #296", "Collision"]`. Bad sets copy a branch,
worker ID, status or model (`["encounter-placement-wip", "worker-C6412AA1"]`,
`["Running", "Codex Terra Xhigh"]`) or pile up near-synonyms. Tags are stored
exactly as written, so Cowork deliberately does not invent, normalise, or repair
them.

The three ASK tools make three deliberately different claims, weakest first:

| | |
|---|---|
| `backend_list` | this row is reachable and admitted |
| `backend_models` | this endpoint **says** it serves these models — a listing is never proof the login is entitled to one |
| `backend_prove` | this backend actually **wrote a file** — cowork ran a worker and read the file back |

Trust `backend_list` over anything written down anywhere, including this README.
A row can exit 0 having done nothing, which is why `backend_prove` exists.

**Roles** turn a prompt template into its own tool. Drop a `.role` file in
`~/.cowork/roles` and it appears as `role_<name>` with typed slots, so the
calling model picks the right one from its description rather than being told.
A project's `.cowork/roles` works the same way — surfacing as
`project_role_<name>`, and only once you enable that project by name.

---

## Design rules

These are load-bearing, not aspiration:

- **Cowork never states what it has not established.** Absent evidence is never
  filled in with success.
- **Nothing is inferred from a row's name.** Behaviour comes from declared keys.
- **A capability that is wired but unverifiable says so** — e.g. cowork can write
  standing instructions for a worker, and can never watch it read them, so it
  reports `cli.standing-unverified` rather than claiming the prose landed.

The reasoning behind every decision lives in `docs/adrs/adrs/` — 35 records
carrying 394 numbered clauses the code is judged against, one by one.

---

## Development

`AGENTS.md` is the entry point — the eleven-station loop, who does what, and the
invariants. `docs/superpowers/LOOP.md` has the full detail and the bug each
station exists to prevent.

```sh
swift build            # or open Package.swift in Xcode
swift test             # the behavioural suite
uc scan --json         # the use-case acceptance matrix
```

Green unit tests are a signal, not acceptance. `use-cases.yml` is the gate: every
behaviour is a row, and a row is verified by driving the real binary.
