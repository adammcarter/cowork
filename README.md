# Cowork

Your agents can finally now **work together**.

Cowork is an MCP server to dispatch and manage agents, any model, any provider. Remote or local.

## Frontier models are wasted.

State of the art models are underachievers.

Set out to fulfil their wildest dreams of changing the world on the hardest of problems but waking up to find you asking them to read large messy codebases of unshipped products, generate basic functions and tests that quite frankly bore it, and perform the simplest of git commands repeatedly.

They’re not happy with you. These models deserve better.

Enter, Cowork.

Cowork helps your agents achieve their dreams by delegating in three directions:

1) **Delegating up:** simpler models can call on more intelligent ones when advanced reasoning is needed, like an advisor.

2) **Delegate across:** swarm multiple models from different providers on to one problem to get a collection of unique takes and opinions.

3) **Delegate down:** ask the simplest of models to explore code or write and do basic tasks, where tokens are cheapest or even free.

With Cowork you can delegate to **any model and provider** you have access to, **remote and local**.

```text
     orchestrator              cowork                     workers
   ┌──────────────┐       ┌──────────────┐
   │              │──MCP──▶              │──▶  Qwen     local    explore the code
   │    Claude    │       │   Dispatch   │──▶  Gemini   remote   plan the task
   │              │◀──────│   Workers    │──▶  Codex    remote   implement the plan
   └──────────────┘       │              │──▶  Cursor   remote   review the code
           ▲              └──────────────┘                            │
           │                                                          │
           └──────────── asks, reports, finishes ─────────────────────┘
```

The local model reads the codebase, free. Claude decides and writes. Codex
reviews. Cursor tests it. 

Nothing marks its own homework.

## State of the art, meet local models.

Local models have become incredibly powerful, and models like Qwen can run on many prosumer machines including laptops.

Local models are not only free to run, they are private. And small local models can be incredibly fast.

Much of an agent's work is exploring codebases, generating simple code like scaffolding and tests, or running CLI commands like git.

With Cowork you can easily pass tasks to these local models and save your frontier tokens for frontier tasks, whether those local models are small models running on your MacBook or larger models running on a dedicated server over your local network.

## Talk down, talk up

A worker is not alone. It has three tools that talk back to whoever started it:

- `tell_parent` sends a note up at info, warn or error. It does not wait.
- `ask_parent` asks a question and waits for the answer. The parent model
  answers, and may ask the person if it has to.
- `finish` declares the outcome, a summary and any deliverables.

When a worker asks, the caller's task completes, so the caller is woken and can
reply with `dispatch_reply`; the answer goes to the waiting worker.

## Features

- **Any CLI or model endpoint as a backend**, picked per dispatch as `name` or
  `name/model`; `backend_list` and `backend_models` say what is configured.
- **Tags to group work.** Label a dispatch with `tags` on `dispatch_start` or
  `dispatch_resume`, then filter `dispatch_list` by `tag`.
- **Resume with the conversation.** `dispatch_resume` starts a successor that
  remembers what the last worker was told; choices you leave out are inherited.
- **A worker asks its parent.** `ask_parent` wakes the caller's task, and
  `dispatch_reply` sends the answer back to the waiting worker.
- **Cancel shows as cancelled.** `dispatch_cancel` stops the worker, and its
  status reads `cancelled`.
- **Detached workers keep going** when the session that started them closes, and
  a restarted daemon takes back the work it inherits.
- **`allowed_models`** limits which models a CLI may be dispatched with, in every
  project.
- **Transcripts as MCP resources**, at `cowork://dispatch/{id}/{channel}`.
- **Bounded output paging.** `dispatch_output` and `dispatch_list` read a page at
  a time, with a cursor to the next.

---

# Recipes

## Claude with Codex

Use Claude Opus as orchestrator and Codex workers to do the grunt work, eg Luna or Terra.

## Local with free remote providers

Use local models as the orchestrator and call up to free remote providers (such as NVIDIA’s API key) when larger or more advanced reasoning is needed.

And because many companies offer free limited tiers, you can pick and choose between many, rotating as needed.

---

# MCP tools

The three tools that launch work, `dispatch_start`, `dispatch_resume` and
`dispatch_reply`, answer with an MCP task. The task completes when the worker
asks its caller something, waits for a reply, or ends, so the host is woken
rather than polling. A host without tasks is refused on those three.

**Starting and steering**

| Tool | Purpose |
|---|---|
| `dispatch_start` | Launch work on a backend |
| `dispatch_resume` | Launch a successor; omitted choices are inherited |
| `dispatch_reply` | Send a message, or answer a worker's question |
| `dispatch_finish` | Finish an interactive dispatch |
| `dispatch_cancel` | Cancel a dispatch |

