# cowork

Dispatch work to other coding agents, and watch it until it finishes.

cowork is one resident MCP server per user. An agent connected to it can start
another agent on a task, get told when that agent asks a question or finishes,
and read its output — without the two of them sharing a process, a terminal, or
a session.

It knows **formats, never products**. There is no list of supported tools
compiled in: every program, model, API endpoint and tool server is something you
declare in `~/.cowork/config.toml`. Adding a backend means adding a block to a
file, not waiting for a release.

```text
   your agent                cowork station                  workers
  ┌───────────┐            ┌────────────────┐            ┌─────────────┐
  │  Claude   │──MCP────▶  │   daemon       │──spawn───▶ │  codex      │
  │  Code     │  tools     │   one per user │            ├─────────────┤
  └───────────┘            │                │──spawn───▶ │  cursor     │
  ┌───────────┐            │  records every │            ├─────────────┤
  │  another  │──MCP────▶  │  dispatch to   │──spawn───▶ │  opencode   │
  │  session  │            │  disk          │            └─────────────┘
  └───────────┘            └────────────────┘                   │
        ▲                          ▲                            │
        └───── finished, asked ────┴──── tell_parent, finish ────┘
```

Work survives the session that started it. Close the terminal and the dispatch
keeps running; reattach later and its transcript is still there.

---

## Setup

**These instructions are written to be followed by a coding agent.** If you are
an agent setting cowork up for your user, do the steps in order and stop at the
first one that fails rather than guessing.

### Requirements

- macOS 15 or later
- Swift 6.2 (`swift --version`)
- At least one agent CLI already installed and authenticated — cowork drives
  programs, it does not ship one

### 1. Build and install

```bash
git clone https://github.com/adammcarter/cowork.git
cd cowork
./scripts/install.sh
```

That builds release and installs to `~/.cowork/bin/cowork`, alongside the Swift
runtime libraries it needs. Set `COWORK_PREFIX` to install somewhere else.

Put it on PATH:

```bash
export PATH="$HOME/.cowork/bin:$PATH"     # add to your shell profile
cowork --version                          # expect 0.3.0
```

### 2. Write the configuration

cowork **will not create this file for you**, and it will not start without it.

```bash
mkdir -p ~/.cowork
cp examples/claude.toml ~/.cowork/config.toml
chmod 600 ~/.cowork/config.toml
```

The file must be owned by you and not writable by group or other. cowork refuses
a configuration that anyone else can edit, because that file names programs it
will execute.

`examples/` has one template per CLI — `claude`, `codex`, `cursor`, `grok`,
`opencode`. Each is commented. To use more than one, copy the `[cli.*]` blocks
into a single file and keep **one** `schema = 1` line at the top.

Edit `executable` in whichever block you copied to the real path on this
machine (`which claude`, and so on). A bare program name is refused on purpose —
see [Why a bare name is refused](#why-a-bare-name-is-refused).

Check it loads before going further:

```bash
cowork status
```

A configuration problem is reported here by path and reason. `not running` means
the file is fine and no daemon has started yet — that is the expected answer.

### 3. Register cowork as an MCP server

cowork speaks MCP over stdio. For Claude Code:

```bash
claude mcp add cowork -- ~/.cowork/bin/cowork stdio
```

For any other host, the equivalent of:

```json
{
  "mcpServers": {
    "cowork": {
      "command": "/Users/YOU/.cowork/bin/cowork",
      "args": ["stdio"]
    }
  }
}
```

Use an absolute path. An MCP host does not necessarily have your shell's PATH.

### 4. Confirm it works

From the agent you just registered it with, call `backend_list`. It should name
the backends from your config file and say what each one can do. If it lists
nothing, the config has no `[cli.*]` rows.

Then dispatch something small:

```
dispatch_start  task: "print the current directory and stop"
                backend: "claude"
                workspace: null
                intent: "smoke test"
```

`dispatch_wait` on the id it returns, then `dispatch_output` to read what the
worker printed.

---

## Commands

| Command | What it does |
|---|---|
| `cowork connect` | Attach to the shared daemon, starting it if absent (the default) |
| `cowork stdio` | Serve MCP on stdin and stdout — what an MCP host launches |
| `cowork serve` | Run the daemon in the foreground, where you can read its refusals |
| `cowork daemon --detach` | Start the daemon in the background |
| `cowork status` | Report the configured daemon without starting one |
| `cowork stop` | Stop the daemon at the configured socket |
| `cowork monitor <id>` | Watch dispatches until durable completion |
| `cowork history` | List dispatch history as JSONL |
| `cowork worker` | Serve the child tools; cowork sets this up inside a worker |

Every command takes `--config <path>` and `--records <path>`, which override
`COWORK_CONFIG` and `COWORK_RECORDS`, which override the defaults below.

## MCP tools

**Starting and steering work**

| Tool | Purpose |
|---|---|
| `dispatch_start` | Launch work on a backend |
| `dispatch_resume` | Launch a successor; omitted choices are inherited |
| `dispatch_reply` | Send a message, or answer a worker's question |
| `dispatch_finish` | Finish an interactive dispatch |
| `dispatch_cancel` | Cancel a dispatch |

**Reading it**

| Tool | Purpose |
|---|---|
| `dispatch_status` | Durable status of one dispatch |
| `dispatch_wait` | Block until something happens, with a timeout |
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

## Where things live

```text
  ~/.cowork/
    config.toml              what you declare. 0600, owned by you
    bin/cowork               the installed binary
    records/dispatches/      one directory per dispatch, durable
    run/<config>.sock        the daemon's socket, owner-only
    run/<config>.lock        held while serving
    run/<config>.pid         the serving process
```

Runtime files are named after the configuration file, so two different configs
get two independent daemons rather than fighting over one socket.

`COWORK_CONFIG` and `COWORK_RECORDS` override the first two.

## Notes on the design

### Why a bare name is refused

`executable = "claude"` is refused; `~/.local/bin/claude` is accepted. PATH is
not the same for you, for your MCP host, and for a worker three processes deep.
Resolving a program name at launch time means the thing that runs is whatever
happened to be first on someone's PATH — so cowork makes you say which file you
mean.

### Credentials are references

`credential = "env:ANTHROPIC_API_KEY"` names a variable. A literal secret in the
configuration is refused by pattern, and a credential is placed into exactly one
worker's environment rather than inherited by everything cowork starts.

### Declared approval

Each `[cli.*]` row states what its own flags amount to — `auto`, `allow_list` or
`bypass`. cowork does not infer it from the arguments, and a dispatch that wants
a bypass row has to ask for it explicitly. What a program is allowed to do stays
something you wrote down.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). The architecture and the conventions the
code is held to are in [AGENTS.md](AGENTS.md).

## Licence

MIT. See [LICENSE](LICENSE).
