# Workspace grants with declared strength — design for review

cowork-v2, branch `milestone-1-skeleton`. Written 2026-08-04 from a design
conversation. **Not yet a plan.** This is the shape, the reasoning that produced
it, and the alternatives that were rejected and why.

## What cowork is

An MCP server that hands a task to a configured backend (a CLI agent such as
`claude`, `codex`, `grok`, `opencode`, or a remote endpoint), supervises the
worker, and reports what became of it. It is **glue**: it contains no per-agent
code and cannot recognise an agent. Every backend is a row in a user-owned TOML
file that declares argv, how the task is delivered, and which of cowork's own
tested rules judges the outcome. Nothing is inferred from a row's name.

## Where the code is today

`dispatch(task, backend, workspace)` over MCP. `workspace` is **required** and
may be `null`; unconfined must be asked for, so the widest grant is never the
one you get by saying nothing. A non-null workspace is one absolute path to an
existing directory.

Cowork resolves it — expand `~`, canonicalise, resolve symlinks, prove it is a
directory, record device+inode — then starts the worker there via
`posix_spawn_file_actions_addchdir_np`. **That is all it does.** ADR 014 clause
3 is explicit: for a CLI backend a workspace is a current-working-directory
grant only; cowork does not prevent the same-UID worker reading or writing
elsewhere and does not call this a sandbox.

Two known holes in the existing behaviour:

1. **The recorded identity is never read.** Device+inode are captured and
   persisted; the child is then started **by path**. A directory replaced
   between resolution and spawn is not noticed. (This is the third instance in
   this codebase of "a value carried, persisted, and read by nobody" — the
   other two were live bugs found and fixed on 2026-08-04.)
2. No credential gate: nothing stops a task being disclosed to a worker whose
   required credential is absent.

Terminal-state lifecycle, cancellation, containment-on-drain and cross-process
record exclusion are built and hand-verified live (34 behaviours, through the
real binary). 492 tests, 477 passing, 15 deliberate `unimplemented()`
placeholders.

## The proposal

**One workspace path becomes a list of grants, each carrying an access level,
and every grant is reported with the STRENGTH of the confinement cowork was
actually able to obtain.**

```
dispatch {
  task:    "..."
  backend: "claude"
  workspaces: [                              # a LIST; still REQUIRED
    { path: "~/repos/cowork",       access: "read"      },
    { path: "~/repos/cowork-topic", access: "readwrite" },
  ]
  atLeast: "declared"                        # optional floor
}
```

An empty list stays an explicit admission of unconfined, never a default.

`status` reports each grant with three columns:

```
workspace: /Users/x/repos/cowork          read       declared
workspace: /Users/x/repos/cowork-topic    readwrite  declared
```

### The strength ladder, and who establishes each rung

| Rung | Meaning | Established by |
|---|---|---|
| `none` | the row declares no way to be told a directory; nothing was passed | **derived from the row's silence** — no trust required |
| `declared` | cowork substituted the row's argv and passed it; the agent honours it by its own rules | **cowork attests it SENT them, and nothing more** |
| `enforced` | the OS refuses whatever the worker attempts | **cowork did the confining itself** — spawn-time profile, or it owns the file tools |

`declared` does exactly the work the same word does in `Verdict.strength`
(`declared` vs `exit_code_only`) — it names the KIND of evidence, and a model
that shells out to `cat ~/.ssh/id_rsa` is not stopped by it.

`enforced` is not built. It would mean a macOS seatbelt/`sandbox_init` profile
applied at spawn, or an endpoint backend where cowork performs the file
operations itself (already designed in ADR 014 clauses 5–6, but endpoint
backends are unbuilt in v2).

### How this stays free of per-agent code

The row supplies argv templates; cowork substitutes and counts the mechanism.

```toml
[cli.claude]
workspace_read_args      = ["--add-dir", "{path}"]
workspace_readwrite_args = ["--cwd", "{path}"]

[cli.opencode]
# declares neither -> strength: none, derived from silence
```

Cowork does not know what `--add-dir` means, that claude exists, or that these
confine anything. Identical machinery to the existing `task_delivery`,
`workspace_arguments`, `declare_args` and `verdict` keys.

