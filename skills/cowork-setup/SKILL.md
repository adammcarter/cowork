---
name: cowork-setup
description: Install and configure cowork from nothing, up to the first working dispatch. Use when cowork is not installed, the MCP tools are missing, a backend is refused, or a credential is not being found.
---

# Setting cowork up

Cowork lets one AI agent hand work to another — a separate model, running in
its own process, that reports back. This skill gets it working. Once a first
dispatch succeeds, stop here and use the **cowork-dispatch** skill instead.

Work through these in order. Each step has a check; do not go on until it passes.

## 1. Install the binary

Download the release for your machine. You do not need a Swift toolchain, and
you should not build from source to use cowork.

```bash
name=cowork-<version>-macos-arm64.tar.gz
from=https://github.com/adammcarter/cowork/releases/latest/download
work="$(mktemp -d)" &&
  curl -fsSL -o "$work/$name" "$from/$name" &&
  curl -fsSL -o "$work/$name.sha256" "$from/$name.sha256" &&
  (cd "$work" && shasum -a 256 -c "$name.sha256") &&
  mkdir -p ~/.cowork &&
  tar -xzf "$work/$name" -C ~/.cowork &&
  xattr -dr com.apple.quarantine ~/.cowork/bin
```

Run it as one block. Each step runs only when the one before it worked, so
nothing is unpacked unless the checksum printed `OK`. If it stops, fix that step
rather than carrying on from the next one, and never unpack an archive from a
shared folder such as `/tmp`.

The release page lists the exact filename and its `.sha256`. The
archive contains `bin/cowork` and the Swift runtime libraries it needs, which
must stay in the same directory as the binary.

**Check:** `~/.cowork/bin/cowork --version` prints a version.

**If macOS refuses to run it**, the quarantine attribute is still set —
that is what the `xattr` line above removes. Run it against `~/.cowork/bin`,
not just the binary, since the libraries carry it too.

### Building from source instead

Only when working ON cowork, or on a platform with no published build:

```bash
git clone https://github.com/adammcarter/cowork.git && cd cowork
./scripts/install.sh --source
```

Without `--source` the same script downloads the latest release instead.

That script does what the release archive does — carries the runtime
libraries, signs the copy, verifies the version, and keeps any previous binary
beside the new one rather than overwriting it. Do not hand-copy a binary out
of `.build`; it will not find its libraries.

**If the build fails** inside a sandboxed agent with `sandbox-exec:
sandbox_apply: Operation not permitted`, that is SwiftPM nesting its own
sandbox inside yours. It is not a permission you lack: run
`./scripts/install.sh --source` outside the agent's sandbox, since the script
takes no flag for it.

## 2. Write the configuration

The starter configuration is `templates/config.toml.template` in cowork's
repository. An install made from a release has no copy of it, so take it from
<https://github.com/adammcarter/cowork/tree/main/templates>, or from the
`templates/` folder of a checkout. Copy it to `~/.cowork/config.toml` and fill
in every `CHANGE ME` value. It works as it stands once they are filled —
nothing in it needs uncommenting.

You need ONE backend to start. Pick a CLI the user already has installed, and
find its real path with `command -v <name>`. For a second backend later, the
per-tool fragments are `<name>.toml.template` in the same folder.

**Check:** in step 5, `backend_list` shows your backend with
`configuration: "admitted"`. `cowork --version` and `cowork status` do not read
the configuration, so they cannot vouch for it.

**If a backend is refused**, read the refusal rather than guessing: it names
the field it objected to. The usual cause is `executable` pointing at a path
that does not exist, because the template's `/path/to/<tool>` was left in.

## 3. Credentials, if your backend needs a key

Never put a key in `config.toml` — a literal secret there is refused. Name the
variable instead:

```toml
credential = "env:YOUR_PROVIDER_API_KEY"
```

Put the value in a `.env` file **beside the configuration**, at `~/.cowork/.env`:

```bash
echo 'YOUR_PROVIDER_API_KEY=...' >> ~/.cowork/.env
chmod 600 ~/.cowork/.env
```

**The `chmod` is not optional.** Cowork reads that file only when it is owned
by you, is a real file rather than a symlink, and is mode `0400` or `0600`
exactly. `0700` is refused on purpose: an executable secrets file is a mistake.

**When the mode is wrong, the key simply reads as absent.** Nothing else looks
broken. This is the commonest setup mistake and the hardest one to see, so
check the mode first whenever a credential is "missing".

Two more rules that catch people:

- The format is `NAME=value`, one per line. Blank lines and `#` comments are
  skipped, and a leading `export ` is allowed.
- **One malformed line voids the whole file** — including the lines above it.
  If nothing resolves, look for a stray line rather than a wrong key.

This file beats the shell environment deliberately, so that whichever terminal
started cowork never decides which key works.

## 4. Register the MCP server

Cowork reaches your agent as an MCP server over stdio. The host must speak MCP
2026-07-28 **and** declare the `io.modelcontextprotocol/tasks` extension:
`dispatch_start`, `dispatch_resume` and `dispatch_reply` run only as tasks,
and a host without it is refused on those three.

Every host registers one its own way, but they all need the same two facts:

- **command:** `~/.cowork/bin/cowork`
- **arguments:** `stdio` (a bare `cowork` only prints its help)

Register it however your host does. Some examples:

```bash
# Claude Code
claude mcp add cowork -- ~/.cowork/bin/cowork stdio

# A host that reads a JSON config file wants an entry like:
#   "cowork": { "command": "/Users/you/.cowork/bin/cowork", "args": ["stdio"] }
# Use the absolute path; ~ is not expanded in most of these files.
```

**Check:** your host lists cowork among its MCP servers, as connected.

**If the tools do not appear**, that is expected until you restart — see step 5.
If they are still missing after a restart, the server registered but never
connected; reconnect it the way your host does, and confirm a cowork tool is
loadable before going on. A server that registered but never connected looks
exactly like one that is working.

## 5. Prove it

Restart the agent's session and enable cowork under its MCP servers. A server
registered while a session is already running does not appear in that session;
it is picked up when the session next starts.

Then ask cowork what it can see:

- `backend_list` — the backends your configuration declares and what was
  observed of each. `launch-preflight-reason: "executable_missing"` means the
  `executable` path is wrong.
- `backend_models` — the models a backend offers.

Then send one small real dispatch. Something with an obvious right answer, so
you can tell success from plausible nonsense.

**Then let the task it answered with complete, and mean it.** The task is the
only thing that tells you the worker has finished — nothing appears in your
terminal. If you do not wait for it, you are not testing your setup, you are
guessing at it.
This is the habit the rest of cowork depends on, and this is where it starts.

**Check:** the dispatch reaches `succeeded` and produced what you asked for.
`succeeded` alone is not the check — read what came back.

That is setup finished. From here, use the **cowork-dispatch** skill.

## When it still does not work

| symptom | cause to check first |
|---|---|
| tools missing after a restart | registered but never connected — reconnect |
| backend shows `executable_missing` | `executable` path wrong; `command -v <tool>` |
| credential "not found" | `.env` mode is not 0600; then a malformed line |
| dispatch refused immediately | read the refusal text; it names the field |
| macOS refuses to run the binary | quarantine — `xattr -dr com.apple.quarantine ~/.cowork/bin` |
| binary cannot find its libraries | it was copied out of `.build` alone; use the archive or `install.sh` |
| build fails under an agent | run `install.sh --source` outside the agent's sandbox |

Report what failed and what you read. Do not widen permissions or edit the
machine's configuration to get past a refusal.
