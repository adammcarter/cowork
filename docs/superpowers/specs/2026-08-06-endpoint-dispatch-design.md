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

**A third strength: `finish_reason_only`.** It names the strongest evidence
channel this worker kind offers, which is exactly what `exit_code_only` does —
and the parallel is precise rather than convenient:

```
  CLI        exitStatus == 0            → succeeded, exit_code_only
  ENDPOINT   finish_reason == "stop"    → succeeded, finish_reason_only
```

`Verdict.swift:62` calls the CLI rule *"the weakest honest rule there is: zero
succeeded, anything else failed"*, and the hedge lives in the strength, not in
the state. An endpoint gets the same rule against the same kind of fact. It is
**not** called `protocol_declared`: a finish reason is a termination fact the
provider emitted, not a claim that the task was done, and naming it a
declaration would put it beside `declared` — which means a worker wrote a
statement about its own work.

Like `exit_code_only`, the strength names the channel and not each individual
fact: a CLI dispatch that hits its deadline also carries `exit_code_only`
(`Verdict.swift:97`) though no exit code was read. What the ending actually was
lives in the diagnostics, which is where this repo already puts observations.

```
  what came back              state       diagnostics carry
  ──────────────────────────  ──────────  ─────────────────────────────
  finish_reason "stop"        succeeded   endpoint.finish=stop
  finish_reason "length"      failed      endpoint.finish=length
  any other finish reason     failed      the reason verbatim, never guessed
  a 2xx that is not a          failed      endpoint.dialect=<what was wrong>
    completion of this dialect
  a status that is not 200    failed      endpoint.http=<status>, body bounded
  a transport fault           failed      endpoint.transport=<NSURLError code>,
                                          plus anything that did arrive first
  cowork's own deadline       timed_out   deadline, and see below
```

Its constructor takes a validated protocol finish and nothing looser, for the
reason `VerifiedWorkerDeclaration` has one: raw JSON must not reach a verdict
wearing a statement's clothes.

**An endpoint dispatch never carries `exit_code_only`, in any ending.** There is
no exit code to have read, including when cowork cancels it or its deadline
expires. RED extended this from the deadline to cancellation by analogy and
flagged that it was doing so; the analogy is right and is now stated rather than
inferred.

### The words, fixed

RED found three claims the design demanded and never gave words to, which would
have left the implementer guessing:

```
  endpoint.finish=<reason>          the provider's own finish reason
  endpoint.http=<status>            a status that is not 200
  endpoint.transport=<code>         the transport fault, by its own code
  endpoint.dialect=<what was wrong> a 200 that is not a completion
  endpoint.oversize                 the ingress bound cancelled the receive
  endpoint.redirect=<status>        a redirect, refused rather than followed
  endpoint.no_response              nothing at all arrived. said ONLY then
  endpoint.remote_outcome=unknown   cowork stopped waiting. carried by every
                                    cancelled and timed_out endpoint dispatch,
                                    because that is the whole claim it can make
```

### Two vocabularies that already fit, and were not obviously going to

**`containment: unchecked`** — and it is exactly right rather than a shrug. There
is no local process to contain, and cowork genuinely does not know whether the
provider stopped generating. `unchecked` says nothing was established, which is
the truth; `endpoint.remote_outcome=unknown` says which thing.

**`CaptureEnding`** — an HTTP body that ended normally is `eof`: the channel
ended and nothing follows. A body cut short by the ingress bound or a transport
fault is `forcedCutoff`: the bytes are good and what nobody observed is what came
after them. Neither case needed inventing.

### The request itself, which is a rule and not an implementation detail

Coverage review found that nothing pinned what cowork actually SENDS: a relay
posting `{"prompt": "<task>", "model": "omlx/qwen", "stream": true}` satisfied
every test written and would 400 against every real provider. So the request is
part of the contract:

```
  POST <base_url>/v1/chat/completions   the dialect's own path (Provider.chatPath)
  Authorization: Bearer <credential>    only when the provider declares one
  {"model": "<model>",                  the MODEL alone. never "provider/model" —
                                        the provider is the host, not part of
                                        the name it knows itself by
   "messages": [{"role": "user",
                 "content": "<task>"}]} the task, once, verbatim
  no streaming                          clause 7 is out; the request must not
                                        ask for what this build cannot read
  exactly one request                   no retry. a second attempt would put the
                                        user's task on the wire twice
```

### A dialect this build does not relay

`Provider.Dialect` already loads `anthropic`, and everything above is the
OpenAI-compatible wire. Coverage review is right that the design said nothing
about it — and silence would mean a provider declaring `kind = "anthropic"`
gets an OpenAI request, which is cowork speaking a protocol it was not told to
speak.

**A dispatch to an `anthropic` provider is refused, by name**, saying that this
build relays `openai_compatible` only. The row stays loadable and `capabilities`
goes on reporting it, because the configuration is not wrong — it is ahead of
what has been built.

### Which channel the bytes land on

**Revised at station 7, against the tests.** The earlier rule — "stdout is
exactly what the endpoint sent, whatever it was" — cannot be implemented: a
journey requires the first of two refused answers NOT to appear on stdout, and
under that rule the whole two-choice body is on stdout. One of the two had to
move, and it was the sentence rather than the tests. The line is not "who sent
it" but **whether cowork accepted it**:

```
  stdout   what the endpoint sent, when cowork did not refuse it —
           an accepted completion whatever its finish reason, and the bytes of
           a response cowork never got to judge: cut short by a fault, stopped
           by the ingress bound, or still arriving when an ending was claimed
  stderr   cowork's own note about what disqualified a response, and beneath it
           the body that note is about
```

