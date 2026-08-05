# Escaped list output — the frame

cowork-v2, branch `list-escaping`. The queued second half of the `list`
hardening: the first slice flattened newlines so a task cannot forge a row;
this one makes the REST of the hostile repertoire visible.

## The frame (owner delegated the shape; recorded here)

**The row itself ships already-safe.** Escaping lives in `DispatchRow`'s
rendering, not at display boundaries — one place, and every reader is
protected: a terminal, an orchestrating model, a log. The alternative (raw
wire, escape-as-you-draw) relies on every future reader remembering, which is
exactly the class of bug this slice exists to kill.

**What becomes visible:** C0/C1 controls (except the newlines already
flattened to spaces), ESC/ANSI sequences, and the bidi formatting characters
that can reorder or hide an identifier next to the wrong description. Rendered
as visible escapes (`\u{1B}`-style), never stripped — stripping would be
cowork silently rewriting a caller's words; escaping shows them as they are.

**What this changes about the preview's contract:** it is no longer promised
byte-for-byte as the task's opening; it is a faithful READABLE rendering of
that opening. The true byte count beside it (`task-bytes`) is unchanged and
still refers to the task itself. A task with no hostile characters renders
exactly as before.

**Scope:** every string field a record can carry into a row — task preview,
workspace, backend, damage detail. Not just the task: a hostile byte does not
care which field it arrived in.

**Deliberately NOT this slice:** the `status` `output:` → `settlement:`
rename. Queued separately by design; a breaking rename does not belong inside
a hardening fix.

**Done means:** adversarial fixtures — ESC/ANSI, bidi controls, zero-width,
C0/C1 — arrive visibly escaped in real rows over the real wire; clean tasks
render unchanged; the forge journey still holds; the 14-placeholder baseline
unmoved.
