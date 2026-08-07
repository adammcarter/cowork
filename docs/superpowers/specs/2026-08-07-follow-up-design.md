# follow_up — the tenth tool

`follow_up(id, task) -> id`: start a NEW dispatch that continues a finished one,
using the real continuation handle its predecessor left behind, inheriting that
dispatch's backend and workspace.

## What cowork does, and what it refuses to do

**Cowork does not think. It checks mechanically and reports.** It never decides
that a difference is harmless, never guesses which of two configurations the
caller meant, and never resumes on a hope. Where the world has moved, it says
exactly what moved and hands the decision back — to the agent, which asks the
user.

That is the whole shape of this tool, and every rule below is downstream of it.

## The handle is real, or there is no follow-up

Proven at the spike, on this machine, against a real `claude`:

```
  ✔ the handle exists          `session_id` in claude's own JSON output
  ✔ it genuinely resumes       told "remember 4271", dispatch ended, then
                               --resume + "what number?" → "4271"
  ✔ it survives the resume     the same session_id comes back, so a chain
                               of follow-ups is possible
  ⚠ A DEAD HANDLE EXITS ZERO   "No conversation found with session ID: …"
                               and exit code 0
```

That last line decides half the architecture. Cowork cannot learn from an **exit
code** that a resume resumed — a fresh session and a resumed one exit identically.
So every check that can be made before launch is made before launch.

**But there IS a positive witness afterwards, and round 1 caught this design
throwing it away.** The spike's third finding is the one that matters: the
resumed run returns the SAME handle it was given. A worker that quietly started
fresh returns a DIFFERENT one. That is a mechanical comparison, not a judgement,
and it is exactly the kind of check this tool is supposed to make:

```
  before launch    everything the fingerprint can settle
  after the run    the handle that came back == the handle cowork sent?
                     yes → follow_up.continued=<predecessor>
                     no  → follow_up.attempted=<predecessor>
                            follow_up.continuation=unwitnessed
                            AND the returned handle recorded beside it
```

**`continued` is never written on an assumption.** Until the witness lands, a
follow-up is an ATTEMPT to continue, and the record says so. A backend that
returns no handle at all can never earn `continued` — it earns
`continuation=unwitnessed`, which is the honest word and the one a caller
branches on.

`continuation_field` and `resume_args` are already in the configuration format
and already parsed into `cliKeysNotYetBuilt` — accepted, reported unimplemented,
acted on by nothing. This slice gives them their meaning.

## The fingerprint: what issued the handle

A handle is an opaque string. It means nothing without the thing that issued it,
so cowork records that thing's identity with the dispatch and compares it at
follow-up (ADR 003 clause 6):

```
  backend identifier          the row's name
  executable identity         the resolved path AND the file at it — device,
                              inode, size, mtime. A path alone misses the
                              upgrade that replaces the binary in place, which
                              is the ordinary case on this machine, not an
                              exotic one
  credential commitment       a keyed digest of the resolved secret, never the
                              secret and never the bare pointer — see below
  continuation contract       BOTH keys that define it: `resume_args` (how the
                              handle goes back) and `continuation_field` (where
                              the handle was read from). Round 1 found only the
                              first here, so a build could change where it reads
                              the handle and still report an exact match
```

**Exact match or refusal.** No "close enough", no precedence, no field cowork
decides is cosmetic. A Homebrew upgrade that moves the executable and a
credential swap that means a different account are indistinguishable to cowork,
and it says so rather than choosing.

**The credential is committed to, not copied and not merely pointed at.** ADR 003
clause 6 excludes resolved bytes from the fingerprint, and rightly — a record is
not a place a secret lives. But round 1 was right that comparing only the POINTER
misses the change the design itself calls material: `env:ANTHROPIC_API_KEY`
holding one account's key at the first dispatch and another's at the follow-up is
a different account under an unchanged name, and cowork would have said "no
change".

So: a keyed digest of the resolved value, with a key cowork mints per records
root and keeps out of the record. Equality is decidable; the secret is not
recoverable from what is stored; a rotated key under the same pointer now reads
as the change it is, and the caller is asked rather than surprised.

## The refusal is a question the agent can ask

A refusal that says only "no" makes the caller guess. This one carries the diff,
field by field, and names what can be done instead:

```
  refused: follow_up.backend_changed
    the backend that issued this handle is not the one configured now
      executable   /opt/homebrew/bin/claude → /usr/local/bin/claude
      credential   env:ANTHROPIC_API_KEY    → env:WORK_KEY
    resume anyway with acknowledge_changed_backend, or dispatch fresh
```

The agent turns that into a question for the user — *resume anyway, start fresh,
or leave it* — and calls back. **Cowork asks nobody**: it is a server with no
user, and the only honest thing it can do is refuse in a way that says why.

**The override is an ARGUMENT, never a setting.** A configuration key would turn
"I looked, and this once it is fine" into "never ask me again", which is the same
footgun wearing a nicer label.

**And it names the diff it approves, rather than being a bare yes.** Round 1
found the hole: a boolean establishes only that somebody passed `true` — not that
they saw THIS change. It can be sent blind on the first call, or approved for
`A → B` and replayed after the world moved to `C`.

```
  acknowledge_changed_backend: "<the exact fingerprint the caller was shown>"

  cowork re-derives the current fingerprint at launch and compares.
  it differs from the acknowledged one → REFUSED AGAIN, with the new diff
```

So an acknowledgement cannot be guessed, cannot be reused across a later change,
and cannot be sent before the refusal that produced it. The acknowledged
fingerprint is recorded with the dispatch, so a later reader sees which change
was approved rather than merely that one was.

## The refusals, all before anything is launched

```
  the predecessor is not terminal      a dispatch still running has no handle
                                       to give
  the predecessor is `blocked`         ADR 016 clause 4 names it: a worker that
                                       stopped because it could not proceed is
                                       not a conversation to continue
  no continuation handle recorded      the backend declared no mechanism, or the
                                       run produced no handle
  the backend is not visible now       a profile change is a decision somebody
                                       made; it is not follow_up's to overrule
  the fingerprint differs              the diff above, unless acknowledged
  the inherited workspace is gone      a continuation into a directory that no
                                       longer validates is not the same work
  an empty task                        the refusal every dispatch already makes
```

## What it inherits, and what it does not

**Inherited from the predecessor**: backend and workspace — a continuation into a
different workspace is a different piece of work wearing the same handle.

**Not inherited**: the task, which is the caller's new one; and `standing` prose,
which the caller supplies again or omits, because rules that silently survived a
dispatch boundary are rules nobody chose.

## It is a NEW dispatch, with lineage

A follow-up is its own dispatch with its own identifier, record, transcript and
ending. It carries a pointer to the predecessor it continues, so `list` can show
the chain. It does not amend, reopen or extend the earlier record — that record
settled, and a settled record is not rewritten (ADR 018).

## Explicitly out, and named so nobody assumes otherwise

```
  endpoints            a model dispatch is one bounded request in this build and
                       keeps no provider continuation handle. Refused by name.
                       Its own bite, and no provider in use returns one today.
  role tools           ADR 016 clause 12 names them as carriers too; they do not
                       exist in this build.
  idempotency          ADR 016 clause 9 is explicit: follow_up is not
                       exactly-once across a lost response, and v1 has no caller
                       token. A caller that loses the reply inspects `list`.
  judging a diff       cowork will not learn which changes are safe. That is the
                       whole point of surfacing them.
```
