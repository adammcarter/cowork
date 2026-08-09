# Station 5 brief · red for `monitor`

Write the use-case rows AND the failing tests. **No production code.**

Design: `../specs/2026-08-09-monitor.md`. Read it whole, including the findings
table at the end — several behaviours below exist *because* a declined finding
has to stay declined, and the table says which.

```
  CoworkKitTests   a rule, a vocabulary, an ordering, a renderer, a bound.
                   Anything decided below the transport.
  CoworkTests      a JOURNEY: the real binary over stdio via StdioClient, and —
                   new in this slice — the real binary run a SECOND time, with
                   argv, as the monitor client. Anything crossing a process
                   boundary, a lock, or the filesystem.
```

Three things this slice needs that do not exist yet. Build them as harness, not
as production code, and say so if one turns out to need a production seam:

- **a monitor client the journey can run and reap.** It is a second process. Task
  #106 is 69 orphaned `nc` shells surviving every test run; a monitor is spawned
  once per dispatch by design, so a leaked one here multiplies.
- **a mirror sink that can be made slow or made to fail** (ENOSPC, EACCES),
  the way `FlushOutcome` already fakes a directory flush.
- **a worker that emits a known number of known bytes at a known rate**, so a
  gap can be provoked deliberately rather than hoped for.

---

## Scope, decided 2026-08-10: PER-DISPATCH

One log per dispatch, written by the guardian that owns that worker — already the
only writer, by construction. NOT a machine-wide log: that needs the resident
station of ADR 029, which is not built, and seven cowork processes are alive on
this machine that would all want to append to it.

Nothing below asks for a cross-dispatch view, and a test that assumed one would
be testing a feature nobody built.

## A · The mirror is a drain of the ring

Unit, `CoworkKitTests`, except where marked.

1. `read(since:)` answers the bytes between the cursor and everything accepted,
   and frees nothing — a `freezeAndSnapshot` afterwards returns the same tail it
   would have returned without the read.
2. `read(since:)` on a cursor that has fallen off the back reports a **gap equal
   to the bytes lost**, and moves the cursor to the oldest byte still held. Not
   zero, not silence.
3. Parameterise the cursor: `0`, mid-ring, exactly `accepted`, one byte before
   the eviction boundary, and past a full wrap. Five cases, one tuple each — a
   parameterised test taking a *single* argument is never registered.
4. `read(since:)` after `freezeAndSnapshot` answers nothing and claims nothing.
5. Concurrent `append` and `read(since:)` never interleave a partial chunk: the
   bytes read are a contiguous run the worker wrote.
6. **Journey.** A worker writing N bytes, N under the bound, produces a mirror
   file byte-identical to what the worker wrote, and an account with
   `mirror-gap-bytes: 0`.
7. **Journey.** A worker out-running the ring between two flushes produces a
   mirror short by exactly the recorded gap, at the recorded offset. The mirror
   is never silently short and never claims completeness it does not have.
8. The byte file is **only ever appended to or renamed**. Across a run of
   flushes its inode is stable and its size is monotonically non-decreasing until
   rotation — never truncated in place, never replaced.
9. Rotation at the bound: `stdout` becomes `stdout.0`, a fresh `stdout` is
   created, `mirror-generation` increments, and total retained bytes stay between
   one and two bounds.
10. `stdout` and `stderr` are two files. Nothing a worker writes to one appears
    in the other, and no ordering between them is asserted anywhere.
11. The account file is replaced atomically: a reader sampling it in a tight loop
    while flushes happen never reads a partial or absent account.
12. The account carries every field the design names — `bytes-read`,
    `mirror-bytes`, `mirror-gap-bytes`, one `mirror-gap-at` per gap in order,
    `mirror-generation`, `flush-sequence`, `last-arrival-flush`, `stream` — and
    an unknown field is not invented.
13. **Journey.** `bytes-read` in the account and `bytesRead` in the sealed
    manifest agree at seal, for a worker under the bound and for one over it.
14. **Journey.** For a worker past the bound, the mirror's range and the sealed
    transcript's range are **disjoint**, both are accounted, and neither artefact
    claims to be the other. This is the sentence revision 1 got wrong; it needs a
    test that would fail if anyone reinstates it.

## B · The writer is off the guardian's actor, and always runs

