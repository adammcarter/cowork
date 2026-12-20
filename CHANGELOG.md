# Changelog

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
