# Endpoint dispatch — one bounded answer from a configured model

**This is the whole contract for the first bite.** ADR 009 describes the full
relay; this builds the part that makes `provider/model` runnable at all, and
names the rest as out.

## What it does

`dispatch` to a backend named `provider/model` sends the task as **one** chat
request to the provider's configured base URL, and records the reply as the
dispatch's transcript. No local process is spawned; there is nothing to spawn.

`status`, `list`, `output`, `wait` and `cancel` answer for it exactly as they do
for a CLI dispatch. Retention, quota and TTL apply to its transcript unchanged —
it is a sealed generation like any other.

## The decision this slice exists to make

**There is no word for how an endpoint dispatch ends.** `Verdict.Strength` has
two cases and both are about a local process:

```
  declared         the worker wrote a statement cowork read from a file
  exit_code_only   the process exited; that says it stopped, not that it worked
```

`ProcessEndingEvidence` is literally an exit status and a signal flag. An
endpoint has neither, and borrowing `exit_code_only` would state something
cowork did not observe.

**A third evidence kind: `protocol_declared`.** The provider's own
`finish_reason` is a statement in a protocol cowork reads — the same kind of
thing `declared` describes, arriving on the wire rather than in a file. It gets
its own strength so a caller can tell the three apart, and its own constructor
`Verdict.relaying(_:)` taking a validated protocol finish, for the reason
`VerifiedWorkerDeclaration` has one: raw JSON must not reach a verdict wearing a
statement's clothes.

```
  finish_reason      state       strength
  ─────────────────  ──────────  ─────────────────
  stop               succeeded   protocol_declared
  length             failed      protocol_declared   truncation is not success
  anything else      failed      protocol_declared   named, never guessed at
  no finish_reason   failed      protocol_declared   a dialect violation
```

**HTTP 200 decides nothing** (ADR 009 clause 4). The spike returned
`finish_reason: "length"` inside a 200, carrying half an answer.

## The credential gate

**Cowork refuses before the task leaves the machine.** A provider declaring a
`credential` whose reference does not resolve makes every dispatch to its models
a refusal — `Provider.resolvedCredential` already throws
`credentialMissing(reference:)` and has no caller anywhere in the build.

The gate is at admission, beside the other refusals `Dispatcher` already makes,
and it is checked **before the request is built**, not before it is sent. A task
is the user's material; a missing credential must not be discovered by an
endpoint that has already been shown the work.

A credential that resolves but is *wrong* is a different thing and cannot be
known in advance: it comes back as the provider's own refusal, retained as
evidence, and the dispatch fails.

## What is refused, and when

```
  before anything    a model whose provider is not declared
                     a model this project's profile does not make visible
                     a provider whose credential reference does not resolve
                     an empty task — the refusal CLI dispatch already makes

  after the request  a transport fault: no listener, TLS, DNS, timeout
                     a body that is not the dialect's shape
                     the provider's own error body, retained verbatim
```

Each is a `failed` dispatch with the evidence, not a fault cowork invents an
answer for.

## The bounds

**One request, one deadline.** `ExecutionBound.total` governs the whole dispatch
as it does a CLI worker; there is no separate request bound in this slice
because there is exactly one request.

**The response is captured under the same ceiling as a worker's stdout.** The
body becomes `CapturedOutput.standardOutput` and the provider's error body, if
any, becomes `standardError` — so an oversized answer is truncated and *said to
be* truncated by machinery that already exists rather than by new code.

## Explicitly out, and named so nobody assumes otherwise

```
  tool calls          ADR 009 clause 3 — a tool-call finish is a continuation.
                      This build has no tool authority to lend (ADR 010), so a
                      tool_calls finish is `failed`, not a half-executed turn.
  streaming           clause 7 — one non-streaming request, bounded by deadline
  interactive         clause 8 — no awaiting_input, no send/reply/finish
  follow_up handles   clause 9 — no continuation state is stored
  model discovery     the model is named in config; capabilities reports it
                      `notCurrentlyDiscovered`, the case the type already has
  redirect policy     clause 10 — refuse redirects outright rather than
                      implement a same-authority rule nothing yet needs
```

## Where it lives

`visibleCLIBackends()` says in its own comment that endpoints are excluded
because "dispatching to a model needs the turn loop, which this build does not
have". That is the line this slice moves: model identities become nameable, and
`Dispatcher` gains one branch — a CLI backend goes to the guardian, a model goes
to the relay. The registry needs no change; it is already deliberately pid-free
and deals in facts rather than process identity.
