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

## Watch it — an unwatched worker finishes into an empty room

**Cowork will not come and tell you a worker has ended.** There is no
notification and nothing appears in your terminal. A dispatch you are not
waiting on finishes silently, writes its result to a record, and
stays there unread until somebody goes looking. Workers are `detached` by
default, so this outlives your session too: the work carries on after you
close the terminal, ends, and nobody ever reads it.

That is not a rare edge. A worker that ran twelve minutes, produced no answer,
and was recorded as `succeeded` because its backend exited zero did exactly
this three times before anyone noticed.

So: keep the task, every time, and look in on long work.

**Being told when it happens** — a launch, a reply and a resume each answer
with a task. The task stays working until the worker asks you something,
waits for a reply, or ends, and then completes with the dispatch's status and
the reason it stopped. This is how you follow a worker. Do not call
`dispatch_status` in a loop instead: that is polling, and it burns your turns
without making the work finish sooner. A client that cannot run tasks cannot
launch, reply to or resume a worker: cowork refuses those three calls rather
than leave you to poll.

**Seeing what is happening** — `dispatch_output` reads what the worker has
written so far, and `dispatch_list` shows what this session is running. Look
while the work runs, not after something looks wrong. A worker that stalls,
asks a question, or goes down the wrong path is visible the whole time it is
happening; at the ending you have already paid for it.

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

## Answer a worker that is waiting

A worker can stop and ask you something. Its state stays `running`, and it
does nothing further until you reply — it is not failed, and it will wait
indefinitely. You see the question three ways: the task completes with
`wait.reason` `asked_its_caller` and the question's number and text;
`dispatch_status` shows it as `conversation.question`; and every cowork answer
carries a `waiting-on-you` line while any question is open.
A question over 256 bytes is cut there and says `text-truncated: true`; make
the call its answer names in `question-rest` (`dispatch_status` with `detail:
"with_full_question"`) to read it whole.
Every listed message and question says its `number` and `text-truncated`, and a
long conversation lists only its newest; read any one whole with `detail:
"with_full_message"` and `message: <number>`, or `detail: "with_full_question"`
and `question: <number>`.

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

`dispatch_finish` ends an interactive dispatch at the turn you name in
`expected_turn_id`, when you have nothing more to send it.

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
    "id": "d_...",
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
| tell me when something happens | the task the launch answered with |

## Mistakes that cost the most

The first two are the ones that lose whole pieces of work rather than waste a
few tokens, and they are the easiest to commit, because nothing goes wrong at
the time:

- **Dropping the task.** Nothing else tells you the work ended. You end
  your turn, the worker finishes into an empty room, and its result is never
  read by anybody.
- **Never looking at the output of long work**, so a worker heading the wrong
  way is invisible until it has finished heading there and you have paid for
  every token of it.
- Leaving a question unanswered. The worker reads `running` but is idle, and
  it will stay that way until you answer.
- Reading `stdout` only, concluding a worker said nothing, and re-running it.
- Resuming when a fresh dispatch was wanted, and dragging stale context in.
- Cancelling and discarding the output without reading it.
- Letting a worker you already know is wrong run to completion.
- Concluding anything from silence. A worker can think for ten minutes without
  printing a character; quiet output is not a stalled worker.
