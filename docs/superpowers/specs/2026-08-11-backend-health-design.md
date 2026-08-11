# Backend health in `capabilities` — the frame

cowork-v2, branch `backend-health`. The tool that lists configured backends
stops saying `reachability: not_checked` for endpoints and starts telling the
truth about whether each one can actually be reached right now.

## The frame (decided by the owner)

**The owner's ruling, verbatim:** capabilities "reports live backend
availability — trust it over assumptions" is what the owner's standing
instructions already say, and this slice makes that sentence true. On the
catalogue the same owner ruled: "it should be live — a lightweight http get —
if it's slow there's a bug." That ruling carries.

**This reverses the v5 design's refusal, and the reversal is sanctioned by an
ADR the v5 design narrowed away from.** ADR 011 clause 3: "Availability is a
live observation with a timestamp… For an endpoint, it performs model discovery
or the dialect's availability probe." Clause 9: "V1 performs the probe for the
call." What v5 refused was probing each backend *with a harmless run* — a
dispatch. A bounded GET is not a run, and it is what ADR 011 always said an
endpoint row gets. No ADR changes; the code catches up with the ADR.

**The output grows; the tool surface does not** (ADR 016 clause 12). No new
tool, no new argument. `catalogue` remains the tool that asks endpoints what
they OFFER; `capabilities` now also observes whether they can be REACHED. The
two questions stay distinct: a reachable endpoint may list nothing you can run,
and a listing says nothing about auth for chat.

## What changes on the wire — endpoint rows only

```
  TODAY                              AFTER
  ─────                              ─────
  reachability: not_checked          reachability: reachable
                                     reachability-http: 200
                                     reachability-basis: live_probe

                                     — or —
                                     reachability: unreachable
                                     reachability-fault: connection_refused
                                     reachability-basis: live_probe

                                     — or —
                                     reachability: not_probed
                                     reachability-fault: credential_missing
                                     reachability-fault-value: env:NVIDIA_API_KEY
```

The vocabulary, closed:

```
  reachable      an HTTP response arrived from the configured endpoint during
                 THIS call. The status is carried verbatim beside it
                 (`reachability-http`), never judged: 200 and 401 are both
                 proof something answered, and which one it was is exactly
                 what the caller needs to tell a dead host from a bad key.
  unreachable    the wire was tried and no HTTP response came back. The stop
                 is named in cowork's own closed words, reusing the
                 catalogue's fault vocabulary — connection_refused, timeout,
                 host_not_found, connection_lost, transport_fault.
  not_probed     NO request went on the wire, and the row says why:
                 credential_missing / credential_unusable (the reference
                 spelled as configuration spells it, name never value), or
                 no_models_path (the dialect declares no resource to ask).
                 Claiming `unreachable` here would state a wire fact nobody
                 established.
  not_applicable CLI rows, unchanged — there is no endpoint to reach, and the
                 existing launch-preflight is already the honest ceiling for
                 a process image nobody runs.
```

Two more words, closing the set completely:

- **`not_probed` also covers cowork abandoning its own receive**: a cancelled
  probe (`NSURLErrorCancelled`, -999) with no status is not a wire fact about
  the host — mapping it through the transport table would render
  `unreachable(transport_fault)` and blame the provider for cowork's own act.
  It reads `not_probed` + `reachability-fault: probe_abandoned`. The state's
  definition is therefore "cowork holds no wire observation it can stand
  behind", whether because no request was made or because cowork stopped its
  own receive; the fault word says which. The trigger is a real production
  path, not a hypothetical: an MCP client disconnecting or cancelling the
  call mid-probe propagates Swift task cancellation into the URLSession task,
  which surfaces as -999 with no status. It is PROVEN AT UNIT LEVEL through
  the injected probe seam — deliberately no journey row, because no journey
  can stage a mid-call MCP cancellation, and an unverifiable row would be the
  `context_dependent` mistake again in new clothes.