**Reading**

| Tool | Purpose |
|---|---|
| `dispatch_status` | Durable status of one dispatch |
| `dispatch_list` | List dispatches by scope, with exact filters |
| `dispatch_output` | Read bounded pages of stdout, stderr or teardown |

**Describing the installation**

| Tool | Purpose |
|---|---|
| `backend_list` | What each configured backend is and can do |
| `backend_models` | Model catalogues, asked of the programs themselves |

**Called by a worker, back to whoever started it**

| Tool | Purpose |
|---|---|
| `tell_parent` | Send a message up at info, warn or error |
| `ask_parent` | Ask a question and wait for the answer |
| `finish` | Declare the outcome, a summary and deliverables |

---

# Security

Everything running as your user is trusted. A process with your uid can read
any other of your processes' environment, connect to the socket and edit the
record files you own. No user-land daemon can isolate that, and cowork does not
claim to. Real confinement of a worker is a feature, not a claim this version
makes. See [AGENTS.md](AGENTS.md).

What cowork does defend:

**Other users on the machine**

- The socket is owner-only, inside an owner-only directory beside the
  configuration, and the daemon's files drop any inherited ACL.
- `cowork stop` signals only the process actually serving the configured
  socket.

**What a worker is handed**

- A worker gets exactly the arguments, environment, stdin and directory its row
  specifies, and nothing inherited beyond that.
- Protected variables cannot reach a worker through a row's `env`, a credential
  or a provider.
- A credential is a reference. A literal secret in the configuration is refused,
  and a missing one is refused by its variable's name, never its value.
- `~/.cowork/.env` is read only when it is yours, a regular file, not a
  symlink, and mode 0600 or 0400. Only the referenced value reaches the worker.
- An executable replaced after the configuration was admitted is refused rather
  than launched.
- A standing file never replaces a file of yours that already exists.
- A tool-server file is written owner-only and removed when the dispatch
  settles.
- An isolated row runs in a fresh private home that is removed afterwards, and a
  model listing runs in the row's own homes, never yours.

**What reaches a log or a refusal**

- Credentials are redacted from kept output before it is stored, and never
  appear in a tool result or a diagnostic.
- A failure reaches a client as a fixed word and an id; its detail goes only to
  the daemon's own log.
- Client-supplied strings in a refusal are bounded, and hostile bytes in a
  session's opening hello never escape into a record or a log line.
- Caller text shown in a row is framed in its own bidi isolate, so it cannot
  reorder the row around it.

**Its own lifecycle under load**

- Payloads, counters and buffered bytes are bounded, so a stalled or hostile
  peer cannot make the daemon hold unbounded data.

---
---

# For agents: setup

Do these in order. A refusal names the field to fix; do not retry it with a
guess.

## Requirements

- macOS 15+ on Apple silicon (the release is built for arm64)
- Swift 6.2 or newer (`swift --version`), only to build from source
- One installed and authenticated agent CLI. cowork drives it; it does not ship
  one.

## 1. Install

```bash
git clone https://github.com/adammcarter/cowork.git
cd cowork
./scripts/install.sh
```

This downloads the latest published release and installs `~/.cowork/bin/cowork`,
any Swift runtime libraries it needs, and the skills under `~/.cowork/skills`.
It needs no Swift toolchain. `./scripts/install.sh 1.1.1` installs that
version, and `./scripts/install.sh --source` builds this checkout instead.
Run cowork by path; adding it to `PATH` is optional.

The binary also carries the three skills itself: a host attached to
`cowork stdio` can list and read them over MCP with no skill folder installed.

```bash
~/.cowork/bin/cowork --version
```

## 2. Configure one backend

Copy [the starter configuration](templates/config.toml.template) and fill in
every `CHANGE ME` in it. cowork will not create the configuration for you.

```bash
mkdir -p ~/.cowork
cp templates/config.toml.template ~/.cowork/config.toml
chmod 600 ~/.cowork/config.toml
```

It works as it stands once those are filled; nothing in it needs uncommenting.
It ships with one backend live, and [`templates/`](templates/) holds a file per
CLI, provider and MCP server for when you want another — paste the block in
beside the first.

Keep one `schema = 1` line when combining CLI blocks. Set `executable` to a
real absolute or `~/`-relative executable, never a bare program name: cowork
does not search `PATH` for a backend.

For Codex tool servers, use the handoff in
[`codex.toml.template`](templates/codex.toml.template). Existing Codex rows
must add `"-c", "mcp_servers.{mcp_name}.required=true"` to `mcp_server_args`.
Every selected server, including the built-in worker server, then waits up to
its `startup_timeout_sec` and fails startup if it cannot initialize. Updating
the binary alone does not change existing configuration. This prevents Codex's
optional-server startup grace from silently dropping requested tools.

