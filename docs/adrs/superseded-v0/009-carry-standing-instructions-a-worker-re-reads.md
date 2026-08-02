# ADR 009: Carry standing instructions a worker re-reads

## Status

Accepted (implemented) - 2026-07-26

> `dispatch` takes an optional `standing` block, and it works on **both** transports.
> To a CLI worker cowork writes it to the file the backend's row names in
> `standing_file`, 0600, byte-for-byte, removes it when the dispatch ends, and keeps
> it out of the workspace's version control — and where that agent needs telling
> where the file is, the row's `standing_args` names the flag that tells it. To an endpoint worker cowork attaches it
> to every request it encodes, because the message list is cowork's own. A backend
> with neither mechanism **refuses** the dispatch by name rather than accepting prose
> its worker would never see.
>
> Proven live on the CLI half: the prose was present in 25/25 model requests before
> the worker compacted its context and 8/8 after, measured in the request bodies
> rather than inferred from the worker obeying it.
>
> What is **not** claimed: that a worker follows the rules. Cowork guarantees
> delivery. Compliance is the agent's behaviour, and a worker was measured dropping
> the same instruction mid-task even when it arrived directly in the task.

Depends on: [ADR 000](000-define-cowork-purpose-as-truthful-dispatch.md),
[ADR 002](002-layer-cowork-as-core-and-sugar.md),
[ADR 006](006-model-workers-by-transport-not-by-location.md),
[ADR 007](007-open-the-cli-transport-to-any-agent-by-descriptor.md).

Amends [ADR 001](001-fix-the-tool-list-as-cowork-public-contract.md): `dispatch`
gains an optional `standing` parameter. ADR 001 calls its tool table the exact
shape of the contract, so a parameter added anywhere else has to be declared
here or that table quietly stops being exact.

## Context

A worker running a long task compacts its own context. That is not a failure — it is
how an agent keeps working past its window — but it discards the conversation, and
the task cowork sent lives in the conversation.

Measured, on an 18-step plan: the worker compacted, resumed at an earlier step than
it had reached, and redid work. It produced 20 commits for 18 steps. The rules it had
been given at the start were simply gone, and nothing had failed loudly enough for
anyone to notice.

The instinct is to re-send the rules. Cowork cannot: a one-shot dispatch has no turns
cowork controls, and reaching into a worker's conversation to inject prose is exactly
the harness behaviour [ADR 000](000-define-cowork-purpose-as-truthful-dispatch.md)
rejects — cowork is a messenger, not a harness.

But every serious agent already solves this for its own users. Each re-reads a file
each turn: an `AGENTS.md`, a configured instructions list, a rules file. The mechanism
exists; cowork only has to use it.

Which file it is, though, is **knowledge about that agent**. Cowork cannot recognise
an agent ([ADR 007](007-open-the-cli-transport-to-any-agent-by-descriptor.md)), so it
cannot infer the mechanism either.

## Decision

A caller may hand a dispatch prose that must keep applying for the whole run, and the
**mechanism** — never the caller — decides how it gets in front of the worker. There
is one per transport (ADR 006), and they differ in what cowork can honestly promise.

```text
                        dispatch(standing:)        the caller's durable rules
                                 │
            ┌────────────────────┴────────────────────┐
       CLI transport                             ENDPOINT transport
            │                                          │
  row's standing_file                       the dialect's standing channel
  WHERE this agent re-reads them —          WHERE this provider's request
  the row's knowledge                       carries instructions
            │                                          │
  <workspace>/<name>                        cowork's own message list
  0600, byte-for-byte, removed              the prose is re-stated on every
  when the dispatch ends                    request the conversation encodes
            │                                          │
  the agent re-reads it every turn          it is on the request BY CONSTRUCTION
  — cowork TRUSTS that it does              — there is nothing to trust
```

1. **The prose is caller text and cowork never reads it.** It is not parsed,
   normalised, prefixed, or interpreted. The two things the core does are write the
   bytes and remove them. Reading it would mean judging it, and judging it would make
   cowork the author of instructions it did not write.

