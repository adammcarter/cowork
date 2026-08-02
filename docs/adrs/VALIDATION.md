# Validation report

Validated on **2026-08-01** against the eleven supplied ADRs and the supplied cowork v1 feature boundary.

## Result

**Pass — no structural errors, broken internal links, duplicate purposes, or known cross-record ownership conflicts were found.**

The accepted target set contains:

| Measure | Result |
|---|---:|
| ADR documents | 25 |
| Accepted | 25 |
| Numbering | 000–024, contiguous |
| Numbered decision clauses | 265 |
| ADR text lines | 1,481 |
| ADR text bytes | 128,614 |
| Validator errors | 0 |
| Validator warnings | 0 |

Acceptance describes the target v1 architecture. It does not assert that the current cowork implementation already conforms; [`IMPLEMENTATION-GAPS.md`](IMPLEMENTATION-GAPS.md) identifies the required implementation review.

## Structural checks

The packaged validator confirms that:

- every ADR is one Markdown document with a filename and title using the same three-digit number;
- the sequence is contiguous from ADR 000 through ADR 024;
- every record contains exactly one `Status`, `Purpose`, `Context`, `Decision`, `Consequences`, `Confirmation`, and `Provenance` section in that order;
- every purpose is one sentence and is unique within the set;
- every decision section has contiguous numbered clauses;
- every ADR is marked `Accepted — 2026-08-01`;
- ADR link labels agree with their targets;
- every relative Markdown link in the package resolves within the package; and
- the supplied v1 features have an explicit canonical owner while excluded public surfaces are not accepted accidentally.

Run the same check with:

```sh
python3 tools/validate_adrs.py
```

## Conflict and gap review

| Question reviewed | Canonical resolution |
|---|---|
| What cowork is allowed to do | [ADR 000](adrs/000-define-cowork-v1-as-truthful-dispatch.md) binds the supplied v1 feature list and refuses selection, ranking, grading, workflows, fleets, detached jobs, and other adjacent products. |
| What cowork may claim | [ADR 001](adrs/001-define-coworks-evidence-and-truth-model.md) separates observations, worker declarations, configuration assertions, caller judgement, and unknown evidence. |
| What an untrusted project may control | [ADR 004](adrs/004-bound-configuration-authority-by-origin.md) gives project files selection authority only, prevents backend and credential authority, eliminates silent shadowing, and makes explicitly trusted project roles prose-only. |
| How configuration stays consistent between discovery and dispatch | [ADR 005](adrs/005-load-configuration-as-a-strict-immutable-snapshot.md) chooses strict deterministic loading and one immutable startup snapshot. |
| How credentials and inherited environment state cross the boundary | [ADR 006](adrs/006-materialise-credentials-and-worker-environments-explicitly.md) gives references, approved sinks, environment construction, and bounded redaction one owner. |
| Whether endpoint protocol fidelity grants arbitrary local authority | [ADR 009](adrs/009-relay-endpoint-protocols-faithfully.md) owns the provider wire; [ADR 010](adrs/010-limit-endpoint-workers-to-a-snapshotted-tool-authority.md) separately closes and snapshots local tool authority. |
| Whether capabilities are proof or assertion | [ADR 011](adrs/011-report-backend-capabilities-with-provenance.md) requires per-fact provenance, tri-state support, live observation times, and no ranking. |
| Whether project profiles can bypass the trust boundary | [ADR 012](adrs/012-select-visible-backends-with-project-profiles.md) makes profiles global allow-lists selected by projects and enforces them on every route to dispatch. |
| Whether a workspace is a sandbox | [ADR 014](adrs/014-treat-workspace-as-an-explicit-authority-grant.md) distinguishes CLI current-directory authority from endpoint tool confinement and explicitly leaves same-UID CLI access unconfined. |
| How another cowork process manages a live worker | [ADR 017](adrs/017-route-live-management-through-the-station.md) defines one per-dispatch control channel and one supervisor ordering point. |
| Which ending wins under races | [ADR 018](adrs/018-define-the-dispatch-lifecycle-and-ending-races.md) gives terminal ownership and compare-and-commit precedence one owner while keeping containment, output, and persistence orthogonal. |
| What a timeout proves | [ADR 019](adrs/019-bound-execution-with-separate-measured-limits.md) names separate measured limits and refuses semantic diagnoses such as “hung” or “making progress”. |
| How long output remains inspectable without silent loss | [ADR 020](adrs/020-capture-and-retain-worker-output-without-silent-loss.md) defines bounded per-dispatch retention, paging, explicit loss, binary handling, and output settlement. |
| How no-daemon processes share and recover state | [ADR 021](adrs/021-persist-dispatch-state-on-the-filesystem-without-a-daemon.md) defines durable generations, mutation ownership, recovery leases, and conservative ambiguity handling. |
| What process containment actually guarantees | [ADR 022](adrs/022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) retains the combined discovery mechanisms but narrows `clean` to a completed search by those mechanisms; it does not claim proof that an invisible helper cannot survive. |
| Whether remote cancellation proves provider termination | [ADRs 002](adrs/002-define-the-local-single-user-threat-model.md), [009](adrs/009-relay-endpoint-protocols-faithfully.md), and [022](adrs/022-bind-local-worker-processes-to-the-orchestrator-lifetime.md) consistently limit the claim to stopping cowork's local relay and making a best-effort remote request. |

[`SUBJECT-OWNERSHIP.md`](SUBJECT-OWNERSHIP.md) records the complete ownership matrix and the boundaries between dependent records.

## V1 boundary checks

The set accepts all supplied features:

- CLI and HTTP dispatch;
- live cancel, message, finish, and genuine continuation-based follow-up;
- capability-based worker enumeration;
- configuration-declared workers;
- explicit workspace or unconfined operation;
- named role tools;
- project-selected backend profiles; and
- timeout mechanics.

The set deliberately does not accept standing-instruction injection, worker-declared `needs_input` or `blocked` states, worktree lifecycle, fleets, workflow state, automatic ranking or fallback, machine-wide backend concurrency, public `watch` or `timeline` readers, detached jobs, hostile same-UID sandboxing, or a persistent daemon. [`V1-SCOPE.md`](V1-SCOPE.md) is the binding scope record for the recut.

## Source coverage and integrity

Every original ADR is mapped in [`SOURCE-MAP.md`](SOURCE-MAP.md). [`ORIGINAL-SOURCE-MANIFEST.tsv`](ORIGINAL-SOURCE-MANIFEST.tsv) records the SHA-256 digest of the supplied archive and each of its eleven source records without placing the obsolete records beside the new source of truth.

[`MANIFEST.tsv`](MANIFEST.tsv) inventories the final package. [`SHA256SUMS`](SHA256SUMS) covers every packaged file except itself and can be checked from the package root with:

```sh
shasum -a 256 -c SHA256SUMS
```

## Limits of this validation

This review validates the coherence, scope, ownership, traceability, and internal integrity of the ADR collection. It does not prove that an implementation, provider, CLI agent, host integration, operating system, or future configuration behaves as specified. Those claims require the conformance and fault-injection tests named in each ADR's `Confirmation` section.