- **A rejected endpoint row**, should a future reader produce one, reads
  `not_performed(configuration_rejected)` — the state matrix in
  `ACapabilityRowKeepsTheConfigurationsVerdictJourney` already reserves
  exactly that word for `(endpoint, rejected)`, and this build cannot reach
  it (the reader refuses the whole file instead). Named so the closed set has
  no hole the matrix knows about.

TLS failures (-1200 family) fall to `unreachable(transport_fault)` — generic,
and honestly so: the spike measured plain HTTP on loopback only, and nothing
establishes finer TLS words. A future slice may split them; this one does not
claim to.

**The credential egress is stated, not implied.** A tool that opened no
sockets becomes, on an unnarrowed call, N Bearer transmissions to the N
configured endpoint hosts — at whatever frequency callers ask for
capabilities. That is sanctioned here because it is exactly what `catalogue`
already does with the same credentials to the same hosts, the relay refuses
redirects where they stand (so a token cannot be replayed to a host the
configuration never named), and the 200-vs-401 distinction is the auth stop
the owner explicitly asked this feature to report. A credential-less probe
was considered and rejected: it would report `reachable` + 401 for every
authenticated endpoint and the caller would learn nothing about auth — the
one stop the ruling names.

**A probe is an observation and never a configuration claim** (ADR 005:
configuration facts come from the snapshot and are never re-read; a probe is a
per-call look). The split is stated on the wire, not implied:
`reachability-basis: live_probe` mirrors `launch-preflight-basis:
filesystem_check`, and the response-level `configuration-snapshot-revision`
keeps meaning what it meant — probe results DO NOT enter it, because two
servers holding one configuration still hold one snapshot whatever their
networks are doing.