2. **The mechanism is never cowork's own idea.** On a CLI row it is `standing_file`, a
   template anchored at `{workspace}/` naming a file that agent will load, and —
   where the agent has to be *told* where that file is — `standing_args`, the flag
   the row declares for saying so, with `{standing_file}` substituted for the path.

   Both halves are the mechanism, and the second is not optional decoration. Some
   agents auto-load a file whose name they already know; for those, `standing_file`
   alone is enough and `standing_args` is empty. Others load nothing by convention
   and take a path on the command line instead. **Only the second kind can be served
   without writing a file the user owns** — the names an agent auto-loads are
   `CLAUDE.md`, `AGENTS.md` and their like, which are the user's own files, and
   cowork writes with `O_EXCL` precisely so it can never overwrite one. A row that
   names only a file its agent does not auto-load delivers the caller's prose
   faithfully to somewhere nothing opens. Measured: a worker asked for a call sign
   carried only by such a file answered "I wasn't given a call sign in this
   session", while the file sat beside it, correct and unread.

   Where the flag hands the prose to the agent's **system prompt**, this is stronger
   than a file an agent merely re-reads, and stronger in kind rather than degree: a
   system prompt is not conversation history, so it survives the worker's compaction
   by construction instead of by the agent's diligence — which is the property this
   whole record exists to deliver.

   On an
   endpoint it is the dialect's **standing channel** — the one place that provider's
   request shape carries instructions, which is a leading `system` message for the
   OpenAI-compatible shape and the top-level `system` field for the Anthropic Messages
   API. A backend with neither has no mechanism, so the dispatch is **refused by
   name** — `cli.standing-not-wired`, or `endpoint.no-standing-channel` for a dialect
   with nowhere to put it. Accepting prose a worker will never see, and then reporting
   the run's result as a success, is the precise failure this feature exists to
   prevent.

   The capability is the presence of the mechanism, on both sides: `standing=true` is
   `standingTemplate != nil` for a CLI row and `standingChannel != nil` for a dialect.
   Neither is a Bool anyone maintains, so neither can drift from what delivery does.

3. **Undeliverable is refused, never skipped.** The preconditions belong to the
   mechanism, not to the feature: a file anchored at `{workspace}/` needs a workspace
   (`standing.needs-workspace`), and an endpoint needs none, because its channel is
   cowork's own request. A file already at that path is
   `standing.path-occupied` and the dispatch fails rather than overwriting something
   the user owns — a row's filename is fixed by config and can collide with a real
   file in a real repo. Empty prose is `standing.empty`; prose over 64 KiB is
   `standing.too-large`. Whitespace-only prose is delivered, because deciding which
   characters count as an instruction would mean reading it.

4. **It is scratch for one dispatch, and must not outlive it.** The file is removed on
   the ordinary path, on `cancel`, and on the orchestrator's death via an
   async-signal-safe handler. `SIGKILL` cannot be caught, so a dispatch killed
   outright leaks the file — a real residue, recorded rather than papered over. An
   endpoint dispatch writes nothing, so it has nothing to leak.

5. **A worker's own commits do not carry it away.** The file is registered in the
   repository's local-only ignore list, so `git add -A` — the ordinary way an agent
   commits, and what a plan-following task is usually told to do — does not sweep
   caller prose into the user's history. This was found the hard way: the file was in
   a real run's `HEAD`, and because teardown deletes it from disk the leak read as a
   clean exit.

   **The guard is best-effort, and the dispatch is told when it did not take.** If
   git cannot be consulted, or the exclude list cannot be written, the run proceeds
   and carries `standing.unprotected` with the reason. Fail-open is deliberate: a
   hygiene measure must not fail real work, and refusing a dispatch because a
   repository could not be read trades the caller's actual task for housekeeping.
   Fail-SILENT would not be — a caller whose worker is about to run `git add -A`
   needs to know the guard is absent, because the alternative is finding cowork's
   file in their history later with nothing having said so.

   This is a weaker promise than "cannot", and it is the true one. Making it
   mechanical — by writing outside the workspace, by refusing when the workspace is
   a repository and the guard failed, or by verifying after teardown — is recorded
   in [docs/future-work.md](../../future-work.md); each converts a warning into a
   refusal or a check, and that is the human's call rather than a detail.