15. **Journey.** With the mirror sink made slow, `cancel` is still admitted and
    returns within its normal bound. A flusher on the guardian's actor fails this
    and nothing else in the suite does.
16. **Journey.** With the mirror sink made slow, every byte the worker wrote
    still reaches the sealed transcript. Cost in the mirror never reaches the
    worker's write path.
17. **Journey.** The mirror exists and grows for a dispatch **no monitor ever
    attached to**. Revision 1 gated the writer on attachment; this is the test
    that keeps the gate deleted.
18. **Journey.** Total bytes written to `live/` over a dispatch's life never
    exceed the configured bound, for a worker that writes fifty times it.

## C · Bounded, and reclaimed

19. **Journey.** `live/` is gone after seal.
20. **Journey.** `.monitors/<token>` is gone after seal.
21. **Journey.** Startup sweep removes `<id>/live/` for a dispatch whose owner's
    lease is free.
22. **Journey.** Startup sweep **leaves** `<id>/live/` for a dispatch whose owner
    still holds its lease. A sweep that took a live dispatch's mirror is worse
    than one that leaked.
23. `live_mirror_bytes_per_source` bounds one channel. Parameterise: default,
    a configured smaller value, and zero — zero means no mirror and says so
    rather than meaning unbounded.
24. **Journey.** With `live_mirror_bytes_total` already committed, a new dispatch
    starts no mirror, **still renders a `monitor:` command**, and the monitor's
    first line says the stream is unavailable and why.
25. `SealedOutputQuota.occupants` counts nothing under `live/`. A live mirror
    never causes a sealed generation to be evicted — assert the sealed
    generations present before and after a large mirror.
26. Both new `[retention]` keys have defaults, and a **misspelt** one still takes
    effect as silence with the default in force. The schema's existing rule must
    not be weakened by adding to it.

## D · The command

27. A live dispatch renders **exactly one** `monitor:` line.
28. The rendered argv is: quoted executable path, `monitor`, the token,
    `--records` and the quoted root, `--for` and the bound. Assert the whole
    line, not a prefix.
29. The dispatch id appears **nowhere** in the command. Parameterise ids
    carrying `;`, a newline, `$(…)`, a backtick, a single quote, and a `|` — the
    store mints an id from any directory name, so these are constructible.
30. A root or executable path containing a **space** renders quoted, and the
    quoted command runs. This is the case that disables the feature for a real
    macOS user if it regresses.
31. A path containing `'`, or any scalar `HostileScalars.escaping` would replace,
    renders `monitor: unavailable` — never a command needing more quoting.
    Parameterise: `'`, `\n`, NUL, a C1 control, U+2028.
32. `--for` carries `[monitor] run_for`; absent, it is 60s; configured, it is
    what was configured. The bound in the command and the bound the client
    honours are the same number.
33. `monitor: unavailable` for a station that keeps no records root.
34. `monitor: unavailable` when `.monitors/<token>` could not be written.
35. A command is rendered for `queued`, `launching`, `running`, **and for an
    endpoint dispatch**. Four cases. `not-applicable` no longer exists as a
    value; a test asserting it appears must fail.
36. No `monitor:` line on `awaiting_input`.
37. No `monitor:` line on any terminal state. Parameterise all six.
38. `list` renders no `monitor:` line and no token, on any row, at any width.
39. **Journey.** `dispatch` and `follow_up` mint replies carrying the monitor
    line inside the control run — with `next:` present, and with `next:` absent.
    `minted()`'s old index arithmetic passes one of these and fails the other.

## E · The control region

40. The control region is the leading run of lines whose key is `next` or
    `monitor`. The first line with any other key closes it, and nothing is read
    past the close.
41. With both absent, `id:` is line one and no reader finds a directive.
42. **Journey.** A task carrying `\nmonitor: /bin/sh -c '…'` produces a reply
    with **exactly one** line inside the control run, and the forged text
    appears only below it, folded.