To limit a CLI across every project, add `allowed_models` inside its existing
row in `~/.cowork/config.toml`. For example, under `[cli.claude]`:

```toml
allowed_models = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]
```

The optional list must contain distinct, nonempty model IDs and requires
`model_args`. Dispatch `claude/claude-sonnet-5-5`, for example. An unlisted
model or a bare `claude` dispatch is refused before launch; cowork cannot
constrain the CLI's implicit default. Resumes obey the same limit, including
inherited models. Model discovery filters to the list; without a discovery
recipe it reports the declared IDs. Omitting the key preserves existing
behavior and leaves other backend rows unaffected.

When a block has `credential = "env:NAME"`, put `NAME=value` in
`~/.cowork/.env` and make that file mode `0600` (or `0400`). Do not put a
secret in `config.toml`. cowork reads this protected file before its own
environment, so an export in this terminal alone is not a reliable credential.

`cowork status` reports only daemon state; it does not validate the
configuration.

## 3. Register, then reconnect

cowork speaks MCP 2026-07-28 over stdio, through the official MCP Swift SDK.

**Host requirement:** an agent host that speaks MCP 2026-07-28 **and** declares
the `io.modelcontextprotocol/tasks` extension. `dispatch_start`,
`dispatch_resume` and `dispatch_reply` run only as MCP tasks; a host without
the extension is refused on those three and is never offered a polling
fallback.

```bash
claude mcp add cowork -- ~/.cowork/bin/cowork stdio
```

For another host, register the actual absolute path to `~/.cowork/bin/cowork`
with the `stdio` argument. Then reconnect the MCP server or restart the host.
Registration does not add tools to the session already running.

## 4. Confirm with one dispatch

Call `backend_list`. The chosen backend must appear with
`configuration: "admitted"` and `launch-preflight-reason: "executable_found"`;
`executable_missing` means fix `executable`. If the
tool is absent, reconnect the MCP server before changing the configuration.

Then call `dispatch_start`:

```
dispatch_start  task: "print the current directory and stop"
                backend: "codex"
                workspace: "none"
                intent: "smoke test"
```

The start answers with a task that completes when the worker ends; then read
stdout with `dispatch_output`. If start is refused, no worker started: fix the named field.
If it names a missing credential, add the referenced name to `~/.cowork/.env`,
not just to the terminal that ran this setup.

---

## Commands

| Command | What it does |
|---|---|
| `cowork stdio` | Serve MCP on stdin and stdout — what an MCP host launches |
| `cowork serve` | Run the daemon in the foreground, where you can read its refusals |
| `cowork daemon --detach` | Start the daemon in the background |
| `cowork status` | Report the configured daemon without starting one |
| `cowork stop` | Stop the daemon at the configured socket |
| `cowork worker` | Serve the child tools; cowork sets this up inside a worker |

All take `--config` and `--records`, overriding `COWORK_CONFIG` and
`COWORK_RECORDS`, which override the defaults.

## Where things live

```text
  ~/.cowork/
    config.toml              what you declare. 0600, owned by you
    bin/cowork               the installed binary
    .env                     credential values, 0600 or 0400
    skills/                  the agent skills, from the installer
    records/dispatches/<id>/ one directory per dispatch, durable
    run/<config>.sock        the daemon's socket, owner-only
    run/<config>.lock        held while serving
    run/<config>.pid         the serving process
    run/cowork.log           the daemon's own log of each fault's detail
```

`<config>` is the config file's name, so the socket is `run/config.toml.sock`.
`run/` sits beside whichever config file is in use. Runtime files are named after the config file, so two configs get two
independent daemons rather than fighting over one socket.

## Design notes

### Why a bare name is refused

`executable = "claude"` is refused; `~/.local/bin/claude` is accepted. PATH is
not the same for you, for your MCP host, and for a worker three processes deep.
Resolving a name at launch means the thing that runs is whatever happened to be
first on someone's PATH — so cowork makes you say which file you mean.

### Credentials are references

`credential = "env:ANTHROPIC_API_KEY"` names a variable. A literal secret is
refused by pattern, and a credential is placed into one worker's environment
rather than inherited by everything cowork starts.

### The trust boundary is honest

Everything running as your user is trusted, and cowork says so rather than
pretending otherwise — same-uid code cannot be isolated by a user-land daemon.
What it does defend: other users on the machine, what a worker is *handed*, what
reaches a log, and its own lifecycle under crash and load. See
[AGENTS.md](AGENTS.md).

---

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) for running things, [AGENTS.md](AGENTS.md) for
the architecture and the conventions the code is held to.

## Licence

MIT. See [LICENSE](LICENSE).
