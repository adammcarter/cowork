# follow_up — the tenth tool

`follow_up(id, task) -> id`: start a NEW dispatch that ATTEMPTS to continue a
finished one, using the real continuation handle its predecessor left behind and
inheriting that dispatch's backend and workspace. Whether it did continue is
something cowork establishes afterwards, and says.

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
  ✔ A FAILED RESUME RETURNS NOTHING — measured with the production command
                               shape, which is the one that matters:
                                 --output-format json + a dead handle
                                 → exit 1, ZERO bytes of stdout, and
                                   "No conversation found with session ID"
                                   on stderr
```

**That last line is the one round 2 demanded and it was worth measuring.** The
review asked for the converse of the witness: `same handle → resumed`. It holds,
and for a stronger reason than a comparison — a non-resume returns no completion
object at all, so there is nothing that could carry the handle back.

It also corrects an earlier reading in this very spec. The first spike ran
without `--output-format json` and saw exit 0; the production shape exits 1. A
measurement taken in a shape the product will not use is not a measurement of the
product.

Every check that can be made before launch is still made before launch, because
the fingerprint settles things no run can: a handle that would be sent to the
wrong backend must never be sent at all.

**But there IS a positive witness afterwards, and round 1 caught this design
throwing it away.** The spike's third finding is the one that matters: the
resumed run returns the SAME handle it was given. A worker that quietly started
fresh returns a DIFFERENT one. That is a mechanical comparison, not a judgement,
and it is exactly the kind of check this tool is supposed to make:

```
  ALWAYS           attempt-of=<predecessor>        written at admission,
                                                   carrying no claim

  before launch    everything the fingerprint can settle
  after the run    the handle that came back == the handle cowork sent?
                     yes → continuation=continued
                     no  → continuation=unwitnessed
                            AND the returned handle recorded beside it
```

**The pointer and the verdict are two fields, and only the second ever carries a
claim.** RED found this spec writing `follow_up.continued=<predecessor>` here and
`attempt_of` two hundred lines later — the same mistake round 2 caught, made
again in the shorthand. The pointer is written before anything is witnessed, so a
spelling that fuses it with the verdict is a spelling that invites a reader to
infer continuation from admission.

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
  executable identity         the resolved path and a DIGEST OF ITS CONTENT.
                              Round 2 was right that metadata is not identity:
                              device, inode, size and mtime can all be restored
                              after a rewrite, and mtime is settable by anyone.
                              Content is the only thing that answers "the same
                              executable"
  credential commitment       a keyed digest of the resolved secret, never the
                              secret and never the bare pointer — see below
  continuation contract       BOTH keys that define it: `resume_args` (how the
                              handle goes back) and `continuation_field` (where
                              the handle was read from). Round 1 found only the
                              first here, so a build could change where it reads
                              the handle and still report an exact match
  the effective invocation    every remaining stable input that decides what the
                              process IS: base `args`, `task_delivery`, the
                              configured `env`, `workspace_args`
```

**That last line is round 4's finding, and it corrects something I asserted to
the reviewer rather than checked.** I claimed every invocation input was either
already fingerprinted or so visible that a change would be a different dispatch.
It is not: a row can keep its executable, credential, `resume_args` and
`continuation_field` identical and change base `args` or `env` so that the same
binary resumes under one and merely echoes the handle back under another —
`MODE=resume` versus `MODE=echo`. Cowork would have reported an exact match and
then trusted a witness the new shape never earned.

The spec's own evidence already said as much: adding `--output-format json`
changed dead-resume behaviour from exit 0 to exit 1. Command shape is
evidentiary, so command shape is fingerprinted.

**One snapshot decides both.** The fingerprint is derived from the same immutable
invocation snapshot the launch is built from, so what was measured and what runs
cannot drift apart between the two.

**The digest is taken through the descriptor that is spawned, and here is
exactly what that does and does not buy.** Cowork opens the image once, digests
through that descriptor, and spawns through the same one. That closes the
ordinary hazard completely: no rename, replacement or symlink swap underneath the
path can put a different FILE between the measurement and the launch.

Round 3 was right that this is not the same as freezing bytes. The same inode can
still be written in place through another descriptor between the digest and the
exec, and a spec that claimed "the bytes measured are the bytes executed" claimed
more than the mechanism delivers. **So the claim is narrowed rather than the
mechanism invented:**

```
  established   the image executed is the same FILE that was digested
  NOT established   that its contents did not change in between
```

Staging a private copy to digest and execute would establish the stronger thing,
and it is not worth it here: the fingerprint's job is to notice a backend that
changed between two dispatches hours or days apart, and mutating a binary in
place during the microseconds between digest and exec is same-uid sabotage, which
ADR 002 clause 10 puts outside v1 entirely. What is not bought is written down
rather than implied.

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

It names the **transition**, not the destination — round 2 found that naming only
where we are going approves nothing:

```
  acknowledge_changed_backend: {
    predecessor:            <the dispatch id being continued>
    predecessor_fingerprint <what issued the handle>
    current_fingerprint     <what would run now>
  }

  at launch cowork re-derives BOTH and refuses again, with the new diff,
  unless all three still match what was acknowledged.
```

The hole this closes: with only the current fingerprint, an acknowledgement
obtained for `A → B` could be replayed against a different predecessor issued
under `C`, because the destination is still `B` and the check passed. Binding the
predecessor and its fingerprint makes an acknowledgement mean the one transition
it was shown, and nothing else. It cannot be guessed, cannot be reused across a
later change, and cannot be sent before the refusal that produced it.

The whole acknowledgement is recorded with the dispatch, so a later reader sees
which transition was approved rather than merely that something was.

### An acknowledgement permits a launch. It cannot earn a witness.

