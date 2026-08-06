# TTL — delete transcripts older than a configured age

**This is the whole contract.** `ttl-design-history.md` records four review
rounds and is non-normative; where it disagrees with this file, this file is
right.

## What it does

Cowork records a timestamp when it seals a transcript. The sweep that already
enforces the disk quota also deletes transcripts older than `ttl_seconds`
(default 90 days).

**Only the transcript.** The dispatch record, its task text and its verdict
survive. `output` answers `purged` / `generation_deleted`, exactly as it already
does when the quota reclaims something.

## What it does not promise

**Best effort on the machine's own clock.** A badly wrong clock could delete
something recent, and cowork cannot detect that.

**No deadline.** The sweep runs when work happens — at seal, and at startup. A
records root nobody touches never expires.

Both are said in the config help rather than implied, because the alternative is
a key that reads as a promise the code cannot keep.

## The rules

**The timestamp** is `sealed_at_unix_seconds`, at manifest version 3.

**Three ways a generation is skipped**, each skipped rather than guessed at:

```
  no timestamp      a manifest older than version 3 — nothing to compare
  a newer manifest  version > 3, whose field may not mean the same thing
  a nonsense time   in the future, or before cowork v2 existed
```

**TTL runs before quota**, so nothing is deleted twice and quota only considers
what TTL left behind.

**`ttl_seconds`** lives in `[retention]`, beside the quota. Unsigned integer,
unit in its name.

- **Absent means 90 days**, which is `7776000` — the literal is here so a test
  can pin it rather than infer it.
- **Zero is refused**, like every other zero bound in this repo
  (`unusableBound`, `unusableBudget`, ADR 019 clause 9). A bound that bounds
  nothing is a configuration mistake, not an instruction to delete everything at
  the next sweep. That is the one gap where a wrong guess ships silent
  destruction, so it is decided here rather than left to whoever writes the code.
- Anything unparseable is refused at load like every other configuration value —
  `"90d"`, a fraction, a boolean, a quoted number. Never rounded to something
  shorter.

**"Before cowork v2 existed" is 2026-01-01.** A real date rather than a feeling,
comfortably before the first v2 commit and unambiguously nonsense as a seal time.

**On disk the manifest field is `sealed_at_unix_seconds`**, snake_case, spelled
exactly that way. The rest of the record encodes camelCase, so this needs
explicit `CodingKeys` — a durable file format's field name is contract, and the
encoder's default is not a decision anybody made.

## The startup sweep's cost, and where it was moved to

It walks the records root and reads one bounded header per generation. That is
the same walk the quota already performs at seal, so it is not new work — but it
is a walk that grows with the root, and a root with thousands of dispatches is
exactly the root TTL exists for. Measured on a synthetic root, warm cache:

```
  empty root                          0.08s
  5,001 records, no transcripts       0.59s   ownership reconciliation, pre-existing
  5,001 records + sealed transcripts  0.85s   the age sweep's share is ~0.25s
  1 record, 8,001 generations         0.35s   ~34µs per generation, the sweep alone
```

**So it does not run ahead of the handshake.** The sweep is started after the
transport is serving, as a detached task at background priority, and awaited at
the shutdown barrier. Housekeeping does not get to hold the work cowork exists
to do, and the age rule never promised a deadline — a sweep that lands a second
late lands.

**The barrier is what keeps the startup arm honest.** Cowork is often a short
session: started, greeted, gone. A detached sweep nobody waited for would run
only on the roots whose sessions happened to live long enough, which is not a
rule. Awaiting it at shutdown makes the arm unconditional.

**Known and accepted: no test pins that barrier.** Removing `await expiry.value`
was tried against the suite and every test still passed — on a fixture root the
sweep wins the race by luck. The race only opens on a root large enough to
matter, and pinning it would cost a multi-second, load-sensitive timing test.
The cheap alternative was judged worse than the gap.

**The bigger startup cost is not this.** Ownership reconciliation walks the same
root before a single tool is served and is roughly twice the sweep's share at
5,000 records. It predates TTL and is out of this slice's scope; it is the thing
to look at if launch latency ever becomes a complaint.

## Why this is smaller than four rounds of review suggested

Review is adversarial by design and will always find another edge. Most of what
it found is about several machines sharing a records root, older cowork binaries
writing into it, and crash-consistency mid-sweep. Real in general; not real
here — a local tool, one user, one machine, one binary.

**The worst realistic failure is that some files are not deleted when
expected**, which is exactly today's behaviour, and the dispatch record survives
either way, so nothing a user would miss can be lost.

The findings are kept in the history file. If cowork ever grows shared roots or
concurrent versions, that is where to start.
