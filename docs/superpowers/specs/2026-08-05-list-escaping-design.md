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

## v3 — after round 2 (no-build: the row was still visually forgeable)

**1 · Trusted bidi isolation, because escaping controls was never enough.**
Ordinary Hebrew or Arabic letters reorder neighbouring ASCII — identifiers,
punctuation, field syntax — through the bidi algorithm itself, no control
character required (UTS #55 documents exactly this). So after escaping and
bounding, the renderer wraps EVERY untrusted field in its own FSI…PDI frame,
owned by cowork: the row's fixed syntax stays in an LTR context, a
caller-supplied isolate is still escaped like any other Cf, and only the
renderer's own framing is ever active. The framing bytes live OUTSIDE the
field's content budget. RTL text stays readable — it is isolated, not
mangled.

**2 · The wire keys stay; the SEMANTICS are declared, and the types enforce
them.** Round 2 wanted `workspaceRendered`/`backendRendered`. Renaming keys
on a surface that shipped yesterday churns every consumer for a distinction
the schema can carry: the tool description now states that every string field
in a list row is a DISPLAY value — a rendering of another caller's words —
and that exact operational values (the real path, the real backend name, the
real task) live behind `status`. In Swift the boundary is structural: the
renderer consumes raw record data exactly once at row construction, rendered
fields live in their own type, and no renderer over arbitrary strings is
exposed — which is also the whole of the double-escaping defence (finding
3): a value that CANNOT reach the renderer twice never renders twice.

**3 · `budget >= 10` is a checked invariant** for every field that promises
progress on non-empty input — the largest token is the ten-byte
`\u{10FFFF}`, and a budget under one token would truthfully emit an empty
preview, which is a bound honoured and a purpose defeated. The generic
walker stays total for any budget; the FIELD budgets check the floor.

**4 · The grammar is canonical and versioned.** A backslash token is exactly
`\\`; an unsafe scalar is exactly `\u{HEX}`, uppercase, no leading
zeroes. The red suite computes the predicate INDEPENDENTLY from
`Unicode.Scalar.Properties` and proves: every unsafe scalar escaped, every
safe scalar byte-identical, every token ≤ 10 bytes, decode∘encode = identity.
The Unicode profile is the toolchain's; the tests pin the grammar so a table
upgrade that moves a scalar between classes fails a named fixture rather
than drifting silently.

**Accepted as-is from round 2's survivals:** no ZWJ carve-out (`👩‍💻`
renders as `👩\u{200D}💻`, and the family is whole behind `status`);
noncharacters stay in the profile (they are real scalars a Swift String can
carry); `task-truncated` keeps its single meaning; newline unification
stands.

## v4 — after round 3 (no-build: display-only must be structural)

**Conceded, and the concession recorded plainly.** v3 kept `workspace:` and
`backend:` as key names and declared their display-only nature in prose. The
reviewer's counter is decisive: a real path containing one backslash renders
with two, and on macOS the rendered string can name a DIFFERENT valid path —
so an operational-looking field is not merely ambiguous, it is a working trap
for any machine consumer that copies it into `dispatch(workspace:)`. Prose
cannot stop that; the surface must. And the churn defence was weak: this
surface shipped yesterday and nothing external consumes it yet. The cheap
moment to fix a permanently misleading name is now.

**On a text wire, the key IS the structure.** The reviewer's `{ "display":
… }` shape belongs to a JSON row; cowork's row is `key: value` lines. The
same distinction lands as key spelling:

```
  workspace-display: ⟨FSI⟩/Users/alice/repos/app⟨PDI⟩
  backend-display:   ⟨FSI⟩claude⟨PDI⟩
```

`-display` says on the wire what the Swift types say internally: a rendering
of the value, never the value. `task` keeps its name — its `task-bytes` /
`task-truncated` siblings already declare it derived, and it never named an
operational identifier in the first place. The exact path, backend and task
stay behind `status`.

**And the byte ceiling is measured where it is real.** The maximum-row test
computes its bound from the FINAL MCP-encoded row — FSI/PDI framing, JSON
string quoting, doubled backslashes, every field at maximum, damage variants
included — so the framing cannot silently invalidate the page's
maximum-row guarantee.

**The bidi claim, narrowed to what is establishable:** inside a CONFORMING
bidi implementation, an isolated field cannot reorder its surroundings —
bracket and neutral processing stay within the isolating run. A renderer
that strips or ignores isolates gets round-2 behaviour: escaped controls,
honest text, no isolation — no worse than before this slice, and the design
says so rather than claiming what a broken terminal cannot deliver.

## v5 — after round 4: the exception falls to its own test

`task:` becomes **`task-display:`**. The carve-out did not survive the exact
argument that overturned `workspace` and `backend`: a task containing literal
backslashes renders transformed, yet could come back under the exact name of
an operational parameter with `task-truncated: false` beside it — an
invitation to copy different words into `dispatch(task:)`. `task-bytes` and
`task-truncated` say length and omission; they never said "not the words".
The key now does.

The final row grammar, all display keys structural, old keys REMOVED not
aliased:

```
  id: d_XXXXXXXX-…                        (validated, never rendered)
  backend-display: ⟨FSI⟩…⟨PDI⟩
  state: … · generation: … · verdict: … · containment: … ·
  settlement: … · persistence: …          (fixed vocabularies, renderer-owned)
  task-display: ⟨FSI⟩…⟨PDI⟩
  task-bytes: N · task-truncated: bool    (facts about the RAW task)
  workspace-display: ⟨FSI⟩…⟨PDI⟩
  workspace-truncated: bool
  error: code · detail: …                 (damage rows; detail CLOSED to fixed
                                           ASCII + canonical bounded integers,
                                           enforced by type)
  cursor: base64url                        (exempt: identifier validated before
                                           minting, canonical unpadded alphabet)
```

Everything else from round 4 stands as caveats-with-tests: exact key
matching with the old keys gone; damage-detail construction closed at the
type level so a future localizedDescription cannot enter the trusted path;
the final-wire ceiling test covering every success and damage variant,
frames, JSON quoting, doubled backslashes, fixed keys and the maximum
cursor.