Round 3 found the hole under this, and it is the sharpest finding of the review.
The witness — *the handle that came back equals the one sent* — was measured
against ONE issuer's shape. A handle is meaningful only relative to its issuer;
that is the first premise of this whole design. So when the caller acknowledges
`A → B` and `B` hands back the same string, that equality was never proven to
mean "B resumed A's conversation". It means B returned a string.

**So an acknowledged change forfeits `continued`, permanently, for that
dispatch:**

```
  fingerprint unchanged  →  handle matches  →  follow_up.continued
  fingerprint ACKNOWLEDGED CHANGED
                         →  handle matches  →  follow_up.attempted
                                               continuation=unwitnessed_after_
                                                 acknowledged_backend_change
```

The caller authorised an attempt, which is theirs to authorise. Nobody
authorised cowork to state something it had not established, and nobody can —
that is not a permission the caller holds.

### And the forfeit travels with the handle, for ever

Round 4 found the laundering path, one generation deep. `A` issues `P`; the
caller acknowledges `A → B`; `B` returns a handle and the child correctly settles
`unwitnessed_after_acknowledged_backend_change`. Now follow up on THAT child,
with `B` unchanged. The fingerprint matches, the generic rule applies, and `B`
earns `continued` — having never once been shown to mean anything by returning a
handle.

**Stability of an unproven issuer is not proof.** So witness eligibility is
provenance carried on the handle itself, not a property recomputed per dispatch:

### The measurement is an ACCEPTANCE TEST, not runtime machinery

**Cut after red, and the cut is the point.** The section below argued eligibility
must be positively proven, and red found the consequence: nothing in the product
would ever put a fingerprint into a proven set, so `continued` was unreachable
and the machinery that computed it was dead code.

The answer is not a runtime registry. It is a test.

```
  what "proven" means      an acceptance row that dispatches to the REAL agent,
                           follows up, and asserts the handle came back matching
  when it is checked       every build, like every other row
  what happens on upgrade  the row fails, loudly, in the suite — which is where
                           a changed agent should surface, not in a caller's
                           record months later
```

Cowork applies the witness rule and reports what it observed. Whether that
observation means "resumed" for the agents actually in use is a question the
acceptance suite answers and keeps answering, and it costs a caller nothing at
dispatch time.

**So there is no `witness_contract`, no proven set, and no probe.** The rest of
this section is kept for the reasoning that produced it and is superseded by the
paragraph above.

### Superseded: eligibility as positive provenance

Round 5 found the root of that provenance was negative, and it was right. "Never
crossed an acknowledged change" says nothing bad has happened; it does not say
this issuer was ever shown to mean anything by returning a handle. Upgrade the
agent, dispatch fresh under the new fingerprint, follow up — nothing was
acknowledged, so nothing was flagged, and a shape nobody measured is trusted.

So the provenance is positive:

```
  witness_contract = proven(<exact fingerprint>) | unproven

  fresh handle under a fingerprint in the proven set   →  witnessable
  fresh handle under any other fingerprint            →  UNPROVEN
  any descendant of an acknowledged change            →  UNPROVEN, for ever

  `continued` needs all three:
      proven provenance  +  exact fingerprint match  +  handle equality
```

A fingerprint enters the proven set only by being measured — the run this spec
records for claude is one such measurement, and it is a measurement of THAT
build. An upgrade produces a new fingerprint and therefore an unproven one, and
cowork answers `attempted` with `continuation=unwitnessed` until the new shape is
measured in its turn. That is a more conservative answer after every upgrade, and
it is the true one.

Eligibility is one value carried with the handle, inherited by every descendant,
never cleared by time or by a fingerprint sitting still. A chain laundered once
stays laundered; a chain that never began in proof never starts claiming it.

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
ending. It does not amend, reopen or extend the earlier record — that record
settled, and a settled record is not rewritten (ADR 018).

**The pointer is `attempt_of`, and it means nothing more than that.** Round 2
caught this section contradicting the witness rule two pages above: it called the
pointer "the predecessor it continues" and handed that to `list`. A pointer is
written the moment the follow-up is admitted, long before anything is witnessed —
so a name containing "continues" would let every later reader infer continuation
from a fact that establishes only intent.

**No projection derives continuation from the pointer.** `list` and `status`
render it from the witnessed verdict alone. That is a shape decision rather than
a rule to remember: the pointer and the verdict are different fields, the pointer
never carries the word, and a reader that wants to say "continued" has to go and
look at the thing that was actually established.

## Four things RED had to decide, now decided here

**The wire words are RED's and are hereby the design's.** RED needed spellings
this spec had not fixed and chose ones following the house grammar:
`continuation-handle-sent`, `continuation-handle-returned`,
`continuation-witness`, and `follow_up.<reason>` for refusals. Ratified rather
than renamed — a rename now would churn thirteen suites to no one's benefit.

**`resume_args` are appended after `workspace_args`**, before the task. Ordering
is observable to a real agent, so it is decided here rather than left to whoever
writes the launch. RED's workers scan for the handle rather than assuming a
position, so they hold either way.

**The credential commitment has nothing in scope for a CLI row.** RED is right:
only providers carry a `credential` reference, and endpoints are out of this
bite, so the keyed digest has no CLI surface to apply to. The rule stays in the
design because it is where the credential enters the fingerprint the moment
endpoints arrive; for a CLI row the fingerprint carries `[cli.x.env]` as
configured literals, and what is pinned is that no value reaches the record and
that a rotation is refused without printing either side.

**`derives lineage and ignores forged attribution` is NOT this slice.** That
placeholder is about a worker forging environment attribution, which ADR 015
clause 8 calls cooperative metadata rather than authentication. It stays where it
is, and the 12 stay 12.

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
