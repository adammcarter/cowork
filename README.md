# Cowork

Cowork is an MCP server that allows any model from any provider to work together directly.

Your agents can finally now **work together**.

## Frontier models are wasted.

State of the art models are underachievers.

Set out to fulfil their wildest dreams of changing the world on the hardest of problems but waking up to find you asking them to read large messy codebases of unshipped products, generate basic functions and tests that bore it, and perform the simplest of git commands repeatedly.

They’re not happy with you.

Enter, Cowork.

Cowork helps your agents achieve their dreams by delegating in three directions:

1) **Delegating up:** simpler models can orchestrate while calling on state of the art models for their advanced reasoning like an advisor.

2) **Delegate across:** swarm multiple models from different providers on to one problem to get a collection of unique takes and opinions.

3) **Delegate down:** ask the simplest of models to explore, read and write where tokens are cheap or even free.

With Cowork you can delegate to **any model and provider** you have access to, **remote and local**.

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

## Local with NVIDIA

Use local models as the orchestrator and call up to free remote providers such as NVIDIA’s API key when larger or more advanced reasoning is needed.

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

---

# Security

<TODO>

---
---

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
