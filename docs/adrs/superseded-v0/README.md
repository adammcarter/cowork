# Superseded — the original eleven records

**These are not current.** The accepted set is the 29 records in `../adrs/`. These eleven are
kept for one reason: **the numbers were reused, and 220 comments in `Sources/` still cite
them.**

## The numbers mean different things now

Reading a code comment that says "ADR 003" against the current `003` gives you the wrong
record, confidently. There is no error, no broken link, and nothing to notice.

| Old | Was about | Citations in `Sources/` | Where that subject lives now |
|---:|---|---:|---|
| 003 | Bound every worker to its orchestrator, without a daemon | 76 | **022** (containment) and **021** (durable state, no daemon) |
| 001 | Fix the tool list as cowork's public contract | 39 | **016** (the ten tools) and **001** (evidence and truth) |
| 000 | Define cowork's purpose as truthful dispatch | 36 | **000** — same subject, rewritten |
| 008 | Let a worker declare that it stopped early | 27 | **026** |
| 005 | Configure providers globally, compose with profiles | 12 | **008** (providers) and **012** (profiles) |
| 002 | Layer cowork as core and sugar | 12 | Dissolved — see below |
| 009 | Carry standing instructions a worker re-reads | 7 | **025** |
| 010 | Bound a worker by silence, not by duration | 5 | **019** |
| 006 | Model workers by transport, not by where they run | 4 | **003** |
| 007 | Open the CLI transport to any agent, by descriptor | 2 | **007** — same subject, rewritten |
| 004 | Implement cowork in Swift | 1 | **023** |

The two worst traps are **003** and **008**, because both numbers still exist and both now
own an unrelated subject. A comment citing old 003 (containment) read against new 003
(transports) is wrong in a way that looks right.

`../SOURCE-MAP.md` traces each original record into the new set clause by clause.

## Old ADR 002 has no successor

"Layer cowork as core and sugar" was a real decision that quietly stopped being true: the
`CoworkSugar` target is now 30 lines in one file. It is not carried into the new set, and
the module architecture for the rewrite is being designed rather than inherited. Do not
treat the core/sugar split as settled by this record.

## What to do with a citation

While the current build stands, an old citation is accurate about the code around it — it
was written against these records. Do not renumber them in place: a mechanical rewrite would
have to decide, 220 times, which of two successors a comment meant, and would be wrong
silently wherever it guessed.

The rewrite replaces the code that holds them. Citations in new code reference `../adrs/`
and nothing here.

## Delete these when

Every remaining citation in `Sources/` points at the new set. Until then, deleting this
folder turns 220 accurate references into 220 confidently wrong ones.
