---
name: cowork-workers
description: Manage cowork work that is already running or finished — find it, read its output, answer it, stop it, or carry it on. Use when a worker is waiting on you, when you have lost track of what is running, or when you want to continue from work that already ended.
---

# Managing cowork workers

Sending work is the **cowork-dispatch** skill. This one is everything after:
the work exists, and now you need to find it, read it, answer it, stop it, or
carry it on.

Every tool here takes the dispatch `id` that `dispatch_start` returned. If you
do not have it, start with `dispatch_list`.

## Find work

```json
{ "tool": "dispatch_list", "arguments": { "scope": "session" } }
```

`scope` is required and is the whole question: `"session"` is work this session
started, `"global"` is everything on the machine, including work started before
you existed.

Narrow it with `id`, `state`, `backend`, `tag`, `workspace`, or `task` — that
last one matches a substring of the brief, which is how you find a dispatch
when all you remember is what you asked for. Use `max_rows` and the returned
`cursor` to page rather than asking for everything.

`dispatch_tags` answers a smaller question — which tags exist in a scope — so
you can find the label before filtering by it.

## Watch it — an unwatched worker finishes into an empty room

**Cowork will not come and tell you a worker has ended.** There is no
notification and nothing appears in your terminal. A dispatch you are not
waiting on or monitoring finishes silently, writes its result to a record, and
stays there unread until somebody goes looking. Workers are `detached` by
default, so this outlives your session too: the work carries on after you
close the terminal, ends, and nobody ever reads it.

That is not a rare edge. A worker that ran twelve minutes, produced no answer,
and was recorded as `succeeded` because its backend exited zero did exactly
this three times before anyone noticed.

So: wait on it, or watch it, every time. Two ways, and they answer different
questions.

**Waiting on one dispatch** — `dispatch_wait` with its `id` blocks until
something happens to it. This is how you follow a worker you are waiting on.
Do not call `dispatch_status` in a loop instead: that is polling, and it burns
your turns without making the work finish sooner. A wait returning
`bound_elapsed` means your timeout ran out, not that the worker failed — wait
again.

**Streaming what is happening** — `dispatch_status` hands back a ready-made
`monitor` command for that dispatch. Run it to watch output as the worker
writes it, rather than learning everything at the end.

```text
monitor          this dispatch, until it ends
monitor-bound    the same, but gives up after a set time
monitor-session  everything this session is running, in one stream
```

`monitor-session` is the one for "what is going on right now" across several
workers at once.

Attach a monitor when you dispatch, not after something looks wrong. A worker
that stalls, asks a question, or goes down the wrong path is visible the whole
time it is happening; without a monitor you find out when it ends, and by then
you have paid for it.

## Read what it said

```json
{ "tool": "dispatch_output", "arguments": { "id": "d_...", "source": "stdout" } }
```

`source` is required: `stdout`, `stderr`, or `teardown`. Which one carries the
work differs by tool — some write their transcript to stderr — so if one is
empty, look at the other before concluding the worker said nothing.

Use `view: "text"` for something to read and `max_bytes` with the returned
`cursor` to page through a long run. `dispatch_status` gives the state and the
facts; `dispatch_output` gives the bytes.

**The first page is not the end of the run.** A long transcript comes back in
pages, and the last event on page one is wherever the page happened to stop —
usually mid-conversation, often a tool call. If you are asking "how did this
end", do not read from the start and look at the bottom: follow the `cursor`
to the last page, or read `ending.answer` from `dispatch_status`, which is the
declared result itself and does not need paging at all.

This is not hypothetical. A session read the first page of a finished worker,
saw a tool call at the bottom, concluded the run had been cut off mid-task,
and filed a bug. The worker had finished normally and its entire deliverable —
thirty-nine thousand characters of it — was sitting in `ending.answer` the
whole time.

## Answer a worker that is waiting

A worker can stop and ask you something. Its state becomes `awaiting_input`
and it does nothing further until you reply — it is not failed, and it will
wait indefinitely.

```json
{
  "tool": "dispatch_reply",
  "arguments": {
    "id": "d_...",
    "message": "<your answer>",
    "answers_question": 1
  }
}
```

`answers_question` is the question's number, which arrives with the question.
Pass it so your answer lands on the question you meant, not whichever one is
outstanding when the message arrives.

`dispatch_finish` ends the conversation without answering, when a worker is
waiting on something you have decided not to give it.

## Stop work

```json
{ "tool": "dispatch_cancel", "arguments": { "id": "d_..." } }
```

Cancelling is not failure. Anything the worker produced before you stopped it
is still there — read it with `dispatch_output` before you decide the run was
wasted. Cancel a worker that is doing the wrong thing rather than letting it
finish: a wrong answer arriving later costs more than the tokens you save.

## Carry work on

```json
{
  "tool": "dispatch_resume",
  "arguments": {
    "predecessor": "d_...",
    "task": "<what to do next>",
    "intent": "Address the review comments"
  }
}
```

Resuming starts a NEW dispatch that continues from a finished one, keeping its
context. Use it when the next step depends on what the last worker learned;
send a fresh dispatch when it does not, because carrying context you do not
need makes the brief worse, not better.

It takes the same shaping arguments as `dispatch_start` — `effort`, `model`,
`workers`, `tags`, `tool_servers`, `teardown`, `workspace`, `standing`.

**If the backend changed** since the predecessor ran, the resume is refused
rather than quietly running your work on a different model. The refusal names
both fingerprints. Only pass `acknowledge_changed_backend` when you have read
them and decided the change is fine.

## Which tool answers which question

| you want to know | tool |
|---|---|
| what is running | `dispatch_list` |
| how one dispatch is doing | `dispatch_status` |
| what it actually wrote | `dispatch_output` |
| what labels exist | `dispatch_tags` |
| tell me when something happens | `dispatch_wait` |

## Mistakes that cost the most

The first two are the ones that lose whole pieces of work rather than waste a
few tokens, and they are the easiest to commit, because nothing goes wrong at
the time:

- **Not calling `dispatch_wait`.** Nothing tells you the work ended. You end
  your turn, the worker finishes into an empty room, and its result is never
  read by anybody.
- **Dispatching without attaching a monitor**, so a worker heading the wrong
  way is invisible until it has finished heading there and you have paid for
  every token of it.
- Leaving a worker in `awaiting_input`. It is idle, not working, and it will
  stay that way until you answer.
- Reading `stdout` only, concluding a worker said nothing, and re-running it.
- Resuming when a fresh dispatch was wanted, and dragging stale context in.
- Cancelling and discarding the output without reading it.
- Letting a worker you already know is wrong run to completion.
- Concluding anything from silence. A worker can think for ten minutes without
  printing a character; a quiet monitor is not a stalled worker.
- Reading the first page of a long transcript and taking the bottom of it for
  the end of the run. It is the bottom of the page. Ask `dispatch_status` for
  `ending.answer` instead.