**The rule that keeps it honest: a row may WIDEN what is passed; a row may never
UPGRADE the word.** `enforced` is not a config key and cannot be spelled — it is
a claim about the operating system, and a TOML file cannot make one. This is the
same reason `verdict` picks from a closed set of tested rules rather than
letting configuration author a new success predicate (ADR 007 clause 5, ADR 001
clause 4): configuration that can define its own confinement is configuration
that can lie.

Consequence: cowork implements exactly **two** mechanisms — *substitute these
strings* (now) and *confine at spawn* (later) — and every agent, present and
future, picks from them. A new agent added tomorrow with no workspace keys gets
`none` in `status` without anyone having considered that agent.

### `atLeast`

Optional floor. If the strength cowork can obtain is below it, the dispatch is
**refused by name, before any task content is disclosed**. Without it the only
options are a silent downgrade (a caller believing it has protection it does
not) or failing every dispatch to a backend that declares nothing. It makes the
caller's intent explicit, in the same spirit as `workspace` being
required-but-nullable.

### Config failure handling

New keys inherit the existing contract, which is already strong: an unreadable
config stops the server rather than narrowing it (exit 78); "cannot read" is
told apart from "is wrong"; unknown top-level tables are refused by name
including near-misses (`profiels`, `profile`, `cli`, `provider`);
execution-sensitive keys (`PATH`, `HOME`) are refused in a row's environment; a
capability this build cannot carry is reported rather than dropped and is not
fatal; every key in the file is either read or named as unbuilt.

Specifically:

- a template missing `{path}` → refused **at load**, where it was written — not
  at dispatch time when a task is about to be disclosed;
- a row declaring only `read` args → not an error, a capability; `atLeast:
  readwrite` against it is a refusal by name;
- a row attempting to write `enforced` → refused as a key the format lacks.

## Related unbuilt work this touches

- **Provisioning.** ADR 027 has cowork create and tear down working directories
  on explicit request. The conversation concluded this belongs in a **sugar
  layer / role above core dispatch** (precedent: the shipped cowork's `role_*`
  tools over its ten core tools) which runs `git worktree add` and passes the
  resulting path down as an ordinary existing-directory grant. Two reasons:
  cowork's own rule is that it manages no repository state, and teardown in the
  core is blocked anyway — ADR 027 clause 5 suppresses teardown on `unchecked`
  containment, which is every dispatch in this build. The core needs no change
  for this.
- **The swap check** (hole 1 above). Possibly better solved by holding the
  directory descriptor from resolution and using
  `posix_spawn_file_actions_addfchdir_np`, which makes the swap unreachable
  rather than detected. Needs a spike: whether that survives
  `POSIX_SPAWN_CLOEXEC_DEFAULT`.

## Alternatives considered and rejected

- **`access: readonly` with no strength column.** Rejected: `status` would show
  "readonly" beside a worker that can write anywhere. A control that reads as
  protection and is not is worse than none.
- **Refusing any grant a backend cannot enforce.** Rejected: it fails every
  opencode dispatch outright. `atLeast` gives the caller the choice instead.
- **`anywhere` as a glob defaulting to everywhere, plus named constants
  (`documents`, `home`, `desktop`).** Rejected for now: turning unconfined from
  an admission into a configured-looking default hides the widest authority, and
  friendly aliases understate what they grant (`home` contains every credential
  the user owns). If constants land, they must expand to the real path in the
  record so `status` shows what was granted rather than the alias.
- **Letting the row declare its own strength.** Rejected: configuration that can
  claim enforcement can lie about it.

## What the reviewer is asked to attack

1. Is the three-rung ladder the right vocabulary, or does `declared` still
   overclaim in a way a caller will misread?
2. Does `atLeast` genuinely close the silent-downgrade hole, or does it move it?
3. Is deriving strength from "which mechanism cowork used" actually sound, given
   cowork cannot observe whether the agent obeyed the argv it was handed?
4. Does a list of grants create ordering or precedence problems — overlapping
   paths, a `read` grant nested inside a `readwrite` one, which grant becomes
   the working directory?
5. Is the load-time/dispatch-time split for config failures drawn in the right
   place?
6. What does this make harder later — specifically, does it foreclose the
   `enforced` rung being implemented as a seatbelt profile?
