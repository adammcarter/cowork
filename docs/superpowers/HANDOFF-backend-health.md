# Backend health in `capabilities` — overnight handoff

**Where it stopped: station 9, waiting for you.** Everything through station 8
is done and verified. Nothing is pushed, nothing is merged; the branch is
`backend-health` in this worktree, 9 commits over main's `e623878`.

```
  ✓ 0 worktree   ✓ 3 spike    ✓ 6 green
  ✓ 1 rules      ✓ 4 spec     ✓ 7 verify
  ✓ 2 frame      ✓ 5 red      ✓ 8 coverage
                               ⏸ 9 SIGN-OFF ← you
                                 10 land
```

## Read this first

- **Albus never joined.** Station 4's external round failed five times on the
  Albus browser lock (held by the parallel containment session). The
  adversarial spec round and the red-coverage review were run by local
  specialist agents instead — both said so at the time, and the spec's
  "Review provenance" section records it.
- **Xcode MCP was absent all session.** Everything ran on `\swift build` /
  `\swift test` with the backslash override — announced, not silent.
- The parallel worktree `../cowork-v2-containment` was never touched.

## What it does now

Every endpoint row in `capabilities` carries a live per-call observation from
one bounded 3-second GET to its models path, probed concurrently:

```
  reachable        an HTTP status arrived; carried verbatim (200 and 401 both
                   prove something answered), with reachability-basis:
                   live_probe and a UTC reachability-observed-at
  unreachable      the wire was tried; the stop is named — connection_refused,
                   timeout, host_not_found, connection_lost, transport_fault
  not_probed       no wire observation cowork can stand behind, and why —
                   credential_missing (with env:NAME), credential_unusable,
                   no_models_path, probe_abandoned
  not_applicable   CLI rows, unchanged — the launch preflight remains their
                   honest ceiling
```

Configuration facts never move with the network: admission verdicts and the
snapshot revision are byte-identical across probe flips (demonstrated, one
server, two calls). Narrowing narrows the CONTACT — one backend named means
one credential resolved, one connection opened. Nothing an endpoint writes —
body, header, reason, Location — enters any row; hostile URL components stay
redacted. `catalogue` is unchanged (its 10 s listing bound untouched; the
probe has its own 3 s `probeSeconds`).

The design reversal (v5 said "never contact an endpoint") is sanctioned by
ADR 011 clauses 3 and 9, which always said an endpoint row gets a live probe;
no ADR was edited. Spec: `specs/2026-08-11-backend-health-design.md`.

## Numbers, all measured by the orchestrator this session

- **Journeys: 713 tests, 712 green** — the 1 is `LiveMirrorJourney`
  "rotation keeps one old generation and one fresh byte file", a pre-existing
  timing flake in a file this feature never touched; isolated rerun 12/12
  green; the green author's pre-edit run saw it once too.
- **Units: 560 tests, exactly the 9 deliberate failures by name**
  (DispatcherTests 6, GuardianRunTests 2, VerdictTests 1). The invariant
  never moved: red raised it to 33 on purpose, green returned it to 9.
- **24 red tests written for this slice, all watched red first, all green now.**
- **`uc verify`: 13/13 affected rows pass** at final row hashes; scan exit 0,
  0 integrity errors. The scan's freshness classifier labels rows UNPROVEN —
  that is its evidence-ledger tier, and it is cosmetic for sign-off: the
  showcase planner SELECTS the reachability rows (verified directly; the only
  capability exclusions are the non-blocking `max_items` cap).
- Real binary driven twice by hand: one `capabilities` call over six local
  endpoints (live, refused, two hangs, credential-gated, pathless) answered
  in **3.02 s** — two 3-second hangs cost one bound, not two.

## The demo (staged and rehearsed; run under bash)

Scripts live in `demo-backend-health/` beside this file; both were run by the
orchestrator from these exact paths, and both kill their listeners and check
the canary before and after.

```bash
bash docs/superpowers/demo-backend-health/run-demo.sh        # six rows, one call, 3 s
bash docs/superpowers/demo-backend-health/run-invariance.sh  # probe flips, snapshot does not
```

Card order for the showing: (1) the live row's provenance — and the before
picture: every endpoint row used to read `reachability: not_checked`;
(2) refused vs timeout — the stop is named; (3) `not_probed` rows say why and
put nothing on the wire, hostile URL redacted; (4) the latency line — two
hangs, one bound; (5) invariance — reachability flips, snapshot byte-identical.
Staging: `.build/demo-stage*` (never /tmp — the binary's trust walk refuses
world-writable paths; found the hard way).

## Four things to weigh, not four things hidden

1. **TLS failures collapse to `transport_fault`.** All spikes were loopback
   plain HTTP; nothing establishes finer TLS words (-1200 family). A future
   slice may split them; this one does not claim to.
2. **A true SYN-drop timeout is inference, not observation.** Loopback cannot
   stage one (the kernel RSTs); the 2.004 s response-hang measurement is the
   nearest observed fact. The paired request/resource timeouts bound it
   either way.
3. **`probe_abandoned` (-999, no status) is proven at the unit seam only** —
   deliberately: no journey can stage a mid-call MCP client cancellation, and
   an unverifiable row would be the `context_dependent` mistake again.
4. **Whether the MCP server serializes handlers is unmeasured** — a
   bound-length capabilities call MIGHT delay a queued `cancel` by up to 3 s.
   Bounded, but not established.

## Landing

After sign-off: `/merge` from this worktree (rebase onto main, gates, ff-only,
remove the worktree). The containment feature may land first; the touched
surfaces are disjoint (Capabilities/Catalogue/EndpointRelay/main + capability
tests) but rebase order is the morning's call.