**`observed_at`.** ADR 011 clause 3 says results include it. The snapshot
revision deliberately refused a clock ("a clock would suggest the look
expires") — but that argument was about configuration provenance, and an
observation's time is honest provenance for a fact that IS about one moment.
DECIDED (review round 1): include it — ADR 011 clause 3 mandates it, and
omitting it would repeat the very narrowing this spec condemns in v5. Wire:
`reachability-observed-at: <ISO8601, UTC>`, on rows where a request went on
the wire (`reachable` and `unreachable`; a `not_probed` row has no
observation to date). Journey assertions are shape-only — a parseable UTC
instant — never a value comparison, so no clock can flake a test.

## The probe itself

One GET to the provider's models path — the exact request `catalogue` already
sends, built by the same builder, with two differences:

1. **Its own bound.** `EndpointRelay.modelsRequest` hardcodes 10 s
   (`listingSeconds`). The probe gets its own constant — DECIDED: 3 seconds
   (`probeSeconds`), spike-measured as honoured within 4 ms on a hang — via a
   timeout parameter on the builder rather than a second builder. A
   capabilities call must stay fast even when a host hangs. Two honest notes
   the spec owes the caller: a slow-drip 200 can hold the CALL to the full
   bound even though the row's fact (the status) settled in milliseconds —
   the bound is the ceiling on the call, not the typical cost; and whether
   the MCP server serializes handlers (one bound-length call delaying a
   queued `cancel`) is unestablished — bounded either way by 3 s.
2. **The body is never read.** The probe judges only: did an HTTP status
   arrive, or which transport fault stopped it. Nothing the endpoint wrote —
   body, header, URL — is carried out (same sink rule as catalogue,
   ADR 006 clause 4). Order of judgement: status arrived → `reachable`
   (whatever else happened after it, including cowork's own ingress
   cancellation); else -999 (cowork's own cancellation, no status) →
   `not_probed(probe_abandoned)`; else fault code → `unreachable` with the
   word from `Catalogue`'s transport table — the TABLE is reused, never the
   catalogue's oversize-first judging order, whose `response_too_large` is
   outside this closed set; else `unreachable(transport_fault)`. A 3xx is a
   status the relay refused to follow, so it reads `reachable` with the 3xx
   carried verbatim — something answered, and what it said is on the row.

**Credential resolution mirrors `catalogue` exactly** — resolved at call time
from the same `ResolvedCredentials` the dispatcher uses, refusal reported as
`not_probed` with the catalogue's own fault words. A second resolution idiom
would let two tools disagree about the same file.

**Why the models path and not the base URL:** it is the one read-only resource
the configuration actually names (declared or dialect-defaulted). A GET on
`base_url` itself would address a resource nobody configured. The cost is that
an anthropic-dialect row with no models path reads `not_probed(no_models_path)`
— honest, and the same stop `catalogue` already reports for it.

## Concurrency and narrowing

- **Probes run concurrently** (a task group), rows rendered in name order
  after all have settled. Catalogue's serial rule exists so that *which*
  endpoints get contacted never depends on who answered first — an unnarrowed
  capabilities call contacts all of them regardless, so the rule is kept by
  deciding the contact set BEFORE any probe starts. Wall time for the whole
  answer becomes ~max(single bound), not the sum — "a hanging row does not
  block other rows" made literal. Spike to confirm.
- **Narrowing happens before anything reaches the network.** The current build
  computes every row and then filters — harmless while the work was local, and
  Catalogue's own comment warns it "would not be here". A call narrowed to one
  backend resolves one credential and opens at most one connection. A call
  narrowed to a CLI backend opens none.
- The unknown-name refusal is unchanged and still precedes any contact.

## What deliberately does not change

- CLI rows: `reachability: not_applicable`, launch-preflight untouched. No
  invented CLI health; `-x` is the ceiling and it is already there.
- No aggregate, no verdict, no ranking. `reachable` is evidence about one
  moment on one path — the tool description will say what it does not claim
  (dispatch may still fail: entitlement, billing, model missing, chat auth).
- Endpoint disclosure: scheme, host, port only. Unchanged.
- `snapshotRevision`: configuration-only. Unchanged.
- The other eight tools. The deliberate-failure invariant stays 9.

## Implementation shape

- `Capabilities.rendered` becomes `async`, takes `credentials: some
  Credentials`, and gains an injectable `probe` closure (the
  `Catalogue.init(configuration:ask:)` idiom) so tests can prove a question
  was never asked at all — CLI rows and narrowed-away rows never probed.
- `main.swift`: handler goes async and passes the same resolved credentials
  the catalogue uses; tool description rewritten (it currently promises "no
  endpoint is contacted", which becomes false).
- Prose that quotes the old refusal moves with it: `Capabilities.swift` header,
  `Catalogue.swift` header, `catalogue` tool description, and the
  `use-cases/catalogue.yml` feature header.

## Acceptance surface (rows and journeys re-specified at RED)

Existing artifacts that pin the OLD behaviour and change as announced
re-specification, before any build:

- `use-cases/capabilities.yml`: `an_endpoint_row_is_a_name_and_never_a_contact`
  (title now false), the golden row's "no endpoint is contacted" outcome, and
  "two calls answer the same way" (a live observation may legitimately differ
  between calls — ADR 011 clause 9 is the new phrasing).
- Journeys: `AnEndpointRowIsNotContactedJourney`,
  `CapabilitiesStillOpensNoSocketJourney` (file renamed — suite names equal
  file names), `CapabilitiesLooksAndDoesNotRunJourney` (endpoint half),
  `ACapabilityRowKeepsTheConfigurationsVerdictJourney` (state matrix:
  `(endpoint, accepted)` gains the probe vocabulary), `CapabilityRows.swift`
  comment AND its `capabilityKeys` registry — every new key
  (`reachability-fault`, `reachability-fault-value`, `reachability-http`,
  `reachability-basis`, `reachability-observed-at`) enters it at RED, or the
  journeys are silently blind to the new lines.
- `Tests/CoworkKitTests/ACapabilityRowSaysWhetherARowTakesAModelTests.swift`
  calls `rendered()` synchronously with no credentials — the signature change
  breaks it AT COMPILE, which takes the whole of CoworkKitTests dark
  INCLUDING the 9-failure baseline. It moves to the new signature (with a
  probe stub that is never consulted for its rows) in the same red commit
  that changes the signature.
- **Fixture rule, non-negotiable:** every journey whose configuration holds a
  provider row now causes a real probe. Unlisted journeys carrying provider
  rows — `ACapabilityRowIsEvidenceNotAVerdictJourney`,
  `NarrowingCapabilitiesToOneBackendJourney`,
  `TheSnapshotRevisionIdentifiesTheRowJourney`,
  `ADialectThisBuildDoesNotRelayIsRefusedByNameJourney` (probe traffic would
  enter its stub request logs) — must point provider rows only at stubs the
  journey owns, at kernel-vacated local ports, or at rows that are
  structurally `not_probed` (no credential source, or no models path).
  `AnEndpointRowIsNotContactedJourney` today names `api.example.com` and a
  secret-bearing URL — rewritten as-is it would put real egress and a secret
  on the wire; its replacement must not. Port 8062 may host a live omlx on
  this machine and is never a fixture.

New rows (voice per the existing matrix; ids indicative):

- an_endpoint_row_carries_a_live_reachability_observation (golden): one call,
  a live stub answers → `reachable` + status + basis, and the probe happened
  during the call, not from any cache.
- an_unreachable_endpoint_says_which_stop_it_reached (edge): refused port →
  `connection_refused`; a hanging accept → `timeout` within the bound; the
  whole tool answers, other rows unaffected.
- a_row_that_was_not_probed_says_so (edge): unresolvable credential and
  no-models-path rows read `not_probed` + fault, and nothing went on the wire
  (stub log empty / no listener contacted).
- a_probe_is_an_observation_and_never_re_decides_configuration (edge):
  admission verdicts and snapshot revision identical across a reachability
  change; narrowing to a CLI row opens no socket.

Tests hit local stubs only (`StubEndpoint`, halt-file discipline), bounded
timeouts, at most ONE journey pays the real probe-bound seconds for the hang;
everything else proves its claim through the injected probe seam.

## Spike findings — measured 2026-08-11, two identical runs

URLSession configured exactly as `EndpointRelay.Receive` builds it
(`.ephemeral`, cookies off, request AND resource timeouts set from the
request's own 2 s interval), 127.0.0.1, kernel-assigned ports:

```
  refused port          -1004 CannotConnectToHost      0.005–0.006 s  near-instant
  hanging accept        -1001 TimedOut                 2.004 s        bound honoured tightly
  backlog overflow      -1005 NetworkConnectionLost    0.001 s        a FOURTH outcome
  401 responder         status 401, no fault           0.001 s        auth stop observable
  taskgroup 2×hang + 1×refused                         2.003–2.006 s  max, not sum
```

- The 2 s per-probe bound is honoured within 4 ms on a hang; a concurrent
  sweep costs ~one bound, not the sum. The design's concurrency and bound
  claims hold as measured.
- **-1005 is a real fourth outcome** (loopback RSTs a full backlog): a
  classifier handling only refused/timeout would misread a busy-but-alive
  endpoint. The catalogue's `connection_lost` word already covers it —
  reusing `Catalogue`'s transport mapping handles the full set for free.
- A true hanging *connect* (SYN-drop) could not be produced on loopback; that
  -1001 arrives at the bound for it too is inference from the response-hang
  case, labelled as such, not observed.
- A stub that closes with unread request bytes RSTs and fakes a transport
  fault — a probe journey's stub must read the request head before answering
  (StubEndpoint's reply gate already does this).

## Review provenance

The station-4 external round (Albus) was NOT held: five dispatch attempts over
~8 minutes all failed on the Albus browser lock (`browser_busy`, held by a
parallel session). Per the loop's fallback, the adversarial round was run by
the local risk-assessor instead, with the spike findings attached; its
accepted findings are folded into the sections above. Said here so nobody
reads an Albus round into this spec that never happened.

## Demo (station 9 staging)

The real binary, one `capabilities` call against three real local endpoints:
a live stub (reachable, 200), a refused port (unreachable, connection_refused)
and a hanging accept (unreachable, timeout) — all three rows honest in one
answer, returned in ~probe-bound wall time, which is also the latency proof.
Scripts run under `bash`. Canary `/tmp/cowork-must-not-exist` asserted absent
before and after.
