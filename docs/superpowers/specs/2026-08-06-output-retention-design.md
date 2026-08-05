# Output — retention first, then the tool

## What the spike found, and why this is not the slice it looked like

`output` was framed as "add a paged, filterable read tool." The code says that
tool would have almost nothing to read.

```
  RetainedOutput = two flat text blobs
                   standardOutput · standardError

  Transcript.budget = 2000 bytes      ← not 2 MB. two thousand.
  kept TAIL-first, head discarded
  not configurable

  no entries · no sequence numbers · no timestamps
  no turn context · frozen once, at the end
```

A worker that emits 50 MB and fails leaves the **last 2 KB**. Paging is moot —
there is not one page to walk. Cursors have nothing to number. Turn filtering
cannot be added at the read end at all, because nothing records which turn a
byte belonged to. Live polling is not supported by the shape: the transcript is
frozen and handed out once, at the end.

The one thing already right is **tail-first**, and the reason is recorded in the
code rather than assumed: truncation used to keep the HEAD, so a worker that
echoed its own prompt filled the budget with the caller's own words and dropped
the actual error. That was measured on a real failure in the build being
replaced.

So the work is roughly **70% capture path, 30% tool**.

## What is being built

```
  CAPTURE                          READ
  ───────                          ────
  entries, not blobs               channel filter
  monotonic sequence per dispatch  turn filter
  turn stamp as observed           tail-from-end
  configured budget + bounds       cursor resume
  per-entry loss accounting        since_sequence
  tail-first eviction preserved    per-page loss facts
```

**Filters read cowork's own metadata and never the worker's content.** Channel
and turn are safe for that reason. A `contains` filter is deliberately excluded:
ADR 020 already refuses to publish a content digest of retained output because
it "could reveal a low-entropy secret", and a yes/no filter over redacted bytes
is the same oracle through a different door — `contains "sk-a"`, `contains
"sk-ab"`, one character at a time. Output is the one surface holding redacted
material, and a filter that answers questions about it defeats the redaction the
same tool promises.

## Where the bytes live

**`~/.cowork/dispatches/<id>/output/` — files under the existing gated root, with
the record holding only metadata** (sequence, offsets, turn stamps, loss facts).

Files rather than inline is the unlock: the 2000-byte budget exists because
output sits inside `record.json` today, and nobody wants a 50 MB blob re-parsed
on every `status`.

Under `~/.cowork` rather than inside the project, and the alternative was
considered rather than dismissed. Storing output in the workspace's own
`.cowork/` reads well — the bytes live where the work happened — and four things
kill it:

```
  ① workspace: null is FIRST-CLASS. "Start it wherever cowork is" is a
     documented option, and those dispatches have no project to live in.

  ② the workspace is CALLER-SUPPLIED. The previous slice found a workspace
     hijack — a repo holding a file named `claude` decided which program ran.
     Writing PROTECTED material into a directory the caller named runs that
     trust the wrong way round.

  ③ a `.cowork/` inside a repo gets COMMITTED. Worker output holds task text,
     tool results and sometimes credentials; that is a leak waiting on one
     forgotten ignore line.

  ④ ONE RECORDS ROOT IS ONE TRUST DOMAIN, ownership- and symlink-checked and
     refused by name before a single tool is served. A repo directory is far
     likelier to be synced, shared or symlinked than `~/.cowork`, and
     per-project roots multiply the domains that gate exists to protect.
```

Discoverability — finding a project's output where the project is — is answered
without moving the bytes: the record already carries the workspace and `list`
already filters on it, so `list --workspace <path>` then `output <id>` gets
there.

## The four things I expect to be wrong

### 1 · An entry boundary is cowork's invention, and calling it a fact is a lie

Bytes arrive in arbitrary chunks off a `DispatchSource`. A chunk boundary is
where the kernel happened to wake a reader — it is not where the worker finished
saying something. Three candidates, none obviously right:

- **per read** — honest about provenance, meaningless as structure, and a fast
  writer produces thousands of one-byte entries
- **per line** — useful for every CLI agent, and a lie for binary output
- **windowed by time and size** — no false structure, but the window is a knob
  nobody can reason about

Whatever is chosen, the record must say what an entry IS, or a caller will read
structure into it that cowork never observed.

### 2 · Tail-first eviction and a resumable cursor are in direct tension

Retention keeps the tail. A cursor points into a sequence. Evict the head while
a caller holds a cursor into it, and the cursor names bytes that no longer
exist. Three-valued honesty is the shape `list` already reached for damaged
records: the answer is not "here is your page" or "your cursor is invalid", it
is **"your cursor pointed at bytes that have since been evicted, and here is
where the retained window now starts."** A caller polling a loud worker must be
able to tell "nothing new yet" from "you fell behind and lost some."

### 3 · A turn stamp is an observation, not a claim about what the worker meant

The turn stamped on an entry is the turn cowork was on **when it read those
bytes**. A worker can emit turn 2's answer while cowork still thinks turn 1 is
current, and cowork cannot know otherwise. ADR 020 clause 8 already refuses to
claim stdout and stderr prove cross-descriptor emission order; the same caution
applies here and the field should be named so it cannot be misread as the
worker's own attribution.

### 4 · The budget is now a resource contract, and 2000 bytes was hiding that

A configured retention budget across many concurrent dispatches is a disk
commitment. Bounds must be validated at load — ADR 020 clause 4 already says
invalid or incoherent values fail configuration loading — and the interaction
with the per-entry cap, the page cap and the total needs to be coherent rather
than three numbers that can contradict each other.

## Open, for the review to settle

- Does `output` page forward from the retained window's start, or backward from
  the end? Tail-first retention makes backward the natural reading and forward
  the surprising one.
- Is an entry's turn stamp present for a one-shot dispatch at all, or only for a
  session? A field that is always `1` is noise.
- Does a terminal dispatch's output become immutable, so a cursor into a
  finished dispatch can never be invalidated? That would make the eviction
  problem live-only, which is a much smaller problem.
