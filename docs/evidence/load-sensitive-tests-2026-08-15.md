# Every wall-clock assertion in the suite, and which of them have actually flaked

**Measured 2026-08-15 at `4319349`, after four load-sensitive failures in one
afternoon.** Fixing three surfaced a fourth, which is what turned this from a
list of accidents into an audit.

Why the direction matters more than the annoyance — the goal document's own
rule:

> Under parallel load this suite deschedules a test for six to fourteen seconds.
> **A starved test manufactures a false CAUGHT, which is the dangerous
> direction.**

A test that can fail either because the rule broke or because the machine was
busy teaches its own failures to be explained away. And every mutation judged
during a noisy run inherits the doubt.

---

## The eleven wall-clock assertions

Risk is the bound measured against the **6–14 second descheduling window**, not
against how long the operation takes when the machine is idle.

| bound | test | risk |
|---|---|---|
| `< 1s` | `DispatcherTests` — the caller was not held for the worker | **HIGH** |
| `< 1s` | `HandsProveABackendCanWriteAFileTests` | **HIGH** |
| `< 1s` | `ABackendThatWritesTheNamedFileIsProvenJourney` | **HIGH** |
| `< 1s` | `RegistryClaimTests` — already settled, nothing to wait for | **HIGH** |
| `< 2s` | `DispatchReturnsWhileWorkRunsJourney` | HIGH |
| `< 2s` | `AnUnreachableEndpointSaysWhichStopItReachedJourney` | HIGH |
| `>= 2.5s`, `< 5.5s` | the same journey's probe bound — **a two-sided window** | MEDIUM |
| `< 10s` | `ACallerMayStopObservingAndOwesNothingJourney` | MEDIUM |
| `< 30s` | `ExecutionCeilingJourney` | LOW |
| `< 30s` | `WorkspaceTeardownRunnerTests` — widened from 10s today | LOW |
| `< 45s` | `AReaderCanNeverPinTheQuotaJourney` | LOW |

**Six bounds sit at or under two seconds**, which cannot survive the
descheduling window this project has already measured. None of them has flaked
yet across roughly fifteen full runs today — but that is luck about WHERE the
deschedule lands, not evidence that the bound is sound.

The two-sided window is the sharpest: `>= 2.5s AND < 5.5s` can fail from either
end, and a slow machine breaks the upper half while a fast one is the only thing
holding the lower.

---

## The four that actually failed today

```
  the neighbour survey     FIXED 7dfd0f9   pgrep sampled before exec
  the endpoint probe       FIXED 7dfd0f9   probed before the socket bound
  the teardown deadline    FIXED 7dfd0f9   10s bound, measured at 10.81s
  the transport fault      OPEN            partial bytes missing under load,
                                           present in isolation
```

Every fixed one was repaired the same way: **assert the precondition, or widen a
bound to the only range that can fail for its own reason.** None needed a retry
loop, and a retry would have buried the signal.

## The readiness gap, by count

```
  49  test files start a real socket or a real process
  25  files assert readiness before using it
```

The gap is not automatically a defect — many start something they never race
with. But it is the shape both fixed journey failures had, and it is where a
sweep should look next.

---

## Why nothing here was widened speculatively

Six bounds are latently fragile and **all six are currently green**. Widening a
test that has never failed weakens it on a guess, which is the same error as
tightening one to look rigorous. The project's rule is that a number you cannot
show is worse than an admitted gap.

So this file is the admitted gap. What would settle it is one of two things,
and both are decisions rather than edits:

```
  a sweep    audit all 49 real-resource tests for unasserted preconditions
             and replace every wall-clock bound with an observed transition
  a policy   state that the full suite is believed only on a quiet machine,
             and treat a red under load as unmeasured rather than as evidence
```

The second is cheaper and honest. The first is what makes the suite portable to
CI, where the machine is never quiet.
