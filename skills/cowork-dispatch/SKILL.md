---
name: cowork-dispatch
description: Send work to another AI agent and supervise it, using cowork. Use when handing a task to a separate model, choosing which model and effort to send it to, writing the brief, or deciding what to do when that work finishes.
---

# Dispatching cowork workers

Cowork sends a task to a separate AI agent — a **worker** — running in its own
process. You write a brief, cowork runs the worker, you watch it and check what
it produced. The worker sees only what you wrote, so brief it like a contractor
you cannot phone.

## Send one

The smallest dispatch that works. Four arguments, all required:

```json
{
  "tool": "dispatch_start",
  "arguments": {
    "backend": "codex/gpt-5.6-terra",
    "intent": "Add the missing retry test",
    "task": "<the full brief — see below>",
    "workspace": "/absolute/path/to/repo"
  }
}
```

- **backend** — which tool runs the work, as `name` or `name/model`.
- **intent** — one line saying why, for the person watching.
- **task** — the brief. This is the whole job; see below.
- **workspace** — an absolute path, or `null` for no directory.

Call `backend_list` to see what is configured and `backend_models` for the
models a backend offers. Do not guess a backend name: they are configured per
machine, and yours will differ from any example.

### Everything else you can pass

Add these only when you need them. The defaults are right for most work.

| argument | what it does |
|---|---|
| `effort` | how hard the model thinks. Not every backend supports it |
| `tags` | labels to find this dispatch by later |
| `workers` | `"detached"` (default) survives your session; `"attached"` dies with it |
| `interactive` | `true` lets the worker ask you questions mid-run |
| `standing` | text applied to this worker on top of the task, where the row supports it |
| `tool_servers` | narrow which MCP servers the worker gets; omit for the backend's own set |
| `teardown` | a command to run when it ends: `{"command": [...], "on": [...]}` |
| `approval` | only the word `"bypass"`, and only where the backend's row declares it |

`workspace` also accepts `"provisioned"`, which gives the worker a fresh
directory of its own rather than a path you name.

## Pick a model and effort

If the user named a model or effort, use theirs. If they did not, pick the
combination that fulfils the task without overdoing it.

Raise effort before switching to a smaller model. Low and medium effort keep
strong quality at a fraction of the tokens, so a capable model at low effort
usually beats a weak model at high effort.

## Write the brief

The worker sees only your `task`. It cannot see your conversation, your screen,
or anything you did not write down. Put all of this in:

1. **The artifact** — what it should produce, exactly.
2. **The files** — which paths are in scope, and which are off limits.
3. **The verification** — the command it must run to prove the work, and the
   result that counts as passing.
4. **The stop condition** — what "finished" means, and what to report.
5. **"Do not ask questions."** A worker CAN stop and ask you (see below), and
   one that does is idle until you answer. Unless you intend to sit with it,
   tell it to decide for itself and carry on.
6. **Environment gotchas you already know** — the exact build or test command,
   flags that are needed, anything that failed for you. A worker will hit the
   same wall and stop.
7. **"Verify against the source, do not guess"** — when the task depends on a
   data shape, a field name, or an API, tell it to go and read the real thing
   first. A worker that guesses a shape writes confident, wrong code.

Keep the task bounded. If you cannot say what "done" looks like in a sentence,
it is too big — split it.

## Watch it

`dispatch_start` returns immediately with an `id`; the worker runs on.

- **`dispatch_wait`** with that `id` blocks until something happens. Use this.
- Do **not** call `dispatch_status` in a loop. That is polling, and it wastes
  your turns without making the work go faster.
- A wait that returns `bound_elapsed` means your timeout ran out, **not** that
  the worker failed. Wait again.
- `dispatch_start` also returns a ready-made `monitor` command. Run that if you
  want a live stream of the worker's output. Use the one it gives you rather
  than writing your own — it already points at the right records.

## When it ends

| state | what it means | what you do |
|---|---|---|
| `succeeded` | the worker finished and believes it worked | check the work yourself — see below |
| `failed` | it errored | read the output, fix the brief or the environment, retry |
| `timed_out` | it ran out of time | the task was too big, or it stalled; split it |
| `cancelled` | somebody stopped it | keep anything useful it produced |
| `blocked` / `needs_input` | it needs something you did not give it | supply the missing thing, send a new dispatch |

## Check the work — this is the important part

**`succeeded` means the worker finished. It does not mean the work is right.**

Read what it actually changed — the diff, the file, the output. Do not rely on
its own report of what it did. Run the verification command yourself.

This is not caution for its own sake. In one recent session, six of eight
workers reported success while carrying a real defect their tests did not
catch. Every one was found by reading the diff. None by trusting the summary.

## Mistakes that cost the most

- Trusting the worker's report instead of reading its work.
- A vague brief: no named artifact, no verification command, no stop condition.
- A relative workspace path. Use an absolute one.
- Retrying an identical brief after a refusal, and getting the identical refusal.
- Polling `dispatch_status` instead of waiting.
- Sending a huge task, then finding the failure only at the end.

## If it asks you something

A worker has three tools of its own: `ask_parent`, `tell_parent` and `finish`.

If it calls `ask_parent`, the dispatch goes to `awaiting_input` and the worker
STOPS. It is not failed and not finished — it is waiting on you, and it will
wait indefinitely. A worker left unanswered is a run you have paid for and
abandoned. Answering it, stopping it, and continuing from it are the
**cowork-workers** skill.

## Permissions

Each backend carries an approval posture, set in the machine's configuration,
not by you. `backend_list` shows it. You generally cannot widen it from a
dispatch: passing `approval: "bypass"` to a backend whose row does not declare
bypass is refused outright.

So when a worker is refused something, the fix is almost never to grant it more.
Report what was refused and stop. If the work genuinely needs wider permission,
that is a configuration change for the person who owns the machine.

## Tools for the worker

Workers inherit the MCP servers their backend declares. `backend_list` reports
`tool_servers` and `declared_servers` per backend — check there before sending
a task that needs a particular tool, because a worker missing the tool it needs
fails in a way that looks like a bad brief. `tool_servers` on `dispatch_start`
narrows that set when you want to hand over less.