Nothing is discarded either way (ADR 009 clause 5) — the question is only which
channel a caller finds it on, and a caller reading stdout should get the answer
rather than a body cowork refused.

### One implementation shape is forced, and it should be said out loud

Retaining a partial body after a transport fault and bounding ingress are both
unreachable through `URLSession.data(for:)` — RED measured it: an interrupted
body returns `-1005` having discarded everything received. Both require a
streaming receive (`URLSession.bytes` or a delegate). That is not a preference;
it is what two of the rules above require to be implementable at all.

**HTTP 200 decides nothing** (ADR 009 clause 4). The spike returned
`finish_reason: "length"` inside a 200, carrying half an answer.

## The acceptance order, because "200 decides nothing" is not a rule

A response is judged in this order and stops at the first thing that disqualifies
it. Written as an order because otherwise an implementation can decode a
valid-looking completion out of an HTTP 500 body and call it success:

```
  1  transport fault            → failed. whatever DID arrive — a status line,
                                  partial body bytes — is retained bounded.
                                  "no response" is a claim of its own and is
                                  only made when nothing arrived
  2  a redirect                 → failed, refused. never followed
  3  status is not 200          → failed. NOT "outside 2xx": a completion-shaped
                                  202 means accepted for processing, not
                                  finished, and 200 is the only status this
                                  dialect declares for a completion. The status
                                  and a bounded body are retained and the body
                                  is NEVER decoded as a completion
  4  body is not this dialect's → failed. dialect violation
     completion shape
  5  not exactly one choice     → failed. zero is nothing to answer with, and
                                  two is cowork choosing which answer counts
  6  the choice is not a plain  → failed. a message carrying `tool_calls` or a
     assistant text message       legacy `function_call` is a CONTINUATION this
                                  build cannot take (ADR 010 — there is no tool
                                  authority to lend), and it can arrive labelled
                                  `finish_reason: "stop"`. The finish reason is
                                  not what disqualifies it; the message shape is
  7  finish reason              → the table above
```

Steps 4–6 produce a validated completion — a private type carrying one plain
assistant message and one recognised finish reason. Nothing else can reach the
verdict, for the reason `VerifiedWorkerDeclaration` exists.

## What cancel and the deadline can honestly claim

**Local cancellation is not remote proof** (ADR 009 clause 12). Once the request
body may have left the machine, `cancel` and the deadline establish that cowork
stopped waiting — never that the provider stopped generating, billing or
logging. The record says so in those words rather than implying containment.

**One winner, chosen once.** A response landing while a cancellation or deadline
is being claimed does not rewrite the ending: the terminal claim the registry
already arbitrates for CLI dispatches decides, and a late response is retained as
evidence beneath it rather than promoted over it.

**The one place this design is most likely to survive review and still be got
wrong in code** — named at the end of three adversarial rounds, and the thing to
test first:

```
  claiming the ending and closing the evidence path are TWO things.
  a cancellation or deadline may win once — and must not, in winning,
  slam the capture path shut. a late response is still retained
  beneath the claimed ending, still cannot promote itself to success,
  and the generation seals only after the receive has settled.
```

Get that wrong and the failure is silent: an ending that is correct, over a
transcript missing the bytes that arrived a moment later.

## The credential gate

**Cowork refuses before the task leaves the machine.** A provider declaring a
`credential` whose reference does not resolve makes every dispatch to its models
a refusal — `Provider.resolvedCredential` already throws
`credentialMissing(reference:)` and has no caller anywhere in the build.

The gate is at admission, beside the other refusals `Dispatcher` already makes.
The enforceable line is **before any network task can transmit the body** —
building a `URLRequest` in memory discloses nothing, so that was the wrong line
to name. The credential is resolved once at admission and that exact value is
used in the request; it is never checked at admission and resolved again later,
which would be two different questions wearing one answer.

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

**One request, one deadline, and no new configuration key.** RED found that
`timeout_seconds` is a `[cli.<name>]` key and `providerKeys`
(`Configuration.swift:198`) closes the provider table to four names, so a
provider declaring a timeout is refused at load. The answer is not to widen the
schema for a knob nobody asked for: an endpoint dispatch gets
`ExecutionBound.default`, exactly as a CLI backend that declares no timeout does.
A per-provider deadline is out of this bite, and named as out.

**The ingress bound is a constant, not a key**, for the same reason. It exists so
that nothing unbounded ever reaches the JSON decoder; what it is set to is not a
decision a user has asked to make. **8 MiB** — an answer larger than that is not
one a caller was going to read, and the retention ceiling would cut it anyway.

**Two different bounds, and conflating them was a real gap.** The existing
`CapturedOutput` ceiling is a RETENTION bound — it decides what is kept after
bytes have arrived. It cannot stop them arriving. A body that is chunked,
oversized, or small-but-compressed to expand enormously would be buffered in full
and decoded before any truncation code ran.

```
  INGRESS  a maximum on delivered response bytes, counted as they arrive,
           including an error body and including post-decompression bytes.
           Crossing it cancels the request: failed, endpoint.oversize.
           Nothing unbounded is ever handed to the JSON decoder.
  RETENTION the ceiling that already exists. What survives into the transcript.
```

The body then becomes `CapturedOutput.standardOutput` under the rule above — all
of it, whatever it was — so what is kept is truncated and *said to be* truncated
by machinery that already exists.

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
