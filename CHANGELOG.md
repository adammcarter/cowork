# Changelog

## 1.1.1 — 2026-12-21

Security and reliability fixes from an audit of the whole of cowork. Upgrading
is recommended for everyone. There is nothing to configure, and the socket and
the record files are as they were in 1.1.0.

### Security

- **A worker's output can no longer stop the daemon.** One deeply nested line
  of JSON, or an ACP request with an id JSON cannot carry back, ended the
  daemon and every worker attached to it, and a detached worker's line did so
  again at each restart. JSON nested past 64 levels, or not in UTF-8, is now
  refused before it is parsed, and such a request ends only its own session.
- **A resume handle is never read as an option.** A handle a worker reports
  must start with a letter or a digit. Any other is not recorded, and one
  already in a record is refused as having no continuation.
- **A NUL byte in what a worker is started with is refused** as
  `spawn.nul_byte` instead of stopping the daemon.
- **A reported denial no longer carries the worker's credential.** The refused
  command and the reason are redacted as the transcript is.
- **A session speaks only to its own user's daemon.** The kernel is asked which
  account answers the socket before anything is sent. Another account's process
  is refused as `daemon.peer_not_ours`.
- **The `cowork-setup` skill verifies the download** against its published
  checksum before unpacking it.
- **Release builds run pinned actions.** Every GitHub action the workflows use
  is pinned to a commit.

### Fixed

- **A daemon started from inside a worker no longer ends itself** when that
  worker finishes. It is started without the variables that name the worker,
  and the check for leftover processes never counts the daemon.
- **A brief failure to read the records folder no longer ends the daemon** and
  the workers it holds. It is logged once as `daemon.inherit_retrying` and
  tried again. Starting over a folder that cannot be read is still refused.

### Changed

- **A line of worker output nested past 64 levels is skipped without a note.**
  If the answer was in that line, the dispatch ends without it.

### Upgrading from 1.1.0

Pull your clone and run `./scripts/install.sh`, then restart each MCP host
session that runs cowork. As before, do not run `cowork stop`: it cancels any
worker still attached to a session.

## 1.1.0 — 2026-12-21

What the official Swift SDK made cheap to turn on, and two faults in how a
caller reads what its worker said. The socket and the record files are as they
were in 1.0.0.

### New

- **cowork tells the host's model how to use it.** Discovery carries usage
  notes: a caller's session is told how launches, ids, questions and output
  work, and a worker's session how to tell, ask and finish.
- **The binary serves cowork's skills.** A caller's session lists
  `cowork-dispatch`, `cowork-setup` and `cowork-workers` and serves each
  `skill://<name>/SKILL.md` over MCP, so a host that reads skills over MCP
  needs no skill folder installed. A worker's session serves none.
- **Anything a worker said can be read whole.** Every question and message in
  `dispatch_status` and in a task's result says its `number`, its
  `text-bytes` and whether it is `text-truncated`. `dispatch_status` with
  `detail: "with_full_question"` returns the open question byte for byte, or
  the one numbered by `question`; `detail: "with_full_message"` with
  `message` returns that message. A cut open question names the call in
  `question-rest`.
- **Discovery describes cowork** beyond its name and version: a title, a
  description, a website and an icon.
- **Transcripts say more.** Each listed transcript has a title and a
  description, and the time it last changed once its dispatch has ended. A
  client listening through `subscriptions/listen` is told when a dispatch's
  transcripts are done, and the address `cowork://dispatch/{id}/{channel}`
  offers completions for both parts.
- **Results say how long they may be reused.** The tool list, the resource
  template list, discovery and a whole read of a finished transcript are
  marked reusable for an hour, privately.
- **One line names the client.** A session writes
  `cowork: info client.identified` to stderr once, with the client's name and
  version and whether it runs tasks.

### Changed

- **`dispatch_status` lists the newest of a long conversation.** Each of the
  two lists, messages and questions, holds the newest items that fit 32 KiB,
  and says where it starts when older ones were left out
  (`first-listed-message`, `first-listed-question`, `observed-questions`).
  A conversation that fits reads as before. In 1.0.0 a conversation of a few
  thousand items answered only `answer.too_large`.
- **`dispatch_status` refuses a number it cannot use:** `message.unknown`,
  `question.unknown`, `detail.stray_number` and `detail.number_missing`.
- **Resources are advertised with subscriptions**, for the notices above.
  `resources/subscribe` itself is still refused; listen instead.

### Fixed

- The `cowork-setup` skill pointed at `templates/`, which only a checkout
  has. It now links to the templates in the repository.

### Upgrading from 1.0.0

Pull your clone and run `./scripts/install.sh`, then restart each MCP host
session that runs cowork. A session left open across the upgrade answers every
call with an error until it is restarted. The first new session replaces the
running daemon by itself and work in flight carries on, so do not run
`cowork stop`: it cancels any worker still attached to a session. The
installer keeps the binary it replaces as `cowork-v1`, unless a `cowork-v1`
is already there, in which case the old binary is overwritten.

If you copied or linked the skills into your host's own skill folder, an
interactive host now lists each one twice: once from the folder and once
under the server's name. That is harmless. Keep the folder copies unless
every host you use reads skills over MCP: a host run without a person at it
may never ask the server for them.

## 1.0.0 — 2026-12-20

The first release of cowork as it is now: one resident daemon per user, an MCP
front door on the official Swift SDK, and a contract module that holds the
words both sides share. Earlier 0.x releases are not carried forward; this
history starts here.

### What there is

- **`cowork stdio`** is the one verb an MCP host launches. It speaks MCP over
  stdio, and its launching tools run as MCP tasks, so the host must support
  tasks. `cowork serve`, `cowork daemon --detach`, `cowork status`,
  `cowork stop` and `cowork worker` are the other verbs.
- **Tools for the caller:** `dispatch_start`, `dispatch_resume`,
  `dispatch_reply`, `dispatch_finish`, `dispatch_cancel`,
  `dispatch_status`, `dispatch_list`, `dispatch_output`, `backend_list`
  and `backend_models`.
- **Tools for a worker**, back to whoever started it: `ask_parent`,
  `tell_parent` and `finish`.
- **The task carries the wait.** A launch, a reply and a resume answer with a
  task that completes when the worker asks its caller something, waits for a
  reply, or ends. A host without the tasks extension is refused on
  `dispatch_start`, `dispatch_resume` and `dispatch_reply`; there is no polling
  fallback.
- **A dispatch's answer is `answer`, first in its report**, with its own
  32 KiB budget; a cut answer names the `dispatch_output` call that reads the
  rest.

### Not in this release

These were in 0.x and are not part of 1.0.0:

- role tools and role files, and project profiles;
- `dispatch_tags` (tags remain a launch argument and a `dispatch_list`
  filter);
- `backend_prove` (`backend_list` reports what was observed);
- `dispatch_wait` and the daemon's wait parking;
- `cowork monitor`, `cowork connect` and the live mirror;
- translation of version-0 configuration, and `cowork history` with the
  legacy history it read.
