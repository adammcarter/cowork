# cowork

## Cross-agent collaboration.

Now your agents can work together across providers — local or remote — to work
efficiently, spreading token usage, strengths and cost for a better output.

---

## The bit where you pay Opus to run `grep`

You ask Claude to add a feature. It starts reading.

Forty files later it has found the three that matter. That search cost you
frontier tokens, and it spent half the context window you wanted for the real
problem on directory listings.

There is a 30B model sitting idle on your own machine that could have done the
reading. Not cheaper — free. It draws no credits, it has no rate limit, and it
does not care that the answer took 200k tokens of file contents to reach. It
just has no way to hand you the answer.

That's most of what an agent's day is. Finding things. Summarising things.
Working out which of six call sites is the one. None of it needs the expensive
model, and all of it is billed like it does.

## A second opinion that isn't its own

Move work between agents and something better than savings shows up.

Claude writes the code. Codex reviews it. That is a different thing from asking
Claude to check its own work, which is a model auditing itself using the same
assumptions that produced the bug. It is blind in exactly the places it was
blind ten minutes ago.

Another model — trained differently, wrong about different things — is not.
Neither is a third one running the tests and reporting what actually broke.

You don't get that from a bigger context window. You get it from someone else
looking.

## cowork is the thing in the middle

```text
     orchestrator              cowork                    workers
   ┌──────────────┐       ┌─────────────┐
   │   Claude     │──MCP──▶             │──▶  Qwen 30B  local    read it
   │   decides,   │       │ one station │──▶  Codex     remote   review it
   │   delegates  │◀──────│ per user    │──▶  Cursor    remote   test it
   └──────────────┘       │             │──▶  Qwen 30B  local    summarise
           ▲              └─────────────┘            │
           │                                         │
           └──── asks, reports, finishes ────────────┘
```

Same job, run again. The local model reads the codebase and hands back the three
files that matter, for nothing. Claude spends its context on the decision and
writes the change. Codex reviews it without Claude's blind spots. The local model
summarises what came back.

One conversation. The expensive model only did the expensive part, and the work
got checked by something that wasn't the thing that wrote it.

---

## What you get

**Any CLI you can describe.** No adapters, no plugin API, no waiting for someone
to add support for your tool. You write down how a program takes a task and
where its answer comes out, and that's a backend. Claude Code, Codex, Cursor,
Grok and OpenCode ship as templates in [`examples/`](examples). Anything else is
about twenty lines of TOML.

**Local models are first-class.** Any OpenAI-compatible endpoint sits in the same
config as the hosted CLIs, including the one on your own machine. No credits, no
rate limit, and it doesn't matter how many tokens the reading took.

**Workers talk back while they run.** A dispatched agent can send you a message,
ask a question and wait for the answer, or tell you what it actually delivered.
You steer it instead of finding out at the end.

**Close the lid.** Work outlives the terminal that started it. Come back
tomorrow and it's still running, or finished, with a full transcript and a record
of what was asked and how it ended.

**Run ten at once.** Filter by tag, backend, workspace or state. Output is paged,
so a chatty worker can't flood the orchestrator's context with its own noise.

**Nothing gets permissions by accident.** Every backend states what it may do —
`auto`, `allow_list`, `bypass` — and cowork won't infer it from the flags. A
dispatch that wants the dangerous one has to say so. Credentials are environment
variable names, never values, and each lands in exactly one worker.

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
