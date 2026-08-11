# Station 5 brief · red for backend health in `capabilities`

Write the use-case rows AND the failing tests. **Production code only as the
compile skeleton named below — nothing that makes a new test pass.**

Design: `../specs/2026-08-11-backend-health-design.md`. Read it whole. The
nearest precedent is `2026-08-09-catalogue-red-brief.md` and its shipped
tests — reuse its idioms (StubEndpoint, SentRequest, counting spies) rather
than inventing parallel ones.

```
  CoworkKitTests   a rule, a vocabulary, an ordering — through the injected
                   probe seam, no sockets
  CoworkTests      a JOURNEY: the real binary over stdio, against
                   StubEndpoint. Anything about a real socket.
```

## The compile skeleton (allowed, and only this)

The red set changes `Capabilities.rendered`'s signature: `async`, takes
`credentials: some Credentials`, and an injectable probe seam
(`init(configuration:probe:)` mirroring `Catalogue.init(configuration:ask:)`).
Red tests cannot compile against the current signature, so the red commit MAY
carry: the new signature, a probe seam that is stored but whose results are
NOT yet rendered (rows still say `reachability: not_checked`), and the
`main.swift` call-site catch-up. Every rewritten test then fails on the
missing behaviour, not on the compiler.

`Tests/CoworkKitTests/ACapabilityRowSaysWhetherARowTakesAModelTests.swift`
calls `rendered()` sync/credential-less and moves to the new signature IN THE
SAME COMMIT as the signature change, or the whole of CoworkKitTests goes dark
including the 9-failure baseline.

## The behaviours

**Reachable — an HTTP answer is proof something answered, never more**

1. A live stub answering 200 → `reachability: reachable`,
   `reachability-http: 200`, `reachability-basis: live_probe`,
   `reachability-observed-at` a parseable UTC instant (shape only, never a
   value comparison). Journey.