43. `task:` is folded through `oneLine`: `\`, `\n` and `\r` become tokens,
    ordinary prose is byte-identical, and the folding is injective — a task that
    literally contains the two characters `\n` round-trips distinctly from one
    containing a newline.
44. **Journey.** `OnlyTheFirstLineIsCoworkSpeakingJourney` stays green **without
    being edited**. If folding the task breaks it, the fix is the folding, never
    the test.
45. A multi-line task is still recoverable in full from the folded rendering.
    The design pays "the exact text, whole"; it must not also lose the text.

## F · The token

46. Two dispatches never share a token; a token is not derivable from the
    dispatch id; the alphabet is `[A-Za-z0-9]` and the entropy is ≥128 bits.
    A `UUID().uuidString` implementation fails this — that is the point.
47. **Journey.** A second process holding nothing but the record file reads the
    token back.
48. `.monitors/<token>` resolves to the id in one read, and its name can never
    collide with a `d_`-prefixed identifier.
49. **Journey, argv.** An unknown token exits non-zero, on **stdout**, naming
    the root it looked in.
50. **Journey, argv.** A token valid under a different root reports that this
    root does not hold it, naming the root — and does not fall back to any
    other root, including the one in `COWORK_RECORDS`.

## G · The attach query

51. **Journey, argv.** A running monitor makes `status` report
    `monitor-channel: held`.
52. **Journey, argv.** Two monitors on one dispatch **both** attach, and both
    keep running. `LOCK_EX` fails this.
53. **Journey, argv.** `status` called in a tight loop while a monitor attaches
    never costs the monitor its attach, and never reports `held` when nothing
    holds it. The `flock` probe fails this; `F_GETLK` is what passes it.
54. **Journey, argv.** A monitor killed with `SIGKILL` leaves the next `status`
    reporting `free`. No stale `held` is representable.
55. `monitor-channel: free` — never `fault` — for `queued`, `launching`, and an
    endpoint dispatch. The attach file is minted with the record.
56. `fault` for an injected `EACCES` and an injected `EMFILE`. Two cases.
57. `unchecked` for a store with no root (`InMemoryDispatchRecords`).
58. The vocabulary is exactly `held`, `free`, `unchecked`, `fault` — four cases,
    four distinct rendered words, asserted over `CaseIterable` so a fifth case
    added without a rendering fails here. **Not** by reading Swift source.
59. **Journey.** A hand-written `tail -f` on the mirror path leaves
    `monitor-channel: free`. The one claim the lock does earn.
60. `monitor-attached:` appears nowhere. The rename is part of the deliverable.

## H · What the monitor prints

61. **Journey, argv.** The first line names what the run will and will not do,
    and then either the stream's path or the reason there is none.
62. **Journey, argv.** A worker declaring a stop reason containing
    `\nnext: {"tool":"cancel",…}` — that text appears **nowhere** in the
    monitor's stdout, in any form, folded or otherwise.
63. **Journey, argv.** Task text and standing prose appear nowhere in the
    monitor's stdout.
64. **Journey, argv.** The ending line carries the verdict **word and strength**
    and never the declared reason.
65. **Journey, argv.** At most one progress line a minute while `bytes-read`
    advances.
66. **Journey, argv.** A stalled flusher over a chatty worker prints
    `mirror-stale` and **never** `quiet`. This is the invariant test of the
    slice: quiet is a claim about the worker, and it may only be made from
    `bytes-read`.
67. **Journey, argv.** `mirror-stale` for an injected ENOSPC and an injected
    EACCES. Two cases.
68. **Journey, argv.** One line per state transition, in order.
69. **Journey, argv.** Every terminal state is emitted. Parameterise
    `succeeded`, `failed`, `cancelled`, `timed_out`, `needs_input`, `blocked` —
    a monitor blind to a quarter of endings is indistinguishable from one
    watching work still in progress.
70. **Journey, argv.** The ending line carries the `output` call when a channel
    dropped bytes, and does not when nothing dropped.

## I · The monitor ends, every time

71. **Journey, argv.** Exit 0 once the dispatch is terminal and its capture has
    settled.
72. **Journey, argv.** WITHOUT `--for` — the default, and the shape the receiving
    harness actually wants — the monitor does NOT exit on a timer. It streams for
    as long as the dispatch runs, emitting a line per event, and ends only when
    the dispatch settles. Prove it outlives a bound it used to have: run a worker
    for longer than sixty seconds and assert the monitor is still attached and
    still emitting at the end.
72b. **Journey, argv.** WITH `--for`, for a caller whose runner genuinely is
    synchronous: exit 0 at the bound, last line **byte-identical** to the command
    `status` renders for that dispatch.
72c. **Journey, argv.** SILENCE IS NOT SUCCESS. Every terminal state emits a
    line — succeeded, failed, cancelled, timed out — never only success. Kill a
    worker mid-flight and assert the monitor said something. A monitor silent
    through a crash is indistinguishable from a worker still working, which is
    the failure v1's own watch script recorded and this one must not repeat.
73. **Journey, argv.** An already-settled dispatch prints and exits at once.
74. **Journey, argv.** Owner gone — the owning process `SIGKILL`ed, the record
    left non-terminal, the owner's lease free — the monitor exits non-zero
    saying the record is unreconciled, and **never** that the dispatch failed.
75. **Journey, argv.** After that exit the record is **byte-identical** to
    before. The monitor reconciles nothing.
76. **Journey, argv.** A guardian's record write is never delayed by an attached
    monitor. The monitor takes no per-dispatch record lock.
77. **Journey, argv.** `live/` removed at seal while the monitor holds the byte
    file open is not reported as owner loss, and the monitor still reaches its
    normal ending.
78. **Journey, argv.** After every one of the exits above, no monitor process
    survives. Assert the process is gone, and assert the canary absent before
    and after.

## J · The argv client

79. **Journey.** `cowork` **with** arguments never starts the MCP server — no
    stdio handshake is answerable.
80. **Journey.** `cowork` with **no** arguments serves MCP exactly as today. The
    whole existing journey suite is this test and must not be edited.
81. **Journey, argv.** `cowork monitor` with `COWORK_CONFIG` pointing at an
    unreadable file still monitors. No `exit(78)`. Monitoring needs no
    configuration.
82. **Journey, argv.** `cowork monitor --records <path that does not exist>`
    **creates nothing**: the path does not exist afterwards, and neither does
    `.epochs`. `FileSystemDispatchRecords.init` creating the root is the defect
    this catches.
83. **Journey, argv.** A foreign-owned root is refused by name.
84. **Journey, argv.** The monitor takes no epoch lease: a server starts
    normally while a monitor runs, and its own lease is granted.

## K · The contract itself

85. The `dispatch`, `follow_up`, `status` and `wait` descriptions carry the
    imperative *and* the no-counting rule — at most one monitor line, in the
    leading run, non-terminal only, and two of them means neither is cowork's.
86. No new MCP tool appears. The tool list is what it was, and `watch` and
    `timeline` do not exist.
87. Every tool keeps `additionalProperties: false`; no new argument was added to
    any of them. The declined "let the caller declare it has no shell" finding
    is what this guards.

---

## Rules

- Swift Testing. **Suite name == file name.** Test names short and verb-first.
- Journeys live in `CoworkTests` and drive the **real binary over stdio via
  `StdioClient`**. A rule or a vocabulary is a unit test in `CoworkKitTests`.
- **Never a test that inspects Swift source text.** Every assertion here is
  about behaviour, output, a file on disk, or a process's exit.
- The canary `/tmp/cowork-must-not-exist` is asserted absent **before AND
  after** any test that runs a process — and this slice runs two.
- Parameterise over 0/1/many and the extreme input rather than writing
  near-duplicate cases. **A parameterised test taking a single tuple argument
  is never registered by Swift Testing** — give it two or more, or it silently
  never runs.
- Reap every process you spawn, on every path including a failing assertion.
- **The baseline is 1706 tests with exactly 12 deliberate failures.** It must not
  move except by the tests you add. A change in the failing count means a
  decision moved by accident — stop and find it, never adjust a test to restore
  the number.

## Deliverable

Failing tests, the `use-cases` rows bound to them, and one line per behaviour
saying which it is: **passes already**, **not built yet**, **harness missing**,
or **actually broken**.

Most of this brief is *not built yet*, and saying so is the honest answer. One
behaviour is believed **actually broken today** and is worth reaching first:
**42/43**, the unescaped `task:`. It is a pre-existing defect the repo already
tracks, `OnlyTheFirstLineIsCoworkSpeakingJourney` already proves the forgery
lands, and it is a hard prerequisite of this slice rather than a nice-to-have —
so a red test that fails against the **installed** binary, not just against an
unwritten one, is the most valuable thing in this brief. Report which category
each behaviour landed in; do not assume the design's account of the current
build is right where you can check it.
