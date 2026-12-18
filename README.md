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
   │    Claude    │       │   Dispatch   │──▶  Astra    remote   plan the task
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

Local models have become incredibly powerful and can run on many prosumer machines including laptops, with models like Qwen having comparable ability to frontier models from only six months ago, like GPT 5 (<<confirm this>>).

Local models are not only free to run, they are private. And small local models can be incredibly fast.

The majority of tokens are spent exploring codebases and generating simple tokens in code like scaffolding and tests, or running CLI commands like git.

<<stats to backup the above>>

With Cowork you can easily pass tasks to these local models and save your frontier tokens for frontier tasks, whether those local models are small models running on your MacBook or larger models running on a dedicated server over your local network.

## Talk down, talk up

<TODO>

Agents can ask their parents for more information without stopping with their own set of tools...

---

# Recipes

## Claude with Codex

Use Claude Opus as orchestrator and Codex workers to do the grunt work, eg Luna or Terra.

## Local with free remote providers

Use local models as the orchestrator and call up to free remote providers (such as NVIDIA’s API key) when larger or more advanced reasoning is needed.

And because many companies offer free limited tiers, you can pick and choose between many, rotating as needed.

---

# MCP tools

<!--TODO: Generate this section dynamically from the actual tools/list-->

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
| `dispatch_tags` | List tags in use |
| `dispatch_output` | Read bounded pages of stdout, stderr or teardown |

**Describing the installation**

| Tool | Purpose |
|---|---|
| `backend_list` | What each configured backend is and can do |
| `backend_models` | Model catalogues, asked of the programs themselves |
| `backend_prove` | Run a capability proof against a backend |

**Called by a worker, back to whoever started it**

| Tool | Purpose |
|---|---|
| `tell_parent` | Send a message up at info, warn or error |
| `ask_parent` | Ask a question and wait for the answer |
| `finish` | Declare the outcome, a summary and deliverables |

---

# Security

<TODO>

---
---

# For agents: setup

Do these in order. A refusal names the field to fix; do not retry it with a
guess.

## Requirements

- macOS 15+
- Swift 6.2 (`swift --version`)
- One installed and authenticated agent CLI. cowork drives it; it does not ship
  one.

## 1. Install

```bash
git clone https://github.com/adammcarter/cowork.git
cd cowork
./scripts/install.sh
```

This installs `~/.cowork/bin/cowork` and its required Swift runtime libraries.
Run it by path; adding it to `PATH` is optional.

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
recipe it reports the declared IDs. Project `cli_models` profiles can narrow
this list further, but cannot widen it. Omitting the key preserves existing
behavior and leaves other backend rows unaffected.

When a block has `credential = "env:NAME"`, put `NAME=value` in
`~/.cowork/.env` and make that file mode `0600` (or `0400`). Do not put a
secret in `config.toml`. cowork reads this protected file before its own
environment, so an export in this terminal alone is not a reliable credential.

`cowork status` reports only daemon state; it does not validate the
configuration.

## 3. Register, then reconnect

cowork speaks MCP 2026-07-28 over stdio, through the official MCP Swift SDK.
Its launching and waiting tools run as MCP tasks, so the host must support
tasks; a host that does not is refused on those tools.

```bash
claude mcp add cowork -- ~/.cowork/bin/cowork stdio
```

For another host, register the actual absolute path to `~/.cowork/bin/cowork`
with the `stdio` argument. Then reconnect the MCP server or restart the host.
Registration does not add tools to the session already running.

## 4. Confirm with one dispatch

Call `backend_list`. The chosen backend must appear with
`available: true` and `executable_found`; otherwise fix `executable`. If the
tool is absent, reconnect the MCP server before changing the configuration.

Then call `dispatch_start`:

```
dispatch_start  task: "print the current directory and stop"
                backend: "claude"
                workspace: null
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
| `cowork connect` | Attach to the shared daemon, starting it if absent (default) |
| `cowork stdio` | Serve MCP on stdin and stdout — what an MCP host launches |
| `cowork serve` | Run the daemon in the foreground, where you can read its refusals |
| `cowork daemon --detach` | Start the daemon in the background |
| `cowork status` | Report the configured daemon without starting one |
| `cowork stop` | Stop the daemon at the configured socket |
| `cowork history` | List dispatch history as JSONL |
| `cowork worker` | Serve the child tools; cowork sets this up inside a worker |

All take `--config` and `--records`, overriding `COWORK_CONFIG` and
`COWORK_RECORDS`, which override the defaults.

## Where things live

```text
  ~/.cowork/
    config.toml              what you declare. 0600, owned by you
    bin/cowork               the installed binary
    records/                 one directory per dispatch, durable
    run/<config>.sock        the daemon's socket, owner-only
    run/<config>.lock        held while serving
    run/<config>.pid         the serving process
```

Runtime files are named after the config file, so two configs get two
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