6. **On an endpoint the prose is re-stated, never appended.** It is held beside the
   conversation's tools — same lifetime, same reach — and written into the body as
   each request is encoded. It is deliberately **not** a message: history is the thing
   a window, a trim or a summariser drops, and prose parked at `messages[0]` is the
   first casualty of any of them. Restating it also means it cannot accumulate one
   copy per turn. This protects it from anything **cowork** does to the history; what
   a provider does to an over-long prompt is outside that guarantee, and the table in
   Consequences says so per dialect.

7. **Placement is the dialect's, carrying is the seam's.** Providers do not agree on
   where instructions go — the OpenAI-compatible body has no top-level field and uses
   a reserved message role; the Anthropic Messages API forbids that role inside
   `messages` and has a top-level `system`. So the dialect answers only "where", in
   one line, and inherits everything else: the envelope policy, the refusal
   vocabulary, the capability report, and the guarantee that whatever it names is
   applied to **every** request. A dialect that names nowhere refuses by name rather
   than dropping the prose into a body shape it did not choose — and so does a channel
   handed a body it cannot place prose into (`endpoint.standing-channel-mismatch`).
   Repairing such a body would mean sending a request the dialect did not compose; the
   first version of the OpenAI channel did exactly that, replacing the whole
   conversation with the rules and no task.

   Request encoding is a protocol **requirement** with a default, not a
   protocol-extension convenience. The conversation holds `any EndpointDialect`, so an
   extension-only member would bind statically: a dialect that overrode it — to sign or
   wrap its body — would pass its own tests and be skipped on every request, taking the
   one place standing instructions are applied with it.

8. **Delivery is the guarantee; compliance is not.** Cowork can prove the prose
   reached the model. It cannot make an agent obey it, and it does not claim to —
   in `capabilities`, in the README, or in this record.

## Consequences

**A long-running worker can be given rules that survive its own forgetting.** That is
the whole point, and on the CLI half it is measured rather than assumed: 25/25
requests before compaction, 8/8 after.

**Most CLI rows cannot use it yet; every endpoint on a shipped dialect can.** Only a
row that names `standing_file` carries standing instructions, and adding one is a
config line per row rather than a release — but until a row has it, every `standing`
dispatch to that row is refused. An endpoint needs no config at all: the channel comes
from its dialect.

**The endpoint half is proven end to end, and not against a real vendor.** A performed
journey drives the shipped binary — real config resolution, real supervisor, real HTTP
to a real socket — through a four-request conversation that ends normally, and asserts
the prose in all four bodies, exactly once each, with the task never carrying it. That
is the claim the feature makes, observed rather than asserted. What is still not
recorded is a run against a *vendor's* served model: the provider on the other end of
that socket is staged, so a vendor that ignored its own documented instruction channel
would not be caught. The CLI half's live measurement (25/25 before compaction, 8/8
after) has no endpoint counterpart yet.

**Endpoints can use it too, so the [ADR 006](006-model-workers-by-transport-not-by-location.md)
violation this record opened is closed.** That ADR makes the CLI and endpoint
transports equal first-class citizens, and a `dispatch` parameter honoured on one and
refused by the other was a hole in the abstraction rather than a property of
endpoints. The framing that it was *harder* for endpoints was wrong too; it was the
**easier** case:

```text
  CLI        cowork writes a file and TRUSTS the agent to re-read it each turn
  endpoint   cowork owns the message list — it attaches the prose itself
```

On the CLI side cowork depends on the agent's cooperation, which is why delivery is
all that can be guaranteed. On the endpoint side `EndpointConversation` is cowork's
own message list and every request is encoded from it, so the prose is present by
construction, on every turn, with nothing to trust.

