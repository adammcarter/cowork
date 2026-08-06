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

**`ttl_seconds`** is an unsigned integer with the unit in its name. Absent means
90 days. Anything unparseable is refused at load, like every other configuration
value — never rounded to something shorter.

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
