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

## Spike findings (code discarded, findings kept)

```
  ANSI clear+rewrite   -> before\u{1B}[2J\u{1B}[Hafter
  bidi RLO             -> fix auth\u{202E}test d_VICTIM
  zero-width           -> fix\u{200B}auth\u{200D}test\u{FEFF}
  C0 / C1 / DEL / tab  -> \u{7} \u{85} \u{7F} \u{9}
  plain unicode        -> naive cafe, emoji, em-dash — UNTOUCHED
```

**The trap the spike caught: escaping inflates.** 2048 ESC characters render
as 12,288 bytes — six times the preview bound. Bounding the RAW task and
escaping afterwards reopens the oversized-row dead end through the escape
path, which is the same shape round 5 caught in damage details. So the ORDER
is a rule:

```
  THE BOUND APPLIES TO THE ESCAPED TEXT
      escape first, then cut on a character boundary of the ESCAPED
      rendering. task-bytes still reports the RAW task's true length.
```

**One mechanism, not two.** Newlines join the escape repertoire as \u{A}
rather than staying space-flattened: two overlapping sanitisers is how a
character slips between them. The forge journey's guarantee (one row stays
one row) is unchanged; the rendering of a newline changes from a space to a
visible escape.

**The repertoire, exactly:** C0 (0x00-0x1F), DEL (0x7F), C1 (0x80-0x9F),
zero-width (200B/200C/200D/2060/FEFF), bidi embedding and overrides
(202A-202E), bidi isolates (2066-2069). Everything else passes through
untouched — escaping ordinary text would make every non-ASCII task unreadable
and the tool worse than the attack.

## v2 — after adversarial round 1 (no-build, accepted in full)

The hand-written repertoire is dead. Four corrections, each one verified
against the reviewer's reasoning rather than taken on faith:

**1 · The repertoire is a PROPERTY SET, not a list.** U+2028 LINE SEPARATOR
and U+2029 PARAGRAPH SEPARATOR forge rows and are neither C0, C1 nor Cf —
they are Zl/Zp, and the hand-written list missed them, along with LRM/RLM,
the Arabic letter mark, invisible operators, variation selectors, tag
characters and the Hangul fillers. Unicode already defines the classes:

```
  ESCAPE when the scalar is any of:
    Cc  (controls)          Zl / Zp  (line & paragraph separators)
    Cf  (format chars)      Default_Ignorable_Code_Point
    noncharacters           literal backslash  (see 3)
  Everything else passes through untouched.
```

Swift exposes these as `Unicode.Scalar.Properties` (`generalCategory`,
`isDefaultIgnorableCodePoint`, `isNoncharacterCodePoint`) — the compiler
verifies the exact names at build; the snippet runner was down when this was
written and that is recorded rather than hidden.

**2 · The renderer emits INDIVISIBLE TOKENS, and the budget counts tokens.**
A `Character`-boundary cut of already-escaped text can split my own `\u{1B}`
into `\u{1` — the cut manufacturing the very malformation the escape exists
to prevent. And one grapheme can carry ten thousand combining marks, so a
Character is not a bounded unit at all. The primitive walks raw Unicode
scalars and emits one token per scalar — the scalar's whole UTF-8 bytes, or
one whole `\u{...}` escape — appending a token only if ALL of it fits.
There is no post-render cut anywhere.

**3 · Backslash escapes itself.** A real ESC and the six literal characters
`\u{1B}` rendered identically — non-injective evidence, and a caller could
WRITE what looks like an escape. `\\` restores injectivity: every rendered
row now decodes to exactly one source text.

**4 · `task-truncated` keeps one meaning:** true when not every raw scalar
of the task is represented in the preview. A task that fits raw but
overflows escaped is truncated — that is the truth, and no second reason
field is needed.

Open for round 2: whether the first slice's space-flattened newline rendering
was a stable promise (the journeys assert one-row-stays-one-row, not the
space), and whether the token walk has any remaining unbounded unit.