**Closed for a dispatch's own lifetime, and not for continuation.** The CLI half
deliberately re-carries standing prose across a `follow_up`, because the predecessor's
file was removed when it exited. An endpoint has no continuation handle at all
(`EndpointSession.lastSessionID` is nil), so `follow_up` on an endpoint is refused as
`no-continuation` long before standing is reached. That refusal is honest and by name
rather than a silent drop, but it means the parity this record claims is parity for
one dispatch. Continuation parity is a separate gap that belongs to
[ADR 006](006-model-workers-by-transport-not-by-location.md), not to this one.

**The two halves make different promises, and `capabilities` says which.** A CLI row
reports `cli.standing-unverified` — the file is written, and nothing can watch the
agent read it. An endpoint reports `endpoint.standing-in-request` — the prose is on
the request cowork sent. Collapsing both into `standing=true` would hide the
difference that matters when a run ignores its rules.

**What `standing=true` actually buys, stated as narrowly as it is true:**

| | what cowork does | what cowork can prove | what remains unproven |
|---|---|---|---|
| **CLI row, file only** | writes the row's `standing_file`, 0600, byte-for-byte, removes it at the end | the bytes were at that path while the dispatch ran | that the agent loaded it at all — a row naming a file its agent does not auto-load delivers to a path nothing opens, and cowork cannot tell the difference |
| **CLI row with `standing_args`** | the same, plus the declared flag naming the path on the worker's command line | the bytes were at that path AND the worker was told where they are, in its own argv | that the agent honoured the flag it declares |
| **endpoint, Anthropic shape** | sets the top-level `system` field on every request | the prose was on every request cowork sent, outside the message list entirely | that the provider honours its own `system` field |
| **endpoint, OpenAI-compatible shape** | inserts a leading `system` message on every request | the prose was on every request cowork sent | that the provider's *effective* prompt still contains it — this shape has no place outside `messages`, so a server that truncates an over-long prompt from the head drops this first, and cowork cannot see it happen |

The last row is the honest limit of the "by construction" wording above. It is a
guarantee about **the request cowork sent**, not about the prompt the model saw —
the same distinction the CLI half makes with `cli.standing-unverified`, and one the
two shipped dialects do not make equally. The Anthropic dialect is genuinely immune
because `system` is a sibling of `messages`; the OpenAI-compatible one is not,
because that request shape offers nowhere else. `EndpointConversation.messages` only
ever grows — cowork never trims, windows or summarises it — so *whether* the prompt
overflows is the provider's decision and *what it drops* is the provider's policy.

**The envelope bound is one number across two very different cost models.** 64 KiB is
free on a CLI row until the agent opens the file, and is paid on every single request
on an endpoint — up to eight in one tool loop, plus one per `send`, against a served
model whose context length cowork is never told. A caller who sends a large rule set
to a small local model meets the provider's own refusal, which names a context
overflow and not `standing`. A smaller endpoint-only bound was rejected: the same
dialect serves a 9B local model and a frontier hosted one, so any number would be
invented, and refusing a payload the provider would have accepted is its own
dishonesty. The asymmetry is recorded rather than papered over.

**`endpoint.no-standing-channel` still exists, and now means something narrower.** It
is no longer "endpoints cannot do this"; it is "this dialect names nowhere to put it".
No shipped dialect is in that state, and a new one that stays there refuses by name
rather than dropping the prose — the honest half is inherited even when the useful
half is not.

**Cowork writes a file into the user's workspace — on the CLI transport.** It is 0600, removed on exit, and
excluded from version control where git can be consulted (`standing.unprotected` when
it cannot), but it is still cowork putting something in a directory the user owns. The alternative — writing it somewhere cowork controls — does not work:
the agent finds the file through its own static config, and the only path stable at
config-authoring time is the workspace.

**A `SIGKILL`ed dispatch leaves the file behind.** Unfixable rather than unaddressed.

**The prose's effect is unproven.** The role that motivated this
([`roles/plan_follower.role`](../../../roles/plan_follower.role)) ships prose that
*should* fix the redo-work behaviour. Delivery is proven end to end; whether those
particular words change a given agent's behaviour is not, and the role's description
says what it asks for rather than what it achieves.
