# cowork

## Cross-agent collaboration.

Now your agents can work together across providers — local or remote — to work
efficiently, spreading token usage, strengths and cost for a better output.

---

## The problem

Your agents don't talk to each other. Claude Code can't hand a task to Codex,
and Codex can't ask Cursor to review something. Each is a separate CLI with its
own session format and its own idea of what a turn is, so in practice whichever
one you opened ends up doing all of it.

That's tolerable until you look at what you're paying for. A lot of agent work
is just looking things up: reading files to find where something is defined,
grepping, summarising a directory, working out which of six call sites is the
one that matters. None of that needs a frontier model. It costs the same per
token as the reasoning does, and it fills the context window you wanted for the
actual problem.

## What cowork does

It's an MCP server that runs once per user. Your agent connects to it, starts
work on any other agent CLI or model endpoint you've configured, and gets
notified when that work finishes or needs an answer.

```text
     orchestrator              cowork                    workers
   ┌──────────────┐       ┌─────────────┐
   │   Claude     │──MCP──▶             │──▶  Codex     remote   implement
   │   decides,   │       │ one station │──▶  Cursor    remote   review
   │   delegates  │◀──────│ per user    │──▶  Qwen 30B  local    explore
   └──────────────┘       │             │──▶  Codex     remote   test
           ▲              └─────────────┘            │
           │                                         │
           └──── asks, reports, finishes ────────────┘
```

So Claude can send a local model off to read the codebase, get back a summary of
what's relevant, and spend its own context on the decision rather than on forty
file listings. Or hand the implementation to Codex and review it with Cursor.

---

## Features

**Any CLI, no code.** cowork knows formats, not products. You describe how a
program takes a task, where its answer ends up, what counts as success and how
it resumes a session, and it becomes a backend. There are templates for Claude
Code, Codex, Cursor, Grok and OpenCode in [`examples/`](examples); anything else
is a block of TOML rather than a pull request.

**Local and hosted models side by side.** Any OpenAI-compatible endpoint works,
including one running on your own machine, and they sit in the same config file
as the CLI backends. Point the exploratory work at something cheap and keep the
expensive model for decisions.

**Workers can talk back mid-run.** A dispatched agent can send a message up, ask
a question and block on the answer, or declare what it delivered. You can steer
it instead of waiting to see what comes out.

**Work survives the terminal.** Start something, close the lid, come back later.
It's still running, the transcript is still there, and there's a durable record
of what was asked, which backend ran it and how it ended.

**Parallel by default.** Run as many as you want. Filter by tag, backend,
workspace or state. Output is paged, so reading a chatty worker won't flood the
orchestrator's context.

**You declare what each backend may do.** Every row states its approval posture
(`auto`, `allow_list`, `bypass`). cowork doesn't guess it from the flags, and a
dispatch that wants a bypass row has to ask for it. Credentials are references
to environment variables rather than values, and each one is placed in a single
worker's environment.

---

<br>

# For agents: setup

**Written to be followed by a coding agent.** If you're setting cowork up for
your user, do these in order and stop at the first failure rather than guessing.

## Requirements

- macOS 15+
- Swift 6.2 (`swift --version`)
- At least one agent CLI, installed and authenticated. cowork drives programs;
  it doesn't ship one.

## 1. Build and install

```bash
git clone https://github.com/adammcarter/cowork.git
cd cowork
./scripts/install.sh
```

Builds release and installs to `~/.cowork/bin/cowork` with the Swift runtime
libraries it needs. `COWORK_PREFIX` installs elsewhere.

```bash
export PATH="$HOME/.cowork/bin:$PATH"     # add to your shell profile
cowork --version                          # expect 0.3.0
```

## 2. Write the configuration

cowork **will not create this file**, and will not start without it.

```bash
mkdir -p ~/.cowork
cp examples/claude.toml ~/.cowork/config.toml
chmod 600 ~/.cowork/config.toml
```

It must be owned by you and not writable by group or other. cowork refuses a
config anyone else can edit — that file names programs it will execute.

`examples/` has one template per CLI, each commented. To use several, copy their
`[cli.*]` blocks into one file and keep **one** `schema = 1` line at the top.

Set `executable` to the real path on this machine (`which claude`). A bare
program name is refused on purpose — see [below](#why-a-bare-name-is-refused).

```bash
cowork status
```

Config problems are reported here by path and reason. `not running` means the
file is fine and no daemon has started — that's the expected answer.

## 3. Register the MCP server

cowork speaks MCP over stdio.

```bash
claude mcp add cowork -- ~/.cowork/bin/cowork stdio
```

For any other host:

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

Absolute path. An MCP host doesn't necessarily have your shell's PATH.

## 4. Confirm

Call `backend_list`. It should name the backends from your config and say what
each can do. Nothing listed means no `[cli.*]` rows.

Then dispatch something small:

```
dispatch_start  task: "print the current directory and stop"
                backend: "claude"
                workspace: null
                intent: "smoke test"
```

`dispatch_wait` on the returned id, then `dispatch_output` to read what it
printed.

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
| `cowork monitor <id>` | Watch dispatches until durable completion |
| `cowork history` | List dispatch history as JSONL |
| `cowork worker` | Serve the child tools; cowork sets this up inside a worker |

All take `--config` and `--records`, overriding `COWORK_CONFIG` and
`COWORK_RECORDS`, which override the defaults.

## MCP tools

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