2. A 401 responder → `reachable` + `reachability-http: 401`. The auth stop,
   visible, never judged. Journey (stub must read the request head before
   answering — see StubEndpoint's header).
3. A 3xx → `reachable` with the 3xx verbatim, and the redirect is NOT
   followed: the Location host is never contacted. Unit via seam for the
   mapping; the no-follow is the relay's existing journey-guarded behaviour.
4. A status that arrived before cowork's own ingress cancellation is still
   `reachable` — status-first ordering. Unit via seam.

**Unreachable — the wire was tried, the stop is named**

5. A refused port (kernel-vacated, closed before the call) →
   `unreachable` / `connection_refused`. Journey.
6. A hanging accept → `unreachable` / `timeout`, the row settles at
   ~probeSeconds (3 s), the whole tool still answers, and every other row is
   unaffected. Journey — THE one journey that pays real seconds.
7. -1005 → `connection_lost`; -1003/-1006 → `host_not_found`; an unmapped
   code → `transport_fault`. Unit via seam, parameterised (two-plus
   arguments — a single-tuple parameterised test is never registered).

**Not probed — no wire observation, and the row says why**

8. A declared credential resolving to nothing → `not_probed` /
   `credential_missing` / `reachability-fault-value` spelling the reference
   (`env:NAME`), and NO socket opened — counting spy, not output reading.
9. A credential source that faults → `credential_unusable`, kept apart from
   `credential_missing`.
10. A dialect with no models path (anthropic) → `not_probed` /
    `no_models_path`, zero outbound work.
11. -999 with no status → `not_probed` / `probe_abandoned`. UNIT ONLY through
    the seam — no journey row exists for this, deliberately (the spec says
    why); do not invent one.
12. A `not_probed` row carries no `reachability-http` and no
    `reachability-observed-at`.

**An observation never re-decides configuration**

13. Two calls in ONE server, stub up then torn down: first row `reachable`,
    second `unreachable` — the probe is per-call, no cache — while
    `configuration-admission` and `configuration-snapshot-revision` are
    byte-identical across both. One journey proves all three claims.
14. CLI rows (accepted AND rejected) read `reachability: not_applicable` and
    the probe seam is never consulted for them — spy proves zero
    consultations, not just absence of sockets.

**Narrowing narrows the CONTACT**

15. Narrowed to endpoint A: one credential resolved, one probe; endpoint B's
    stub log stays empty. Journey with two stubs.
16. Narrowed to a CLI backend: zero probes. Narrowed to an unknown name:
    refused (existing vocabulary), zero probes, zero credential resolutions.

**Bounded and concurrent**

17. Three endpoints — one live, one refused, one hanging — in one call: the
    whole answer arrives in less than two probe bounds (proves max-not-sum),
    and all three rows are honest. Journey; this is also the demo shape.

**Secrets and disclosure**

18. The probe request is `GET <models path>` with no body; `Authorization:
    Bearer …` present exactly where the row declares a credential and absent
    where it does not — asserted on the real request bytes via SentRequest.
19. An endpoint that reflects the credential into its response: the token
    appears nowhere in any row, fault, or diagnostic. Plant a recognisable
    token; assert absence over the whole answer.
20. Endpoint display stays scheme/host/port; nothing the endpoint wrote
    (body, header, Location value) enters any row.

**The row format holds**

21. Every new key enters `capabilityKeys` in
    `Tests/CoworkTests/CapabilityRows.swift`, or journeys are silently blind
    to the new lines. New keys: `reachability-fault`,
    `reachability-fault-value`, `reachability-http`, `reachability-basis`,
    `reachability-observed-at`.
22. The `(endpoint, accepted)` arm of
    `ACapabilityRowKeepsTheConfigurationsVerdictJourney`'s state matrix
    accepts exactly the new closed vocabulary; every other arm unchanged.

## Rewrites of rows and journeys that pin the OLD behaviour

Announced re-specification, in the red commit, per the spec's acceptance
section: `use-cases/capabilities.yml` (the golden row's "no endpoint is
contacted" outcome, the whole `an_endpoint_row_is_a_name_and_never_a_contact`
row, "two calls answer the same way"), plus new rows named in the spec.
Journeys: `AnEndpointRowIsNotContactedJourney` (its config names
`api.example.com` and a secret-bearing URL — the replacement must put NO real
egress on the wire), `CapabilitiesStillOpensNoSocketJourney` (RENAME the file;
suite name must equal file name), `CapabilitiesLooksAndDoesNotRunJourney`
(endpoint half only — the CLI half stands).

## Fixture rules, non-negotiable

- Provider rows in ANY journey configuration now cause a real probe. Point
  them only at stubs the journey owns, kernel-vacated local ports, or rows
  that are structurally `not_probed`. Audit the unlisted journeys the spec
  names (`ACapabilityRowIsEvidenceNotAVerdictJourney`,
  `NarrowingCapabilitiesToOneBackendJourney`,
  `TheSnapshotRevisionIdentifiesTheRowJourney`,
  `ADialectThisBuildDoesNotRelayIsRefusedByNameJourney`) and fix their
  fixtures where a probe would leak or contaminate.
- Port 8062 may host a live omlx on this machine and is NEVER a fixture.
- A journey asserting request counts against a stub either does not call
  capabilities with that provider row configured, or distinguishes the probe
  `GET /v1/models` from a dispatch `POST` by request line — never by raw
  count.
- Every timeout in a test ≤ probeSeconds + slack; nothing sleeps a fixed
  long interval (this suite was once 450 s from one sleepy timer).
- Canary `/tmp/cowork-must-not-exist` asserted absent before AND after any
  test that runs a process.
- Never a test that inspects Swift source text. Suite name == file name.

## The baseline

549 unit tests with exactly 9 deliberate failures (DispatcherTests 6,
GuardianRunTests 2, VerdictTests 1) and 710 green journeys, measured on this
worktree today. Your red set RAISES the failure count on purpose. State the
expected figure (9 + N, with your N) in your report so the next station can
tell a red set from an accident. The 9 never move.

## Deliverable

Failing tests, the `use-cases` rows bound to them, the compile skeleton, and
one line per behaviour above saying which it is: red-as-intended, passes
already (say why), harness missing, or blocked. Commit per logical step on
branch `backend-health`; do not push.
